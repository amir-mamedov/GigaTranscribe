"""diar_keep.py WAV KEEP OUT.json : speakrs with a speaker_keep_threshold; writes exclusive segments, prints numbers only."""
import json, os, sys, time, wave
os.umask(0o077)
import numpy as np, speakrs
from collections import Counter
wav, keep, out = sys.argv[1], float(sys.argv[2]), sys.argv[3]
w = wave.open(wav); x = np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768
man = speakrs.ModelManifest.from_json(open("models/speakrs-coreml.manifest.json").read()); snap = "models/hf/hub/models--avencera--speakrs-models/snapshots/" + man.revision
p = speakrs.Pipeline.from_prepared(speakrs.prepare("coreml", model_dir=snap, manifest=man), runtime_config=speakrs.RuntimeConfig(coreml_segmentation_batch=1))
t = time.time(); r = p.diarize_samples(x, pipeline_config=speakrs.PipelineConfig(clustering=speakrs.ClusteringConfig(speaker_keep_threshold=keep)))
json.dump([(s.start, s.end, s.speaker) for s in r.exclusive_segments], open(out, "w"))
if len(sys.argv) > 4: open(sys.argv[4], "w").write(r.rttm("x"))
sp = Counter()
for s in r.exclusive_segments: sp[s.speaker] += s.end - s.start
print(os.path.basename(wav), "keep", keep, "speakers", {k: round(v) for k, v in sp.most_common()}, f"{time.time() - t:.0f}s")
