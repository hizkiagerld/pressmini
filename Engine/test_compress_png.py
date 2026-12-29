from pathlib import Path
import random
from tempfile import TemporaryDirectory
import unittest

from PIL import Image, ImageChops, ImageDraw

from compress_png import alpha_channel, compress


LIMIT = 1_000_000


class PNGCompressionTests(unittest.TestCase):
    def setUp(self):
        workspace = TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.source = Path(workspace.name) / "source.png"
        self.destination = Path(workspace.name) / "compressed.png"

    def test_lossless_optimization_keeps_dimensions_and_alpha(self):
        image = Image.new("RGBA", (700, 600), (0, 0, 0, 0))
        ImageDraw.Draw(image).rectangle((30, 50, 550, 550), fill=(10, 40, 100, 90))
        image.save(self.source, compress_level=0)
        self.assertGreater(self.source.stat().st_size, LIMIT)
        self.assertEqual(compress(self.source, self.destination, LIMIT)["status"], "compressed")
        self.assertLess(self.destination.stat().st_size, LIMIT)
        with Image.open(self.destination) as copy:
            self.assertEqual(copy.format, "PNG")
            self.assertEqual(copy.size, image.size)
            for actual, expected in zip(copy.convert("RGBA").split(), image.split()):
                self.assertIsNone(ImageChops.difference(actual, expected).getbbox())

    def test_palette_reduces_size_at_original_resolution(self):
        rng = random.Random(10)
        size = (880, 900)
        image = Image.frombytes("RGB", size, rng.randbytes(size[0] * size[1] * 3))
        image.save(self.source)
        self.assertEqual(compress(self.source, self.destination, LIMIT)["status"], "compressed")
        self.assertLess(self.destination.stat().st_size, LIMIT)
        with Image.open(self.destination) as copy:
            self.assertEqual(copy.size, size)
            self.assertEqual(copy.mode, "P")

    def test_resizing_retains_transparent_and_semitransparent_pixels(self):
        rng = random.Random(18)
        size = (960, 960)
        image = Image.frombytes("RGBA", size, rng.randbytes(size[0] * size[1] * 4))
        draw = ImageDraw.Draw(image)
        draw.rectangle((0, 0, 150, 150), fill=(0, 0, 0, 0))
        draw.rectangle((790, 0, 959, 150), fill=(30, 60, 120, 96))
        image.save(self.source)
        self.assertEqual(compress(self.source, self.destination, LIMIT)["status"], "compressed")
        self.assertLess(self.destination.stat().st_size, LIMIT)
        with Image.open(self.destination) as copy:
            self.assertLess(copy.width, size[0])
            alpha = alpha_channel(copy)
            self.assertEqual(alpha.getpixel((25, 25)), 0)
            self.assertEqual(alpha.getpixel((copy.width - 25, 25)), 96)

    def test_16_bit_grayscale_key_keeps_transparency(self):
        image = Image.new("I;16", (800, 800), 35000)
        ImageDraw.Draw(image).rectangle((50, 50, 750, 750), fill=65000)
        image.save(self.source, transparency=35000, compress_level=0)
        self.assertEqual(compress(self.source, self.destination, LIMIT)["status"], "compressed")
        with Image.open(self.destination) as copy:
            alpha = alpha_channel(copy)
            self.assertEqual(alpha.getpixel((1, 1)), 0)
            self.assertEqual(alpha.getpixel((100, 100)), 255)

    def test_small_static_png_is_reused_and_animated_png_is_skipped(self):
        first = Image.new("RGBA", (32, 32), (0, 0, 0, 0))
        first.save(self.source)
        self.assertEqual(compress(self.source, self.destination, LIMIT), {"status": "alreadySmall"})
        second = Image.new("RGBA", first.size, (10, 20, 30, 255))
        first.save(self.source, save_all=True, append_images=[second], duration=100)
        self.assertEqual(compress(self.source, self.destination, LIMIT), {"status": "animated"})
        self.assertFalse(self.destination.exists())

    def test_invalid_and_above_limit_inputs_create_no_copy(self):
        self.source.write_bytes(b"not a PNG")
        self.assertEqual(compress(self.source, self.destination, LIMIT), {"status": "invalid"})
        Image.new("RGB", (50, 50), "blue").save(self.source)
        self.assertEqual(compress(self.source, self.destination, 1)["status"], "aboveLimit")
        self.assertFalse(self.destination.exists())
