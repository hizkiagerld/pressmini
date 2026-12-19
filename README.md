# PressMini PDF

PressMini PDF is a macOS prototype for compressing one PDF to **less than 1 MB** while keeping its original text selectable. It processes documents on your Mac and saves a separate copy.

## Compress a PDF

1. Open `build/PressMini PDF.app` in Finder.
2. Choose a PDF or drop one into the window.
3. Click **Compress**.
4. If the app verifies a result under 1 MB, click **Save Copy…**.
5. Open the copy in Preview to check the images and select a line of text before uploading.

The app treats 1 MB as **1,000,000 bytes** and requires the result to be strictly smaller. It checks the extracted text and page content against the source. It also checks the page count, page geometry, and annotation types before offering a copy.

The app reduces the size of embedded images. It tries to keep the most prominent photo on the first page sharper within the size limit. Photos and screenshots may still lose detail.

If the source has no selectable text, export a text-based PDF from the original document. The app reports when it cannot reach the limit while preserving the source text.

Text extraction is a practical check for an applicant tracking system (ATS). Each system can interpret a document's layout differently.

## Build locally

Use macOS 14 or later, Xcode Command Line Tools, and a standalone macOS CPython 3.12 installation. Create a virtual environment from that Python in the project directory.

```bash
python3 -m venv .venv
.venv/bin/python -m pip install -r Engine/requirements.txt
PRESSMINI_PYTHON=.venv/bin/python bash build-app.sh
open "build/PressMini PDF.app"
```

The app bundles the local PDF engine and its Python dependencies. It needs no network connection to compress a file. SwiftUI handles the interface, pypdf and Pillow compress the images, and PDFKit independently checks the output.

To run the compression regression tests, use the same virtual environment.

```bash
.venv/bin/python -m unittest discover -s Engine
```

PDF files at the project root and files under `build/` are ignored by Git so local test documents stay out of commits.
