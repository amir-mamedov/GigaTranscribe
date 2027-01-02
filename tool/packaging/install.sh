#!/bin/zsh -f
# Run as yourself. The installer asks for the administrator password once.
# It installs GigaTranscribe and a lock file in /Library/Application Support and the window in /Applications.
# Keep the pre-1.4 folder and settings until the new window is in Applications.
emulate -R zsh; setopt no_unset
EXPECTED=@MANIFEST_SHA256@
before=local.offline-transcriber   # versions before 1.4 were called OfflineTranscriber inside
src=${0:A:h}/GigaTranscribe
# Language of the messages: the caller's choice, the choice made in the window, the language of macOS.
ot_language() {
  local l=${OT_LANG:-}
  [[ -n $l ]] || l=$(/usr/bin/defaults read local.gigatranscribe language 2>/dev/null) || l=$(/usr/bin/defaults read $before language 2>/dev/null) ||
    l=$(/usr/bin/defaults read -g AppleLanguages 2>/dev/null | /usr/bin/sed -n '2s/[^a-zA-Z-]//gp')
  [[ $l == ru* ]] && print ru || print en
}
tell() { [[ $OT_LANG == ru ]] && print -r -- "$1" || print -r -- "$2" }   # Russian, English
warn() { tell "$@" >&2 }
OT_LANG=$(ot_language)
(( EUID != 0 )) || { tell "Запустите без sudo." "Run it without sudo."; exit 1 }
[[ -f $src/MANIFEST.sha256 ]] || { tell "Рядом нет папки GigaTranscribe." "There is no GigaTranscribe folder next to this script."; exit 1 }
tell "Программа будет установлена в /Library/Application Support/GigaTranscribe. Нужен пароль администратора." "The program will be installed in /Library/Application Support/GigaTranscribe. The administrator password is needed."
/usr/bin/sudo /bin/zsh -f -c '
emulate -R zsh; setopt no_unset
src=$1 expected=$2 OT_LANG=$3
tell() { [[ $OT_LANG == ru ]] && print -r -- "$1" || print -r -- "$2" }
[[ ${SUDO_UID:-} == <1-> ]] || exit 1
parent="/Library/Application Support" name=GigaTranscribe
umask 022
for d in /Library "$parent"; do
  [[ $(/usr/bin/stat -f %u "$d") == 0 && -z $(/usr/bin/find "$d" -maxdepth 0 -perm +022) ]] || { tell "Папка $d доступна на запись не только администратору." "The folder $d is writable by others than the administrator."; exit 1 }
done
# Serialize upgrades through the health check. Keep the lock file so all installers lock the same inode.
lock="$parent/.$name.install.lock"
zmodload zsh/system && [[ ! -L $lock ]] && : >> "$lock" && zsystem flock -t 0 "$lock" || {
  tell "Не удалось заблокировать папку для установки. Повторите попытку позже." "Could not lock the installation folder. Try again later."
  exit 1
}
tmp=$(/usr/bin/mktemp -d "$parent/.$name.XXXXXX") || exit 1
checked=0 windowInstalled=0
exists() { [[ -e $1 || -L $1 ]] }
cleanup() {
  if (( ! checked )) && exists "$tmp/old"; then
    tell "Предыдущая версия сохранена в $tmp/old" "Previous installation saved in $tmp/old" >&2
  elif (( ! windowInstalled )) && exists "$tmp/oldwindow"; then
    tell "Прежнее приложение сохранено в $tmp/oldwindow" "Previous app saved in $tmp/oldwindow" >&2
  else
    /bin/rm -rf "${tmp:?}"
  fi
}
trap cleanup EXIT
trap "exit 130" INT TERM HUP
# Copy first, check the copy: after this the source cannot change what gets installed.
/usr/bin/ditto --norsrc --noextattr --noacl --noqtn "$src" "$tmp/new" || exit 1
/usr/sbin/chown -RP root:wheel "$tmp/new" && /bin/chmod -RN "$tmp/new" && /bin/chmod -R u=rwX,go=rX "$tmp/new" || exit 1
cd "$tmp/new" || exit 1
got=$(/sbin/sha256sum MANIFEST.sha256); [[ ${got%% *} == $expected ]] || { tell "Список контрольных сумм не тот, что собран. Установка отменена." "The list of checksums is not the one that was built. Installation cancelled."; exit 1 }
[[ -z $(/usr/bin/find . ! -type f ! -type d) ]] || { tell "Посторонние ссылки в программе. Установка отменена." "Foreign links in the program. Installation cancelled."; exit 1 }
/usr/bin/diff <(/usr/bin/cut -c67- MANIFEST.sha256 | LC_ALL=C /usr/bin/sort) <(/usr/bin/find . -type f ! -path ./MANIFEST.sha256 | LC_ALL=C /usr/bin/sort) >/dev/null || { tell "Набор файлов изменён. Установка отменена." "The set of files has changed. Installation cancelled."; exit 1 }
/sbin/sha256sum -c --strict --quiet MANIFEST.sha256 || { tell "Файлы изменены. Установка отменена." "Files have changed. Installation cancelled."; exit 1 }
cd / || exit 1
move() { /usr/bin/perl -e "rename(\$ARGV[0], \$ARGV[1]) or exit 1" "$1" "$2" }
live="$parent/$name"
restore() {
  trap "" INT TERM HUP
  if ! exists "$tmp/new" && exists "$live"; then move "$live" "$tmp/failed" || exit 1; fi
  if exists "$tmp/old"; then move "$tmp/old" "$live" || exit 1; fi
  exit 1
}
trap "" INT TERM HUP   # the swap itself must not be interrupted
if exists "$live"; then move "$live" "$tmp/old" || exit 1; fi
move "$tmp/new" "$live" || restore
/bin/chmod 755 "$live" || restore
# Check the installed path as the original user before touching either window or the legacy runtime.
trap restore INT TERM HUP
if ! /usr/bin/sudo -n -H -u "#$SUDO_UID" -- /usr/bin/env OT_LANG="$OT_LANG" "$live/transcribe" --doctor --installation-only; then
  tell "Проверка после установки не прошла." "The check after the installation failed."
  restore
fi
trap "exit 130" INT TERM HUP
checked=1
# The window in the list of programs: a copy of the checked one. rename(2) never follows or enters what somebody else put there.
apps=/Applications/GigaTranscribe.app
/usr/bin/ditto "$parent/$name/GigaTranscribe.app" "$tmp/window" || exit 3
ours() { [[ -d $1 && ! -L $1 && -d $1/Contents && ! -L $1/Contents && -f $1/Contents/Info.plist && ! -L $1/Contents/Info.plist ]] &&
  [[ $(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$1/Contents/Info.plist" 2>/dev/null) == local.(gigatranscribe|offline-transcriber) ]] }
# Look at what is there only after it is out of reach of other programs; put back what is not ours.
old=$tmp/oldwindow
trap "" INT TERM HUP
if exists "$apps"; then
  move "$apps" "$old" || exit 3
  ours "$old" || { move "$old" "$apps"; exit 3 }
fi
move "$tmp/window" "$apps" || { exists "$old" && move "$old" "$apps"; exit 3 }
windowInstalled=1
# The folder of versions before 1.4. Only the administrator can put anything here, so it is ours.
# It goes last: while the old window is in Applications, it needs this folder.
before="$parent/OfflineTranscriber"
if [[ -d $before && ! -L $before && -f $before/MANIFEST.sha256 && $(/usr/bin/stat -f %u "$before") == 0 ]]; then /bin/mv "$before" "$tmp/before"; fi
exit 0
' install "$src" "$EXPECTED" "$OT_LANG"; code=$?
(( code == 0 || code == 3 )) || { tell "Установка не выполнена." "Installation failed."; exit 1 }   # 3: everything but the window in Applications
app="/Library/Application Support/GigaTranscribe"
/bin/mkdir -p "$HOME/Transcripts"
# Settings of the window keep their values under the new name; what was already chosen under the new name wins.
has() { /usr/bin/defaults read "$@" >/dev/null 2>&1 }
if [[ $(/usr/bin/defaults read $before 2>/dev/null) == *=* ]]; then   # macOS leaves an empty list after deletion
  moved=1
  for k in language look pace; do
    if has $before $k && ! has local.gigatranscribe $k; then
      v=$(/usr/bin/defaults read $before $k) || { moved=0; continue }
      [[ $k == pace ]] && kind=-float || kind=-string
      /usr/bin/defaults write local.gigatranscribe $k $kind "$v" || moved=0
    fi
  done
  # A previous attempt may have saved language but failed to save the menu language.
  if has $before language && ! has local.gigatranscribe AppleLanguages; then
    v=$(/usr/bin/defaults read local.gigatranscribe language) &&
      /usr/bin/defaults write local.gigatranscribe AppleLanguages -array "$v" || moved=0
  fi
  (( code == 0 && moved )) && /usr/bin/defaults delete $before
fi
link=$HOME/Transcripts/GigaTranscribe.app
start="$app/GigaTranscribe.app"
(( code == 0 )) && start=/Applications/GigaTranscribe.app
if [[ -L $link && $(/usr/bin/readlink "$link") == ("$app/GigaTranscribe.app"|"/Library/Application Support/OfflineTranscriber/Transcribe.app"|/Applications/GigaTranscribe.app) ]]; then /bin/rm "$link"; fi   # earlier versions put a shortcut here
if (( code == 3 )) && [[ ! -e $link && ! -L $link ]]; then /bin/ln -s "$start" "$link"; fi
if (( code == 0 )); then tell "Готово. GigaTranscribe теперь в списке программ и в папке «Программы»." "Done. GigaTranscribe is now among your apps, in the Applications folder."
elif [[ -f /Applications/GigaTranscribe.app/Contents/Info.plist && $(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" /Applications/GigaTranscribe.app/Contents/Info.plist 2>/dev/null) == local.(gigatranscribe|offline-transcriber) ]]; then
  tell "Готово, но в папке «Программы» осталось старое окно: macOS не разрешила его заменить. Разрешите Терминалу менять программы (Системные настройки, «Конфиденциальность и безопасность», «Управление приложениями») и запустите установку ещё раз. Пока открывайте GigaTranscribe из папки Transcripts." "Done, but the old window is still in Applications: macOS did not allow replacing it. Allow Terminal to change apps (System Settings, Privacy & Security, App Management) and run the installation again. Until then open GigaTranscribe from the Transcripts folder."
else tell "Готово, но в папку «Программы» добавить не удалось: macOS не разрешила или там уже есть другая GigaTranscribe. Запуск: GigaTranscribe в папке Transcripts." "Done, but it could not be added to Applications: macOS did not allow it, or another GigaTranscribe is already there. To start it, use GigaTranscribe in the Transcripts folder."; fi
