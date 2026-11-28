"""Language shared by the Windows tray, settings windows and notification callbacks."""
from pathlib import Path
import sys

# Direct source launches place Windows/ on sys.path. The frozen build sets
# Helper/ as a PyInstaller import path instead.
if not getattr(sys, "frozen", False):
    helper = str(Path(__file__).resolve().parents[1] / "Helper")
    if helper not in sys.path:
        sys.path.insert(0, helper)
from localization import msg, render, restore_fields, russian_strings

current = "en"


def read_language(directory):
    try:
        with (Path(directory) / "language").open("rb") as stream:
            data = stream.read(8)
            return "ru" if len(data) < 8 and data.strip() == b"ru" else "en"
    except OSError:
        return "en"


def shown(value):
    return render(value, current)


def tr(key, *args):
    return shown(msg(key, *args))
