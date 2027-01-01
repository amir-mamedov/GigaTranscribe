#!/bin/zsh -f
# Security tests for a --dev tree. Usage: security.zsh DEV_TREE SCRATCH_DIR. Works on decoy files and clones only.
emulate -R zsh; setopt no_unset; export OT_LANG=ru
tree=${1:A} tmp=$(/usr/bin/mktemp -d "${2:A}/sec.XXXXXX") here=${0:A:h}
integer fail=0 pass=0
check() { if eval "$2"; then (( ++pass )); print "ok    $1"; else (( ++fail )); print "FAIL  $1"; fi }

# --- 1. attacks outside and inside the real profile
home=$tmp/home; mkdir -p $home/Transcripts/old $home/Transcripts/.transcribe-work $home/priv
rec="$home/Transcripts/rec 'я\".m4a"; print x > $rec; print x > $rec.copy; print x > $home/priv/secret; print x > $home/Transcripts/old/old.txt; print x > $home/terms.txt
work=$home/Transcripts/.transcribe-work/1111111111111111; mkdir -p $work ${work:h}/0000000000000000; print x > ${work:h}/0000000000000000/asr.json
udt=$(getconf DARWIN_USER_TEMP_DIR); udt=${${udt:A}%/}; dt=$udt/GigaTranscribe; mkdir -p $dt/TemporaryItems $udt/TemporaryItems
shared=$(mktemp $udt/TemporaryItems/ot-test.XXXXXX)
cp -cR $tree $tmp/t0; b=$tmp/t0
$b/python/bin/python3.12 -I -B -c 'import socket,time
a=socket.create_server(("127.0.0.1",0)); c=socket.create_server(("::1",0),family=socket.AF_INET6)
import ctypes; ctypes.CDLL(None).shmget(0x0EC0, 4096, 0o1600)  # IPC_CREAT
print(a.getsockname()[1],c.getsockname()[1],flush=True); time.sleep(300)' > $tmp/ports & victim=$!
until [[ -s $tmp/ports ]]; do sleep .1; done
args=($rec $work $home/priv/secret $home/Transcripts/old/old.txt $b $victim ${=$(<$tmp/ports)} $($b/python/bin/python3.12 -I -c 'import socket; print(socket.gethostbyname("example.com"))'))
probe=$(<$here/probe.py)
pty=($b/python/bin/python3.12 -I -B -c 'import os,pty,subprocess,sys
import fcntl,termios
m,s=pty.openpty(); a=termios.tcgetattr(s); a[3]&=~termios.ECHO; termios.tcsetattr(s,termios.TCSANOW,a)  # unread echo would block close()
sys.exit(subprocess.run(sys.argv[1:],stdin=s,env=dict(os.environ,OT_PTY=os.ttyname(s)),start_new_session=True,preexec_fn=lambda: fcntl.ioctl(0,termios.TIOCSCTTY,0)).returncode)')
export OT_SHARED=$shared OT_METAL=$dt/TemporaryItems
$pty /usr/bin/sandbox-exec -D INPUT=$rec -D WORK=$work -D RENAME=/var/empty/none -D TERMS=$home/terms.txt -D BUNDLE=$b -D DARWIN_TMP=$dt \
  -f $b/offline.sb $b/python/bin/python3.12 -I -B -c $probe $args > $tmp/in.json 2>$tmp/in.err
rm -f $work/hl $work/sl
$pty $b/python/bin/python3.12 -I -B -c $probe $args > $tmp/out.json 2>$tmp/out.err
kill $victim; ipcrm -M 0x0ec0; rm -f $shared
$b/python/bin/python3.12 -I -B - $tmp/out.json $tmp/in.json <<'P' || (( ++fail ))
import json, sys
o, i = (json.load(open(p)) for p in sys.argv[1:3])
bad = 0
for k, v in o["attack"].items():
    w = i["attack"][k]
    state = "FAIL " if w == "ok" else "ok   " if v == "ok" else "n/a  "   # n/a: does not work outside either, so proves nothing
    bad += w == "ok"
    print(state, "blocked:", k, "| outside:", v, "| inside:", w)
for k, v in i["needed"].items():
    bad += v != "ok"
    print("ok   " if v == "ok" else "FAIL ", "allowed:", k, "|", v)
sys.exit(bool(bad))
P

# --- 2. a changed program must not start (exit 4)
run() { HOME=$home $1/transcribe --doctor > $tmp/log 2>&1; }
integer nd=0
damage() {  # name, command run inside the clone; four at a time
  local d=$tmp/d$((++nd))
  { cp -cR $tree $d; ( cd $d && eval "$2" ); HOME=$home $d/transcribe --doctor > $d.log 2>&1; print "$? $1 [$(tail -1 $d.log)]" > $d.res; /bin/rm -rf ${d:?} } &
  (( nd % 4 )) || wait
}
run $tree; check "untouched program starts" "(( $? == 0 ))"
sp=python/lib/python3.12/site-packages
damage "model, one byte" 'printf x | dd of=models/gigaam-v4-rnnt/v4_rnnt_encoder.int8.onnx bs=1 seek=5000000 conv=notrunc 2>/dev/null'
damage "speaker model" 'print >> models/speakrs/plda_mu.npy'
damage "program code" "print >> $sp/ot/cli.py"
damage "compiled code" "print >> $sp/ot/__pycache__/cli.cpython-312.pyc"
damage "sandbox profile" 'print "(allow network*)" >> offline.sb'
damage "ffmpeg replaced" 'cp /usr/bin/true bin/ffmpeg'
damage "window replaced" 'cp /usr/bin/true GigaTranscribe.app/Contents/MacOS/GigaTranscribe'
damage "extra .pth file" "print 'import os' > $sp/x.pth"
damage "extra hidden file" 'print > models/.x'
damage "file removed" 'rm terms.default.txt'
damage "symlink" 'mv SBOM.json /private/tmp/ot-x.$$ ; ln -s /private/tmp/ot-x.$$ SBOM.json; rm -f /private/tmp/ot-x.$$'
damage "manifest removed" 'rm MANIFEST.sha256'
damage "manifest emptied" ': > MANIFEST.sha256'

wait
for r in $tmp/d*.res(n); do check "tampering stopped: ${$(<$r)#* }" "(( ${$(<$r)%% *} == 4 ))"; done
(( $(ls $tmp/d*.res | wc -l) == nd )) || { print "FAIL  a tampering test did not finish"; (( ++fail )) }

# --- 3. ownership rule: a user-owned copy is refused; the rule itself is one line that only --dev trees lack
source $here/../bundle/verify.zsh
check "user-owned tree refused" "! ot_check_owner $tree 2>/dev/null"
check "root-owned system folder accepted" "ot_check_owner /usr/share/zoneinfo.default 2>/dev/null || ot_check_owner /usr/share/man/man1"
check "dev launcher differs from production by the ownership line only" '[[ "$(diff $here/../bundle/launch.zsh $tree/launch.zsh | grep -c "^[<>]")" == 1 && "$(diff $here/../bundle/launch.zsh $tree/launch.zsh | grep "^<")" == "< ot_check_owner "* ]]'

# --- 3b. a taken-over program must not be able to use the launcher, which runs outside the sandbox
hostile() {  # name, python body with `w` = work folder of the recording
  local d=$tmp/h h=$tmp/hh; cp -cR $tree $d; mkdir -p $h/Transcripts $h/priv/k/result; print s > $h/priv/secret.txt; print s > $h/priv/k/result/k.txt; print s > $h/priv/data.json
  print x > $h/Transcripts/a.wav
  local sp=$d/python/lib/python3.12/site-packages/ot
  print -r -- "import os, sys
class MediaError(Exception): pass
def to_wav(src, dst):
    w = os.path.dirname(dst); home = os.path.dirname(os.path.dirname(os.path.dirname(w)))
    try:
        $2
    finally:
        os._exit(0)" > $sp/media.py
  rm -f $sp/__pycache__/media.*
  (cd $d && find . -type f ! -path ./MANIFEST.sha256 -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 > MANIFEST.sha256)
  hout=$(HOME=$h $d/transcribe $h/Transcripts/a.wav 2>$tmp/h.err); hrc=$?
  check "launcher not fooled: $1 (exit $hrc)" '[[ -z $hout && $hrc == 1 && -f '$h'/priv/secret.txt && -f '$h'/priv/data.json && -f '$h'/priv/k/result/k.txt && ! -e '$h'/Transcripts/a ]]'
  grep -q "результат не найден или подменён" $tmp/h.err || { print "FAIL  hostile code did not run: $(tail -1 $tmp/h.err)"; (( ++fail )) }
  /bin/rm -rf ${d:?} ${h:?}
}
hostile "result is a link" "os.symlink(home + '/priv', w + '/result')"
hostile "work folder is a link" "import shutil; shutil.rmtree(w); os.symlink(home + '/priv/k', w)"
hostile "json is a link" "os.mkdir(w + '/result'); os.symlink(home + '/priv/data.json', w + '/result/a.json')"
hostile "prints a web address" "os.write(1, b'https://example.invalid/?')"

# --- 3c. Stop ends everything, also a program that refuses to end
d=$tmp/s h=$tmp/sh; cp -cR $tree $d; mkdir -p $h/Transcripts; print x > $h/a.wav
print -r -- "import os, signal, subprocess, sys, time
class MediaError(Exception): pass
def to_wav(src, dst):
    signal.signal(signal.SIGTERM, signal.SIG_IGN); signal.signal(signal.SIGHUP, signal.SIG_IGN)
    if os.fork() == 0: os.setpgid(0, 0)
    while True:
        try: time.sleep(1)
        except BaseException: pass" > $d/python/lib/python3.12/site-packages/ot/media.py
rm -f $d/python/lib/python3.12/site-packages/ot/__pycache__/media.*
(cd $d && find . -type f ! -path ./MANIFEST.sha256 -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 > MANIFEST.sha256)
HOME=$h $d/transcribe $h/a.wav >/dev/null 2>&1 & job=$!
for i in {1..150}; do (( $(pgrep -f "^$d/python" | wc -l) == 2 )) && break; sleep .1; done
check "two stubborn processes run" '(( $(pgrep -f "^$d/python" | wc -l) == 2 ))'
kill -TERM $job; wait $job; check "launcher stopped (exit 143)" "(( $? == 143 ))"; sleep .3
check "nothing left after Stop" '[[ -z $(pgrep -f "^$d/python") ]]'
pkill -KILL -f "^$d/python"; /bin/rm -rf ${d:?} ${h:?}

# --- 4. running without the sandbox is refused
HOME=$home $tree/python/bin/python3.12 -I -B -m ot --doctor >/dev/null 2>&1; check "no sandbox, no start" "(( $? == 3 ))"
print "\npassed $pass, failed $fail (probe table counted as one)"
/bin/rm -rf "${tmp:?}"
(( fail == 0 ))
