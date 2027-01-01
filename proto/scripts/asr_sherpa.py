"""asr_sherpa.py WAV MODEL_DIR OUT.json : Ribbon 1 through sherpa-onnx, same cutting as asr.py. Prints numbers only."""
import sys, os, json, time, wave, resource
os.umask(0o077)
import numpy as np, sherpa_onnx
wav, d, out = sys.argv[1:4]; SR = 16000; HINT = dict(decoding_method="modified_beam_search", max_active_paths=4, **(dict(hotwords_file=sys.argv[4], hotwords_score=float(sys.argv[5]), modeling_unit="bpe", bpe_vocab=d + "/bpe.vocab") if len(sys.argv) > 5 else {})) if len(sys.argv) > 4 else {}; t0 = time.perf_counter()
rec = sherpa_onnx.OfflineRecognizer.from_transducer(encoder=d + "/encoder.int8.onnx", decoder=d + "/decoder.int8.onnx", joiner=d + "/joiner.int8.onnx", tokens=d + "/tokens.txt", num_threads=4, provider="cpu", model_type="nemo_transducer", **HINT)
load = time.perf_counter() - t0
w = wave.open(wav); total = w.getnframes(); pos = 0; words = []; t = time.perf_counter(); segs = 0
while pos < total:
    w.setpos(pos); x = np.frombuffer(w.readframes(25 * SR), np.int16).astype(np.float32) / 32768
    if pos + len(x) < total:
        h = SR // 50; e = (x[: len(x) // h * h].reshape(-1, h) ** 2).mean(1)
        s = np.convolve(e, np.ones(15) / 15, "same"); lo = 15 * 50; k = lo + int(np.argmin(s[lo:-8])); x = x[: k * h]
    if len(x) > SR // 5:
        st = rec.create_stream(); st.accept_waveform(SR, x); rec.decode_stream(st); r = st.result; segs += 1
        for tok, a in zip(r.tokens, r.timestamps):
            a = float(a) + pos / SR
            if tok[:1] in (" ", "\u2581") or not words or words[-1]["seg"] != pos: words.append({"w": tok.strip(" \u2581"), "s": a, "e": a + .08, "seg": pos})
            else: words[-1]["w"] += tok; words[-1]["e"] = a + .08
    pos += len(x)
el = time.perf_counter() - t; json.dump(words, open(out, "w"), ensure_ascii=False)
def pct(ws):
    tx = "".join(i["w"] for i in ws).lower(); c = sum("а" <= q <= "я" for q in tx); l = sum("a" <= q <= "z" for q in tx); return 100 * c / max(1, c + l)
seg = {}
for i in words: seg.setdefault(i["seg"], []).append(i)
print(json.dumps({"load_s": round(load, 1), "run_s": round(el, 1), "x_rt": round(total / SR / el, 1), "maxrss_MB": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 2**20, "segments": segs, "empty": segs - len(seg), "words": len(words), "cyr%": round(pct(words)), "mostly-Latin segments": sum(pct(v) < 50 for v in seg.values())}))
