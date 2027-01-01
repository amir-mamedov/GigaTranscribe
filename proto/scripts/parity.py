import sys, json, difflib, wave
from pathlib import Path
root = Path(sys.argv[1]).resolve(); sys.path[:0] = [str(root / "vendor/GigaAM"), str(root / "vendor/onnx-asr"), str(root/"scripts")]
import numpy as np, torch, builtins, collections, typing, omegaconf
_l = torch.load
torch.load = lambda *a, **k: _l(*a, **(k | {"weights_only": True}))
torch.serialization.add_safe_globals([omegaconf.listconfig.ListConfig, omegaconf.dictconfig.DictConfig, omegaconf.nodes.AnyNode, omegaconf.base.ContainerMetadata, omegaconf.base.Metadata, typing.Any, int, list, dict, collections.defaultdict])
torch.backends.mkldnn.enabled = False
import gigaam; gigaam._CACHE_DIR = str(root / "models/ckpt")
from wrappers.gigaam import GigaamASR
m = GigaamASR("v4_rnnt")
for clip, start in (("a", 300), ("b", 300), ("c", 300)):
    w = wave.open(str(root / f"audio/{clip}.wav")); w.setpos(start * 16000)
    x = np.frombuffer(w.readframes(100 * 16000), np.int16).astype(np.float32) / 32768
    import onnx_asr
    for prec in (None, "int8"):
        o = onnx_asr.load_model("gigaam-v4-rnnt", str(root / "models/gigaam-v4-rnnt"), quantization=prec, providers=["CPUExecutionProvider"])
        d = n = 0
        for i in range(0, len(x), 400000):
            c = x[i:i + 400000]
            a = next(iter(m.recognize_batch(c[None], np.array([len(c)]), head="raw"))).text.split(); b = o.recognize(c).split()
            n += len(a); d += sum(max(i2 - i1, j2 - j1) for t, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes() if t != "equal")
        print(clip, prec or "fp32", "words", n, "differ from torch", d, flush=True); del o
