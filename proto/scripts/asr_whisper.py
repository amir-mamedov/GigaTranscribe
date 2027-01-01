"""asr_whisper.py WAV MODEL.bin OUT.json [HINTS.txt] : whisper.cpp (pywhispercpp, Metal), whole file, beam 5, language ru. Prints numbers only."""
import sys, os, json, time, resource
from collections import Counter
os.umask(0o077)
from pywhispercpp.model import Model
wav, model, out = sys.argv[1:4]; kw = {}
if len(sys.argv) > 4: kw = dict(initial_prompt=", ".join(open(sys.argv[4], encoding="utf-8").read().split("\n")).strip(", "), carry_initial_prompt=True)
t0 = time.perf_counter(); m = Model(model, params_sampling_strategy=1, redirect_whispercpp_logs_to=None); load = time.perf_counter() - t0
t = time.perf_counter(); segs = m.transcribe(wav, language="ru", n_threads=4, print_progress=False, print_realtime=False, beam_search={"beam_size": 5, "patience": -1.0}, **kw); el = time.perf_counter() - t
words = [{"w": w, "s": s.t0 / 100, "e": s.t1 / 100} for s in segs for w in s.text.split()]
json.dump(words, open(out, "w"), ensure_ascii=False); tx = [s.text.strip() for s in segs]
print(json.dumps({"model": os.path.basename(model), "hints": bool(kw), "load_s": round(load, 1), "run_s": round(el, 1), "maxrss_MB": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 2**20, "segments": len(segs), "words": len(words), "last_s": segs[-1].t1 / 100, "repeated neighbours": sum(a == b for a, b in zip(tx, tx[1:]))}))
