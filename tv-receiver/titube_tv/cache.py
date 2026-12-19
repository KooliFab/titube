"""Short-lived stream URLs and a bounded, read-through cache for mpv."""

from __future__ import annotations

import hashlib
import json
import logging
import os
import queue
import re
import shutil
import subprocess
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import Future
from pathlib import Path

LOG = logging.getLogger("titube-tv")
BLOCK = 512 * 1024
GIB = 1024 ** 3


def cache_mount() -> Path | None:
    """Use a mounted Linux SD partition. Never fall back to the system disk."""
    try:
        mounts = Path("/proc/mounts").read_text().splitlines()
        system_device = Path("/").stat().st_dev
    except OSError:
        return None
    for line in mounts:
        fields = line.split()
        if len(fields) < 4:
            continue
        match = re.fullmatch(r"/dev/(mmcblk\d+)p\d+", fields[0])
        # Skip read-only mounts, such as the ISO partition of a live-USB card.
        if not match or "ro" in fields[3].split(","):
            continue
        # Check each candidate on its own: one unreadable device must not hide another.
        try:
            if Path("/sys/block", match[1], "device/type").read_text().strip() != "SD":
                continue
            path = Path(fields[1].replace(r"\040", " "))
            if not path.is_relative_to("/boot") and path.stat().st_dev != system_device:
                return path
        except OSError:
            continue
    return None


def profile(item) -> str:
    return f"{item.video_id}-" + ("audio" if item.audio_only else str(max(360, min(2160, item.max_height))))


class DiskCache:
    def __init__(self, root: Path | None):
        self.root = root
        self.device = root.parent.stat().st_dev if root else None
        self.active = None
        self.jobs: queue.Queue = queue.Queue(maxsize=8)
        self.budget = 0
        self.check_at = 0.0
        self.closed = threading.Event()
        self.worker = None
        if root:
            self.worker = threading.Thread(target=self._writer, daemon=True)
            self.worker.start()

    def available(self) -> bool:
        try:
            return bool(self.root and self.root.parent.stat().st_dev == self.device)
        except OSError:
            return False

    def manifest(self, key: str) -> list[dict]:
        if self.available():
            try:
                path = self.root / key / "tracks.json"
                data = json.loads(path.read_text())
                if (
                    isinstance(data, list)
                    and 1 <= len(data) <= 2
                    and all(
                        isinstance(t, dict)
                        and isinstance(t.get("size"), int)
                        and t["size"] > 0
                        and re.fullmatch("[0-9a-f]{64}", t.get("id", ""))
                        for t in data
                    )
                ):
                    return data
            except (OSError, ValueError, TypeError):
                pass
        return []

    def block(self, key: str, track: dict, offset: int) -> Path:
        return self.root / key / track["id"] / str(offset)

    def complete(self, key: str, tracks: list[dict]) -> bool:
        if not tracks or not self.available():
            return False
        try:
            return all(
                self.block(key, t, pos).stat().st_size == min(BLOCK, t["size"] - pos)
                for t in tracks
                for pos in range(0, t["size"], BLOCK)
            )
        except OSError:
            return False

    def read(self, key: str, track: dict, offset: int) -> bytes | None:
        if self.available():
            try:
                data = self.block(key, track, offset).read_bytes()
                if len(data) == min(BLOCK, track["size"] - offset):
                    return data
            except OSError:
                pass
        return None

    def submit(self, key: str, tracks: list[dict], index: int, offset: int, data: bytes) -> None:
        if self.root and key == self.active:
            try:
                self.jobs.put_nowait((key, tracks, index, offset, data))
            except queue.Full:
                pass

    def maintain(self) -> None:
        self.budget = 0
        self.check_at = time.monotonic() + 60
        if not self.available():
            return
        self.root.mkdir(mode=0o700, exist_ok=True)
        total, _, free = shutil.disk_usage(self.root)
        limit = min(total // 10, 8 * GIB)
        entries = []
        for path in self.root.iterdir():
            if path.is_dir() and re.fullmatch(r"[\w-]{11}-(?:audio|\d+)", path.name):
                size = sum(p.stat().st_blocks * 512 for p in path.rglob("*"))
                entries.append((path.stat().st_mtime, path, size))
        used = sum(e[2] for e in entries)
        for accessed, path, size in sorted(entries):
            if path.name == self.active:
                continue
            if accessed < time.time() - 14 * 86400 or min(limit - used, free - 2 * GIB) < BLOCK * 2:
                shutil.rmtree(path)
                used -= size
                free = shutil.disk_usage(self.root).free
        self.budget = min(limit - used, free - 2 * GIB, 32 * 1024 ** 2)

    def _writer(self) -> None:
        while not self.closed.is_set():
            try:
                if time.monotonic() >= self.check_at:
                    self.maintain()
                try:
                    key, tracks, index, offset, data = self.jobs.get(timeout=1)
                except queue.Empty:
                    continue
                # Finish writing blocks received before playback stopped.
                if not self.available():
                    continue
                cost = len(data) + 16384
                if self.budget < cost:
                    if self.budget > 0:
                        self.maintain()
                    if self.budget < cost:
                        self.budget = 0
                        continue
                path = self.block(key, tracks[index], offset)
                path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                if not path.is_file() or path.stat().st_size != len(data):
                    temp = path.with_suffix(".part")
                    temp.write_bytes(data)
                    temp.replace(path)
                    self.budget -= cost
                manifest = self.root / key / "tracks.json"
                if self.manifest(key) != tracks:
                    temp = manifest.with_suffix(".part")
                    temp.write_text(json.dumps(tracks))
                    temp.replace(manifest)
            except (OSError, ValueError):
                self.budget = 0
                self.check_at = time.monotonic() + 60


def extract(executable: str, item, fmt: str, cancelled: threading.Event):
    cmd = [executable, "--no-playlist", "--no-warnings", "--dump-single-json", "-f", fmt]
    if Path("/usr/bin/node").exists():
        cmd.extend(["--js-runtimes", "node:/usr/bin/node"])
    cmd.append("https://www.youtube.com/watch?v=" + item.video_id)
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as proc:
        deadline = time.monotonic() + 35
        try:
            while not cancelled.is_set() and time.monotonic() < deadline:
                try:
                    output, _ = proc.communicate(timeout=0.3)
                    break
                except subprocess.TimeoutExpired:
                    continue
            else:
                raise RuntimeError("Resolution cancelled or timed out")
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.communicate()
        if proc.returncode:
            raise RuntimeError("Stream resolution failed")
    info = json.loads(output)
    tracks = []
    expires = time.time() + 1800
    for chosen in info.get("requested_formats") or [info]:
        url = chosen.get("url", "")
        params = urllib.parse.parse_qs(urllib.parse.urlsplit(url).query)
        size = int((params.get("clen") or [chosen.get("filesize") or 0])[0])
        version = (params.get("lmt") or [chosen.get("last_modified")])[0]
        if info.get("is_live") or chosen.get("protocol") not in ("http", "https") or not size or not version:
            return None
        identity = json.dumps([item.video_id, chosen["format_id"], size, version]).encode()
        descriptor = {"id": hashlib.sha256(identity).hexdigest(), "size": size}
        tracks.append((descriptor, url, {**info.get("http_headers", {}), **chosen.get("http_headers", {})}))
        if params.get("expire"):
            expires = min(expires, int(params["expire"][0]) - 60)
    return tracks, expires, str(info.get("title") or "")


class Streams:
    def __init__(self, resolver):
        self.resolver = resolver
        self.disk_lock = threading.Lock()
        self.mount = None
        self.disk = DiskCache(None)
        self.lock = threading.Lock()
        self.pending = {}
        self.ready = {}
        self.wanted = {}
        self.interests = {}
        self.warming = False
        self.session = None

    def refresh_mount(self) -> None:
        with self.disk_lock:
            mount = cache_mount()
            if mount != self.mount or (mount and not self.disk.available()):
                active = self.disk.active
                self.disk.closed.set()
                try:
                    disk = DiskCache(mount / ".titube-tv-cache" if mount else None)
                except OSError:
                    disk = DiskCache(None)
                    mount = None
                disk.active = active
                self.disk = disk
                self.mount = mount

    def resolve(self, item, stale=None):
        key = profile(item)
        with self.lock:
            old = self.ready.get(key)
            if old and old is not stale and old[1] > time.time():
                return old
            if old:
                self.ready.pop(key)
            job = self.pending.get(key)
            owner = job is None or job[1].is_set()
            if owner:
                job = self.pending[key] = (Future(), threading.Event())
            future, cancelled = job
        if owner:
            try:
                value = self.resolver(item, cancelled)
                with self.lock:
                    if value:
                        self.ready[key] = value
                        if len(self.ready) > 32:
                            del self.ready[next(iter(self.ready))]
                    future.set_result(value)
            except Exception as exc:
                future.set_exception(exc)
            finally:
                with self.lock:
                    if self.pending.get(key) is job:
                        self.pending.pop(key, None)
        return future.result()

    def _update_interest(self, reason: str, item) -> None:
        if item:
            self.interests[reason] = profile(item)
        else:
            self.interests.pop(reason, None)
        for key, (_, cancelled) in self.pending.items():
            if key not in self.interests.values():
                cancelled.set()

    def select(self, item) -> None:
        with self.lock:
            self.interests.pop("focus", None)
            self.wanted.pop("focus", None)
            self._update_interest("play", item)

    def prepare(self, item, reason: str) -> None:
        with self.lock:
            self._update_interest(reason, item)
            self.wanted[reason] = item
            if self.warming:
                return
            self.warming = True
        threading.Thread(target=self._warm, daemon=True).start()

    def _warm(self) -> None:
        while True:
            with self.lock:
                if not self.wanted:
                    self.warming = False
                    return
                item = self.wanted.pop("focus" if "focus" in self.wanted else "queue")
            try:
                key = profile(item)
                if not self.disk.complete(key, self.disk.manifest(key)):
                    self.resolve(item)
            except Exception:
                LOG.debug("Stream preparation unavailable for %s", item.video_id)

    def open(self, item):
        self.refresh_mount()
        key = profile(item)
        tracks = self.disk.manifest(key)
        if tracks and self.disk.available():
            try:
                os.utime(self.disk.root / key)
            except OSError:
                pass
        if tracks:
            return tracks, None, item.title
        result = self.resolve(item)
        if result:
            return [t[0] for t in result[0]], result, result[2]
        return None

    def serve(self, handler, session, index: int, head: bool = False) -> None:
        _token, item, tracks, resolved = session
        key = profile(item)
        track = tracks[index]
        size = track["size"]
        raw = handler.headers.get("Range")
        match = re.fullmatch(r"bytes=(\d*)-(\d*)", raw or "")
        start, end = 0, size - 1
        if raw:
            if match and match[1]:
                start = int(match[1])
                end = min(end, int(match[2])) if match[2] else end
            elif match and match[2]:
                start = max(0, size - int(match[2]))
            else:
                start = size
            if start > end:
                handler.send_response(416)
                handler.send_header("Content-Range", f"bytes */{size}")
                handler.send_header("Content-Length", "0")
                handler.end_headers()
                return
        handler.send_response(206 if raw else 200)
        handler.send_header("Accept-Ranges", "bytes")
        handler.send_header("Content-Length", str(end - start + 1))
        if raw:
            handler.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        handler.end_headers()
        if head:
            return
        while start <= end and self.session is session:
            pos = start // BLOCK * BLOCK
            data = self.disk.read(key, track, pos)
            if data is None:
                resolved = self.resolve(item)
                for attempt in range(2):
                    if not resolved or [t[0] for t in resolved[0]] != tracks:
                        if self.disk.available() and self.session is session:
                            (self.disk.root / key / "tracks.json").unlink(missing_ok=True)
                        raise ValueError("Stream format changed")
                    _, url, headers = resolved[0][index]
                    last = min(size, pos + BLOCK) - 1
                    req = urllib.request.Request(url, headers={**headers, "Range": f"bytes={pos}-{last}"})
                    try:
                        with urllib.request.urlopen(req, timeout=12) as response:
                            if response.headers.get("Content-Range") != f"bytes {pos}-{last}/{size}":
                                if not (response.status == 200 and pos == 0 and last == size - 1):
                                    raise ValueError("Source does not support byte ranges")
                            data = response.read(last - pos + 2)
                        if len(data) != last - pos + 1:
                            raise ValueError("Incomplete source block")
                        break
                    except urllib.error.HTTPError as exc:
                        exc.close()
                        if attempt or exc.code not in (401, 403, 410):
                            raise
                        resolved = self.resolve(item, stale=resolved)
                self.disk.submit(key, tracks, index, pos, data)
            count = min(len(data) - (start - pos), end - start + 1)
            handler.wfile.write(data[start - pos : start - pos + count])
            start += count
        if start <= end:
            handler.close_connection = True
