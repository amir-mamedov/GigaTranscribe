"""Verify build inputs without loading any package or model."""
import hashlib
import importlib.util
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest


path = Path(__file__).resolve().parents[1] / "packaging/stage_inputs.py"
spec = importlib.util.spec_from_file_location("stage_inputs", path)
stage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stage)


class InputTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.dest = self.root / "staging"
        self.dest.mkdir()

    def test_package_checks_paths_contents_and_metadata(self):
        base = self.root / "packages"
        pkg = base / "sample"
        info = base / "sample-1.dist-info"
        pkg.mkdir(parents=True)
        info.mkdir()
        (pkg / "main.py").write_text("raise RuntimeError")
        (info / "METADATA").write_text("Name: sample\nVersion: 1\n")
        pin = stage.tree_hash(base)
        (info / "RECORD").write_text("generated during install")
        stage.package(base, self.dest, "sample", "1", pin)
        self.assertFalse((self.dest / info.name / "RECORD").exists())
        for i, file in enumerate((pkg / "extra", pkg / "main.py", info / "METADATA")):
            with self.subTest(file=file.name):
                original = file.read_bytes() if file.exists() else None
                file.write_bytes(b"changed")
                with self.assertRaisesRegex(ValueError, "sample"):
                    stage.package(base, self.root / str(i), "sample", "1", pin)
                if original is None:
                    file.unlink()
                else:
                    file.write_bytes(original)

    def test_snapshot_copies_only_pinned_files(self):
        snapshot = self.root / "source"
        snapshot.mkdir()
        (snapshot / "extra").write_bytes(b"unused")
        blob = self.root / "blob"
        blob.write_bytes(b"abc")
        (snapshot / "weights").symlink_to(blob)
        manifest = self.root / "manifest.json"
        manifest.write_text(json.dumps({"files": [{
            "path": "weights", "size_bytes": 3, "sha256": hashlib.sha256(b"abc").hexdigest()
        }]}))
        stage.speakers(snapshot, self.dest, manifest)
        self.assertFalse((self.dest / "weights").is_symlink())
        self.assertEqual((self.dest / "weights").read_bytes(), b"abc")
        self.assertFalse((self.dest / "extra").exists())
        for blob_data in (b"bad", b"truncated"):
            blob.write_bytes(blob_data)
            with self.assertRaisesRegex(ValueError, "weights"):
                stage.speakers(snapshot, self.root / str(len(blob_data)), manifest)

    def test_gigaam_checks_export_and_stripped_bytes(self):
        raw = self.root / "model.onnx"
        raw.write_bytes(b"\x08\x01\x32\x03abc")  # model version and exporter notes
        out = self.dest / raw.name
        source_hash = hashlib.sha256(raw.read_bytes()).hexdigest()
        stripped_hash = hashlib.sha256(b"\x08\x01").hexdigest()
        stage.gigaam(raw, out, source_hash, stripped_hash)
        self.assertEqual(out.read_bytes(), b"\x08\x01")
        stage.gigaam(out, self.dest / "copy", source_hash, stripped_hash)
        with self.assertRaises(ValueError):
            stage.gigaam(raw, out, source_hash, "0" * 64)
        raw.write_bytes(b"\x08\x01\x32\x03xyz")
        with self.assertRaises(ValueError):
            stage.gigaam(raw, out, source_hash, stripped_hash)

    @unittest.skipUnless(hasattr(hashlib, "file_digest"), "SBOM generation uses the bundled Python 3.12")
    def test_sbom_reads_staged_versions_and_hashes(self):
        def write(rel, data=b"fixture"):
            target = self.dest / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)

        for name in ("bin/ffmpeg", "bin/ffprobe", "python/bin/python3.12", "python/lib/libpython3.12.dylib",
                     "python/lib/python3.12/LICENSE.txt", "vendor/GigaAM/LICENSE", "LICENSE.ffmpeg.txt"):
            write(name)
        write("CONFIGURE.txt", b"ffmpeg 4.2\nsource sha256 test\n")
        write("GigaTranscribe.app/Contents/Info.plist", plistlib.dumps({"CFBundleShortVersionString": "7.5"}))
        write("models/gigaam-v4-rnnt/config.json", b'{"version":"v5"}')
        write("models/speakrs/manifest.json", b'{"repository":"example/speakers","revision":"123"}')
        write(Path("python") / stage.SITE / "sample/__init__.py")
        write(Path("python") / stage.SITE / "sample-1.dist-info/METADATA", b"Name: sample\nVersion: 1\nLicense: MIT\n")
        (self.dest / "licenses").mkdir()
        # A relative destination exercises the same paths used by local builds.
        subprocess.run([sys.executable, "-I", "-S", "-B", path.with_name("sbom.py"),
                        "staging", "staging", "staging"], cwd=self.root, check=True, capture_output=True)
        bom = json.loads((self.dest / "SBOM.json").read_bytes())
        self.assertEqual(bom["metadata"]["component"]["version"], "7.5")
        components = {item["name"]: item for item in bom["components"]}
        self.assertEqual(components["GigaTranscribe.app"]["version"], "7.5")
        self.assertEqual(components["example/speakers"]["version"], "123")
        self.assertEqual(components["GigaAM v4 RNNT"]["version"], "v5")
        self.assertEqual(components["ffmpeg"]["version"], "4.2")
        self.assertEqual(len(components["sample"]["components"]), 2)
        for item in components.values():
            for entry in item["components"]:
                self.assertEqual(entry["hashes"][0]["content"], stage.sha(self.dest / entry["name"]))


if __name__ == "__main__":
    unittest.main()
