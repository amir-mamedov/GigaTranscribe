#!/bin/zsh -f
# Removes the program. Recordings, transcripts and your dictionary in ~/Transcripts stay.
source "${0:A:h}/verify.zsh"; OT_LANG=$(ot_language)
dest="/Library/Application Support/GigaTranscribe"
[[ -d $dest && ! -L $dest ]] || { tell "Программа не установлена." "The program is not installed."; exit 0 }
tell "Будет удалена папка $dest. Ваши записи, расшифровки и словарь останутся." "The folder $dest will be deleted. Your recordings, transcripts and dictionary stay."
print -n "$(tell "Удалить? (да/нет)" "Delete it? (yes/no)") "; read -r a; [[ ${(L)a} == (да|yes) ]] || exit 0
/usr/bin/sudo /bin/rm -rf "/Library/Application Support/GigaTranscribe" || { tell "Не удалено." "Not deleted."; exit 1 }
tell "Удалено." "Deleted."
# Moved out of reach first and looked at afterwards; what is not ours goes back.
[[ -e /Applications/GigaTranscribe.app || -L /Applications/GigaTranscribe.app ]] && { /usr/bin/sudo /bin/zsh -f -c '
apps=/Applications/GigaTranscribe.app
tmp=$(/usr/bin/mktemp -d "/Library/Application Support/.GigaTranscribe.XXXXXX") || exit 1
trap "/bin/rm -rf \"${tmp:?}\"" EXIT
move() { /usr/bin/perl -e "rename(\$ARGV[0], \$ARGV[1]) or exit 1" "$1" "$2" }
move "$apps" "$tmp/app" || exit 1
p=$tmp/app/Contents/Info.plist
[[ ! -L $tmp/app && ! -L $tmp/app/Contents && -f $p && ! -L $p && $(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$p" 2>/dev/null) == local.(gigatranscribe|offline-transcriber) ]] || { move "$tmp/app" "$apps" || { trap - EXIT; print -r -- "$tmp/app" }; exit 3 }
'; code=$?; (( code == 0 || code == 3 )) || tell "GigaTranscribe осталась в папке «Программы»: удалите её сами." "GigaTranscribe is still in the Applications folder: please delete it yourself." }
link=$HOME/Transcripts/GigaTranscribe.app
[[ -L $link && $(/usr/bin/readlink "$link") == "$dest/GigaTranscribe.app" ]] && /bin/rm "$link"
exit 0
