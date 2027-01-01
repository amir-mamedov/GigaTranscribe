"""Verify the exact package and model bytes selected for the macOS arm64 build."""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


HERE = Path(__file__).resolve().parent
REFERENCES = HERE.parents[1] / "proto"
SITE = Path("lib/python3.12/site-packages")


def sha(path):
    digest = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def tree_hash(root):
    digest = hashlib.sha256()
    for path in sorted(root.rglob("*"), key=lambda p: p.relative_to(root).as_posix()):
        if path.is_symlink():
            raise ValueError(f"unexpected package link: {path.name}")
        if path.is_file():
            digest.update(path.relative_to(root).as_posix().encode() + b"\0")
            digest.update(bytes.fromhex(sha(path)))
    return digest.hexdigest()


def package(source, dest, name, version, expected):
    module = name.replace("-", "_")
    info = f"{module}-{version}.dist-info"
    with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
        candidate = Path(tmp)
        shutil.copytree(source / module, candidate / module, symlinks=True,
                        ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copytree(source / info, candidate / info, symlinks=True,
                        ignore=shutil.ignore_patterns("RECORD", "INSTALLER", "REQUESTED"))
        if tree_hash(candidate) != expected:
            raise ValueError(f"unexpected files or content in {name}=={version}")
        for item in (module, info):
            (candidate / item).rename(dest / item)


def speakers(snapshot, dest, manifest):
    for entry in json.loads(manifest.read_bytes())["files"]:
        rel = Path(entry["path"])
        if rel.is_absolute() or ".." in rel.parts:
            raise ValueError(f"invalid model path: {rel}")
        target = dest / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(snapshot / rel, target)
        if target.stat().st_size != entry["size_bytes"] or sha(target) != entry["sha256"]:
            raise ValueError(f"speaker model mismatch: {rel}")
    shutil.copyfile(manifest, dest / "manifest.json")


def gigaam(source, target, exported, canonical):
    shutil.copyfile(source, target)
    actual = sha(target)
    if actual == canonical:
        return
    if source.suffix != ".onnx" or actual != exported:
        raise ValueError(f"unexpected GigaAM input: {source.name}")
    subprocess.run([sys.executable, "-I", "-S", "-B", HERE / "strip_onnx.py", target, target], check=True)
    if sha(target) != canonical:
        raise ValueError(f"unexpected stripped model: {source.name}")


def stage(proto, dest):
    pins = json.loads((HERE / "inputs.json").read_bytes())
    versions = dict(line.split("==") for line in (REFERENCES / "runtime-versions.txt").read_text().splitlines()
                    if "==" in line and not line.startswith("#"))
    sp = dest / "python" / SITE
    sp.mkdir(parents=True)
    for name, digest in pins["packages"].items():
        package(proto / "venv-run" / SITE, sp, name, versions[name], digest)

    exports = {path: digest for digest, path in
               (line.split(None, 1) for line in (REFERENCES / "models.sha256").read_text().splitlines())}
    folder = Path("gigaam-v4-rnnt")
    (dest / "models" / folder).mkdir(parents=True)
    for name, digest in pins["gigaam"].items():
        rel = folder / name
        gigaam(proto / "models" / rel, dest / "models" / rel, exports[str(rel)], digest)

    manifest = REFERENCES / "speakrs-coreml.manifest.json"
    model = json.loads(manifest.read_bytes())
    cache = "models--" + model["repository"].replace("/", "--")
    snapshot = proto / "models/hf/hub" / cache / "snapshots" / model["revision"]
    speakers(snapshot, dest / "models/speakrs", manifest)


if __name__ == "__main__":
    stage(Path(sys.argv[1]), Path(sys.argv[2]))
