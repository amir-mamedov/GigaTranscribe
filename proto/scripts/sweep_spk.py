"""sweep_spk.py : speakrs clustering settings vs the corrected draft. Numbers only."""
import json, os, sys, wave, time, itertools
from collections import Counter
sys.path.insert(0, "scripts"); sys.dont_write_bytecode = True
import numpy as np, speakrs
from score import parse, norm, align, hyp, REF
T, _ = parse(REF); ref = [(t, k) for s, k, x in T for t in norm(x)]; H = hyp("out/clip.e2e-rnnt.fp32.json")
W = [(ref[i][1], (H[j][1] + H[j][2]) / 2) for i, j in align([t for t, _ in ref], [h[0] for h in H]) if i is not None and j is not None]
def ev(S):
    lab = [min(S, key=lambda s: max(s[0] - t, t - s[1], 0))[2] for _, t in W]; C = Counter(zip((k for k, _ in W), lab)); rs = sorted({k for k, _ in W}); pad = sorted(set(lab)) + [None] * len(rs)
    return len(W) - max(sum(C[r, h] for r, h in zip(rs, p)) for p in itertools.permutations(pad, len(rs)))
w = wave.open("audio/clip.wav"); x = np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768
man = speakrs.ModelManifest.from_json(open("models/speakrs-coreml.manifest.json").read()); snap = "models/hf/hub/models--avencera--speakrs-models/snapshots/" + man.revision
p = speakrs.Pipeline.from_prepared(speakrs.prepare("coreml", model_dir=snap, manifest=man), runtime_config=speakrs.RuntimeConfig(coreml_segmentation_batch=1))
import inspect; print("sig", getattr(p.diarize_samples, "__text_signature__", None))
d = p.pipeline_config.clustering; print("defaults keep", d.speaker_keep_threshold, "ahc", d.ahc.threshold, "fa", d.vbx.fa, "fb", d.vbx.fb)
def run(keep=None, ahc=None, fb=None):
    c = speakrs.PipelineConfig(clustering=speakrs.ClusteringConfig(ahc=speakrs.AhcConfig(ahc), vbx=speakrs.VbxConfig(fb=fb), speaker_keep_threshold=keep))
    t = time.time(); r = p.diarize_samples(x, pipeline_config=c); sp = Counter()
    for s in r.exclusive_segments: sp[s.speaker] += s.end - s.start
    print(f"keep={keep} ahc={ahc} fb={fb}: speakers {[round(v) for _, v in sp.most_common()]} s, word-speaker errors {ev([(s.start, s.end, s.speaker) for s in r.exclusive_segments])}/{len(W)} ({time.time() - t:.0f}s)", flush=True)
run()
for k in (.02, .05, .1, .15, .2, .3): run(keep=k)
for a in (.7, .8, .9, 1.0): run(ahc=a)
