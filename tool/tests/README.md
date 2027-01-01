# Regression tests

From the repository root, run `python3.12 -I -B tool/tests/check.py` with
`ffmpeg` and `ffprobe` on PATH. The suite uses synthetic inputs. Install
zsh to include the launcher checks. The installer tests use a temporary
directory on macOS and require an ordinary user account.

The macOS job compiles the window and compares the Swift and Python
dictionary expansions. Run the full window tests on an interactive Mac
with Russian spell checking enabled. See the build command in
`app_test.swift` and add `-O` for the performance check.

The hosted jobs do not install the application or download speech models.
Run bundle checks separately on Apple Silicon using a development build
and a synthetic recording. Keep audio and transcripts out of CI artifacts.
