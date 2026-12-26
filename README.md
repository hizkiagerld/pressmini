# PressMini PDF

PressMini PDF is a macOS prototype for compressing PDFs and JPEGs to **less than 1 MB per file**. It processes files on your Mac and saves separate copies.

The maximum input size is **10 MB (10,000,000 bytes)** for PDF and **20 MB (20,000,000 bytes)** for JPG and JPEG. If a file exceeds its format's limit, the app shows a warning before compression.

The app's file picker disables inputs under **1 MB (1,000,000 bytes)**. The app also skips those files when you drop them into the window or select their folder.

## Compress a PDF

1. Open `build/PressMini PDF.app` in Finder.
2. Click **Choose Files…** to select a PDF, or drop one into the window.
3. Click **Compress**.
4. If the app verifies a result under 1 MB, click **Save Copy…**.
5. Open the copy in Preview to check the images and select a line of text before uploading.

The app treats 1 MB as **1,000,000 bytes** and requires the result to be strictly smaller. It checks the extracted text and page content against the source. It also checks the page count, page geometry, and annotation types before offering a copy.

The app reduces the size of embedded images. It tries to keep the most prominent photo on the first page sharper within the size limit. Photos and screenshots may still lose detail.

If the source has no selectable text, export a text-based PDF from the original document. The app reports when it cannot reach the limit while preserving the source text.

Text extraction is a practical check for an applicant tracking system (ATS). Each system can interpret a document's layout differently.

## Compress a JPG or JPEG

1. Click **Choose Files…** to select a JPG or JPEG, or drop one into the window.
2. Click **Compress**.
3. When a result is available, click **Preview JPEG…** to inspect it. Use **100%** or **200%** to read small text.
4. Click **Done**, then **Save Copy…** to save the previewed image as a new JPG.

If your JPEG is already below 1,000,000 bytes, you can use the original. The app tries several compression levels before reducing pixel dimensions. It shows the compressed size and dimensions so you can check the upload requirements.

## Compress multiple files

1. Click **Choose Files…** and select multiple PDFs, JPGs, JPEGs, or folders. You can also drop them together into the window.
2. Click **Compress Files** and check the overall progress.
3. Click **Save Copies…** and choose a folder for the compressed copies.

Selecting a folder adds compatible files directly inside it. The app compresses up to three files at a time. The progress bar reaches 100% when every queued file has passed verification. If some files fail, the summary shows how many, and you can save the copies that passed.

The app saves `report.pdf` as `report_compressed.pdf`. If the name is in use, it tries `report (2)_compressed.pdf`.

## Compress from Finder

Open the built app once to register its bundled Finder Action Extension. In Finder, Control-click one PDF, JPG, or JPEG. Choose **Quick Actions → Compress with PressMini**.

The action runs in the background and saves a copy under 1 MB in the source folder. For example, `report.pdf` becomes `report_compressed.pdf`. If that name already exists, the action uses a numbered name such as `report (2)_compressed.pdf`. A file already under 1 MB is copied as-is. If the file cannot reach the target within the compression limits, the action creates no copy.

If the action is missing from the menu, check **Quick Actions → Customize…** in Finder and enable **Compress with PressMini**.

Save Copy, Save Copies, and Quick Actions create owner-only copies. The copies keep stricter owner permissions from the source, such as read-only access.

If you used the previous prototype, move `Compress with PressMini.workflow` out of `~/Library/Services` to remove its Automator menu item.

## Build locally

Use macOS 14 or later, Xcode Command Line Tools, and a standalone macOS CPython 3.12 installation. Create a virtual environment from that Python in the project directory.

```bash
python3 -m venv .venv
.venv/bin/python -m pip install -r Engine/requirements.txt
PRESSMINI_PYTHON=.venv/bin/python bash build-app.sh
open "build/PressMini PDF.app"
```

The app bundles the local PDF engine and its Python dependencies. It needs no network connection to compress a file. SwiftUI handles the interface. For PDFs, pypdf and Pillow compress the embedded images, and PDFKit independently checks the output. For standalone JPEGs, Image I/O compresses and decodes the result for preview.

To run the compression regression tests, use the same virtual environment.

```bash
.venv/bin/python -m unittest discover -s Engine
```

Check Save Copy and Quick Action file permissions with the Swift regression test.

```bash
mkdir -p build/module-cache
xcrun swiftc -swift-version 6 -module-cache-path build/module-cache \
  Sources/CompressionFile.swift Tests/CopyPermissionsTests.swift -o build/test-copy-permissions
build/test-copy-permissions
```

PDF files at the project root and files under `build/` are ignored by Git so local test documents stay out of commits.
