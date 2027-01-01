"""Stage: speech recognition (GigaAM v4 RNNT, e2e head, INT8, CPU)."""
import wave

import numpy as np

SR = 16000


def recognize(wav, model_dir, progress):
    import onnx_asr
    import onnxruntime as ort
    so = ort.SessionOptions()
    so.intra_op_num_threads = 4
    m = onnx_asr.load_model("gigaam-v4-e2e-rnnt", model_dir, quantization="int8",
                            sess_options=so, providers=["CPUExecutionProvider"]).with_timestamps()
    words = []
    with wave.open(wav) as w:
        total, pos = w.getnframes(), 0
        while pos < total:
            w.setpos(pos)
            x = np.frombuffer(w.readframes(25 * SR), np.int16).astype(np.float32) / 32768
            if pos + len(x) < total:  # cut at the quietest point 15-25 s after the previous cut
                h = SR // 50
                e = (x[:len(x) // h * h].reshape(-1, h) ** 2).mean(1)
                s = np.convolve(e, np.ones(15) / 15, "same")
                x = x[:(750 + int(np.argmin(s[750:-8]))) * h]
            if len(x) > SR // 5:
                r, first = m.recognize(x), True
                for tok, a, lp in zip(r.tokens, r.timestamps, r.logprobs):
                    a, lp = float(a) + pos / SR, float(lp)
                    if first or tok[:1] in (" ", "\u2581"):
                        words.append({"w": tok.strip(" \u2581"), "s": a, "e": a + .08, "p": lp})
                    else:
                        words[-1]["w"] += tok
                        if any(c.isalnum() for c in tok):  # late punctuation must not stretch the word
                            words[-1]["e"] = a + .08
                        words[-1]["p"] = min(words[-1]["p"], lp)
                    first = False
            pos += len(x)
            progress(pos / total)
    return [dict(w, s=round(w["s"], 2), e=round(w["e"], 2), p=round(w["p"], 3)) for w in words if w["w"]]
