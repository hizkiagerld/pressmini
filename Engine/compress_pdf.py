"""Compress embedded images while keeping PDF page content and text."""

import argparse
from dataclasses import dataclass
from functools import cached_property
from io import BytesIO
import json
from pathlib import Path
import sys
import zlib

from PIL import Image, ImageOps
from pypdf import PdfReader, PdfWriter, Transformation
from pypdf.errors import PyPdfError
from pypdf.generic import (
    ArrayObject, ByteStringObject, ContentStream, DictionaryObject, EncodedStreamObject, IndirectObject,
    NameObject, NumberObject,
)


LIMIT = 1_000_000
PROFILES = (
    (1600, 85), (1250, 79), (1000, 73), (800, 67),
    (650, 61), (530, 55), (440, 49), (410, 48), (360, 44),
)
# For flat artwork, reduce the palette before reducing the pixel dimensions.
DIAGRAM_PROFILES = (
    (3000, 128), (3000, 96), (2400, 80), (2100, 64), (1800, 64), (1500, 56),
    (1250, 48), (1000, 48), (820, 48), (650, 48), (540, 48), (430, 48),
)
PHOTO_PROFILES = (
    (1600, 89), (1250, 86), (1050, 83), (920, 80), (850, 78),
    (800, 77), (760, 75), (700, 72), (640, 68), (570, 64), (500, 60),
)


class UnresolvedPDFReference(ValueError):
    """A reference points to an object the reader could not find."""


def remove_missing_optional_references(root):
    names = root.get("/Names")
    if isinstance(names, IndirectObject):
        names = names.get_object()
    # These catalog entries can be omitted when their target objects are missing.
    for dictionary, key in ((root, "/Outlines"), (names, "/JavaScript")):
        if isinstance(dictionary, DictionaryObject):
            ref = dictionary.get(key)
            if isinstance(ref, IndirectObject) and ref.get_object() is None:
                del dictionary[key]


def pdf_objects(root):
    """Visit only objects reachable from the document catalog."""
    seen = set()
    pending = [root]
    while pending:
        obj = pending.pop()
        if isinstance(obj, IndirectObject):
            key = (obj.idnum, obj.generation)
            if key in seen:
                continue
            seen.add(key)
            obj = obj.get_object()
            if obj is None:
                raise UnresolvedPDFReference("The PDF has an unresolved object reference.")
        if isinstance(obj, DictionaryObject):
            yield obj
            pending.extend(obj.values())
        elif isinstance(obj, ArrayObject):
            pending.extend(obj)


def image_mode(obj):
    color_space = obj.get("/ColorSpace")
    if color_space is None:
        return None
    color_space = color_space.get_object()
    if color_space == "/DeviceRGB":
        return "RGB"
    if color_space == "/DeviceGray":
        return "L"
    if isinstance(color_space, ArrayObject) and color_space[0] == "/ICCBased":
        return {1: "L", 3: "RGB"}.get(color_space[1].get_object().get("/N"))
    return None


def decode_image(obj):
    mode = image_mode(obj)
    if mode is None or obj.get("/BitsPerComponent") != 8:
        return None
    width, height = int(obj["/Width"]), int(obj["/Height"])
    if width <= 0 or height <= 0 or width * height > 24_000_000:
        return None
    try:
        if obj.get("/Filter") == "/DCTDecode":
            if "/DecodeParms" in obj:
                return None
            with Image.open(BytesIO(obj.get_data())) as image:
                if image.mode == mode and image.size == (width, height):
                    return image.copy()
        elif obj.get("/Filter") == "/FlateDecode":
            pixels = obj.get_data()
            if len(pixels) == width * height * len(mode):
                return Image.frombytes(mode, (width, height), pixels)
    except (OSError, ValueError, zlib.error):
        return None
    return None


@dataclass
class ImageSource:
    number: int
    image: Image.Image
    mask: Image.Image | None
    original_bytes: int

    @cached_property
    def is_diagram(self):
        # Sample actual pixels: interpolation would invent colors along text edges.
        if self.image.mode != "RGB":
            return False
        sample = self.image.resize((160, 120), Image.Resampling.NEAREST)
        # Group near-identical shades left by a previous JPEG encoding.
        sample = ImageOps.posterize(sample, 5)
        pixels = sample.width * sample.height
        counts = sorted(n for n, _ in sample.getcolors(pixels))
        return sum(counts[-16:]) >= 0.70 * pixels


def get_images(document):
    images = []
    mask_numbers = set()
    for obj in pdf_objects(document.trailer.raw_get("/Root")):
        if obj.get("/Subtype") != "/Image":
            continue
        images.append(obj)
        for key in ("/Mask", "/SMask"):
            mask = obj.get(key)
            if isinstance(mask, IndirectObject):
                mask_numbers.add(mask.idnum)

    for obj in images:
        if not isinstance(obj, EncodedStreamObject):
            continue
        reference = getattr(obj, "indirect_reference", None)
        if reference is None or reference.idnum in mask_numbers:
            continue
        if any(key in obj for key in ("/ImageMask", "/Mask", "/Decode", "/SMaskInData", "/Alternates")):
            continue
        if len(obj._data) < 14_000 or max(obj["/Width"], obj["/Height"]) < 360:
            continue
        mask = None
        mask_bytes = 0
        if "/SMask" in obj:
            mask_obj = obj["/SMask"]
            if not isinstance(mask_obj, EncodedStreamObject) or mask_obj.get("/Subtype") != "/Image" or any(
                key in mask_obj for key in ("/Matte", "/Mask", "/SMask", "/Decode", "/ImageMask")
            ):
                continue
            mask = decode_image(mask_obj)
            if mask is None or mask.mode != "L":
                continue
            mask_bytes = len(mask_obj._data)
        image = decode_image(obj)
        if image is None or (mask is not None and mask.size != image.size):
            continue
        yield ImageSource(reference.idnum, image, mask, len(obj._data) + mask_bytes)


def image_placements(content, resources, transform, forms=frozenset()):
    """Yield the page-space transforms of drawn images, including those in forms."""
    xobjects = resources.get("/XObject")
    if content is None or xobjects is None:
        return
    xobjects = xobjects.get_object()
    stack = []
    for args, op in content.operations:
        if op == b"q":
            stack.append(transform)
        elif op == b"Q" and stack:
            transform = stack.pop()
        elif op == b"cm" and len(args) == 6:
            transform = Transformation(tuple(map(float, args))).transform(transform)
        elif op == b"Do":
            ref = xobjects.get(args[0])
            if not isinstance(ref, IndirectObject) or ref.idnum in forms:
                continue
            obj = ref.get_object()
            kind = obj.get("/Subtype") if obj is not None else None
            if kind == "/Image":
                yield ref.idnum, transform
            elif kind == "/Form":
                matrix = obj.get("/Matrix", (1, 0, 0, 1, 0, 0))
                form_transform = Transformation(tuple(map(float, matrix))).transform(transform)
                yield from image_placements(
                    ContentStream(obj, ref.pdf), obj.get("/Resources", resources).get_object(),
                    form_transform, forms | {ref.idnum},
                )


def priority_photo(document, images):
    """Pick the most prominent compressible image on the first page."""
    page = document.pages[0]
    x0, y0, x1, y1 = map(float, page.cropbox)
    page_area = (x1 - x0) * (y1 - y0)
    if page_area <= 0:
        return None
    candidates = {source.number: source for source in images if source.image.mode == "RGB" and not source.is_diagram}
    areas = {}
    for number, transform in image_placements(
        page.get_contents(), page.get("/Resources", DictionaryObject()).get_object(), Transformation()
    ):
        if number not in candidates:
            continue
        xs, ys = zip(*(transform.apply_on(p) for p in ((0, 0), (0, 1), (1, 0), (1, 1))))
        width = min(max(xs), x1) - max(min(xs), x0)
        height = min(max(ys), y1) - max(min(ys), y0)
        area = width * height
        # Ignore off-page images, narrow artwork, and near-full-page backgrounds.
        if width > 0 and height > 0 and 0.33 <= width / height <= 3 and 0.035 <= area / page_area <= 0.65:
            areas[number] = max(areas.get(number, 0), area)
    return candidates[max(areas, key=areas.get)] if areas else None


def resized_image(source, max_edge):
    if max(source.image.size) <= max_edge:
        return source.image, None
    image = source.image.copy()
    if source.mask is not None:
        # Filter color and alpha together to preserve translucent edges.
        if image.mode != "RGB":
            return None, None
        image.putalpha(source.mask)
        image.thumbnail((max_edge, max_edge), Image.Resampling.LANCZOS)
        alpha = image.getchannel("A")
        image = image.convert("RGB")
    else:
        image.thumbnail((max_edge, max_edge), Image.Resampling.LANCZOS)
        alpha = None

    return image, alpha


def jpeg_bytes(image, quality):
    jpeg = BytesIO()
    # High-detail images can exceed Pillow's optimized JPEG encoder buffer.
    try:
        image.save(jpeg, format="JPEG", quality=quality, optimize=True, subsampling=0)
    except OSError:
        jpeg = BytesIO()
        image.save(jpeg, format="JPEG", quality=quality, subsampling=0)
    return jpeg.getvalue()


def replace_image(obj, source, writer, profile, diagram_profile):
    indexed = diagram_profile is not None and source.is_diagram
    max_edge = diagram_profile[0] if indexed else profile[0]
    image, alpha = resized_image(source, max_edge)
    if image is None:
        return
    palette = None
    if indexed:
        # Store a color index per pixel, without JPEG blocks or dithering noise.
        # Retain the original RGB color space, including its ICC profile.
        # Start with fine shading. The faster octree groups noisy JPEG shades
        # together on tighter budgets, improving compression of flat regions.
        colors = diagram_profile[1]
        method = Image.Quantize.MEDIANCUT if diagram_profile == DIAGRAM_PROFILES[0] else Image.Quantize.FASTOCTREE
        reduced = image.quantize(colors=colors, method=method, dither=Image.Dither.NONE)
        palette = bytes(reduced.getpalette())
        image_bytes = zlib.compress(reduced.tobytes())
    else:
        image_bytes = jpeg_bytes(image, quality=profile[1])
    mask_bytes = b""
    if alpha is not None:
        mask_bytes = zlib.compress(alpha.tobytes(), level=9)
    elif source.mask is not None:
        mask_bytes = obj["/SMask"]._data
    # Inline palettes are serialized as hex strings.
    palette_size = 2 * len(palette) + 32 if palette else 0
    if len(image_bytes) + len(mask_bytes) + palette_size >= source.original_bytes:
        return

    # pypdf's public setter cannot assign pre-encoded bytes to an existing stream.
    obj._data = image_bytes
    obj.decoded_self = None
    obj[NameObject("/Filter")] = NameObject("/FlateDecode" if indexed else "/DCTDecode")
    if palette:
        obj[NameObject("/ColorSpace")] = ArrayObject([
            NameObject("/Indexed"), obj.raw_get("/ColorSpace"),
            NumberObject(len(palette) // 3 - 1), ByteStringObject(palette),
        ])
    obj[NameObject("/Width")] = NumberObject(image.width)
    obj[NameObject("/Height")] = NumberObject(image.height)
    if "/DecodeParms" in obj:
        del obj["/DecodeParms"]
    if alpha is not None:
        mask = EncodedStreamObject.initialize_from_dictionary({
            NameObject("/Type"): NameObject("/XObject"),
            NameObject("/Subtype"): NameObject("/Image"),
            NameObject("/Width"): NumberObject(alpha.width),
            NameObject("/Height"): NumberObject(alpha.height),
            NameObject("/ColorSpace"): NameObject("/DeviceGray"),
            NameObject("/BitsPerComponent"): NumberObject(8),
            NameObject("/Filter"): NameObject("/FlateDecode"),
            "__streamdata__": mask_bytes,
        })
        obj[NameObject("/SMask")] = writer._add_object(mask)


def serialize(document, images=(), profile=None, photo=None, photo_profile=None, *, diagram_profile=None):
    writer = PdfWriter(clone_from=document)
    if profile is not None:
        # Clone assigns new object numbers. Its translation table maps them to the source.
        translation = writer._id_translated[id(document)]
        for source in images:
            target = translation.get(source.number)
            settings = photo_profile if source is photo else profile
            if target is not None and settings is not None:
                obj = writer.get_object(target)
                replace_image(obj, source, writer, settings, diagram_profile)
    # Repoint references before pruning, so a shared color profile remains reachable.
    writer.compress_identical_objects(remove_unreferenced=False)
    writer.compress_identical_objects(remove_duplicates=False)
    stream = BytesIO()
    writer.write(stream)
    return stream.getvalue()


def page_content(reader):
    pages = []
    for page in reader.pages:
        content = page.get_contents()
        pages.append((page.extract_text(), content.get_data() if content is not None else b""))
    return tuple(pages)


def verifies(candidate, original):
    try:
        verified = PdfReader(BytesIO(candidate))
        if page_content(verified) != original:
            return False
        for _ in pdf_objects(verified.trailer.raw_get("/Root")):
            pass
    except (PyPdfError, UnresolvedPDFReference):
        return False
    return True


def sharpen_photo(document, original, images, profile, baseline, diagram_profile=None):
    photo = priority_photo(document, images)
    if photo is None:
        return baseline

    original_edge = max(photo.image.size)
    base_edge, base_quality = profile
    options = [
        (edge, quality) for edge, quality in PHOTO_PROFILES
        if min(edge, original_edge) >= min(base_edge, original_edge) and quality > base_quality
    ]
    index = PROFILES.index(profile)
    # Hold the diagram settings fixed while trying higher-quality portraits.
    for other_images in PROFILES[index:index + 2]:
        for photo_profile in (None, *options):
            candidate = serialize(
                document, images, other_images, photo, photo_profile, diagram_profile=diagram_profile
            )
            if len(candidate) < LIMIT and verifies(candidate, original):
                return candidate
    return baseline


def compression_passes(document):
    # Try deduplication alone before decoding embedded images.
    yield (), None, None
    images = list(get_images(document))
    if not images:
        return
    if any(image.is_diagram for image in images):
        for index, diagram_profile in enumerate(DIAGRAM_PROFILES):
            yield images, PROFILES[min(index, len(PROFILES) - 1)], diagram_profile
        # Retain the original minimum JPEG profile for exceptionally dense artwork.
        yield images, PROFILES[-1], None
    else:
        for profile in PROFILES:
            yield images, profile, None


def compress(source, destination):
    try:
        document = PdfReader(source)
        if document.is_encrypted:
            return {"status": "protected"}
        if "/AcroForm" in document.root_object:
            return {"status": "interactive"}
        original = page_content(document)
        if not any(text.strip() for text, _ in original):
            return {"status": "noText"}
        original_size = source.stat().st_size
        if original_size < LIMIT:
            return {"status": "alreadySmall", "bytes": original_size}

        remove_missing_optional_references(document.root_object)
        # Check the source graph before cloning can turn missing references into nulls.
        for _ in pdf_objects(document.trailer.raw_get("/Root")):
            pass
    except (PyPdfError, UnresolvedPDFReference) as error:
        return {"status": "invalidStructure", "diagnostic": type(error).__name__}

    smallest = original_size
    rejected_under_limit = False
    for images, profile, diagram_profile in compression_passes(document):
        candidate = serialize(document, images, profile, diagram_profile=diagram_profile)
        if len(candidate) >= smallest:
            continue
        if not verifies(candidate, original):
            rejected_under_limit |= len(candidate) < LIMIT
            continue
        smallest = len(candidate)
        if smallest < LIMIT:
            if profile is not None:
                candidate = sharpen_photo(document, original, images, profile, candidate, diagram_profile)
            destination.write_bytes(candidate)
            return {"status": "compressed", "bytes": len(candidate)}
    if rejected_under_limit:
        return {"status": "verificationFailed"}
    return {"status": "aboveLimit", "bytes": smallest}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    print(json.dumps(compress(args.source, args.destination)))


if __name__ == "__main__":
    sys.exit(main())
