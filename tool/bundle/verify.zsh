# Integrity checks. Sourced by launch.zsh, install.sh and the tests. System tools only: nothing from the bundle runs before this passes.

# Language of the messages: the caller's choice, the choice made in the window, the language of macOS.
ot_language() {
  local l=${OT_LANG:-}
  [[ -n $l ]] || l=$(/usr/bin/defaults read local.offline-transcriber language 2>/dev/null) ||
    l=$(/usr/bin/defaults read -g AppleLanguages 2>/dev/null | /usr/bin/sed -n '2s/[^a-zA-Z-]//gp')
  [[ $l == ru* ]] && print ru || print en
}
tell() { [[ $OT_LANG == ru ]] && print -r -- "$1" || print -r -- "$2" }   # Russian, English
warn() { tell "$@" >&2 }

# The tree and all its parents must be root-owned and closed to the current user (access(2) also sees ACLs).
ot_check_owner() {
  local dir=$1 bad f
  bad=$(/usr/bin/find "$dir" \( ! -user root -o -perm +022 \) -print 2>&1 | /usr/bin/head -1)
  [[ -z $bad ]] || { warn "Остановлено: файл программы может изменить не только администратор: $bad" "Stopped: a program file can be changed by others than the administrator: $bad"; return 1 }
  if (( EUID != 0 )); then
    for f in "$dir" "$dir"/**/*(DN); do
      [[ ! -w $f ]] || { warn "Остановлено: файл программы доступен на запись: $f" "Stopped: a program file is writable: $f"; return 1 }
    done
  fi
  f=$dir
  while [[ $f != / ]]; do
    f=${f:h}
    if [[ $(/usr/bin/stat -f %u "$f") != 0 ]] || { (( EUID != 0 )) && [[ -w $f ]] }; then
      warn "Остановлено: папку с программой можно подменить через $f" "Stopped: the program folder can be replaced through $f"; return 1
    fi
  done
}

# Same set of files as in the manifest, no links or special files, every SHA-256 matches.
ot_check_files() {
  local dir=$1 bad
  [[ -f $dir/MANIFEST.sha256 && ! -L $dir/MANIFEST.sha256 ]] || { warn "Остановлено: нет списка контрольных сумм." "Stopped: the list of checksums is missing."; return 1 }
  bad=$(cd "$dir" && /usr/bin/find . ! -type f ! -type d -print 2>&1 | /usr/bin/head -1)
  [[ -z $bad ]] || { warn "Остановлено: в программе посторонняя ссылка или файл: $bad" "Stopped: foreign link or file in the program: $bad"; return 1 }
  bad=$(cd "$dir" && /usr/bin/diff <(/usr/bin/cut -c67- MANIFEST.sha256 | LC_ALL=C /usr/bin/sort) \
        <(/usr/bin/find . -type f ! -path ./MANIFEST.sha256 2>&1 | LC_ALL=C /usr/bin/sort) | /usr/bin/sed -n 2p)
  [[ -z $bad ]] || { warn "Остановлено: набор файлов программы изменён: $bad" "Stopped: the set of program files has changed: $bad"; return 1 }
  bad=$(cd "$dir" && /sbin/sha256sum -c --strict --quiet MANIFEST.sha256 2>/dev/null) || {
    warn "Остановлено: контрольная сумма не совпала: ${${bad%%$'\n'*}:-список повреждён}" "Stopped: checksum mismatch: ${${bad%%$'\n'*}:-damaged list}"; return 1 }
}
