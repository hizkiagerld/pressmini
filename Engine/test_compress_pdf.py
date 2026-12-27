from io import BytesIO
from pathlib import Path
import random
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from PIL import Image, ImageCms, ImageDraw
from pypdf import PdfReader, PdfWriter
from pypdf.generic import (
    ArrayObject, DecodedStreamObject, DictionaryObject, IndirectObject, NameObject, NumberObject,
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

    def test_preserves_small_labels_and_colors_in_a_second_page_diagram(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / "original.pdf"
            copy = Path(directory) / "copy.pdf"
            sample_pdf(source, with_text=True)
            writer = PdfWriter(clone_from=source)
            photo = writer.pages[0]["/Resources"]["/XObject"]["/Photo"]
            page = writer.add_blank_page(width=612, height=792)
            diagram = Image.new("RGB", (2100, 800), "white")
            draw = ImageDraw.Draw(diagram)
            for y in range(10, 790, 15):
                draw.line((10, y, 2080, y), fill="green", width=1)
                draw.text((10, y + 1), "Small label %d" % y, fill="black")
            # A dense, two-color region makes the image large enough to recompress.
            dots = Image.frombytes("1", (2000, 120), random.Random(13).randbytes(30000))
            diagram.paste(dots, (50, 640))
            graphic = stream(diagram.tobytes(), {
                "/Type": NameObject("/XObject"), "/Subtype": NameObject("/Image"),
                "/Width": NumberObject(diagram.width), "/Height": NumberObject(diagram.height),
                "/BitsPerComponent": NumberObject(8), "/ColorSpace": photo["/ColorSpace"],
            })
            page[NameObject("/Resources")] = DictionaryObject({
                NameObject("/XObject"): DictionaryObject({NameObject("/Chart"): writer._add_object(graphic)})
            })
            page[NameObject("/Contents")] = writer._add_object(stream(b"q 525 0 0 200 40 400 cm /Chart Do Q", {}))
            writer.write(source)

            self.assertEqual(compress(source, copy)["status"], "compressed")
            self.assertLess(copy.stat().st_size, LIMIT)
            output = PdfReader(copy)
            self.assertEqual(page_content(output), page_content(PdfReader(source)))
            chart = output.pages[1]["/Resources"]["/XObject"]["/Chart"]
            self.assertEqual((chart["/Width"], chart["/Height"]), diagram.size)
            self.assertEqual(chart["/Filter"], "/FlateDecode")
            space = chart["/ColorSpace"]
            self.assertEqual(space[0], "/Indexed")
            self.assertEqual(space[1][0], "/ICCBased")
            palette = space[3].original_bytes
            self.assertEqual(len(palette), (space[2] + 1) * 3)
            decoded = Image.frombytes("P", diagram.size, chart.get_data())
            decoded.putpalette(palette)
            # The one-pixel green rule and the dark text must survive quantization.
            rgb = decoded.convert("RGB")
            self.assertEqual(rgb.getpixel((20, 10)), (0, 128, 0))
            self.assertLess(rgb.crop((10, 11, 100, 25)).convert("L").getextrema()[0], 30)

    def test_rejects_image_only_source(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / "original.pdf"
            copy = Path(directory) / "copy.pdf"
            sample_pdf(source, with_text=False)

            self.assertEqual(compress(source, copy)["status"], "noText")
            self.assertFalse(copy.exists())

    def test_keeps_no_text_result_when_an_image_only_pdf_has_a_missing_index(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / "original.pdf"
            copy = Path(directory) / "copy.pdf"
            sample_pdf(source, with_text=False)
            writer = PdfWriter(clone_from=source)
            writer.root_object[NameObject("/StructTreeRoot")] = DictionaryObject({
                NameObject("/IDTree"): IndirectObject(10000, 0, writer),
            })
            writer.write(source)

            self.assertEqual(compress(source, copy), {"status": "noText"})
            self.assertFalse(copy.exists())

    def test_repairs_missing_optional_references_and_keeps_named_destinations(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / "original.pdf"
            copy = Path(directory) / "copy.pdf"
            sample_pdf(source, with_text=True)
            writer = PdfWriter(clone_from=source)
            writer.add_named_destination("First page", 0)
            writer.root_object[NameObject("/Outlines")] = IndirectObject(10000, 0, writer)
            names = writer.root_object["/Names"]
            names[NameObject("/JavaScript")] = IndirectObject(10001, 0, writer)
            writer.write(source)
            original_bytes = source.read_bytes()

            result = compress(source, copy)

            self.assertEqual(result["status"], "compressed")
            self.assertLess(copy.stat().st_size, LIMIT)
            self.assertEqual(source.read_bytes(), original_bytes)
            compressed = PdfReader(copy)
            self.assertEqual(page_content(PdfReader(source)), page_content(compressed))
            self.assertNotIn("/Outlines", compressed.root_object)
            self.assertNotIn("/JavaScript", compressed.root_object["/Names"])
            self.assertEqual(compressed.get_destination_page_number(compressed.named_destinations["First page"]), 0)

    def test_keeps_valid_bookmarks_when_an_optional_reference_is_missing(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / "original.pdf"
            copy = Path(directory) / "copy.pdf"
            sample_pdf(source, with_text=True)
            writer = PdfWriter(clone_from=source)
            writer.add_outline_item("First page", 0)
            writer.root_object[NameObject("/Names")] = DictionaryObject({
                NameObject("/JavaScript"): IndirectObject(10000, 0, writer),
            })
            writer.write(source)

            self.assertEqual(compress(source, copy)["status"], "compressed")
            self.assertEqual(PdfReader(copy).outline[0].title, "First page")

    def test_rejects_missing_page_resource_even_if_a_bookmark_references_it(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / "original.pdf"
            copy = Path(directory) / "copy.pdf"
            sample_pdf(source, with_text=True)
            writer = PdfWriter(clone_from=source)
            missing = IndirectObject(10000, 0, writer)
            writer.root_object[NameObject("/Outlines")] = missing
            writer.pages[0]["/Resources"]["/Font"][NameObject("/F1")] = missing
            writer.write(source)

            self.assertEqual(compress(source, copy), {
                "status": "invalidStructure",
                "diagnostic": "UnresolvedPDFReference",
            })
            self.assertFalse(copy.exists())

    def test_distinguishes_rejected_candidate_from_a_result_above_the_size_limit(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / "original.pdf"
            copy = Path(directory) / "copy.pdf"
            sample_pdf(source, with_text=True)

            with patch("compress_pdf.verifies", return_value=False):
                self.assertEqual(compress(source, copy), {"status": "verificationFailed"})
                self.assertFalse(copy.exists())

            with patch("compress_pdf.LIMIT", 1):
                self.assertEqual(compress(source, copy)["status"], "aboveLimit")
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
