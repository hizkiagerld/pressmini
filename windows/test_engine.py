"""Smoke-test the shared compression engine through its command-line interface."""

import json
from pathlib import Path
import platform
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from PIL import Image, ImageDraw
from pypdf import PdfReader


ENGINE = Path(__file__).resolve().parents[1] / "Engine"
sys.path.insert(0, str(ENGINE))
from test_compress_pdf import sample_pdf


LIMIT = 1_000_000


class EngineCommandTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory(prefix="PressMini test ")
        self.addCleanup(temporary.cleanup)
        self.workspace = Path(temporary.name) / "Dokumen résumé"
        self.workspace.mkdir()

    def check_copy(self, script, source, target, *arguments):
        original = source.read_bytes()
        self.assertGreaterEqual(len(original), LIMIT)
        result = subprocess.run(
            [sys.executable, "-I", "-B", str(ENGINE / script), str(source), str(target), *arguments],
            cwd=self.workspace,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=60,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        reply = json.loads(result.stdout)
        self.assertEqual(reply["status"], "compressed", reply)
        size = target.stat().st_size
        self.assertEqual(reply["bytes"], size)
        self.assertLess(size, LIMIT)
        self.assertEqual(source.read_bytes(), original)

    def test_pdf_copy_preserves_text_and_page_size(self):
        source = self.workspace / "Dokumen asli.pdf"
        target = self.workspace / "Dokumen salinan.pdf"
        sample_pdf(source, with_text=True)
        self.check_copy("compress_pdf.py", source, target)
        with source.open("rb") as original, target.open("rb") as compressed:
            original_pages = PdfReader(original).pages
            compressed_pages = PdfReader(compressed).pages
            self.assertEqual(len(original_pages), len(compressed_pages))
            for first, second in zip(original_pages, compressed_pages):
                self.assertEqual(first.extract_text(), second.extract_text())
                self.assertEqual(first.mediabox, second.mediabox)

    def test_png_copy_preserves_format_and_transparency(self):
        source = self.workspace / "Logo asli.png"
        target = self.workspace / "Logo salinan.png"
        image = Image.new("RGBA", (800, 800))
        ImageDraw.Draw(image).rectangle((30, 30, 600, 600), fill=(25, 50, 100, 115))
        image.save(source, compress_level=0)
        self.check_copy("compress_png.py", source, target, str(LIMIT))
        with Image.open(target) as compressed:
            self.assertEqual(compressed.format, "PNG")
            self.assertEqual(compressed.size, image.size)
            self.assertEqual(compressed.convert("RGBA").getchannel("A").tobytes(), image.getchannel("A").tobytes())


if __name__ == "__main__":
    print(f"Testing on {platform.platform()} with Python {platform.python_version()}", flush=True)
    unittest.main(verbosity=2)
