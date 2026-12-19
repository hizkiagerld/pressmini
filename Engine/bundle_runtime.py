"""Copy a standalone Python and the compression dependencies into the app."""

from importlib.metadata import distribution
from pathlib import Path
import shutil
import sys
import sysconfig


def bundle(root):
    executable = root / "bin" / "python3"
    executable.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(Path(sys.executable).resolve(), executable)

    stdlib = Path(sysconfig.get_path("stdlib"))
    bundled_stdlib = root / "lib" / f"python{sys.version_info.major}.{sys.version_info.minor}"
    ignored = shutil.ignore_patterns(
        "__pycache__", "site-packages", "test", "tests", "ensurepip", "idlelib", "tkinter",
        "_tkinter.*", "turtledemo", "config-*",
    )
    shutil.copytree(stdlib, bundled_stdlib, ignore=ignored, dirs_exist_ok=True)

    packages = bundled_stdlib / "site-packages"
    packages.mkdir(exist_ok=True)
    for requirement in Path(__file__).with_name("requirements.txt").read_text().splitlines():
        name, version = requirement.split("==")
        installed = distribution(name)
        if installed.version != version:
            raise SystemExit(f"Install {requirement} before building the app.")
        for entry in installed.files or ():
            if ".." in entry.parts or "__pycache__" in entry.parts:
                continue
            source = installed.locate_file(entry)
            if source.is_file():
                target = packages / entry
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, target)


if __name__ == "__main__":
    bundle(Path(sys.argv[1]))
