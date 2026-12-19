from io import BytesIO
from pathlib import Path
import random
from tempfile import TemporaryDirectory
import unittest

from PIL import ImageCms
from pypdf import PdfReader, PdfWriter
from pypdf.generic import (
    ArrayObject, DecodedStreamObject, DictionaryObject, NameObject, NumberObject,
)

from compress_pdf import (
    LIMIT, compress, get_images, page_content, pdf_objects, priority_photo,
    serialize, sharpen_photo,
)


def stream(data, properties):
    result = DecodedStreamObject()
    result.set_data(data)
    result.update({NameObject(key): value for key, value in properties.items()})
    return result.flate_encode()


def sample_pdf(path, with_text):
    writer = PdfWriter()
    page = writer.add_blank_page(width=612, height=792)
    profile_data = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes()
    colors = []
    for _ in range(2):
        profile = writer._add_object(stream(profile_data, {"/N": NumberObject(3)}))
        colors.append(ArrayObject([NameObject("/ICCBased"), profile]))

    def image(data, width, height, color, mask=None):
        properties = {
            "/Type": NameObject("/XObject"),
            "/Subtype": NameObject("/Image"),
            "/ColorSpace": color,
            "/Width": NumberObject(width),
            "/Height": NumberObject(height),
            "/BitsPerComponent": NumberObject(8),
        }
        if mask is not None:
            properties["/SMask"] = mask
        return writer._add_object(stream(data, properties))

    pixels = random.Random(44).randbytes(900 * 660 * 3)
    photo = image(pixels, 900, 660, colors[1])
    mask = image(bytes([0, 255, 255, 0]), 2, 2, NameObject("/DeviceGray"))
    logo = image(bytes([239, 70, 49]) * 4, 2, 2, colors[0], mask)

    font = DictionaryObject({
        NameObject("/Type"): NameObject("/Font"),
        NameObject("/Subtype"): NameObject("/Type1"),
        NameObject("/BaseFont"): NameObject("/Helvetica"),
    })
    page[NameObject("/Resources")] = DictionaryObject({
        NameObject("/XObject"): DictionaryObject({NameObject("/Photo"): photo, NameObject("/Logo"): logo}),
        NameObject("/Font"): DictionaryObject({NameObject("/F1"): writer._add_object(font)}),
    })
    drawing = b"q 450 0 0 330 50 300 cm /Photo Do Q q 30 0 0 30 50 690 cm /Logo Do Q"
    if with_text:
        drawing += b" BT /F1 16 Tf 100 700 Td (Original text remains selectable.) Tj ET"
    page[NameObject("/Contents")] = writer._add_object(stream(drawing, {}))
    writer.write(path)


class CompressionTests(unittest.TestCase):
    def test_preserves_text_page_graph_and_color_profile(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / "original.pdf"
            copy = Path(directory) / "copy.pdf"
            sample_pdf(source, with_text=True)

            result = compress(source, copy)
            self.assertEqual(result["status"], "compressed")
            self.assertLess(copy.stat().st_size, LIMIT)
            original, compressed = PdfReader(source), PdfReader(copy)
            self.assertEqual(page_content(original), page_content(compressed))
            list(pdf_objects(compressed.trailer.raw_get("/Root")))

            def images(reader):
                return reader.pages[0]["/Resources"]["/XObject"]

            for name in ("/Logo", "/Photo"):
                self.assertEqual(
                    images(original)[name]["/ColorSpace"][1].get_object().get_data(),
                    images(compressed)[name]["/ColorSpace"][1].get_object().get_data(),
                )
            self.assertEqual(
                images(original)["/Logo"]["/SMask"].get_data(),
                images(compressed)["/Logo"]["/SMask"].get_data(),
            )
            self.assertEqual(images(original)["/Logo"].get_data(), images(compressed)["/Logo"].get_data())
            self.assertEqual(images(compressed)["/Photo"]["/Filter"], "/DCTDecode")

    def test_rejects_image_only_source(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / "original.pdf"
            copy = Path(directory) / "copy.pdf"
            sample_pdf(source, with_text=False)

            self.assertEqual(compress(source, copy)["status"], "noText")
            self.assertFalse(copy.exists())

    def test_uses_remaining_budget_for_the_prominent_first_page_photo(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / "original.pdf"
            sample_pdf(source, with_text=True)
            original = PdfReader(source)
            images = list(get_images(original))
            priority = priority_photo(original, images)
            self.assertIsNotNone(priority)
            self.assertEqual(priority.number, original.pages[0]["/Resources"]["/XObject"].raw_get("/Photo").idnum)

            profile = (440, 49)
            baseline = serialize(original, images, profile)
            candidate = sharpen_photo(original, page_content(original), images, profile, baseline)
            self.assertLess(len(candidate), LIMIT)
            verified = PdfReader(BytesIO(candidate))
            self.assertEqual(page_content(verified), page_content(original))
            self.assertGreater(verified.pages[0]["/Resources"]["/XObject"]["/Photo"]["/Width"], 440)


if __name__ == "__main__":
    unittest.main()
