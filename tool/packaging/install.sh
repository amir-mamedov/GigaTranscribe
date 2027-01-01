#!/bin/zsh -f
# Installs OfflineTranscriber for this Mac. Run as yourself, the script asks for the administrator password once.
# Changes: creates /Library/Application Support/OfflineTranscriber (owned by root) and a shortcut in ~/Transcripts. Nothing else.
emulate -R zsh; setopt no_unset
EXPECTED=@MANIFEST_SHA256@
src=${0:A:h}/OfflineTranscriber
# Language of the messages: the caller's choice, the choice made in the window, the language of macOS.
ot_language() {
  local l=${OT_LANG:-}
  [[ -n $l ]] || l=$(/usr/bin/defaults read local.offline-transcriber language 2>/dev/null) ||
    l=$(/usr/bin/defaults read -g AppleLanguages 2>/dev/null | /usr/bin/sed -n '2s/[^a-zA-Z-]//gp')
  [[ $l == ru* ]] && print ru || print en
}
tell() { [[ $OT_LANG == ru ]] && print -r -- "$1" || print -r -- "$2" }   # Russian, English
warn() { tell "$@" >&2 }
OT_LANG=$(ot_language)
(( EUID != 0 )) || { tell "Запустите без sudo." "Run it without sudo."; exit 1 }
[[ -f $src/MANIFEST.sha256 ]] || { tell "Рядом нет папки OfflineTranscriber." "There is no OfflineTranscriber folder next to this script."; exit 1 }
tell "Программа будет установлена в /Library/Application Support/OfflineTranscriber. Нужен пароль администратора." "The program will be installed in /Library/Application Support/OfflineTranscriber. The administrator password is needed."
/usr/bin/sudo /bin/zsh -f -c '
emulate -R zsh; setopt no_unset
src=$1 expected=$2 OT_LANG=$3
tell() { [[ $OT_LANG == ru ]] && print -r -- "$1" || print -r -- "$2" }
parent="/Library/Application Support" name=OfflineTranscriber
umask 022
for d in /Library "$parent"; do
  [[ $(/usr/bin/stat -f %u "$d") == 0 && -z $(/usr/bin/find "$d" -maxdepth 0 -perm +022) ]] || { tell "Папка $d доступна на запись не только администратору." "The folder $d is writable by others than the administrator."; exit 1 }
done
tmp=$(/usr/bin/mktemp -d "$parent/.$name.XXXXXX") || exit 1
trap "/bin/rm -rf \"${tmp:?}\"" EXIT
trap "exit 130" INT TERM HUP
# Copy first, check the copy: after this the source cannot change what gets installed.
/usr/bin/ditto --norsrc --noextattr --noacl --noqtn "$src" "$tmp/new" || exit 1
/usr/sbin/chown -RP root:wheel "$tmp/new" && /bin/chmod -RN "$tmp/new" && /bin/chmod -R u=rwX,go=rX "$tmp/new" || exit 1
cd "$tmp/new" || exit 1
got=$(/sbin/sha256sum MANIFEST.sha256); [[ ${got%% *} == $expected ]] || { tell "Список контрольных сумм не тот, что собран. Установка отменена." "The list of checksums is not the one that was built. Installation cancelled."; exit 1 }
[[ -z $(/usr/bin/find . ! -type f ! -type d) ]] || { tell "Посторонние ссылки в программе. Установка отменена." "Foreign links in the program. Installation cancelled."; exit 1 }
/usr/bin/diff <(/usr/bin/cut -c67- MANIFEST.sha256 | LC_ALL=C /usr/bin/sort) <(/usr/bin/find . -type f ! -path ./MANIFEST.sha256 | LC_ALL=C /usr/bin/sort) >/dev/null || { tell "Набор файлов изменён. Установка отменена." "The set of files has changed. Installation cancelled."; exit 1 }
/sbin/sha256sum -c --strict --quiet MANIFEST.sha256 || { tell "Файлы изменены. Установка отменена." "Files have changed. Installation cancelled."; exit 1 }
cd /
trap "" INT TERM HUP   # the swap itself must not be interrupted
if [[ -e "$parent/$name" || -L "$parent/$name" ]]; then /bin/mv "$parent/$name" "$tmp/old" || exit 1; fi
/bin/mv "$tmp/new" "$parent/$name" || { [[ -e "$tmp/old" ]] && /bin/mv "$tmp/old" "$parent/$name"; exit 1 }
/bin/chmod 755 "$parent/$name"
' install "$src" "$EXPECTED" "$OT_LANG" || { tell "Установка не выполнена." "Installation failed."; exit 1 }
app="/Library/Application Support/OfflineTranscriber"
/bin/mkdir -p "$HOME/Transcripts"
link=$HOME/Transcripts/GigaTranscribe.app
[[ -e $link || -L $link ]] || /bin/ln -s "$app/Transcribe.app" "$link"
"$app/transcribe" --doctor || { tell "Проверка после установки не прошла." "The check after the installation failed."; exit 1 }
tell "Готово. Запуск: двойной щелчок по GigaTranscribe в папке Transcripts." "Done. To start it, double-click GigaTranscribe in the Transcripts folder."
