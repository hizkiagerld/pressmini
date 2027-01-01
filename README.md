# PressMini PDF

PressMini PDF is a macOS prototype for compressing PDFs, JPEGs, and static PNGs to **less than 1 MB per file**. It processes files on your Mac and saves separate copies.

## Repository layout

- [`Engine/`](Engine/) contains the shared Python engine, dependencies, and regression tests.
- [`macos/`](macos/) contains the Swift app, Finder Quick Action, build script, and macOS tests.
- [`windows/`](windows/) contains the shared engine checks for Windows 11. The Windows desktop app is planned.

The maximum input size is **10 MB (10,000,000 bytes)** for PDF and **20 MB (20,000,000 bytes)** for JPG, JPEG, and PNG. If a file exceeds its format's limit, the app shows a warning before compression.

The app's file picker disables inputs under **1 MB (1,000,000 bytes)**. If all selected files are under 1 MB, the app shows an alert. Click **OK** to clear the selection.

## macOS architecture

The Swift app uses MVVM with shared services under `macos/Sources/`.

- `App/` starts the application and creates the main window.
- `Models/` defines file metadata, selections, compression outcomes, item state, and batch progress.
- `Views/` renders the SwiftUI window, image previews, and reusable components.
- `ViewModels/` coordinates user actions and exposes observable state through `CompressionViewModel`.
- `Services/` handles file dialogs, selection, storage, parallel processing, and compression. `Compressors/` contains the format-specific implementations.

The main window and the Finder worker use the same `CompressionService` and `FileStorageService`. The window offers previews and manual saves. The worker saves automatically, including unchanged copies of valid files already under the limit. Finder-specific behavior stays in `macos/FinderAction/`.

## Compress a PDF

1. Open `build/PressMini PDF.app` in Finder.
2. Click **Choose Files…** to select a PDF, or drop one into the window.
3. Click **Compress**.
4. If the app verifies a result under 1 MB, click **Save Copy…**.
5. Open the copy in Preview to check the images and select a line of text before uploading.

The app treats 1 MB as **1,000,000 bytes** and requires the result to be strictly smaller. It checks the extracted text and page content against the source. It also checks the page count, page geometry, and annotation types before offering a copy.

The app looks for diagrams and screenshots with large areas of flat color. It tries a smaller color palette before reducing their resolution so small labels and thin lines stay clearer. It also tries to keep the most prominent photo on the first page sharp. Detailed images can still lose color or resolution to fit the size limit.

If the source has no selectable text, export a text-based PDF from the original document. The app reports when it cannot reach the limit while preserving the source text.

Text extraction is a practical check for an applicant tracking system (ATS). Each system can interpret a document's layout differently.

## Compress a JPG or JPEG

1. Click **Choose Files…** to select a JPG or JPEG, or drop one into the window.
2. Click **Compress**.
3. When a result is available, click **Preview JPEG…** to inspect it. Use **100%** or **200%** to read small text.
4. Click **Done**, then **Save Copy…** to save the previewed image as a new JPG.

If your JPEG is already below 1,000,000 bytes, you can use the original. The app tries several compression levels before reducing pixel dimensions. It shows the compressed size and dimensions so you can check the upload requirements.

## Compress a PNG

1. Click **Choose Files…** to select a static PNG, or drop one into the window.
2. Click **Compress**.
3. Click **Preview PNG…** to check the result, then use **Save Copy…**.

PNG copies retain their format and transparency. PressMini first tries to preserve the original dimensions. It tries fewer colors if it can do so without changing transparency. If it needs to reduce resolution, it resizes the image and its transparency together.

PressMini can accept PNGs up to 24 megapixels and 20 MB. It skips animated PNGs. If the app cannot verify a PNG copy under 1 MB within its compression limits, it reports the file as unsuccessful.

## Compress multiple files

1. Click **Choose Files…** and select multiple PDFs, JPGs, JPEGs, PNGs, or folders. You can also drop them together into the window.
2. Click **Compress Files** and check the overall progress.
3. Click **Save Copies…** and choose a folder for the compressed copies.

The selection limit is 50 PDFs, JPEGs, and PNGs, including files under 1 MB. If some files are already under 1 MB, **Compress Files** asks whether to continue. Click **Yes** to process only the remaining files or **No** to clear the selection. The progress bar appears once compression starts.

After **Save Copy…** or **Save Copies…**, click **Show in Finder** to select the copies saved for the current selection. This includes numbered copies and excludes files that failed to save.

Selecting a folder adds compatible files directly inside it. The app compresses up to three files at a time. The progress bar reaches 100% when every queued file has passed verification. If some files fail, the summary shows how many, and you can save the copies that passed.

**Save Copy…** suggests `report_compressed.pdf` for `report.pdf`. If that name is taken in the source folder, it suggests `report (2)_compressed.pdf`. You can edit the name before saving. **Save Copies…** and Finder Quick Actions use the same naming pattern automatically.

## Compress from Finder

Open the built app once to register its bundled Finder Action Extension.

1. In Finder, select up to 50 PDF, JPG, JPEG, or PNG files. You can mix formats.
2. Control-click the selection and choose **Quick Actions → Compress with PressMini**.
3. Find each copy in its original file’s folder. No save dialog is required.

The action processes up to three files at a time. It saves `report.pdf` as `report_compressed.pdf` and uses `report (2)_compressed.pdf` if the first name is taken. It preserves the original extension, including `.jpeg` and `.JPG`.

The progress panel shows the percentage of selected files saved successfully. Failed and skipped files do not increase that percentage. For a single file, the bar animates until the copy is saved. Finder then selects the saved copies and PressMini plays one short sound if macOS interface sound effects are enabled. If no copies were saved, Finder keeps the original selection and PressMini plays no completion sound.

Before compression, PressMini warns you if any PDF exceeds 10 MB or any JPEG or PNG exceeds 20 MB. Click **OK** to skip oversized files and process the rest. If every file exceeds its limit, no copies are created.

The same rules apply to single and multiple Finder selections. Valid files already under 1 MB are copied unchanged. If a file fails, processing continues. A summary reports failures and the successful copies stay in place. A selection over 50 files is rejected before compression starts.

If the action is missing from the menu, check **Quick Actions → Customize…** in Finder and enable **Compress with PressMini**.

Save Copy, Save Copies, and Quick Actions create owner-only copies. The copies keep stricter owner permissions from the source, such as read-only access.

If you used the previous prototype, move `Compress with PressMini.workflow` out of `~/Library/Services` to remove its Automator menu item.

## Build for macOS

Use macOS 14 or later, Xcode Command Line Tools, and a standalone macOS CPython 3.12 installation. From the repository root, create a virtual environment with that Python.

```bash
python3 -m venv .venv
.venv/bin/python -m pip install -r Engine/requirements.txt
PRESSMINI_PYTHON=.venv/bin/python bash macos/build-app.sh
open "build/PressMini PDF.app"
```

The app bundles the local PDF engine and its Python dependencies. It needs no network connection to compress a file. SwiftUI handles the interface. For PDFs, pypdf and Pillow compress the embedded images, and PDFKit independently checks the output. Image I/O compresses JPEGs and checks the PNG results produced by Pillow. It decodes both formats for preview.

To run the PDF and PNG compression regression tests, use the same virtual environment.

```bash
.venv/bin/python -m unittest discover -s Engine
```

After building the macOS app, run the Swift regression tests from the repository root.

```bash
bash macos/test.sh
```

These tests cover selection, private copy permissions, Finder batches, and the app's compression and save workflow. The workflow tests use temporary samples, the bundled Python engine, and a test file picker. Check the native dialogs and Finder menu separately with the built app.

PDF files at the project root and files under `build/` are ignored by Git so local test documents stay out of commits.
