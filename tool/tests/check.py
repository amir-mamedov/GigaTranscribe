"""Run synthetic tests from a source checkout with ffmpeg and ffprobe on PATH."""
import os
from pathlib import Path
import shutil
import sys
import unittest

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root))
os.environ["OT_LANG"] = "ru"
from ot import media
from ot.terms import Terms

if sys.argv[1:] == ["--forms"]:
    for form, spelling in sorted(Terms(root / "terms.txt").forms.items()):
        print(form, spelling, sep="\t")
    sys.exit()

media.FFPROBE = shutil.which("ffprobe")
media.FFMPEG = shutil.which("ffmpeg")
if not media.FFPROBE or not media.FFMPEG:
    sys.exit("Install ffmpeg and ffprobe or add the bundle bin directory to PATH.")
suite = unittest.defaultTestLoader.discover(str(root / "tests"))
result = unittest.TextTestRunner(verbosity=2).run(suite)
sys.exit(not result.wasSuccessful())
