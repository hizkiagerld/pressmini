"""Exercise both macOS entry points with temporary files and the bundled engine."""

from pathlib import Path
import random
import subprocess
import sys
from tempfile import TemporaryDirectory

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Engine"))
from test_compress_pdf import sample_pdf


def main():
    build = ROOT / "build"
    engine = build / "PressMini PDF.app/Contents/Resources/Engine"
    with TemporaryDirectory(prefix="PressMini workflow ") as temporary:
        folder = Path(temporary)
        sample_pdf(folder / "Résumé.pdf", with_text=True)
        sample_pdf(folder / "Scan.pdf", with_text=False)
        image = Image.frombytes("RGB", (1200, 900), random.Random(1).randbytes(1200 * 900 * 3))
        image.save(folder / "Photo.jpeg", quality=98)
        image.putalpha(128)
        image.save(folder / "Logo.png", compress_level=0)
        subprocess.run([build / "test-compression-workflow", folder, engine], check=True, timeout=90)


if __name__ == "__main__":
    main()
