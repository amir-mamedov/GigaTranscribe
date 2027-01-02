"""One writer per result. A committed journal is replayed before the next edit."""
import fcntl
import hashlib
import json
import os
from contextlib import contextmanager

from . import formats


class Busy(Exception):
    pass


class Conflict(Exception):
    pass


def digest(path):
    try:
        with open(path, "rb") as f:
            return hashlib.file_digest(f, "sha256").hexdigest()
    except FileNotFoundError:
        return None


def recover(base):
    journal = base + ".json.pending"
    try:
        with open(journal, encoding="utf-8") as f:
            entries = json.load(f)
    except ValueError:
        raise Conflict from None
    except FileNotFoundError:
        return
    if not isinstance(entries, dict) or "json" not in entries or set(entries) - set(formats.ALL) - {"json"}:
        raise Conflict
    for pair in entries.values():
        if not isinstance(pair, list) or len(pair) != 2 or not isinstance(pair[1], str) or not pair[1]:
            raise Conflict
    # A conflict in the last export must leave every earlier file intact.
    actions = []
    for kind, (old, new) in entries.items():
        path = base + "." + kind
        current = digest(path)
        if current == new:
            if digest(path + ".part") == new:
                actions.append((path, current, new, True))
            continue
        if current != old or not new or digest(path + ".part") != new:
            raise Conflict
        actions.append((path, current, new, False))
    for path, current, new, cleanup in actions:
        part = path + ".part"
        if digest(path) != current or digest(part) != new:
            raise Conflict
        if cleanup:
            os.unlink(part)
        else:
            os.replace(part, path)
    os.unlink(journal)


@contextmanager
def locked(base):
    # The JSON inode changes on publication. Keep the lock inode stable.
    fd = os.open(base + ".json.lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Busy from None
        recover(base)
        yield
    finally:
        os.close(fd)
