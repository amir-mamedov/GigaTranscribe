"""One diarizer run in its own process: diar.py ENGINE WAV OUT.rttm [N|auto]"""
import sys, time, json, resource, wave, os
os.umask(0o077); os.environ["ORT_DISABLE_TELEMETRY"] = "1"
eng, wav, out, num = sys.argv[1:5]
import numpy as np
w = wave.open(wav); x = np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768; dur = len(x) / 16000
t = time.perf_counter()
if eng.startswith("speakrs"):
    import speakrs
    mode = eng.split("-", 1)[1]; man = speakrs.ModelManifest.from_json(open(f"models/speakrs-{mode}.manifest.json").read())
    snap = "models/hf/hub/models--avencera--speakrs-models/snapshots/" + man.revision
    p = speakrs.Pipeline.from_prepared(speakrs.prepare(mode, model_dir=snap, manifest=man)) if mode == "cpu" else speakrs.Pipeline.from_prepared(speakrs.prepare(mode, model_dir=snap, manifest=man), runtime_config=speakrs.RuntimeConfig(coreml_segmentation_batch=1))
    load = time.perf_counter() - t; t = time.perf_counter(); r = p.diarize_samples(x); segs = [(s.start, s.end, s.speaker) for s in r.segments]; excl = [(s.start, s.end, s.speaker) for s in r.exclusive_segments]
else:
    import sherpa_onnx as so
    c = so.OfflineSpeakerDiarizationConfig(
        segmentation=so.OfflineSpeakerSegmentationModelConfig(pyannote=so.OfflineSpeakerSegmentationPyannoteModelConfig(model="models/sherpa/sherpa-onnx-pyannote-segmentation-3-0/model.onnx"), num_threads=4),
        embedding=so.SpeakerEmbeddingExtractorConfig(model="models/sherpa/dl/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx", num_threads=4),
        clustering=so.FastClusteringConfig(num_clusters=-1 if num == "auto" else int(num), threshold=0.5), min_duration_on=0.3, min_duration_off=0.5)
    d = so.OfflineSpeakerDiarization(c); load = time.perf_counter() - t; t = time.perf_counter()
    segs = [(s.start, s.end, f"S{s.speaker}") for s in d.process(x).sort_by_start_time()]
el = time.perf_counter() - t; sp = {}
for a, b, k in segs: sp[k] = sp.get(k, 0) + b - a
with open(out, "w") as f:
    for a, b, k in segs: f.write(f"SPEAKER x 1 {a:.3f} {b - a:.3f} <NA> <NA> {k} <NA> <NA>\n")
if eng.startswith('speakrs'): json.dump(excl, open(out.replace('.rttm', '.excl.json'), 'w'))
print(json.dumps({"engine": eng, "wav": os.path.basename(wav), "num": num, "load_s": round(load, 1), "run_s": round(el, 1), "x_rt": round(dur / el, 1), "maxrss_MB": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 2**20, "speakers": {k: round(v) for k, v in sorted(sp.items(), key=lambda i: -i[1])}}), flush=True)
