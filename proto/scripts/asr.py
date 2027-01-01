"""asr.py WAV OUT.json HEAD : whole-file ASR, cut at the quietest point 15-25 s after the previous cut."""
import sys, os, json, time, wave, resource
os.umask(0o077); os.environ["ORT_DISABLE_TELEMETRY"] = "1"
import numpy as np, onnxruntime as ort, onnx_asr
wav, out, head = sys.argv[1:4]; quant = sys.argv[4] if len(sys.argv) > 4 else 'int8'; SR = 16000
so = ort.SessionOptions(); so.intra_op_num_threads = 4
m = onnx_asr.load_model(f"gigaam-v4-{head}", "models/gigaam-v4-rnnt", quantization=None if quant == "fp32" else quant, sess_options=so, providers=["CPUExecutionProvider"]).with_timestamps()
w = wave.open(wav); total = w.getnframes(); pos = 0; words = []; t = time.perf_counter()
while pos < total:
    w.setpos(pos); x = np.frombuffer(w.readframes(25 * SR), np.int16).astype(np.float32) / 32768
    if pos + len(x) < total:
        h = SR // 50; e = (x[: len(x) // h * h].reshape(-1, h) ** 2).mean(1)
        s = np.convolve(e, np.ones(15) / 15, "same"); lo = 15 * 50; k = lo + int(np.argmin(s[lo:-8])); x = x[: k * h]
    if len(x) > SR // 5:
        r = m.recognize(x)
        for tok, a, lp in zip(r.tokens, r.timestamps, r.logprobs):
            a = float(a) + pos / SR
            if tok[:1] in (" ", "\u2581") or not words or words[-1]["seg"] != pos: words.append({"w": tok.strip(" \u2581"), "s": a, "e": a + .08, "p": float(lp), "seg": pos})
            else: words[-1]["w"] += tok; words[-1]["e"] = a + .08; words[-1]["p"] = min(words[-1]["p"], float(lp))
    pos += len(x)
el = time.perf_counter() - t; json.dump(words, open(out, "w"), ensure_ascii=False)
txt = " ".join(i["w"] for i in words); cyr = sum("а" <= c.lower() <= "я" for c in txt); lat = sum("a" <= c.lower() <= "z" for c in txt)
print(json.dumps({"wav": os.path.basename(wav), "head": head, "prec": quant, "run_s": round(el, 1), "x_rt": round(total / SR / el, 1), "maxrss_MB": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 2**20, "words": len(words), "cyr%": round(100 * cyr / max(1, cyr + lat))}), flush=True)
