"""Exercise install.sh on macOS with a private filesystem tree and no administrator access."""
import fcntl
import hashlib
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest


OLD = "local.offline-transcriber"
NEW = "local.gigatranscribe"
INSTALLER = Path(__file__).resolve().parents[1] / "packaging/install.sh"


def executable(path, commands):
    path.write_text("#!/bin/zsh -f\n" + commands)
    path.chmod(0o700)


@unittest.skipUnless(sys.platform == "darwin" and os.geteuid() != 0, "requires an ordinary macOS account")
class Installer(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir="/tmp")
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.support = self.root / "Library/Application Support"
        self.live = self.support / "GigaTranscribe"
        self.live.mkdir(parents=True)
        (self.live / "previous").touch()
        self.app = self.root / "Applications/GigaTranscribe.app"
        (self.app / "Contents").mkdir(parents=True)
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": OLD}))
        self.legacy = self.support / "OfflineTranscriber"
        self.legacy.mkdir()
        (self.legacy / "MANIFEST.sha256").touch()
        self.old = self.root / OLD
        self.new = self.root / NEW
        self.old.mkdir()
        self.new.mkdir()
        (self.old / "language").write_text("ru")
        (self.old / "look").write_text("dark")
        (self.old / "pace").write_text("1.2")

        src = self.root / "GigaTranscribe"
        (src / "GigaTranscribe.app/Contents").mkdir(parents=True)
        (src / "GigaTranscribe.app/Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": NEW}))
        executable(src / "transcribe", """
[[ $1 == --doctor && $2 == --installation-only && -z $AS_ADMIN ]] || exit 99
print checked > "$HOME/check"
[[ $FAIL != *doctor* ]]
""")
        manifest = src / "MANIFEST.sha256"
        manifest.write_text("".join(
            f"{hashlib.sha256(p.read_bytes()).hexdigest()}  ./{p.relative_to(src)}\n"
            for p in sorted(src.rglob("*")) if p.is_file()))
        # Rewrite the test copy only. Never invoke sudo, defaults or chown on the host.
        script = INSTALLER.read_text().replace("@MANIFEST_SHA256@", hashlib.sha256(manifest.read_bytes()).hexdigest())
        for path in ("/Library", "/Applications", "/usr/bin/sudo", "/usr/bin/defaults",
                     "/usr/sbin/chown", "/usr/bin/stat", "/usr/bin/perl", "/bin/mv"):
            script = script.replace(path, str(self.root / Path(path).name))
        self.script = self.root / "install.sh"
        self.script.write_text(script)
        executable(self.root / "sudo", """
if [[ -z $AS_ADMIN ]]; then
    export AS_ADMIN=1 SUDO_UID=$UID
    [[ $FAIL == *:no_uid:* ]] && unset SUDO_UID
else
    [[ $1 == -n && $2 == -H && $3 == -u && $4 == "#$UID" && $5 == -- ]] || exit 98
    shift 5
    unset AS_ADMIN
fi
exec "$@"
""")
        executable(self.root / "chown", "exit 0")
        executable(self.root / "stat", "print 0")
        executable(self.root / "defaults", """
[[ -z $AS_ADMIN ]] || exit 97
d=$HOME/$2
case $1 in
    read) if (( $# == 2 )); then print "key = value"; else /bin/cat "$d/$3"; fi ;;
    write) [[ $FAIL != *:$3:* ]] || exit 1; print -rn -- "$5" > "$d/$3" ;;
    delete) /bin/rmdir "$d" 2>/dev/null || /bin/mv "$d" "$d.deleted" ;;
esac
""")
        for name, tool in (("perl", "/usr/bin/perl"), ("mv", "/bin/mv")):
            executable(self.root / name, """
[[ $FAIL != *:${${argv[-2]}:t}:* ]] || exit 1
exec """ + tool + ' "$@"')

    def install(self, fail="", expected=0):
        env = dict(HOME=str(self.root), PATH="/usr/bin:/bin", OT_LANG="en", FAIL=fail)
        result = subprocess.run(["/bin/zsh", "-f", str(self.script)], env=env, cwd=self.root,
                                text=True, capture_output=True, timeout=15)
        log = result.stdout + result.stderr
        self.assertEqual(result.returncode, expected, log)
        return log

    def test_failed_runtime_replacement(self):
        self.install(":new:", 1)
        self.assertTrue((self.live / "previous").exists())
        self.assertFalse((self.root / "check").exists())

    def test_concurrent_upgrade_cannot_replace_runtime(self):
        with (self.support / ".GigaTranscribe.install.lock").open("a") as lock:
            fcntl.lockf(lock, fcntl.LOCK_EX)
            self.install(expected=1)
            self.assertTrue((self.live / "previous").exists())
            self.assertFalse((self.root / "check").exists())

    def test_missing_user_identity_aborts_before_doctor(self):
        self.install(":no_uid:", 1)
        self.assertTrue((self.live / "previous").exists())
        self.assertFalse((self.root / "check").exists())

    def test_failed_restore_reports_the_backup(self):
        log = self.install(":new:old:", 1)
        backup, = self.support.glob(".GigaTranscribe.*/old")
        self.assertTrue((backup / "previous").exists())
        self.assertIn(str(backup), log)

    def test_doctor_failure_restores_previous_installation(self):
        self.install("doctor", 1)
        self.assertTrue((self.root / "check").exists())
        self.assertTrue((self.live / "previous").exists())
        self.assertEqual(plistlib.loads((self.app / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"], OLD)
        self.assertTrue(self.legacy.exists())
        self.assertTrue(self.old.exists())
        self.assertFalse(list(self.new.iterdir()))
        self.assertFalse(list(self.support.glob(".GigaTranscribe.*/old")))

    def test_failed_window_restore_keeps_both_backups(self):
        log = self.install(":window:oldwindow:")
        backup, = self.support.glob(".GigaTranscribe.*/oldwindow")
        self.assertIn(str(backup), log)
        self.assertTrue((backup / "Contents/Info.plist").exists())
        self.assertTrue((backup.parent / "old/previous").exists())
        self.assertTrue(self.old.exists())
        self.assertTrue(self.legacy.exists())

    def test_partial_install_then_retry(self):
        self.install(":window:")
        self.assertEqual(plistlib.loads((self.app / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"], OLD)
        self.assertTrue((self.root / "Transcripts/GigaTranscribe.app").is_symlink())
        self.assertTrue(self.legacy.exists())
        self.assertEqual((self.old / "language").read_text(), "ru")
        self.assertEqual((self.new / "language").read_text(), "ru")
        (self.new / "look").write_text("light")
        self.install()
        self.assertEqual(plistlib.loads((self.app / "Contents/Info.plist").read_bytes())["CFBundleIdentifier"], NEW)
        self.assertFalse((self.root / "Transcripts/GigaTranscribe.app").is_symlink())
        self.assertFalse(self.legacy.exists())
        self.assertFalse(self.old.exists())
        self.assertEqual((self.new / "look").read_text(), "light")
        self.assertEqual((self.new / "pace").read_text(), "1.2")

    def test_retry_repairs_missing_language_array(self):
        self.install(":AppleLanguages:")
        self.assertTrue(self.old.exists())
        (self.new / "language").write_text("en")
        self.install()
        self.assertEqual((self.new / "AppleLanguages").read_text(), "en")
        self.assertFalse(self.old.exists())

    def test_existing_menu_language_is_preserved(self):
        (self.new / "AppleLanguages").write_text("en")
        self.install()
        self.assertEqual((self.new / "AppleLanguages").read_text(), "en")


if __name__ == "__main__":
    unittest.main()
