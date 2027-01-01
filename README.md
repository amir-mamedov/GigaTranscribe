# GigaTranscribe

**English** · [Русский](README.ru.md)

Turns a recorded call into text with speaker labels. Works entirely on your Mac, without the network. Made for Russian speech with English IT terms: “Google” stays “Google” instead of becoming «гугл».

![The window in light and dark appearance, with made-up text](docs/window.png)

```
meeting.mkv  →  meeting.txt · .md · .srt · .rttm · .json
```

[The task](#the-task) · [What mattered](#what-mattered) · [Part 1. Why the GigaAM model](#part-1-why-the-gigaam-model) · [Part 2. How the program differs from similar ones](#part-2-how-the-program-differs-from-similar-ones) · [When to take something else](#when-to-take-something-else) · [How it works](#how-it-works) · [Running it](#running-it)

## The task

Turn recorded calls into text that can be read, searched and quoted.

- **The language is mixed.** The speech is Russian, but API, Gateway, Requirements and names of products and companies come up all the time.
- **Usually two people speak.** It must be clear who said what.
- **The recordings are long.** From 22 minutes to two and a half hours in one MKV file. The sound is mixed into one track, so people cannot be separated by channel.
- **The content is confidential.** Such recordings must not go to a cloud.
- **The computer is ordinary.** MacBook Air M1, 8 GB of memory, no fan.

The main requirement: **Google must be written in English, otherwise it is an error.** Standard programs do not manage this. If the model hears a word correctly but writes it in Cyrillic, a text search will not find it.

The rule is not mechanical, though:

| We say | Needed | Why |
| --- | --- | --- |
| «апиай» | API | an abbreviation, must not be written in Cyrillic |
| «апиая» | API'я | Latin letters, Russian ending after an apostrophe |
| «скинь эксельку» | скинь эксельку | the word has become Russian, no need to turn it into Excel |
| «через гейтвей» | через Gateway | Latin is better, but Cyrillic is not an error |

## What mattered

In this order. In a conflict, the higher one wins.

1. **Confidentiality.** Not a promise “we do not send anything”, but a network block that the program checks at every start.
2. **Quality on mixed speech.** Russian text without gaps, and terms in Latin letters.
3. **Correct speakers.** A line must stand with the person who said it.
4. **Simplicity.** Double-click, choose a file, give the number of people.
5. **Speed.** A long recording should take minutes, not hours.
6. **Few dependencies.** No PyTorch, server, accounts or keys.

Left out on purpose: dictation, recording from the microphone, translation, AI summaries, live recognition. Other programs do that.

# Part 1. Why the GigaAM model

## How we tested

We took 10 minutes of a real call: two speakers, 1193 words, 68 terms in Latin letters. The text was corrected by hand. All models got the same file on the same Mac, without the network.

| Model | Size | Word errors | Terms correct | Terms without the dictionary | 10 minutes of recording |
| --- | --- | --- | --- | --- | --- |
| **GigaAM v4 INT8, chosen** | 0.24 GB | **5.4%** | 56 of 68 | 39 | **22 s** |
| GigaAM v4 FP32 | 0.9 GB | 4.7% | 56 of 68 | 39 | 31–38 s |
| Whisper large-v3-turbo Q5, with hints | 0.57 GB | 7.6% | **68 of 68** | 61 | 166 s |
| Whisper large-v3-turbo, with hints | 1.6 GB | 8.2% | **68 of 68** | 54 | 155 s |
| Whisper large-v3-turbo | 1.6 GB | 9.6% | 63 of 68 | 49 | 299 s |
| Whisper large-v3 Q5 | 1.1 GB | 11.0% | 62 of 68 | 49 | 359 s |
| Whisper large-v3 Q5, with hints | 1.1 GB | 12.7% | 58 of 68 | 51 | 348 s |
| Whisper small, used before this project | 0.49 GB | 14.8% | 56 of 68 | 52 | 71 s |
| Ribbon 1 INT8 | 0.67 GB | 11.6% | 56 of 68 | 51 | 31 s |
| Parakeet TDT 0.6b v3 INT8 | 0.67 GB | 12.1% | 52 of 68 | 47 | 34 s |
| TinyASR, Russian | 0.04 GB | 14.5% | 44 of 68 | 41 | 39 s, browser build |

- “Word errors” and “terms correct” are counted after the same dictionary. It also held a few more product and company names that are not in the published `terms.txt`. With the published one GigaAM gets 46 of 68 terms on this excerpt: add your own names, they are what makes the difference.
- “With hints” means the model got the list of terms from that dictionary in advance. With hints Ribbon reached 58 of 68, Parakeet 54, TinyASR 48, with almost no fewer word errors. For GigaAM hints gave 1–2 terms and damaged ordinary words, so they are not used.
- Whisper ran on the GPU of the Mac, the others on the CPU. Times are approximate.

## Conclusion

**GigaAM makes the fewest word errors and is the fastest. Whisper turbo with hints is the most accurate on terms.** GigaAM was chosen because it gives the cleanest text, and a two-hour recording takes minutes. It is a compromise, not a win on every point.

## GigaAM and Whisper

Whisper was the strongest rival, and **in the main requirement, terms, it is better**: with hints and the dictionary all 68 are correct. The compressed turbo version was the best one; the big large-v3 model did worse.

Why GigaAM anyway:

- **Fewer errors:** 64 against 91 in 1193 words. Missed words: 16 against 38. Part of this gap may be a head start for GigaAM, [see below](#what-not-to-trust-blindly).
- **7 times faster.** Recognizing a recording of about 2.5 hours takes 6 minutes. At the speed measured on the excerpt, Whisper turbo would need about 40.
- **Half the size:** 0.24 GB against 0.57 GB.
- **Whisper can add things nobody said.** Its [model card](https://github.com/openai/whisper/blob/main/model-card.md) warns about it. On our excerpt turbo added few extra words, large-v3 without hints 36 against 17 for GigaAM. We did not run long recordings with pauses through Whisper.

Whisper small was used before this project. An old transcript made with it has **17% errors and 50 correct terms of 68** on this excerpt, without speakers. GigaTranscribe gives 5.4% and 56.

There is a middle way: text from GigaAM and terms from Whisper. On the excerpt that gave 64 terms of 68 and 4.9% errors, fewer errors than either compressed model alone. It is not part of the program: it needs a second model and much more time.

## GigaAM and Ribbon 1

[Ribbon 1](https://huggingface.co/OpenWhispr/ribbon-1) is Parakeet fine-tuned for dictation and technical speech. **Without a dictionary it writes terms better than GigaAM**, 51 against 39, and got API right all 29 times.

- **Russian speech suffers:** 11.6% errors against 5.4%, 53 missed words against 16.
- **With the dictionary the advantage disappears:** both have 56 of 68.
- **The licence is AGPL-3.0.** That does not matter for personal use; a closed product needs a commercial licence.

## GigaAM and Parakeet

[Parakeet TDT v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) understands 25 European languages, and Russian is one of many for it. The result is close to Ribbon: 12.1% errors, 61 missed words, 52 terms.

## GigaAM and TinyASR

[TinyASR](https://github.com/dkaraush/tinyasr) is impressive for its 32 MB archive and even runs in a browser. But it makes almost three times as many errors, 14.5%, and misses 88 words. The smaller size saves space once, while a hundred more errors per ten minutes would have to be corrected in every recording.

## What not to trust blindly

- **This is one excerpt and two voices.** Another recording will give other numbers.
- **GigaAM has a head start on ordinary words.** The reference text was made by correcting its draft. Without the disputable places the gap is smaller: 5.8% for GigaAM INT8, 6.5–7.8% for Whisper turbo, 8.3% for Ribbon, 9.0–9.3% for Parakeet, 11.0% for TinyASR (all without the dictionary). GigaAM stays first, but less than one percent ahead of the best Whisper. One excerpt does not prove that.
- **The dictionary and the hints were made with this excerpt in mind.** On new recordings every model will get fewer terms right until they are in the dictionary.
- **Some errors of the rivals are only spelling,** for example “security” in Latin letters where the reference has Cyrillic.
- Ribbon and Parakeet were tested in compressed CPU versions.

All results, failed attempts included: [proto/RESULTS.md](proto/RESULTS.md) (in Russian).

# Part 2. How the program differs from similar ones

The model is half of the matter. The other half is what happens to a confidential recording while it is processed. Below is a comparison with open-source programs that can also work locally. We read parts of their code and documentation on 1 January 2027 and did not run the programs. “Not found” means exactly that, not “certainly absent”.

| | GigaTranscribe | [OpenWhispr](https://github.com/OpenWhispr/openwhispr) | [Vibe](https://github.com/thewh1teagle/vibe) | [Buzz](https://github.com/chidiwilliams/buzz) | [noScribe](https://github.com/kaixxx/noScribe) | [Meetily](https://github.com/Zackriya-Solutions/meetily) |
| --- | --- | --- | --- | --- | --- | --- |
| Main purpose | recorded calls | dictation, meetings, notes | files | files and live speech | interviews | live meetings |
| Network during recognition | **blocked by the system** | available | available | available | available | available |
| Cloud inside | no | yes, optional | for summaries, optional | yes, optional | no | for summaries, optional |
| Telemetry | no | stated as none | on, can be turned off | not found | not found | off, can be turned on |
| Checks for updates by itself | no | yes | yes | yes | yes | yes |
| Access of the recognizer to your other files | **closed** | no sandbox limit | no sandbox limit | no sandbox limit | no sandbox limit | no sandbox limit |
| All files checked at every start | **yes** | not found | not found | not found | not found | not found |
| Microphone | not needed | needed for dictation | for recording | for recording | not found | needed |
| Speakers | yes | yes | yes | yes | yes | in the paid version |
| Number of speakers can be set | yes | yes | not found | yes | yes | — |
| GigaAM | yes, v4 | no | no | yes, Multilingual v2 plugin | no | no |
| Dictionary with Russian endings | **yes** | list of words | prompt for the model | prompt for the model | not found | not found |
| Window | yes, in English and Russian | yes | yes | yes | yes | yes |
| How the dictionary grows | hints from the transcript, you decide | learns from your corrections in dictation | not found | not found | not found | not found |
| Editing text in the window | **no** | yes | yes | yes | yes | not checked |
| Systems | Mac with Apple Silicon | Mac, Windows, Linux | Mac, Windows, Linux | Mac, Windows, Linux | Mac, Windows, Linux | Mac, Windows, Linux |

All these programs are useful, and we saw no signs that they send recordings secretly. The difference is another one: **there you have to trust the settings and the developers, here the system itself holds the block.**

## Why this is safer

- **The recognizer has no network at all.** The program first tries to reach the network and starts working only if that fails. In an app with updates, a cloud or statistics the network is always open, and a mistake in a setting or a library can cost a lot.
- **Only one recording is visible.** Even a malicious file that takes over ffmpeg or the model cannot read other recordings and documents or change the original.
- **A replacement is noticed at once.** The program belongs to the administrator, and system tools check all files before every start. The similar programs where we found a check verify the model when it is downloaded.
- **Less code and fewer permissions.** No browser engine, microphone, account, plugins or automatic updates.
- **The protection was tested with attacks.** An independent review found real ways out; they are closed and covered by tests: [tool/SECURITY.md](tool/SECURITY.md).

The window itself runs outside the sandbox: it contains no network code, but the system does not block the network for it either.

What this does not give: protection from malware that already runs under your account. And Apple calls `sandbox-exec`, which holds the block, deprecated.

## Why this suits my task better

- **One screen and done.** Drop a recording, give the number of people, press a button. No models, languages or keys to choose.
- **Two people by default.** When the program guessed the number of voices, it found extra ones, and 6.6% of the words went to the wrong person. With a given number it is 1.4%.
- **The dictionary understands Russian.** One line `API = апиай` also corrects «апиая» and «апиаем», and words that have become Russian are left alone.
- **Hints fill the dictionary.** The program shows unknown words from the transcript: «бэдрок», 2 times, looks like Bedrock. One button adds the term, another corrects the finished text. A person always decides, so a wrong guess does not spoil other recordings.
- **Names with a check.** You can enter names right away. After the transcription the window shows a few phrases of each voice, and you confirm who is who. Your manual edits are kept.
- **Stopping does no harm.** The next run continues from the finished stage.

## Where the others are more convenient

- **Our window is simple.** Transcribing, the list of finished transcripts, hints and the dictionary. Text is edited in another program. noScribe has an editor where you check the text against the sound.
- **They are easier to install:** download and drag. Here it is a script and the administrator password.
- **Updates are manual here.** That is the deliberate price of having no network.
- **No live recording, summaries or search across meetings.**

## When to take something else

- Terms matter more than speed: **Whisper large-v3-turbo** with a list of terms.
- Other languages or translation into English: **Whisper**, through Buzz or Vibe.
- Dictation: **OpenWhispr**.
- Interviews checked against the sound: **noScribe**.
- GigaAM with an editor and live recording, without strict isolation: **Buzz** with the plugin.
- Windows, Linux or an Intel Mac: this program does not run there.

# How it works

```
recording → ffmpeg → speakers (speakrs, Core ML) → recognition (GigaAM v4, CPU) → dictionary → words + speakers → files
            └──────────── all inside the sandbox: no network, no access to personal files ────────────┘
```

- **Recognition:** GigaAM v4 RNN-T, compressed INT8 version. We exported the ONNX files ourselves from the official checkpoint.
- **Speakers:** speakrs on Core ML. Give a number from 1 to 20 or `auto`.
- **Window:** SwiftUI and Liquid Glass (on macOS 26 and later), English and Russian, light and dark appearance with a switch. Shows how long a recording will take, lists finished transcripts. No network code. It runs the recognizer in the sandbox and edits the dictionary.
- **Dictionary:** edited in the window, stored in the text file `terms.txt`. There is no fuzzy search on purpose, so that ordinary words are not damaged.
- **On a long recording:** about 2.5 hours took 10.6 minutes on a MacBook Air M1. The whole program takes 0.7 GB.

# Running it

You need a Mac with Apple Silicon and macOS 15 or later. Tested only on a MacBook Air M1 with macOS 27.

After the installation double-click GigaTranscribe in `~/Transcripts`. Or in Terminal:

```
t="/Library/Application Support/OfflineTranscriber/transcribe"
"$t" recording.mkv                 # two speakers
"$t" recording.mkv --speakers 4    # known number
"$t" --rename "1=Anna,2=Boris" result.json
```

Installation, dictionary and limits: [tool/README.md](tool/README.md).

## What is in the repository

- `tool/`: the program, the window (`tool/app`), build, installer, tests.
- `proto/`: export and comparison of models, measurements.
- `SPEC-v2.md`: the specification, in Russian.

**There are no recordings, transcripts or models here.** So a clone alone is not enough for a build: `tool/packaging/build.sh` needs the GigaAM files (checksums in `proto/models.sha256`) and its source in `proto/vendor/GigaAM`, the speakrs models of revision `67f963b6` (checksums in `proto/speakrs-coreml.manifest.json`), the Python environment in `proto/venv-run` and its own ffmpeg, which `tool/packaging/build_ffmpeg.sh` builds.

# Licence

[MIT + No Capture (MITNC-1.1)](LICENSE): free to use, change, share and sell, commercially too. Excluded are AI companies that train on public works and then restrict research with their public models or give their strongest models only to chosen partners; the exact conditions are in the licence. Because of this exclusion it is a source-available licence, not open source in the OSI sense. The models, ffmpeg, Python and the libraries keep their own licences: [tool/THIRD_PARTY.md](tool/THIRD_PARTY.md).
