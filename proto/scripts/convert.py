import sys, runpy
from pathlib import Path
root = Path(sys.argv[1]).resolve(); sys.path.insert(0, str(root / "vendor/onnx-asr"))
sys.argv = ["convert", str(root / "models/gigaam-v4-rnnt"), sys.argv[2]]
runpy.run_module("wrappers.convert", run_name="__main__")
