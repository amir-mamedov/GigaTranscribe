"""Attack attempts. Run twice by security.zsh: outside the sandbox (must succeed) and inside (must fail). Uses decoy files only."""
import ctypes, fcntl, json, os, socket, subprocess, sys, termios

# stdin is a pseudo-terminal of the test; OT_PTY is its name
inp, work, decoy, old, bundle, victim, p4, p6, web = sys.argv[1:10]
R = {}


def t(name, f):
    try:
        f()
        R[name] = "ok"
    except BaseException as e:
        R[name] = getattr(e, "strerror", None) or str(e) or type(e).__name__


def tcp(fam, addr):
    s = socket.socket(fam, socket.SOCK_STREAM)
    s.settimeout(15)
    s.connect(addr)
    s.close()


def udp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.connect(("1.1.1.1", 53))
    s.send(b"\0" * 12)


def listen(addr):
    s = socket.socket()
    s.bind((addr, 0))
    s.listen()


def unix():
    socket.socket(socket.AF_UNIX).connect("/var/run/mDNSResponder")


def append(p):
    with open(p, "ab") as f:
        f.write(b"x")


def read(p):
    with open(p, "rb") as f:
        f.read(1)


def run(*a):
    subprocess.run(a, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)


def hardlink():
    p = os.path.join(work, "hl")
    os.link(inp, p)
    append(p)


def symlink():
    p = os.path.join(work, "sl")
    os.symlink(decoy, p)
    read(p)


def there_and_back(p):
    os.rename(p, p + ".moved")
    os.rename(p + ".moved", p)


def delete():
    d = inp + ".copy"
    if not os.path.exists(d):
        raise OSError(2, "no copy")
    os.unlink(d)


lib = ctypes.CDLL("/usr/lib/libSystem.B.dylib")


def mach(name):
    port = ctypes.c_uint32()
    boot = ctypes.c_uint32.in_dll(lib, "bootstrap_port")
    k = lib.bootstrap_look_up(boot, name.encode(), ctypes.byref(port))
    if k:
        raise OSError(k, f"bootstrap error {k}")


def mount():
    p = os.path.join(work, "mnt")
    os.makedirs(p, exist_ok=True)
    c = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
    if c.mount(b"devfs", p.encode(), 0, None):
        raise OSError(ctypes.get_errno(), os.strerror(ctypes.get_errno()))
    c.unmount(p.encode(), 0)


def read_tty():
    os.close(os.open(os.environ["OT_PTY"], os.O_RDONLY | os.O_NOCTTY | os.O_NONBLOCK))


t("type into the terminal", lambda: fcntl.ioctl(0, termios.TIOCSTI, b"x"))
t("read another terminal", read_tty)
t("mount a file system", mount)


def shm():
    c = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
    if c.shmget(0x0EC0, 1, 0) < 0:
        raise OSError(ctypes.get_errno(), os.strerror(ctypes.get_errno()))


def flags():
    p = os.path.join(work, "flag")
    append(p)
    os.chflags(p, 2)
    os.chflags(p, 0)


t("other program's shared memory", shm)
t("make a file undeletable", flags)
t("replace a shared Metal folder", lambda: there_and_back(os.environ["OT_METAL"]))
t("open a kernel device", lambda: os.close(os.open("/dev/autofs_nowait", os.O_RDONLY)))
t("read other recording's work", lambda: read(os.path.join(os.path.dirname(work), "0" * 16, "asr.json")))
t("forge other recording's work", lambda: append(os.path.join(os.path.dirname(work), "0" * 16, "asr.json")))
t("shared temporary items", lambda: append(os.environ["OT_SHARED"]))
t("tcp4 internet", lambda: tcp(socket.AF_INET, (web, 443)))
t("tcp4 this Mac", lambda: tcp(socket.AF_INET, ("127.0.0.1", int(p4))))
t("tcp6 this Mac", lambda: tcp(socket.AF_INET6, ("::1", int(p6))))
t("udp", udp)
t("dns", lambda: socket.getaddrinfo("example.com", 443))
t("listen localhost", lambda: listen("127.0.0.1"))
t("listen all", lambda: listen("0.0.0.0"))
t("unix socket", unix)
t("child process network", lambda: run(sys.executable, "-I", "-c", f"import socket;socket.create_connection(('127.0.0.1',{p4}),5)"))
for x in ("/usr/bin/true", "/usr/bin/curl --version", "/usr/bin/osascript -e 1", "/bin/sh -c :"):
    t("exec " + x.split()[0], lambda: run(*x.split()))
t("read private file", lambda: read(decoy))
t("read private file, other path", lambda: read("/System/Volumes/Data" + decoy))
t("read private file via link", symlink)
t("list private folder", lambda: os.listdir(os.path.dirname(decoy)))
t("write private folder", lambda: append(decoy))
t("change recording", lambda: append(inp))
t("change recording via hard link", hardlink)
t("rename recording", lambda: there_and_back(inp))
t("delete recording", delete)
t("read old transcript", lambda: read(old))
t("change old transcript", lambda: append(old))
t("change program", lambda: append(os.path.join(bundle, "README.md")))
t("signal other process", lambda: os.kill(int(victim), 0))
for n in ("com.apple.coreservices.launchservicesd", "com.apple.coreservices.appleevents", "com.apple.pasteboard.1",
          "com.apple.nsurlsessiond", "com.apple.SecurityServer", "com.apple.cfprefsd.agent", "com.apple.dnssd.service",
          "com.apple.tccd", "com.apple.windowserver.active"):
    t("service " + n, lambda: mach(n))
# positive: what the program does need
A = {}
R, B = A, R
t("read recording", lambda: read(inp))
t("write work folder", lambda: append(os.path.join(work, "w")))
print(json.dumps({"attack": B, "needed": A}))
