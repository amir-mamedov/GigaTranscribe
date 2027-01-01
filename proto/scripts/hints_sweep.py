"""hints_sweep.py : decoder hints and dictionary vs the corrected clip. Encoder runs once. Numbers and isolated terms only."""
import os, sys, re, time, wave, json
os.umask(0o077); sys.dont_write_bytecode = True; sys.path[:0] = ["scripts", "../tool"]
import numpy as np, onnxruntime as ort, onnx_asr
from collections import Counter
from score import parse, norm, align, REF
from ot.terms import Terms
class Hints:
    """Adds weight to tokens that continue a term from the dictionary (segmentation-independent)."""

    def __init__(self, terms, vocab, start, cont):
        import numpy as np
        self.np, self.start, self.cont = np, start, cont
        self.tok = [vocab.get(i, "") for i in range(max(vocab) + 1)]
        self.targets = ["\u2581" + t.replace(" ", "\u2581") for t in terms]
        self.cache = {}

    def bonus(self, tokens):
        tail = ""
        for t in reversed(tokens[-24:]):
            tail = self.tok[t].replace(" ", "\u2581") + tail
            if len(tail) > 30:
                break
        # longest suffix of the output that is a proper prefix of a term
        state = next((tail[k:] for k in range(len(tail)) if tail[k] == "\u2581" and any(x.startswith(tail[k:]) and x != tail[k:] for x in self.targets)), "")
        if state not in self.cache:
            b = self.np.zeros(len(self.tok), self.np.float32)
            for i, t in enumerate(self.tok):
                t = t.replace(" ", "\u2581")
                if not t or t.startswith("<"):
                    continue
                if state and any(x.startswith(state + t) for x in self.targets):
                    b[i] = self.cont
                elif len(t) > 1 and t[0] == "\u2581" and any(x.startswith(t) for x in self.targets):
                    b[i] = self.start
            self.cache[state] = b
        return self.cache[state]

    def attach(self, asr):
        inner = asr._decode

        def decode(tokens, states, enc):
            logits, dur, nxt = inner(tokens, states, enc)
            logits = logits.copy()
            for r, t in enumerate(tokens):
                b = self.bonus(t)
                logits[r, :len(b)] += b[:logits.shape[1]]
            return logits, dur, nxt
        asr._decode = decode
SR = 16000; so = ort.SessionOptions(); so.intra_op_num_threads = 4
m = onnx_asr.load_model("gigaam-v4-e2e-rnnt", "models/gigaam-v4-rnnt", quantization=None, sess_options=so, providers=["CPUExecutionProvider"]).with_timestamps()
A = m.asr; enc0, dec0 = A._encode, A._decode; cache = {}; cur = [0]
def enc(f, l, /, **k):
    if cur[0] not in cache: cache[cur[0]] = enc0(f, l, **k)
    return cache[cur[0]]
A._encode = enc
w = wave.open("audio/clip.wav"); X = np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768; ch = []; pos = 0
while pos < len(X):
    x = X[pos:pos + 25 * SR]
    if pos + len(x) < len(X):
        h = SR // 50; e = (x[: len(x) // h * h].reshape(-1, h) ** 2).mean(1); s = np.convolve(e, np.ones(15) / 15, "same"); x = x[: (750 + int(np.argmin(s[750:-8]))) * h]
    ch.append((pos, x)); pos += len(x)
def run():
    W = []
    for n, (p, x) in enumerate(ch):
        cur[0] = n; r = m.recognize(x)
        for t, a in zip(r.tokens, r.timestamps):
            a = float(a) + p / SR
            if t[:1] in (" ", "\u2581") or not W or W[-1]["g"] != n: W.append({"w": t.strip(" \u2581"), "s": a, "e": a + .08, "g": n})
            else: W[-1]["w"] += t; W[-1]["e"] = a + .08
    return W
T, _ = parse(REF); R = [t for _, _, x in T for t in norm(x)]; lat = lambda s: bool(re.search("[a-z]", s)); D = Terms("../tool/terms.txt")
SOFT = {"gateway": "гейтве", "requirements": "рекв"}
def score(W):
    H = [t for x in W for t in norm(x["w"])]; c = Counter(); miss = Counter()
    for i, j in align(R, H):
        ok = i is not None and j is not None and R[i] == H[j]; c["err"] += not ok
        if i is not None and lat(R[i]):
            c["term"] += ok; c["soft"] += ok or (j is not None and H[j].startswith(SOFT.get(R[i], "\0")))
            if not ok: miss[R[i]] += 1
        elif not ok: c["other"] += 1
    return c, miss
if __name__ == "__main__":
    vocab = A._vocab; n = sum(map(lat, R)); print("terms in reference", n, "words", len(R))
    clean = [t for t in D.canon]; 
    for s, k in [(0, 0), (1, 2), (2, 2), (1, 4), (2, 4), (3, 4), (2, 6), (3, 6), (4, 6), (5, 8)]:
        A._decode = dec0; t = time.time()
        if k: Hints(clean, vocab, s, k).attach(A)
        W = run(); a, _ = score(W); V, log = D.apply(W); b, miss = score(V)
        print(f"start={s} cont={k}: model only WER {100*a['err']/len(R):.1f}% terms {a['term']}/{n} | +dictionary WER {100*b['err']/len(R):.1f}% terms {b['term']}/{n}, Cyrillic Gateway ok {b['soft']}/{n}, other-word errors {b['other']}, replaced {len(log)}; missed {dict(miss)} ({time.time()-t:.0f}s)", flush=True)
