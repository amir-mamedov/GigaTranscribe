import sys, difflib, wave
from pathlib import Path
root = Path(sys.argv[1]).resolve(); sys.path[:0] = [str(root / "vendor/GigaAM"), str(root / "vendor/onnx-asr")]
import numpy as np, torch, collections, typing, omegaconf
_l = torch.load
torch.load = lambda *a, **k: _l(*a, **(k | {"weights_only": True}))
torch.serialization.add_safe_globals([omegaconf.listconfig.ListConfig, omegaconf.dictconfig.DictConfig, omegaconf.nodes.AnyNode, omegaconf.base.ContainerMetadata, omegaconf.base.Metadata, typing.Any, int, list, dict, collections.defaultdict])
torch.backends.mkldnn.enabled = False
import gigaam, onnxruntime as ort, onnx_asr; gigaam._CACHE_DIR = str(root / "models/ckpt")
print("onnx_asr from", onnx_asr.__file__)
from wrappers.gigaam import GigaamASR
g = GigaamASR("v4_rnnt"); m = g.model
print("head default", g.head, "| preprocessor", m.cfg.preprocessor, "| dither/center", m.preprocessor.center)
o = onnx_asr.load_model("gigaam-v4-rnnt", str(root / "models/gigaam-v4-rnnt"), providers=["CPUExecutionProvider"])
asr = o.asr; print("prep name", asr._preprocessor_name)
w = wave.open(str(root / "audio/b.wav")); w.setpos(300 * 16000)
x = np.frombuffer(w.readframes(25 * 16000), np.int16).astype(np.float32) / 32768; L = np.array([len(x)])
d = lambda a, b: f"shape {a.shape} {b.shape} maxabs {np.abs(a - b).max():.4g} meanabs {np.abs(a - b).mean():.4g} scale {np.abs(a).mean():.4g}"
with torch.inference_mode():
    tf, tl = m.preprocessor(torch.from_numpy(x[None].copy()), torch.from_numpy(L)); 
    of, ol = asr._preprocessor(x[None], L); print("features", d(tf.numpy(), of), tl, ol)
    te, tel = m.encoder(tf, tl)
    s = ort.InferenceSession(str(root / "models/gigaam-v4-rnnt/v4_rnnt_encoder.onnx"), providers=["CPUExecutionProvider"])
    oe, oel = s.run(None, {"audio_signal": tf.numpy(), "length": tl.numpy()}); print("encoder, same input", d(te.numpy(), oe), tel, oel)
    fe, _ = m.forward(torch.from_numpy(x[None].copy()), torch.from_numpy(L)); print("model.forward vs preprocessor+encoder", d(fe.numpy(), te.numpy()))
    dec = g.decodings["raw"]; h = g.heads["raw"]
    A = dec.decode(h, te, tel)[0]; B = dec.decode(h, torch.from_numpy(oe), tel)[0]
    A = A if isinstance(A, str) else A[0]; B = B if isinstance(B, str) else B[0]
print("T/T:", A); print("O/T:", B); print("O/O:", o.recognize(x))
