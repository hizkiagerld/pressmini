"""Compress a static PNG while preserving transparency."""

import argparse
from io import BytesIO
import json
from pathlib import Path
import struct
import warnings
import zlib

from PIL import Image, ImageChops, ImageOps


PIXEL_LIMIT = 24_000_000
MIN_EDGE = 480


def alpha_channel(image):
    if "A" in image.getbands():
        return image.getchannel("A")
    if image.mode.startswith("I;16") and "transparency" in image.info:
        # Pillow's conversion to RGBA does not apply 16-bit grayscale color keys.
        key = image.info["transparency"]
        samples = image.tobytes("raw", "I;16")
        channels = [
            Image.frombytes("L", image.size, samples[offset::2]).point(
                [0 if value == key_byte else 255 for value in range(256)]
            )
            for offset, key_byte in enumerate(key.to_bytes(2, "little"))
        ]
        return ImageChops.lighter(*channels)
    if image.has_transparency_data:
        return image.convert("RGBA").getchannel("A")
    return None


def same_alpha(image, expected):
    actual = alpha_channel(image)
    if expected is None:
        return actual is None or actual.getextrema() == (255, 255)
    if actual is None:
        return expected.getextrema() == (255, 255)
    return ImageChops.difference(actual, expected).getbbox() is None


def encode_png(image, icc_profile):
    stream = BytesIO()
    image.save(stream, format="PNG", optimize=True, icc_profile=icc_profile)
    return stream.getvalue()


def candidates(image, alpha, icc_profile):
    yield encode_png(image, icc_profile)
    if image.mode in ("RGB", "RGBA"):
        # Try fewer colors at the same resolution, provided every alpha value survives.
        pixels = image.convert("RGBA") if alpha is not None else image
        # Use a bounded octree for large images processed alongside other files.
        if pixels.mode == "RGBA" or pixels.width * pixels.height > 8_000_000:
            method = Image.Quantize.FASTOCTREE
        else:
            method = Image.Quantize.MEDIANCUT
        palette = pixels.quantize(colors=256, method=method, dither=Image.Dither.NONE)
        if same_alpha(palette, alpha):
            yield encode_png(palette, icc_profile)


def resampling_source(image, alpha, transparent):
    # Resample real color and alpha instead of palette indices or a color key.
    if image.mode == "P":
        image = image.convert("RGBA" if transparent else "RGB")
    elif "transparency" in image.info:
        if image.mode in ("1", "L") or image.mode.startswith("I;16"):
            if image.mode.startswith("I;16"):
                image = image.point(lambda pixel: pixel / 257)
            image = image.convert("L")
            image.putalpha(alpha)
        else:
            image = image.convert("RGBA")
    elif image.mode == "1":
        image = image.convert("L")
    image.info.pop("transparency", None)
    return image


def fit_png(image, destination, limit, source_size):
    icc_profile = image.info.get("icc_profile")
    transparency = image.info.get("transparency")
    # Keep the color profile and transparency. Omit unrelated metadata in new copies.
    image.info.clear()
    if transparency is not None:
        image.info["transparency"] = transparency

    alpha = alpha_channel(image)
    transparent = alpha is not None and alpha.getextrema()[0] < 255
    longest = max(image.size)
    minimum = min(longest, MIN_EDGE)
    edge = longest
    candidate_image = image
    smallest = source_size
    while True:
        candidate_alpha = alpha_channel(candidate_image) if edge != longest else alpha
        # Very small transparent details can vanish during resampling.
        if not transparent or (candidate_alpha is not None and candidate_alpha.getextrema()[0] < 255):
            for data in candidates(candidate_image, candidate_alpha, icc_profile):
                if len(data) < limit:
                    with Image.open(BytesIO(data), formats=["PNG"]) as decoded:
                        decoded.load()
                        if decoded.size != candidate_image.size or not same_alpha(decoded, candidate_alpha):
                            continue
                    destination.write_bytes(data)
                    return {"status": "compressed", "bytes": len(data)}
                smallest = min(len(data), smallest)
        if edge == minimum:
            return {"status": "aboveLimit", "bytes": smallest}

        edge = max(minimum, int(edge * 0.85))
        if candidate_image is image:
            image = resampling_source(image, alpha, transparent)
        dimensions = tuple(max(1, round(value * edge / longest)) for value in image.size)
        candidate_image = image.resize(dimensions, Image.Resampling.LANCZOS)


def compress(source, destination, limit):
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", Image.DecompressionBombWarning)
            with Image.open(source, formats=["PNG"]) as image:
                if image.width * image.height > PIXEL_LIMIT:
                    return {"status": "tooManyPixels"}
                if image.get_format_mimetype() == "image/apng" or image.n_frames != 1:
                    return {"status": "animated"}
                image.verify()
            with Image.open(source, formats=["PNG"]) as image:
                image.load()
                source_size = source.stat().st_size
                if source_size < limit:
                    return {"status": "alreadySmall"}
                ImageOps.exif_transpose(image, in_place=True)
    except Image.DecompressionBombError:
        return {"status": "tooManyPixels"}
    except (OSError, ValueError, SyntaxError, struct.error, zlib.error):
        return {"status": "invalid"}
    return fit_png(image, destination, limit, source_size)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("limit", type=int)
    options = parser.parse_args()
    print(json.dumps(compress(options.source, options.destination, options.limit)))


if __name__ == "__main__":
    main()
