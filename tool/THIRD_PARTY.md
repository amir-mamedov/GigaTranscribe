# Third-party parts

The GigaTranscribe licence (`LICENSE`) covers only GigaTranscribe's own code and documents. The parts below keep their own licences, and **nothing in the GigaTranscribe licence, Section 2 included, restricts your rights to them**. Licence texts are in `licenses/` of a built package, the full list with checksums is in `SBOM.json`.

## Speaker models

Files in `models/speakrs` come from [avencera/speakrs-models](https://huggingface.co/avencera/speakrs-models), revision `67f963b6`. That revision did not state a licence yet. The author stated CC BY 4.0 on 2026-10-29 (revision `38591841`); the files used here are identical in both.

| Source | Licence |
| --- | --- |
| [avencera/speakrs-models](https://huggingface.co/avencera/speakrs-models) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| [pyannote/speaker-diarization-community-1](https://huggingface.co/pyannote/speaker-diarization-community-1) | CC BY 4.0 |
| [pyannote/wespeaker-voxceleb-resnet34-LM](https://huggingface.co/pyannote/wespeaker-voxceleb-resnet34-LM) | CC BY 4.0 |
| [pyannote/segmentation-3.0](https://huggingface.co/pyannote/segmentation-3.0) | MIT, copyright CNRS |

Credit: pyannote.audio by Hervé Bredin and contributors, WeSpeaker, and avencera for the conversion. Changes made by avencera: export to safetensors and ONNX, conversion to Core ML, extraction of the PLDA parameters. GigaTranscribe ships a part of these files and adds only its own list of checksums, `manifest.json`. The authors do not endorse GigaTranscribe. The models come without warranty, as their licences say.

## Speech recognition

[GigaAM v4](https://github.com/salute-developers/GigaAM), MIT, copyright (c) 2026 Giga. Changes: exported to ONNX, compressed to INT8, debug notes of the exporter removed.

## Programs and libraries

- [ffmpeg](https://ffmpeg.org) 9.0.3, LGPL-2.1-or-later, built without changes by `tool/packaging/build_ffmpeg.sh` of the source repository. The source is published next to every ready package. It runs as a separate program, and you may use your own build: replace `bin/ffmpeg` and `bin/ffprobe` in the unpacked package, write `MANIFEST.sha256` again with the command at the end of `tool/packaging/build.sh`, put its SHA-256 into `EXPECTED` in `install.sh`, then install.
- [Python](https://www.python.org) 3.12.12, PSF-2.0, from [python-build-standalone](https://github.com/astral-sh/python-build-standalone) 20260114. It contains OpenSSL, SQLite, expat, libffi, bzip2, liblzma, zlib, mpdecimal, ncurses, libedit, libuuid.
- NumPy, ONNX Runtime, onnx-asr and speakrs under their own licences. The Rust libraries compiled into speakrs are listed in `licenses/speakrs/rust-libraries.txt` with links to their source, their licence texts are in `rust-licenses.txt` next to it.
