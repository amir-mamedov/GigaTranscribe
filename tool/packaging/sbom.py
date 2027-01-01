"""Writes SBOM.json (CycloneDX 1.6) and copies licence texts. Everything is read from the files being shipped."""
import hashlib, json, os, plistlib, re, shutil, sys
from email.parser import HeaderParser

dest, proto, ff = sys.argv[1:4]
dest = os.path.abspath(dest)
sp = os.path.join(dest, "python/lib/python3.12/site-packages")
lic = os.path.join(dest, "licenses")


def sha(p):
    with open(p, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def comp(kind, name, version, licence, note=None, files=(), purl=None):
    c = {"type": kind, "name": name, "version": version, "licenses": [{"license": {"name": licence}}]}
    if purl:
        c["purl"] = purl
    if note:
        c["description"] = note
    if files:
        c["components"] = [{"type": "file", "name": os.path.relpath(f, dest), "hashes": [{"alg": "SHA-256", "content": sha(f)}]} for f in files]
    return c


def tree(d):
    return sorted(os.path.join(a, f) for a, _, fs in os.walk(os.path.join(dest, d)) for f in fs)


out = []
for d in sorted(os.listdir(sp)):
    if not d.endswith(".dist-info"):
        continue
    with open(os.path.join(sp, d, "METADATA"), encoding="utf-8") as f:
        m = HeaderParser().parse(f)
    n, v = m["Name"], m["Version"]
    pkg = os.path.join(sp, d.split("-")[0])
    out.append(comp("library", n, v, m["License-Expression"] or m["License"],
                    files=tree(pkg) + tree(os.path.join(sp, d)), purl=f"pkg:pypi/{n.lower()}@{v}"))
    for root in (os.path.join(sp, d), pkg):
        for a, _, fs in os.walk(root):
            for x in fs:
                if re.match(r"(.*LICEN[CS]E|COPYING|NOTICE|ThirdParty)", x, re.I) and not x.endswith(".py"):
                    t = os.path.join(lic, n, os.path.relpath(os.path.join(a, x), root).replace("/", "_"))
                    os.makedirs(os.path.dirname(t), exist_ok=True)
                    shutil.copyfile(os.path.join(a, x), t)
shutil.copyfile(os.path.join(dest, "python/lib/python3.12/LICENSE.txt"), os.path.join(lic, "python-LICENSE.txt"))
shutil.copyfile(os.path.join(ff, "LICENSE.ffmpeg.txt"), os.path.join(lic, "ffmpeg-LGPL-2.1.txt"))
shutil.copyfile(os.path.join(ff, "CONFIGURE.txt"), os.path.join(lic, "ffmpeg-build.txt"))
shutil.copyfile(os.path.join(proto, "vendor/GigaAM/LICENSE"), os.path.join(lic, "gigaam-LICENSE.txt"))
for a, _, fs in os.walk(sp):   # the Rust libraries inside speakrs
    for x in fs:
        if x.endswith(".cyclonedx.json"):
            with open(os.path.join(a, x), encoding="utf-8") as f:
                rows = sorted({(c["name"], c.get("version", ""), " ".join(l.get("expression") or l["license"].get("id") or l["license"].get("name", "") for l in c.get("licenses", []))) for c in json.load(f)["components"]})
            with open(os.path.join(lic, "speakrs", "rust-libraries.txt"), "w") as f:
                f.writelines(f"{n} {v}  {l or 'see source'}  https://crates.io/crates/{n}/{v}\n" for n, v, l in rows)
src = open(os.path.join(ff, "CONFIGURE.txt")).read().split("\n")
with open(os.path.join(dest, "GigaTranscribe.app/Contents/Info.plist"), "rb") as f:
    version = plistlib.load(f)["CFBundleShortVersionString"]
with open(os.path.join(dest, "models/gigaam-v4-rnnt/config.json")) as f:
    asr = json.load(f)
with open(os.path.join(dest, "models/speakrs/manifest.json")) as f:
    speakers = json.load(f)
out.append(comp("application", "cpython", sys.version.split()[0], "PSF-2.0", "Bundled interpreter and shared library",
                [os.path.join(dest, "python/bin/python3.12"), os.path.join(dest, "python/lib/libpython3.12.dylib")]))
out.append(comp("application", "ffmpeg", src[0].split()[1], "LGPL-2.1-or-later", "built from the signed release, " + src[1],
                [os.path.join(dest, "bin/ffmpeg"), os.path.join(dest, "bin/ffprobe")]))
out.append(comp("application", "GigaTranscribe.app", version, "MITNC-1.1", "window, built from app/*.swift; system frameworks only", tree("GigaTranscribe.app")))
out.append(comp("machine-learning-model", "GigaAM v4 RNNT", asr["version"], "MIT",
                "ONNX exported from the official checkpoint, debug notes removed; GigaAM source 323ca69, onnx-asr 4c4172a", tree("models/gigaam-v4-rnnt")))
out.append(comp("machine-learning-model", speakers["repository"], speakers["revision"],
                "CC-BY-4.0 and MIT, see THIRD_PARTY.md", "Core ML and PLDA files from Hugging Face", tree("models/speakrs")))
json.dump({"bomFormat": "CycloneDX", "specVersion": "1.6", "version": 1,
           "metadata": {"component": {"type": "application", "name": "GigaTranscribe", "version": version}},
           "components": out}, open(os.path.join(dest, "SBOM.json"), "w"), ensure_ascii=False, indent=1)
print("components:", len(out), "; licence files:", sum(len(f) for _, _, f in os.walk(lic)))
