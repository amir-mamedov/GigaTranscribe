#!/bin/zsh -f
# Removes the program. Recordings, transcripts and your dictionary in ~/Transcripts stay.
source "${0:A:h}/verify.zsh"; OT_LANG=$(ot_language)
dest="/Library/Application Support/OfflineTranscriber"
[[ -d $dest && ! -L $dest ]] || { tell "Программа не установлена." "The program is not installed."; exit 0 }
tell "Будет удалена папка $dest. Ваши записи, расшифровки и словарь останутся." "The folder $dest will be deleted. Your recordings, transcripts and dictionary stay."
print -n "$(tell "Удалить? (да/нет)" "Delete it? (yes/no)") "; read -r a; [[ ${(L)a} == (да|yes) ]] || exit 0
/usr/bin/sudo /bin/rm -rf "/Library/Application Support/OfflineTranscriber" || { tell "Не удалено." "Not deleted."; exit 1 }
tell "Удалено." "Deleted."
link=$HOME/Transcripts/GigaTranscribe.app
[[ -L $link && $(/usr/bin/readlink "$link") == "$dest/Transcribe.app" ]] && /bin/rm "$link"
exit 0
