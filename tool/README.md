# GigaTranscribe: installation and use

**English** · [Русский](README.ru.md)

The program turns a recording into text with speaker labels. Everything is computed on this Mac, and the recognizer runs without network access. It is made for Russian speech with English IT terms.

## Installation

1. Download `GigaTranscribe-….tar.gz` from the Releases page, compare its checksum with the published one (`shasum -a 256 FILE`) and unpack it. `install.sh` and the `GigaTranscribe` folder must stay side by side.
2. Open Terminal in that folder and run `zsh install.sh`, without sudo.

The package is not signed with an Apple developer certificate and not checked by Apple, so macOS cannot confirm who made it. If you do not want to trust it, build it from the source. The installer compares all files with their checksums and removes the download mark from the installed copy, so macOS will not warn you again. Do not open `GigaTranscribe.app` from the downloaded folder: the program works only after the installation.

The script asks for the administrator password once and does two things:

- copies the program and the models (0.7 GB) to `/Library/Application Support/GigaTranscribe`; the system owns them, and only an administrator can change the files;
- puts the GigaTranscribe window (about 2 MB) in Applications, so that it appears among your apps.

To update, run `install.sh` of the new build. Your dictionary, transcripts and settings stay as they are. Versions before 1.4 lay in a folder called `OfflineTranscriber`; the installer removes it. To remove the program: `"/Library/Application Support/GigaTranscribe/uninstall.sh"`.

## Use

Open GigaTranscribe from your apps. The window has these sections:

- **Transcribe:** drop a recording, say how many people speak, and press Transcribe. You can enter names right away. The program tells voices apart but does not know whose they are, so afterwards it shows a few phrases of each voice and you confirm who is who.
- **Transcripts:** everything that is finished, the newest first. Open the text or its folder from here. The last ones are also in the File menu.
- **Hints:** unknown words from a finished transcript. One button adds a term to the dictionary.
- **Dictionary:** all terms. Add, edit and delete them here.
- **About:** what the program is for, how it differs from others, with buttons for these instructions, the comparison on GitHub (opens in the browser), the security notes and the licences.

When you choose a recording, the window shows its length and about how long the transcription will take. The estimate is deliberately cautious: usually it finishes earlier. At first it is meant for a MacBook Air M1; after each complete run in the window, on recordings of two minutes or longer, it adapts to your Mac. If the file does not state its length, there is no estimate.

The appearance (light, dark, or Auto as in macOS) and the language are switched at the bottom of the sidebar. At first both follow macOS.

Or in Terminal (for short: `t="/Library/Application Support/GigaTranscribe/transcribe"`):

```
"$t" recording.mkv                 # two people, as in most calls
"$t" recording.mkv --speakers 4    # known number of people
"$t" recording.mkv --speakers auto # unknown number (often finds too many)
"$t" --rename "1=Anna,2=Boris" result.json
"$t" --update-terms result.json    # apply the dictionary to a finished transcript
"$t" recording.mkv --length        # length of the recording in seconds
"$t" --doctor                      # check the installation
```

The result is a folder `~/Transcripts/<recording name>/` with TXT, MD, SRT, RTTM and JSON files. A finished folder is never overwritten: another run creates a new one with a number. The recording itself is not changed.

Renaming speakers and applying the dictionary need no new recognition. Files you edited by hand are kept next to the new ones, marked “your edits”. New files are built from the JSON, so your text edits are not carried over into them.

When editing a result in a detected cloud folder, pass `--allow-synced` to confirm that the new files may sync. The window asks for confirmation for each edit.

If recovery reports a conflict, back up the entire folder first. Compare the transcript and its exports with the matching .part files. To keep the current JSON, move that transcript’s .json.pending and .part files out of the folder and retry the edit. Reapply any changes that were only in the pending version.

If a start says “Stopped: …”, the program files have changed. Do not work around it, install again from the original build.

## Term dictionary

**The dictionary does not grow by itself, you decide.** After a transcription open Hints. It lists the words that are not in the Russian dictionary of macOS, with a count and an example:

- **Add:** say how to spell it. The program often guesses: «бэдрок» → Bedrock. It warns you if the word looks like an ordinary Russian one.
- **Ignore:** the word does not appear again. Ignored words can be restored in the Dictionary section.
- **Correct This Transcript:** applies the dictionary to the finished text. If a term had a typo, correct the term and press again: the program remembers what it really heard.

A term is written in one of two ways:

- usually always in Latin letters, with the Russian ending after an apostrophe: «шейр поинтом» → SharePoint'ом;
- if the word has become Russian, only the basic form is in Latin letters: «эксель» → Excel, but «эксельку» stays.

The dictionary is stored in `~/Transcripts/terms.txt`. You can also edit it in a text editor: `SharePoint = шейр поинт`, and with an asterisk for words that have become Russian: `*Excel = эксель`.

Only the listed variants are changed. The JSON keeps the text before the replacement in the `orig` field. New multi-word replacements also keep the original words and timings in `orig_words`.

## Limits

- If FFmpeg recovers usable audio from a damaged recording, transcription continues with a warning. Check the result for missing speech. A failed conversion or insufficient audio still stops transcription. Damage that the decoder does not report can go unnoticed.
- Result names omit leading dots so the window can list them. If a folder already exists, the launcher adds a number.
- Subtitle cues last at least 50 ms. When starts coincide or are too close, the next cue starts at the end of the previous one.
- If the model misheard a term as another word, the dictionary does not help. Hints do not notice a term that turned into an ordinary Russian word either.
- If you give fewer people than really spoke, the words of the others are assigned to the wrong person. If fewer voices are found than you gave, the program warns you.
- Short replies and interruptions may go to the wrong speaker. Places where people speak at the same time are marked.
- An interrupted recording leaves its sound and the finished stages in the hidden folder `.transcribe-work` next to the results. After seven days, a later run removes inactive folders. Active jobs and their lock files are preserved. Empty lock files can remain after cleanup.
- The first 3–4 seconds of every start go into checking the program files.
- What the program protects from and what it does not: `SECURITY.md`.
