"""Speed/memory of one ASR configuration. Prints metrics; text goes to a private file."""
import argparse, json, os, resource, time, wave
os.environ["ORT_DISABLE_TELEMETRY"] = "1"
import numpy as np, onnxruntime as ort, onnx_asr
a = argparse.ArgumentParser()
a.add_argument("--wav"); a.add_argument("--start", type=float, default=0); a.add_argument("--dur", type=float, default=100)
a.add_argument("--chunk", type=float, default=25); a.add_argument("--prec", default="fp32"); a.add_argument("--ep", default="cpu")
a.add_argument("--head", default="rnnt"); a.add_argument("--threads", type=int, default=4); a.add_argument("--out")
a = a.parse_args()
w = wave.open(a.wav); w.setpos(int(a.start * 16000))
x = np.frombuffer(w.readframes(int(a.dur * 16000)), np.int16).astype(np.float32) / 32768
n = int(a.chunk * 16000); chunks = [x[i:i + n] for i in range(0, len(x), n)]
so = ort.SessionOptions(); so.intra_op_num_threads = a.threads
kw = {}
if a.ep != "cpu":
    fmt, units = a.ep.split(":")
    chunks = [np.pad(c, (0, n - len(c))) for c in chunks]
    eo = ort.SessionOptions(); eo.intra_op_num_threads = a.threads
    # Static encoder shape: Core ML cannot use the Neural Engine/GPU well with dynamic shapes.

    eo.log_severity_level = int(os.environ.get("LOGLEVEL", "2"))
    dims = json.loads(os.environ["DIMS"])
    for k, v in dims.items(): eo.add_free_dimension_override_by_name(k, v if v > 0 else int(a.chunk * 100) - 1)
    kw = dict(asr_config={"sess_options": eo, "providers": [("CoreMLExecutionProvider", {"ModelFormat": fmt, "MLComputeUnits": units, "RequireStaticInputShapes": "1"}), "CPUExecutionProvider"]},
              decoder_config={"providers": ["CPUExecutionProvider"], "sess_options": so})
t = time.perf_counter()
m = onnx_asr.load_model(f"gigaam-v4-{a.head}", "models/gigaam-v4-rnnt", quantization=None if a.prec == "fp32" else a.prec, sess_options=so, **({"providers": ["CPUExecutionProvider"]} | kw)).with_timestamps()
load = time.perf_counter() - t; times = []; res = []
for c in chunks:
    t = time.perf_counter(); r = m.recognize(c); times.append(time.perf_counter() - t); res.append(r)
total = sum(times); warm = sum(times[1:]) / max(1, len(times) - 1)
print(json.dumps({"cfg": f"{a.prec}/{a.ep}/{a.head}/t{a.threads}", "load_s": round(load, 1), "first_s": round(times[0], 2), "warm_s_per_chunk": round(warm, 2), "x_realtime_warm": round(a.chunk / warm, 1), "maxrss_MB": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 2**20}), flush=True)
if a.out:
    os.umask(0o077); json.dump([{"t0": a.start + i * a.chunk, "text": r.text, "tokens": r.tokens, "ts": [float(v) for v in r.timestamps], "end": None if r.end_timestamps is None else [float(v) for v in r.end_timestamps], "lp": None if r.logprobs is None else [float(v) for v in r.logprobs]} for i, r in enumerate(res)], open(a.out, "w"), ensure_ascii=False)
