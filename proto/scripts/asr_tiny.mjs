// asr_tiny.mjs WAV TINYASR_DIR WORK_DIR(unpacked models) OUT.json : official WebAssembly build of TinyASR, whole-file mode, beam 4. Prints numbers only.
import fs from "node:fs"; process.umask(0o077);
const [wav, dir, work, out] = process.argv.slice(2, 6), [hints, score] = process.argv.slice(6), enc = new TextEncoder(), dec = new TextDecoder();
const { instance } = await WebAssembly.instantiate(fs.readFileSync(dir + "/web/tinyasr-relaxed.wasm"), { env: { now: () => performance.now() / 1000 } });
const x = instance.exports, put = b => { const p = x.tinyasr_alloc(b.length); new Uint8Array(x.memory.buffer, p, b.length).set(b); return p; };
const str = p => { const m = new Uint8Array(x.memory.buffer); let e = p; while (m[e]) e++; return dec.decode(m.slice(p, e)); };
const err = x.tinyasr_alloc(512); new Uint8Array(x.memory.buffer, err, 512).fill(0);
const a = fs.readFileSync(work + "/en-ru-uk.tzf"), v = fs.readFileSync(work + "/silero_vad.onnx");
const m = x.tinyasr_load(put(a), a.length, put(v), v.length, err, 512); if (!m) throw Error(str(err));
const f = x.tinyasr_file_new(m, put(enc.encode("ru\0")), 4, err, 512); if (!f) throw Error(str(err));
if (hints) x.tinyasr_file_set_context(f, put(enc.encode(fs.readFileSync(hints, 'utf8').trim().replaceAll('\n', ', ') + '\0')), 0, 0, +score);
const b = fs.readFileSync(wav); let o = 12; while (b.toString("latin1", o, o + 4) !== "data") o += 8 + b.readUInt32LE(o + 4); const len = b.readUInt32LE(o + 4); o += 8;
const n = Math.min(len, b.length - o) >> 1, pcm = Float32Array.from({ length: n }, (_, i) => b.readInt16LE(o + 2 * i) / 32768);
const N = 16000, buf = x.tinyasr_alloc(N * 4), items = [], drain = () => { let p; while ((p = x.tinyasr_file_next(f))) items.push(...JSON.parse(str(p))); };
const t = performance.now();
for (let i = 0; i < n; i += N) { const c = pcm.subarray(i, i + N); new Float32Array(x.memory.buffer, buf, c.length).set(c); x.tinyasr_file_push(f, buf, c.length); drain(); }
x.tinyasr_file_finish(f); drain(); const s = (performance.now() - t) / 1000, words = [];
for (const w of items) { if (w.join && words.length) { words.at(-1).w += w.text.trim(); words.at(-1).e = w.end; } else if (w.text.trim()) words.push({ w: w.text.trim(), s: w.start, e: w.end }); }
fs.writeFileSync(out, JSON.stringify(words)); const tx = words.map(w => w.w).join("").toLowerCase(), c = (tx.match(/[а-я]/g) || []).length, l = (tx.match(/[a-z]/g) || []).length;
console.log(JSON.stringify({ version: x.tinyasr_version(), audio_s: n / N, run_s: +s.toFixed(1), x_rt: +(n / N / s).toFixed(1), wasm_MB: x.memory.buffer.byteLength >> 20, words: words.length, "cyr%": Math.round(100 * c / (c + l)), keys: [...new Set(items.flatMap(Object.keys))], last: words.at(-1)?.e }));
