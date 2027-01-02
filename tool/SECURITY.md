# Security

**English** · [Русский](SECURITY.ru.md)

## In short

- Recordings and transcripts do not leave the Mac: the recognizer has no network and refuses to work if the block is not in force. The window contains no network code.
- The recognizer sees only the chosen recording, its own work folder and your dictionary. The window runs outside the sandbox but does not open recordings: even the length of a recording is read by the recognizer, inside the sandbox.
- Only an administrator can change the program and the models. At every start all files are compared with their checksums.
- The program protects from a damaged or malicious recording and from replaced models. It does **not** protect from malware that already runs under your account: that can read `~/Transcripts` anyway.

## What protects from what

| Threat | Measure |
| --- | --- |
| A library or a model tries to send something | The `sandbox-exec` sandbox blocks the network, local ports, sockets and mounting of network disks |
| Sending through another program | Other programs, `open` and AppleScript cannot be started. Six system services are available: users and groups (2), notifications, log, Neural Engine, Metal compiler |
| A recording with an exploit takes over ffmpeg or the model | Personal files, other recordings, old transcripts, the terminal and foreign shared memory are closed. Only the work folder of this recording and a temporary Metal folder are writable |
| A hijacked program deceives the launcher | The launcher takes the result folder out of the sandbox first, then checks it for links. The output passes a filter for control characters |
| Replaced models, code or ffmpeg | The files belong to root. Permissions, the list of files and SHA-256 are checked by system tools before any code of the program runs |
| Replaced compiled Core ML models | Core ML takes them from the home folder without a check, so it gets a new empty folder every time (about 10 seconds per recording) |
| A hijacked program refuses to stop | Stop kills all its processes. A process that managed to detach itself may stay, but without the network and personal files |
| A hijacked program gives the window a huge or odd result | The window limits size, number of words and speakers, and the rate of messages, and reads results in the background |
| Damage to the original recording | The sandbox opens it read-only, and the result always goes to a new folder |
| Vulnerabilities in ffmpeg | Own build of 9.1 from signed sources: only the audio formats needed, no video, no network |

## Known limits

- Apple calls `sandbox-exec` deprecated. After a macOS update run `--doctor`: it checks that the blocks work.
- The profile is “everything allowed except”: a full ban does not work with Core ML. Unknown ways around are possible.
- Inside the sandbox, names and sizes of files, the list of processes and the environment variables of your other programs are visible. The contents of personal files are closed.
- Not tested: APFS snapshots, attacks on the Metal, Neural Engine and account services themselves.
- The system log is available. The program does not write transcript text there, but a hijacked one could leave data in the log on this Mac.
- **The window runs outside the sandbox:** macOS does not allow one sandbox to start another. It contains no network code, but the network is not blocked for it. The “Comparison on GitHub” button hands a fixed address to your browser. It reads finished transcripts and the dictionary, and the words for hints are checked by the spelling service of macOS on this Mac.
- The window is covered by the same checksums, but they are checked only after it has opened: when a recording is chosen, to read its length, and again when a transcription starts. Until then only root ownership protects it. If the first check fails, only the time estimate is missing; the message comes when you start the transcription.
- GigaTranscribe in Applications is a copy of the window. Like any program there, it can be replaced by a program running under an administrator's account, and the checksums do not cover the copy. The recognizer and the models stay in the protected folder. The reliable path to the window is `/Library/Application Support/GigaTranscribe/GigaTranscribe.app`.
- Before the installation the installer lies in an ordinary folder. It compares the build with a checksum inside itself, but `install.sh` is protected only by your attention.
- An interrupted recording leaves its sound and partial text in `.transcribe-work` for up to 7 days, then the next run with the same results folder deletes them.
- Deleted files are not wiped. FileVault protects a stolen Mac; the program does not check whether it is on.

## How it was tested

Every attack ran twice: outside the sandbox, where it should succeed, and inside, where it must fail. To repeat: `tool/tests/security.zsh` in the source repository.

- Sandbox: network, ports, starting programs, reading and changing foreign files, ways around through links, terminal, mounting, shared memory, devices, 9 system services.
- Replacement: 13 variants (model, code, profile, ffmpeg, window, extra or deleted file, link, list of checksums). Every start was stopped.
- Launcher: 4 attacks by a hijacked program, all repelled. Stop was tested on a program that refuses to end.
- Independent review in two rounds. The first found real ways out: typing commands into the terminal, network through NFS, replacing the result folder, reading other terminal windows, opening an address through `open`. The second found no way to the network or personal files, only lesser weaknesses: shared memory, mouse and keyboard settings, damage to a temporary folder. All are closed. The sandbox profile now allows reading and writing the selected transcript’s .json.lock, .json.pending and .json.pending.part files for locking and recovery. The earlier review did not cover this change. The window, the dictionary and the speaker names were reviewed separately on 1 January 2027, and the findings were fixed. The fixes themselves, the new look and the translation were not reviewed independently.

Outside the sandbox the TCP connection to the internet did not succeed in every run, and such runs prove nothing. In the successful ones it was blocked inside. UDP, DNS and TCP within the Mac were tested every time.

## Components and licences

Full list with checksums: `SBOM.json`; licence texts: `licenses/`.

| Part | Version | Licence |
| --- | --- | --- |
| GigaAM v4 RNNT, exported to ONNX by the GigaTranscribe authors, INT8 | code `323ca69` | MIT |
| speakrs | 0.8.1 | Apache-2.0 |
| speakrs models | `67f963b6` | CC-BY-4.0, segmentation-3.0 is MIT |
| onnx-asr | 0.14.0 | MIT |
| ONNX Runtime | 1.32.0 | MIT |
| NumPy | 2.6.0 | BSD-3-Clause and others |
| Python | 3.12.12 | PSF-2.0 |
| ffmpeg | 9.1 | LGPL-2.1-or-later |
| Window, GigaTranscribe.app | 1.4 | MITNC-1.1, system libraries only |

The program may be passed on together with these parts if their licences and credits stay with it: [THIRD_PARTY.md](THIRD_PARTY.md).

## Updates

The program does not update itself. Rebuild ffmpeg and the libraries when security fixes appear: `tool/packaging/build_ffmpeg.sh`, then `tool/packaging/build.sh` from the source repository and `install.sh`.
