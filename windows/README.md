# Shared engine checks on Windows 11

These tests use the existing PDF and PNG engine. They generate their own fixtures locally. A Windows desktop app and installer are outside the scope of these checks.

## Run the tests

Open PowerShell at the repository root on Windows 11. Use Python 3.12 with the `py` launcher and install the engine dependencies into a virtual environment.

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r Engine\requirements.txt
.\.venv\Scripts\python.exe -B -m unittest discover -s Engine
.\.venv\Scripts\python.exe -B windows\test_engine.py
```

The regression suite checks PDF and PNG behavior. The command-line tests exercise both scripts with the same isolation flags used by the macOS build. They verify filenames with spaces and non-ASCII characters, outputs under 1,000,000 bytes, preservation of PDF text and page size, and preservation of PNG transparency.

Check the reported operating system when recording results. A pass on macOS is a baseline for comparison with Windows 11.
