"""One-off export of GigaAM v4 RNNT to ONNX. Needs torch; not part of the runtime."""
import sys, time, functools
from pathlib import Path
root = Path(sys.argv[1]).resolve(); out = root / "models/gigaam-v4-rnnt"
sys.path[:0] = [str(root / "vendor/GigaAM"), str(root / "vendor/onnx-asr")]
import torch
# The upstream loader uses weights_only=False (arbitrary pickle). Force the safe mode.
_load = torch.load
def safe_load(*a, **k):
    k["weights_only"] = True
    return _load(*a, **k)
torch.load = safe_load
# Exactly the config containers found by get_unsafe_globals_in_checkpoint(); no executable code.
import builtins, collections, typing, omegaconf
torch.serialization.add_safe_globals([
    omegaconf.listconfig.ListConfig, omegaconf.dictconfig.DictConfig, omegaconf.nodes.AnyNode,
    omegaconf.base.ContainerMetadata, omegaconf.base.Metadata,
    typing.Any, builtins.int, builtins.list, builtins.dict, collections.defaultdict])
torch.set_num_threads(4)
import gigaam
gigaam._CACHE_DIR = str(root / "models/ckpt")
from wrappers.gigaam import GigaamASR
t = time.time(); m = GigaamASR("v4_rnnt"); print("loaded with weights_only=True", round(time.time() - t, 1), "s", flush=True)
print("params", sum(p.numel() for p in m.model.parameters()) / 1e6, "M; heads", list(m.heads), "max s", m.max_audio_samples / 16000, flush=True)
t = time.time(); m.export(out); print("exported", round(time.time() - t, 1), "s")
