# The only part that runs outside the sandbox. Checks the installation, asks the sandboxed program which files it needs,
# runs it with access to those files only, then moves the finished result into place.
# Anything the sandboxed program can write or print is treated as hostile here.
emulate -R zsh; setopt no_unset extended_glob
umask 077
bundle=${0:A:h}
source "$bundle/verify.zsh"
OT_LANG=$(ot_language)
ot_check_owner "$bundle" || exit 4
ot_check_files "$bundle" || exit 4

none=/var/empty/none
tty=0; [[ -t 2 || ${OT_PROGRESS:-} == 1 ]] && tty=1   # the window asks for progress through OT_PROGRESS
# Metal needs a per-user temporary folder. A subfolder of our own keeps other programs' temporary files out of reach.
darwin_tmp=$(/usr/bin/getconf DARWIN_USER_TEMP_DIR); darwin_tmp=${${darwin_tmp:A}%/}/GigaTranscribe
/bin/mkdir -p "$darwin_tmp"/{TemporaryItems,MPSGraphPackageWriteLocks,com.apple.MetalPerformanceShadersGraph} 2>/dev/null
results=$HOME/Transcripts; terms=$results/terms.txt
if [[ ! -e $terms && ! -L $terms ]]; then
  /bin/mkdir -p "$results" && /bin/cp -n "$bundle/terms.default.txt" "$terms" && /bin/chmod 600 "$terms"
fi
terms=${terms:A}
cd /

boxed() {  # INPUT WORK RENAME KEY args... Replaces its shell, so always call it in a pipe or ( ): the program must be our direct child
  local in=$1 work=$2 ren=$3 key=$4; shift 4
  exec /usr/bin/env -i HOME="$HOME" OT_CWD="$OT_CWD" OT_TERMS="$terms" OT_KEY="$key" OT_TTY="$tty" OT_LANG="$OT_LANG" TERM=dumb PATH=/usr/bin:/bin LANG=en_US.UTF-8 \
    TMPDIR="$work" DIRHELPER_USER_DIR_SUFFIX=GigaTranscribe ORT_DISABLE_TELEMETRY=1 HF_HUB_OFFLINE=1 \
    /usr/bin/sandbox-exec -D INPUT="$in" -D WORK="$work" -D RENAME="$ren" -D TERMS="$terms" -D BUNDLE="$bundle" -D DARWIN_TMP="$darwin_tmp" \
    -f "$bundle/offline.sb" "$bundle/python/bin/python3.12" -I -B -X utf8 -m ot "$@"
}
# The program never gets the terminal itself: it could type commands into it. Its output comes through a pipe without control characters.
plain() (  # ( ): zsh runs the end of a pipe in this very shell. Drops C0, DEL and UTF-8 C1 control characters
  trap '' INT
  exec /usr/bin/perl -e '$|=1; $c=""; while (sysread(STDIN,$b,65536)) { $b=$c.$b; $b=~s/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]//g;
    1 while $b=~s/\xc2[\x80-\x9f]//g; $c = $b=~s/(\xc2+)\z// ? $1 : ""; print $b }'
)

# Stop from the window or a closed terminal: end everything we started, not only what agrees to end.
setopt traps_async
reap() {
  local -a all=($$) line; local -A kids; local pid parent
  /bin/ps -axo pid=,ppid= | while read -r pid parent; do kids[$parent]+=" $pid"; done
  local -i i=1
  while (( i <= $#all )); do all+=(${=kids[$all[i]]:-}); (( i++ )); done
  (( $#all > 1 )) && kill -KILL ${all[2,-1]} 2>/dev/null
  exit 143
}
trap reap TERM HUP
trap ':' INT                     # the program handles Ctrl+C itself and keeps finished stages
plan=$( (boxed $none $none $none "" --plan "$@") </dev/null 2>&1; print -n "x$?")
code=${plan##*x}; plan=${plan%x*}
(( code == 0 )) || { print -rn -- "$plan" | plain >&2; exit $code }
fields=("${(@ps:\0:)plan}")
if [[ $fields[1] != OTPLAN ]]; then print -rn -- "$plan" | plain; exit 0; fi   # --help
mode=$fields[2] input=$fields[3] out=$fields[4] key=$fields[5] stem=$fields[6]

case $mode in
  doctor) boxed $none $none $none "" "$@" </dev/null 2>&1 | plain; exit $pipestatus[1] ;;
  length) boxed "$input" $none $none "" "$@" </dev/null 2>&1 | plain; exit $pipestatus[1] ;;
  rename)
    (boxed "$input" $none "${input%.json}" "" "$@" </dev/null 2>&1 >/dev/null) | plain >&2; code=$pipestatus[1]
    (( code )) || print -r -- "$out" | plain; exit $code ;;
  run) ;;
  *) warn "Внутренняя ошибка запуска." "Internal launcher error."; exit 1 ;;
esac

[[ $key == [0-9a-f](#c16) && $stem != */* && -n $stem && $out == /* ]] || { warn "Внутренняя ошибка запуска." "Internal launcher error."; exit 1 }
base=${out%/}/.transcribe-work work=${out%/}/.transcribe-work/$key
[[ ! -L $base ]] && /bin/mkdir -p "$base" 2>/dev/null && [[ -w $base ]] || {
  warn "Нет доступа на запись в папку $out. Выберите другую (--out)." "No write access to $out. Choose another folder (--out)."; exit 1 }
zmodload zsh/system
: >> "$base/$key.lock"
zsystem flock -t 0 "$base/$key.lock" 2>/dev/null || { warn "Эта запись уже обрабатывается в другом окне." "This recording is already being processed in another window."; exit 1 }
# Lock files stay in place so simultaneous launches always lock the same inode.
for d in "$base"/([0-9a-f](#c16)|done-[0-9a-f](#c16))(N/m+6); do
  stale=${d:t}; stale=${stale#done-}
  [[ $stale != $key ]] || continue
  (
    : >> "$base/$stale.lock"
    zsystem flock -t 0 "$base/$stale.lock" 2>/dev/null || exit 0
    # Recheck the age after locking in case a new run replaced the folder.
    for expired in "$d"(N/m+6); do /bin/rm -rf "${expired:?}"; done
  )
done

[[ -L $work ]] && /bin/rm -f "$work"
/bin/mkdir -p "$work" || exit 1  # the program sees only the folder of this recording
boxed "$input" "$work" $none "$key" "$@" </dev/null 2>&1 | plain >&2; code=$pipestatus[1]
(( code == 0 )) || { /bin/rmdir "$work" 2>/dev/null; exit $code }

# Take the folder out of the program's reach first, check it for planted links afterwards.
hold=$base/done-$key result=$base/done-$key/result
/bin/rm -rf "${hold:?}" && [[ ! -e $hold ]] || { warn "Не удалось очистить $hold" "Could not clear $hold"; exit 1 }
/bin/mv "$work" "$hold"
if [[ -L $hold || ! -d $hold || -L $result || ! -d $result || -L $result/$stem.json || ! -f $result/$stem.json ]]; then
  if [[ -L $hold ]]; then /bin/rm -f "$hold"; else /bin/rm -rf "${hold:?}"; fi
  warn "Остановлено: результат не найден или подменён." "Stopped: the result is missing or was replaced."; exit 1
fi
dest=${out%/}/$stem n=2
until /bin/mkdir "$dest" 2>/dev/null; do
  [[ -e $dest || -L $dest ]] || { warn "Не удалось создать папку $dest. Готовый результат: $result" "Could not create $dest. The finished result: $result"; exit 1 }
  dest="${out%/}/$stem ($n)"; (( n++ ))
done
# Copies, not moves: a process that outlived the program may still hold the old files open.
for f in "$result"/*(DN); do
  [[ -f $f && ! -L $f && ${f:e} == (json|txt|md|srt|rttm) ]] || continue
  /bin/cp -nX "$f" "$dest/" || { warn "Не удалось перенести результат из $result" "Could not move the result from $result"; exit 1 }
done
/bin/rm -rf "${hold:?}"
print -r -- "$dest" | plain
exit 0
