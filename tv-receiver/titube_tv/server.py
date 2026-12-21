#!/usr/bin/env python3
"""TiTube TV Receiver for Linux (Raspberry Pi, mini-PC, x86_64, ARM).

Zero-dependency Python 3 server exposing a local HTTP API and web remote,
driving mpv + yt-dlp with configurable hardware decoding, HDMI-CEC,
Wake-on-LAN, and optional SponsorBlock segment skipping.
"""

from __future__ import annotations

import hashlib
import hmac
import ipaddress
import json
import logging
import math
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import deque
from dataclasses import dataclass, replace
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from uuid import uuid4

from titube_tv import __version__
from titube_tv.cache import Streams, extract, profile
from titube_tv.i18n import current_language, t
from titube_tv.surface import read_surface

LOG = logging.getLogger("titube-tv")

PORT = int(os.environ.get("TITUBE_TV_PORT", "8765"))
HOST = os.environ.get("TITUBE_TV_HOST", "0.0.0.0")
DEVICE_NAME = os.environ.get("TITUBE_TV_NAME", f"TiTube TV ({socket.gethostname()})")
DISPLAY = os.environ.get("DISPLAY", ":0")
IPC_SOCKET = os.environ.get("TITUBE_TV_IPC", str(Path.home() / ".local" / "state" / "titube-tv-mpv.sock"))
API_TOKEN = os.environ.get("TITUBE_TV_TOKEN", "").strip()
CORS_ORIGIN = os.environ.get("TITUBE_TV_CORS_ORIGIN", "").strip()
# Extra names this receiver answers to besides IP addresses, `localhost`, its hostname and `*.local`
# (e.g. a Tailscale MagicDNS name), comma-separated.
ALLOWED_HOSTS = frozenset(
    h.strip().lower().rstrip(".") for h in os.environ.get("TITUBE_TV_ALLOWED_HOSTS", "").split(",") if h.strip()
)
HWDEC_MODE = os.environ.get("TITUBE_TV_HWDEC", "auto-safe").strip() or "auto-safe"
VO_MODE = os.environ.get("TITUBE_TV_VO", "gpu,xv,x11").strip() or "gpu,xv,x11"
DEFAULT_MAX_HEIGHT = int(os.environ.get("TITUBE_TV_MAX_HEIGHT", "1080"))
# Low-power boards drop frames when presenting 60 fps video. Above this rate mpv shows every
# other frame (60 -> 30, 50 -> 25), keeping full resolution. 0 disables the filter.
MAX_FPS = max(0, int(os.environ.get("TITUBE_TV_MAX_FPS", "30") or 0))
TV_WOL_MAC = os.environ.get("TITUBE_TV_WOL_MAC", "").strip()
TV_WOL_BROADCAST = os.environ.get("TITUBE_TV_WOL_BROADCAST", "255.255.255.255").strip()
HISTORY_FILE = Path.home() / ".local" / "state" / "titube-tv-history.json"
MAX_HISTORY = 30
MAX_QUEUE = 100
MAX_BODY_BYTES = 65536
_SEARCH_SEMAPHORE = threading.Semaphore(2)
MPV_USER_EXIT = 42
VIDEO_ID_RE = re.compile(r"^[a-zA-Z0-9_-]{11}$")
SPONSORBLOCK_CATEGORIES = ("sponsor", "selfpromo", "interaction", "intro", "outro", "preview")
CONFIG_DIR = Path(__file__).resolve().parent.parent / "config"


@dataclass
class QueueItem:
    video_id: str
    title: str = ""
    start_seconds: float = 0.0
    max_height: int = DEFAULT_MAX_HEIGHT
    sponsor_block: bool = True
    audio_only: bool = False

    def to_dict(self) -> dict[str, Any]:
        return {
            "videoID": self.video_id,
            "title": self.title,
            "startSeconds": self.start_seconds,
            "maxHeight": self.max_height,
            "sponsorBlock": self.sponsor_block,
            "audioOnly": self.audio_only,
        }


@dataclass
class SponsorSegment:
    category: str
    start: float
    end: float


def parse_youtube_seconds(raw: str | None) -> float:
    if not raw:
        return 0.0
    raw = raw.strip().lower()
    if raw.isdigit():
        return float(int(raw))
    match = re.fullmatch(r"(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?", raw)
    if not match or not any(match.groups()):
        return 0.0
    hours = int(match.group(1) or 0)
    minutes = int(match.group(2) or 0)
    seconds = int(match.group(3) or 0)
    return float(hours * 3600 + minutes * 60 + seconds)


def extract_video_link(video_id: str | None = None, url: str | None = None) -> tuple[str, float] | None:
    if video_id and VIDEO_ID_RE.fullmatch(video_id.strip()):
        return video_id.strip(), 0.0
    if not url:
        return None
    text = url.strip()
    if VIDEO_ID_RE.fullmatch(text):
        return text, 0.0
    url_match = re.search(r"(?:https?|titube)://\S+", text)
    candidate = url_match.group(0) if url_match else text
    parsed = urllib.parse.urlparse(candidate)
    scheme = parsed.scheme.lower()
    host = (parsed.hostname or "").lower()
    path = [p for p in parsed.path.split("/") if p]
    query = urllib.parse.parse_qs(parsed.query)

    vid: str | None = None
    if scheme == "titube" and host == "watch":
        vid = (query.get("v") or [None])[0]
    elif scheme in ("http", "https"):
        if host == "youtu.be" and len(path) == 1:
            vid = path[0]
        elif host in ("youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"):
            if path == ["watch"]:
                vid = (query.get("v") or [None])[0]
            elif len(path) >= 2 and path[0] in ("shorts", "live", "embed"):
                vid = path[1]
        elif host in ("youtube-nocookie.com", "www.youtube-nocookie.com") and len(path) >= 2 and path[0] == "embed":
            vid = path[1]

    if not vid or not VIDEO_ID_RE.fullmatch(vid):
        return None

    t_param = (query.get("t") or query.get("start") or [None])[0]
    if not t_param and parsed.fragment.startswith("t="):
        t_param = parsed.fragment[2:]
    return vid, parse_youtube_seconds(t_param)


def fetch_sponsor_segments(video_id: str) -> list[SponsorSegment]:
    prefix = hashlib.sha256(video_id.encode("utf-8")).hexdigest()[:4]
    params = [("category", c) for c in SPONSORBLOCK_CATEGORIES] + [("actionType", "skip")]
    url = f"https://sponsor.ajay.app/api/skipSegments/{prefix}?{urllib.parse.urlencode(params)}"
    req = urllib.request.Request(url, headers={"User-Agent": f"TiTubeTV/{__version__}"})
    try:
        with urllib.request.urlopen(req, timeout=4.0) as resp:
            if resp.status != 200:
                return []
            data = json.loads(resp.read().decode("utf-8"))
    except (urllib.error.URLError, TimeoutError, ValueError):
        return []

    segments: list[SponsorSegment] = []
    for entry in data if isinstance(data, list) else []:
        if entry.get("videoID") != video_id:
            continue
        for seg in entry.get("segments", []):
            if seg.get("actionType") != "skip":
                continue
            bounds = seg.get("segment")
            if isinstance(bounds, list) and len(bounds) == 2:
                start, end = float(bounds[0]), float(bounds[1])
                if end > start >= 0:
                    segments.append(SponsorSegment(str(seg.get("category", "sponsor")), start, end))
    segments.sort(key=lambda s: s.start)
    merged: list[SponsorSegment] = []
    for seg in segments:
        if merged and seg.start <= merged[-1].end:
            merged[-1].end = max(merged[-1].end, seg.end)
        else:
            merged.append(seg)
    return merged


def ensure_hdmi_audio_if_available() -> None:
    """Switch PipeWire/PulseAudio to HDMI stereo if an HDMI output is plugged in and available."""
    uid = os.getuid()
    env = os.environ.copy()
    env.setdefault("XDG_RUNTIME_DIR", f"/run/user/{uid}")
    try:
        cards = subprocess.run(
            ["pactl", "list", "cards"],
            capture_output=True,
            text=True,
            timeout=2,
            env=env,
        )
        if cards.returncode != 0:
            return
        card_name: str | None = None
        active_profile = ""
        hdmi_available: list[str] = []
        for line in cards.stdout.splitlines():
            stripped = line.strip()
            if stripped.startswith("Name: "):
                card_name = stripped.split("Name: ", 1)[1].strip()
            elif stripped.startswith("Active Profile: "):
                active_profile = stripped.split("Active Profile: ", 1)[1].strip()
            elif stripped.startswith("output:hdmi-") and "available: yes" in stripped:
                prof = stripped.split(":", 2)
                if len(prof) >= 2:
                    hdmi_available.append(f"{prof[0]}:{prof[1]}")
        if card_name and hdmi_available and not active_profile.startswith("output:hdmi-"):
            chosen = next((p for p in hdmi_available if p == "output:hdmi-stereo"), hdmi_available[0])
            LOG.info("Switching audio card %s to %s", card_name, chosen)
            subprocess.run(
                ["pactl", "set-card-profile", card_name, chosen],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=2,
                env=env,
            )
    except Exception:
        pass


def hdmi_device_without_sound_server() -> str | None:
    """Find a direct ALSA HDMI output when PipeWire/PulseAudio exposes no real sink.

    Supports both x86 HDA HDMI entries (`HDMI n [Display Name]`) and Raspberry Pi
    KMS HDMI cards (`vc4hdmi0` / `vc4-hdmi-0`).
    """
    env = {**os.environ, "LC_ALL": "C"}
    env.setdefault("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    try:
        sinks = subprocess.run(["pactl", "list", "short", "sinks"], capture_output=True, text=True, timeout=1, env=env)
    except (OSError, subprocess.TimeoutExpired):
        sinks = None
    if sinks is not None and sinks.returncode == 0:
        for line in sinks.stdout.splitlines():
            fields = line.split()
            if len(fields) >= 2 and fields[1] != "auto_null":
                return None

    try:
        devices = subprocess.run(["aplay", "-l"], capture_output=True, text=True, timeout=1, env=env)
    except (OSError, subprocess.TimeoutExpired):
        return None
    if devices.returncode == 0:
        rpi_fallback: str | None = None
        for line in devices.stdout.splitlines():
            # Standard HDA/x86 HDMI: connected outputs replace "HDMI n" with the display EDID name.
            name = re.fullmatch(r"card (\d+): .+, device (\d+): HDMI \d+ \[(.+)\]", line)
            if name and not re.fullmatch(r"HDMI \d+", name[3]):
                return f"alsa/plughw:{name[1]},{name[2]}"
            # Raspberry Pi KMS HDMI (vc4hdmi0 / vc4-hdmi-0).
            rpi = re.fullmatch(r"card (\d+): (?:vc4hdmi\d*|vc4-hdmi-\d*) \[.+\], device (\d+): .+", line, re.IGNORECASE)
            if rpi and rpi_fallback is None:
                rpi_fallback = f"alsa/plughw:{rpi[1]},{rpi[2]}"
        return rpi_fallback
    return None


def send_wol_packet(mac: str | None = None) -> bool:
    """Send Wake-on-LAN magic packets (3x burst) to wake a networked TV."""
    target_mac = (mac or TV_WOL_MAC).strip()
    if not target_mac:
        return False
    hex_str = re.sub(r"[^0-9a-fA-F]", "", target_mac)
    if len(hex_str) != 12:
        LOG.warning("Invalid Wake-on-LAN MAC address: %s", target_mac)
        return False
    magic = b"\xff" * 6 + bytes.fromhex(hex_str) * 16
    targets = {("255.255.255.255", 9), ("255.255.255.255", 7)}
    if TV_WOL_BROADCAST:
        targets.add((TV_WOL_BROADCAST, 9))
        targets.add((TV_WOL_BROADCAST, 7))
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            for _ in range(3):
                for addr in targets:
                    try:
                        sock.sendto(magic, addr)
                    except OSError:
                        pass
                time.sleep(0.12)
        LOG.info("Sent Wake-on-LAN magic packet burst to %s", target_mac)
        return True
    except OSError as exc:
        LOG.warning("Wake-on-LAN failed: %s", exc)
        return False


def find_cec_device() -> str | None:
    if not shutil.which("cec-ctl"):
        return None
    for idx in range(4):
        dev = f"/dev/cec{idx}"
        if os.path.exists(dev):
            return dev
    return None


def _cec_physical_address(dev: str) -> str | None:
    try:
        res = subprocess.run(
            ["cec-ctl", "-d", dev, "-s"],
            capture_output=True,
            text=True,
            timeout=2,
        )
        if res.returncode != 0:
            return None
        match = re.search(r"Physical Address\s*:\s*([0-9a-fA-F]+\.[0-9a-fA-F]+\.[0-9a-fA-F]+\.[0-9a-fA-F]+)", res.stdout)
        if match and match.group(1).lower() != "f.f.f.f":
            return match.group(1)
    except Exception:
        pass
    return None


def wake_tv_via_cec() -> bool:
    """Power on the TV and switch it to this device's HDMI input via HDMI-CEC."""
    dev = find_cec_device()
    if not dev:
        return False
    try:
        subprocess.run(
            ["cec-ctl", "-d", dev, "--playback", "--osd-name", "TiTube TV"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
        )
        subprocess.run(
            ["cec-ctl", "-d", dev, "--to", "0", "--image-view-on"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
        )
        phys = _cec_physical_address(dev)
        if phys:
            subprocess.run(
                ["cec-ctl", "-d", dev, "--to", "0", "--active-source", f"phys-addr={phys}"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=3,
            )
        LOG.info("Sent HDMI-CEC wake & active-source (%s) on %s", phys or "auto", dev)
        return True
    except Exception as exc:
        LOG.warning("HDMI-CEC wake failed: %s", exc)
        return False


def standby_tv_via_cec() -> bool:
    """Put the connected TV into standby via HDMI-CEC."""
    dev = find_cec_device()
    if not dev:
        return False
    try:
        subprocess.run(
            ["cec-ctl", "-d", dev, "--to", "0", "--standby"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
        )
        LOG.info("Sent HDMI-CEC standby on %s", dev)
        return True
    except Exception as exc:
        LOG.warning("HDMI-CEC standby failed: %s", exc)
        return False


def prefer_ytdl_path() -> str | None:
    for candidate in (
        Path.home() / ".local" / "bin" / "yt-dlp",
        Path("/usr/local/bin/yt-dlp"),
        Path("/usr/bin/yt-dlp"),
    ):
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    return shutil.which("yt-dlp")


class SearchUnavailable(Exception):
    pass


def search_youtube(
    query: str, mode: str = "video", limit: int = 8, language: str = ""
) -> list[dict[str, Any]]:
    """Fast flat YouTube search via yt-dlp without resolving stream URLs."""
    q = query.strip()[:200]
    if not q:
        return []
    ytdl = prefer_ytdl_path()
    if not ytdl:
        raise SearchUnavailable(t("api.ytdlp_unavailable"))
    count = max(1, min(15, int(limit)))
    effective_query = f"{q} audio" if mode == "music" and "music" not in q.lower() and "audio" not in q.lower() else q
    cmd = [
        ytdl,
        "--flat-playlist",
        "--dump-single-json",
        "--no-warnings",
        "--skip-download",
    ]
    if language and re.fullmatch(r"[a-z]{2}(?:-[A-Z]{2})?", language):
        cmd.extend(["--extractor-args", f"youtube:lang={language}"])
    if os.path.isfile("/usr/bin/node"):
        cmd.extend(["--js-runtimes", "node:/usr/bin/node"])
    cmd.append(f"ytsearch{count}:{effective_query}")
    if not _SEARCH_SEMAPHORE.acquire(timeout=5):
        raise SearchUnavailable(t("api.too_many_searches"))
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=15)
        if res.returncode != 0 or not res.stdout.strip():
            raise ValueError(res.stderr.strip() or "yt-dlp returned no data")
        data = json.loads(res.stdout)
        entries = data.get("entries") or []
        results: list[dict[str, Any]] = []
        for entry in entries:
            if not isinstance(entry, dict):
                continue
            vid = str(entry.get("id") or "")
            if not VIDEO_ID_RE.fullmatch(vid):
                continue
            dur = entry.get("duration")
            results.append(
                {
                    "videoID": vid,
                    "title": str(entry.get("title") or f"Media · {vid}"),
                    "channel": str(entry.get("channel") or entry.get("uploader") or ""),
                    "duration": float(dur) if isinstance(dur, (int, float)) else 0.0,
                    "thumbnail": f"https://i.ytimg.com/vi/{vid}/mqdefault.jpg",
                }
            )
        return results
    except (OSError, ValueError, AttributeError, subprocess.TimeoutExpired) as exc:
        LOG.warning("Media search failed: %s", exc)
        raise SearchUnavailable(t("api.search_unavailable")) from exc
    finally:
        _SEARCH_SEMAPHORE.release()


def load_history() -> list[dict[str, Any]]:
    try:
        if HISTORY_FILE.is_file():
            raw = json.loads(HISTORY_FILE.read_text(encoding="utf-8"))
            if isinstance(raw, list):
                return raw[:MAX_HISTORY]
    except Exception:
        pass
    return []


def save_history_entry(video_id: str, title: str, duration: float = 0.0, *, audio_only: bool = False) -> None:
    if not VIDEO_ID_RE.fullmatch(video_id):
        return
    try:
        HISTORY_FILE.parent.mkdir(parents=True, exist_ok=True)
        items = load_history()
        existing = next((x for x in items if x.get("videoID") == video_id), None)
        resolved_title = title.strip()
        if (not resolved_title or resolved_title.startswith("Media · ")) and existing and existing.get("title"):
            resolved_title = str(existing["title"])
        resolved_dur = duration if duration > 0 else float(existing.get("duration", 0.0)) if existing else 0.0
        entry = {
            "videoID": video_id,
            "title": resolved_title or f"Media · {video_id}",
            "channel": str(existing.get("channel", "")) if existing else "",
            "duration": round(resolved_dur, 1),
            "playedAt": int(time.time()),
            "audioOnly": audio_only,
        }
        items = [entry] + [x for x in items if x.get("videoID") != video_id]
        HISTORY_FILE.write_text(json.dumps(items[:MAX_HISTORY], ensure_ascii=False, indent=2), encoding="utf-8")
    except Exception as exc:
        LOG.warning("Failed to save history: %s", exc)


class StderrTail:
    """Reads a child process's stderr until it closes, keeping only the last lines.

    mpv blocks on write once an unread pipe holds 64 KiB, so its stderr must be drained for as long as it runs.
    """

    def __init__(self, stream: Any, max_lines: int = 40) -> None:
        self._lines: deque[str] = deque(maxlen=max_lines)
        self._lines_lock = threading.Lock()
        self._thread = threading.Thread(target=self._drain, args=(stream,), daemon=True)
        self._thread.start()

    def _drain(self, stream: Any) -> None:
        try:
            while True:
                raw = stream.readline()
                if not isinstance(raw, bytes) or not raw:
                    break
                line = raw.decode("utf-8", errors="replace").rstrip()
                if line:
                    with self._lines_lock:
                        self._lines.append(line)
        except (OSError, ValueError):
            pass
        finally:
            try:
                stream.close()
            except Exception:
                pass

    def text(self, wait: float = 0.5) -> str:
        """The last lines read; waits up to `wait` seconds for the stream to finish first."""
        self._thread.join(wait)
        with self._lines_lock:
            return "\n".join(self._lines)


class MpvController:
    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._proc: subprocess.Popen[bytes] | None = None
        self._mpv_stderr: StderrTail | None = None
        self._req_id = 1
        self._state = "idle"
        self._current: QueueItem | None = None
        self._queue: list[QueueItem] = []
        self._title = ""
        self._position = 0.0
        self._duration = 0.0
        self._volume = 100.0
        self._muted = False
        self._speed = 1.0
        self._paused = False
        self._buffering = False
        self._error: str | None = None
        self._segments: list[SponsorSegment] = []
        self._skipped_ranges: set[tuple[float, float]] = set()
        self._last_sponsor_skip: dict[str, Any] | None = None
        self._generation = 0
        self._presentation_id: str | None = None
        self._stop_event = threading.Event()
        self.streams = Streams(self._resolve_stream)
        self._monitor_thread = threading.Thread(target=self._monitor_loop, daemon=True)
        self._monitor_thread.start()

    def shutdown(self) -> None:
        self.streams.disk.closed.set()
        self._stop_event.set()
        self.stop()

    def _ipc_command(self, command: list[Any], timeout: float = 1.2) -> dict[str, Any] | None:
        if not os.path.exists(IPC_SOCKET):
            return None
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(timeout)
        try:
            sock.connect(IPC_SOCKET)
            self._req_id += 1
            req_id = self._req_id
            payload = (json.dumps({"command": command, "request_id": req_id}) + "\n").encode("utf-8")
            sock.sendall(payload)
            buf = b""
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                chunk = sock.recv(4096)
                if not chunk:
                    break
                buf += chunk
                while b"\n" in buf:
                    line, buf = buf.split(b"\n", 1)
                    try:
                        msg = json.loads(line.decode("utf-8", errors="replace"))
                    except ValueError:
                        continue
                    if msg.get("request_id") == req_id:
                        return msg
            return None
        except OSError:
            return None
        finally:
            sock.close()

    def _get_prop(self, name: str) -> Any:
        res = self._ipc_command(["get_property", name], timeout=0.6)
        if res and res.get("error") == "success":
            return res.get("data")
        return None

    def _is_mpv_alive(self) -> bool:
        return self._proc is not None and self._proc.poll() is None

    def _ytdl_format(self, max_height: int) -> str:
        # Prefer H.264/HEVC for reliable hardware decoding on Raspberry Pi & low-power x86 boards.
        h = max(360, min(2160, int(max_height)))
        return (
            f"bestvideo[vcodec^=avc1][height<={h}]+bestaudio[ext=m4a]/"
            f"bestvideo[vcodec^=avc1][height<={h}]+bestaudio/"
            f"bestvideo[vcodec^=hev1][height<={h}]+bestaudio/"
            f"bestvideo[height<={h}]+bestaudio/"
            f"best[height<={h}]/best"
        )

    def _display_env(self) -> dict[str, str]:
        env = os.environ.copy()
        if DISPLAY and not env.get("WAYLAND_DISPLAY"):
            env["DISPLAY"] = DISPLAY
            env.setdefault("XAUTHORITY", str(Path.home() / ".Xauthority"))
        env.setdefault("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
        local_bin = str(Path.home() / ".local" / "bin")
        if local_bin not in env.get("PATH", ""):
            env["PATH"] = f"{local_bin}:{env.get('PATH', '')}"
        return env

    def _playback_window_id(self) -> int | None:
        # Wayland sessions do not support X11 --wid embedding; fall back to standalone mpv window.
        if os.environ.get("WAYLAND_DISPLAY") and not os.environ.get("TITUBE_TV_FORCE_X11"):
            return None

        token = "titube_tv.home_ui"
        xid = read_surface(token)
        if xid is not None:
            return xid

        env = self._display_env()
        env.setdefault("TITUBE_TV_API", f"http://127.0.0.1:{PORT}")
        package_root = str(Path(__file__).resolve().parent.parent)
        existing_py = env.get("PYTHONPATH", "")
        if package_root not in existing_py.split(os.pathsep):
            env["PYTHONPATH"] = f"{package_root}{os.pathsep}{existing_py}" if existing_py else package_root
        subprocess.Popen([sys.executable, "-m", "titube_tv.home_ui"], env=env, start_new_session=True)
        deadline = time.monotonic() + 4.0
        while time.monotonic() < deadline:
            xid = read_surface(token)
            if xid is not None:
                return xid
            time.sleep(0.05)
        LOG.warning("Could not obtain X11 embed surface; launching standalone mpv window")
        return None

    def _resolve_stream(self, item: QueueItem, cancelled: threading.Event):
        fmt = "bestaudio[ext=m4a]/bestaudio/best" if item.audio_only else self._ytdl_format(item.max_height)
        return extract(prefer_ytdl_path() or "yt-dlp", item, fmt, cancelled)

    def _start_stream(self, item: QueueItem, generation: int) -> None:
        try:
            source = self.streams.open(item)
        except Exception:
            LOG.warning("Using mpv resolver for %s", item.video_id)
            source = None
        with self._lock:
            if generation != self._generation:
                return
            try:
                self._spawn_mpv(item, source)
                if self._queue:
                    self.streams.prepare(self._queue[0], "queue")
            except FileNotFoundError:
                self._state = "error"
                self._buffering = False
                self._error = t("api.mpv_missing")
            except Exception as exc:
                self._state = "error"
                self._buffering = False
                self._error = str(exc)

    def _spawn_mpv(self, item: QueueItem, source=None) -> None:
        ipc_parent = Path(IPC_SOCKET).parent
        try:
            ipc_parent.mkdir(parents=True, exist_ok=True)
            if ipc_parent == Path.home() / ".local" / "state":
                os.chmod(ipc_parent, 0o700)
        except OSError:
            pass
        if os.path.exists(IPC_SOCKET):
            try:
                os.unlink(IPC_SOCKET)
            except OSError:
                pass

        ensure_hdmi_audio_if_available()
        audio_device = hdmi_device_without_sound_server()

        xid = self._playback_window_id()
        yt_url = f"https://www.youtube.com/watch?v={item.video_id}"
        ytdl = prefer_ytdl_path()
        cmd = [
            "mpv",
            "--no-terminal",
            "--keep-open=no",
            "--stop-screensaver=yes",
            "--title=TiTube TV",
            f"--hwdec={HWDEC_MODE}",
            f"--vo={VO_MODE}",
            "--cache=yes",
            "--demuxer-max-bytes=64MiB",
            "--osd-font-size=38",
            "--osd-duration=2500",
            f"--volume={int(round(self._volume))}",
            f"--speed={self._speed}",
            f"--input-ipc-server={IPC_SOCKET}",
        ]
        if xid is not None:
            cmd.extend([f"--wid={xid}", "--input-vo-keyboard=no"])
        else:
            cmd.append("--fs")
        if audio_device:
            LOG.info("Using direct HDMI audio on %s", audio_device)
            cmd.append(f"--audio-device={audio_device}")
        if item.audio_only:
            cmd.extend(["--no-video", "--ytdl-format=bestaudio[ext=m4a]/bestaudio/best"])
        else:
            cmd.append(f"--ytdl-format={self._ytdl_format(item.max_height)}")
            if MAX_FPS:
                rate = f"if(gt(source_fps,{MAX_FPS}),source_fps/2,source_fps)"
                cmd.append(f"--vf=lavfi=[fps=fps='{rate}']")
        if ytdl:
            cmd.append(f"--script-opts=ytdl_hook-ytdl_path={ytdl}")
        input_conf = CONFIG_DIR / "mpv-input.conf"
        if input_conf.is_file():
            cmd.append(f"--input-conf={input_conf}")
        if os.path.isfile("/usr/bin/node"):
            cmd.append("--ytdl-raw-options=js-runtimes=node:/usr/bin/node")
        if item.start_seconds > 0.5:
            cmd.append(f"--start={item.start_seconds:.2f}")
        if self._muted:
            cmd.append("--mute=yes")
        if source:
            tracks, resolved, title = source
            token = uuid4().hex
            self.streams.session = (token, item, tracks, resolved)
            base = f"http://127.0.0.1:{PORT}/media/{token}/"
            cmd.extend(["--no-ytdl", "--force-media-title=" + (item.title or title or self._title)])
            if len(tracks) == 2:
                cmd.append("--audio-file=" + base + "1")
            cmd.append(base + "0")
        else:
            cmd.append(yt_url)

        LOG.info("Launching mpv for %s (start=%.1fs, max_h=%d)", item.video_id, item.start_seconds, item.max_height)
        self._proc = subprocess.Popen(
            cmd,
            env=self._display_env(),
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
        )
        self._mpv_stderr = StderrTail(self._proc.stderr) if self._proc.stderr is not None else None

    def _kill_mpv(self) -> None:
        self.streams.session = None
        self.streams.disk.active = None
        proc = self._proc
        self._proc = None
        if proc is not None and proc.poll() is None:
            try:
                self._ipc_command(["quit"], timeout=0.4)
            except Exception:
                pass
            try:
                proc.wait(timeout=1.5)
            except subprocess.TimeoutExpired:
                proc.terminate()
                try:
                    proc.wait(timeout=1.5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    try:
                        proc.wait(timeout=1.0)
                    except subprocess.TimeoutExpired:
                        LOG.warning("mpv did not exit after SIGKILL")
        if os.path.exists(IPC_SOCKET):
            try:
                os.unlink(IPC_SOCKET)
            except OSError:
                pass

    def play(self, item: QueueItem, *, show_player: bool = True) -> dict[str, Any]:
        with self._lock:
            self._generation += 1
            self._presentation_id = uuid4().hex if show_player else None
            gen = self._generation
            self._current = item
            self._title = item.title or f"Media · {item.video_id}"
            self._position = item.start_seconds
            self._duration = 0.0
            self._paused = False
            self._buffering = True
            self._error = None
            self._state = "loading"
            self._segments = []
            self._skipped_ranges.clear()
            self._last_sponsor_skip = None

            threading.Thread(target=self._wake_tv_and_audio, daemon=True).start()
            self._kill_mpv()
            self.streams.select(item)
            self.streams.disk.active = profile(item)
            threading.Thread(target=self._start_stream, args=(item, gen), daemon=True).start()
            save_history_entry(item.video_id, self._title, audio_only=item.audio_only)

        if item.sponsor_block:
            threading.Thread(
                target=self._load_sponsor_segments,
                args=(item.video_id, gen),
                daemon=True,
            ).start()
        return self.status()

    def _wake_tv_and_audio(self) -> None:
        woke_wol = send_wol_packet()
        woke_cec = wake_tv_via_cec()
        if woke_wol or woke_cec:
            time.sleep(3.0)
            ensure_hdmi_audio_if_available()

    def _load_sponsor_segments(self, video_id: str, gen: int) -> None:
        segs = fetch_sponsor_segments(video_id)
        with self._lock:
            if gen == self._generation:
                self._segments = segs
                LOG.info("Loaded %d SponsorBlock segments for %s", len(segs), video_id)

    def enqueue(self, item: QueueItem) -> dict[str, Any]:
        with self._lock:
            if not self._queue and (self._state == "idle" or self._current is None):
                return {**self.play(item), "enqueued": False}
            if len(self._queue) >= MAX_QUEUE:
                raise ValueError(t("api.queue_full"))
            self._queue.append(item)
            if len(self._queue) == 1:
                self.streams.prepare(item, "queue")
            return {**self.status(), "enqueued": True}

    def play_next(self) -> dict[str, Any]:
        with self._lock:
            if self._queue:
                next_item = self._queue.pop(0)
                return self.play(next_item, show_player=False)
            return self.stop()

    def set_paused(self, paused: bool) -> dict[str, Any]:
        with self._lock:
            if not self._is_mpv_alive():
                return self.status()
            self._ipc_command(["set_property", "pause", bool(paused)])
            self._paused = bool(paused)
            self._state = "paused" if self._paused else "playing"
            return self.status()

    def toggle_pause(self) -> dict[str, Any]:
        with self._lock:
            return self.set_paused(not self._paused)

    def seek(self, seconds: float | None = None, delta: float | None = None) -> dict[str, Any]:
        with self._lock:
            if not self._is_mpv_alive():
                return self.status()
            if seconds is not None and math.isfinite(seconds):
                target = max(0.0, float(seconds))
                self._ipc_command(["set_property", "time-pos", target])
                self._position = target
            elif delta is not None and math.isfinite(delta):
                self._ipc_command(["seek", float(delta), "relative"])
                self._position = max(0.0, self._position + float(delta))
            return self.status()

    def set_volume(self, volume: float | None = None, muted: bool | None = None) -> dict[str, Any]:
        with self._lock:
            if volume is not None and math.isfinite(volume):
                val = float(volume)
                if 0.0 <= val <= 1.0:
                    val *= 100.0
                self._volume = max(0.0, min(130.0, val))
                if self._is_mpv_alive():
                    self._ipc_command(["set_property", "volume", self._volume])
            if muted is not None:
                self._muted = bool(muted)
                if self._is_mpv_alive():
                    self._ipc_command(["set_property", "mute", self._muted])
            return self.status()

    def adjust_volume(self, delta_percent: float) -> dict[str, Any]:
        with self._lock:
            if not math.isfinite(delta_percent):
                return self.status()
            self._volume = max(0.0, min(130.0, self._volume + float(delta_percent)))
            if self._is_mpv_alive():
                self._ipc_command(["set_property", "volume", self._volume])
                self._ipc_command(["show-text", t("osd.volume", percent=int(round(self._volume))), 1200])
            return self.status()

    def toggle_mute(self) -> dict[str, Any]:
        with self._lock:
            return self.set_volume(muted=not self._muted)

    def set_speed(self, speed: float) -> dict[str, Any]:
        with self._lock:
            if not math.isfinite(speed):
                return self.status()
            self._speed = max(0.25, min(3.0, float(speed)))
            if self._is_mpv_alive():
                self._ipc_command(["set_property", "speed", self._speed])
            return self.status()

    def stop(self) -> dict[str, Any]:
        with self._lock:
            self._generation += 1
            self.streams.select(None)
            self._kill_mpv()
            self._current = None
            self._presentation_id = None
            self._title = ""
            self._position = 0.0
            self._duration = 0.0
            self._paused = False
            self._buffering = False
            self._segments = []
            self._skipped_ranges.clear()
            self._last_sponsor_skip = None
            self._error = None
            self._state = "idle"
            return self.status()

    def status(self) -> dict[str, Any]:
        with self._lock:
            return {
                "deviceName": DEVICE_NAME,
                "state": self._state,
                "videoID": self._current.video_id if self._current else None,
                "playbackID": self._generation,
                "presentationID": self._presentation_id,
                "title": self._title,
                "position": round(self._position, 2),
                "duration": round(self._duration, 2),
                "volume": round(self._volume / 100.0, 3),
                "volumePercent": round(self._volume, 1),
                "muted": self._muted,
                "speed": self._speed,
                "isPlaying": self._state == "playing",
                "isPaused": self._state == "paused",
                "isBuffering": self._buffering,
                "sponsorBlockEnabled": self._current.sponsor_block if self._current else True,
                "audioOnly": self._current.audio_only if self._current else False,
                "sponsorSegmentsCount": len(self._segments),
                "lastSponsorSkip": self._last_sponsor_skip,
                "queue": [q.to_dict() for q in self._queue],
                "error": self._error,
            }

    def _fallback_stream(self, session) -> None:
        with self._lock:
            if self.streams.session is not session:
                return
            item = self._current
            self._kill_mpv()
            if item is None:
                return
            try:
                self._spawn_mpv(replace(item, start_seconds=self._position))
            except Exception as exc:
                self._state = "error"
                self._error = str(exc)
                self._buffering = False

    def _monitor_loop(self) -> None:
        while not self._stop_event.is_set():
            time.sleep(0.45)
            try:
                self._monitor_tick()
            except Exception:
                # A failed tick must not end this thread: it drives auto-advance, SponsorBlock and the status.
                LOG.exception("Playback monitor tick failed")

    def _monitor_tick(self) -> None:
        with self._lock:
            proc = self._proc
            if proc is None:
                return
            rc = proc.poll()
            if rc is not None:
                tail = self._mpv_stderr
                self._mpv_stderr = None
                stderr_text = tail.text() if tail else ""
                self._proc = None
                if os.path.exists(IPC_SOCKET):
                    try:
                        os.unlink(IPC_SOCKET)
                    except OSError:
                        pass
                if self.streams.session and rc != MPV_USER_EXIT and (rc != 0 or self._state == "loading"):
                    self._fallback_stream(self.streams.session)
                    return
                self.streams.session = None
                self.streams.disk.active = None
                if rc not in (0, MPV_USER_EXIT) and self._state == "loading":
                    self._state = "error"
                    self._buffering = False
                    self._error = stderr_text.splitlines()[-1] if stderr_text else f"mpv exited ({rc})"
                    LOG.warning("mpv failed: %s", self._error)
                elif rc != MPV_USER_EXIT and self._queue:
                    next_item = self._queue.pop(0)
                    self.play(next_item, show_player=False)
                else:
                    self._current = None
                    self._presentation_id = None
                    self._title = ""
                    self._position = 0.0
                    self._duration = 0.0
                    self._paused = False
                    self._buffering = False
                    self._state = "idle"
                    self._error = None
                return

            if not os.path.exists(IPC_SOCKET):
                return

            pos = self._get_prop("time-pos")
            dur = self._get_prop("duration")
            paused = self._get_prop("pause")
            buffering = self._get_prop("paused-for-cache")
            vol = self._get_prop("volume")
            muted = self._get_prop("mute")
            speed = self._get_prop("speed")
            media_title = self._get_prop("media-title")

            if isinstance(pos, (int, float)):
                self._position = float(pos)
            if isinstance(dur, (int, float)) and dur > 0:
                self._duration = float(dur)
            if isinstance(paused, bool):
                self._paused = paused
            if isinstance(buffering, bool):
                self._buffering = buffering
            elif isinstance(pos, (int, float)) or self._duration > 0:
                self._buffering = False
            if isinstance(vol, (int, float)):
                self._volume = float(vol)
            if isinstance(muted, bool):
                self._muted = muted
            if isinstance(speed, (int, float)):
                self._speed = float(speed)
            if isinstance(media_title, str) and media_title and not media_title.startswith("watch?v="):
                if not self._current or not self._current.title:
                    if self._title != media_title:
                        self._title = media_title
                        if self._current:
                            save_history_entry(
                                self._current.video_id,
                                media_title,
                                self._duration,
                                audio_only=self._current.audio_only,
                            )

            if isinstance(pos, (int, float)) or self._duration > 0:
                self._state = "paused" if self._paused else "playing"

            if self._current and self._current.sponsor_block and not self._paused and self._segments:
                for seg in self._segments:
                    key = (seg.start, seg.end)
                    if key in self._skipped_ranges:
                        continue
                    if seg.start <= self._position < seg.end - 0.5:
                        self._skipped_ranges.add(key)
                        self._ipc_command(["set_property", "time-pos", seg.end])
                        self._ipc_command(
                            ["show-text", t("osd.sponsor_skipped", category=seg.category), 2500]
                        )
                        self._position = seg.end
                        self._last_sponsor_skip = {
                            "category": seg.category,
                            "from": round(seg.start, 1),
                            "to": round(seg.end, 1),
                            "at": time.time(),
                        }
                        LOG.info("Skipped SponsorBlock %s (%.1f -> %.1f)", seg.category, seg.start, seg.end)
                        break


def render_web_remote_html(lang: str | None = None) -> str:
    active_lang = lang or current_language()
    strings = {
        "nothingPlaying": t("web.nothing_playing", active_lang),
        "idle": t("web.idle", active_lang),
        "loading": t("web.loading", active_lang),
        "playing": t("web.playing", active_lang),
        "paused": t("web.paused", active_lang),
        "error": t("web.error", active_lang),
        "pause": f"⏸ {t('playback.pause', active_lang)}",
        "resume": f"▶ {t('playback.resume', active_lang)}",
        "muted": t("web.muted", active_lang),
        "tokenPrompt": t("web.token_prompt", active_lang),
        "tokenRequired": t("web.token_required", active_lang),
    }
    strings_json = json.dumps(strings, ensure_ascii=False)
    return f"""<!doctype html>
<html lang="{active_lang}">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover" />
<title>{t("brand", active_lang)}</title>
<style>
  :root {{ color-scheme: dark; --bg:#0d1117; --card:#161d27; --accent:#59e0c2; --txt:#f3f7fa; --muted:#9aa9bc; }}
  * {{ box-sizing: border-box; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; }}
  body {{ margin:0; background:var(--bg); color:var(--txt); padding:20px; max-width:560px; margin-inline:auto; }}
  h1 {{ font-size:22px; margin:0 0 4px; display:flex; align-items:center; gap:8px; }}
  .sub {{ color:var(--muted); font-size:13px; margin-bottom:18px; }}
  .card {{ background:var(--card); border:1px solid #243040; border-radius:16px; padding:16px; margin-bottom:14px; }}
  input[type=text] {{ width:100%; padding:12px 14px; border-radius:12px; border:1px solid #2c3a4d; background:#0f141c; color:var(--txt); font-size:15px; }}
  .row {{ display:flex; gap:8px; margin-top:10px; flex-wrap:wrap; }}
  button {{ flex:1; min-width:72px; padding:11px 14px; border-radius:12px; border:0; background:#233040; color:var(--txt); font-size:14px; font-weight:600; cursor:pointer; }}
  button.primary {{ background:#245247; color:#fff; }}
  button.danger {{ background:#3a1d24; color:#ff9aa9; }}
  button:active {{ opacity:.8; }}
  .title {{ font-weight:600; font-size:16px; margin-bottom:6px; line-height:1.3; }}
  .meta {{ color:var(--muted); font-size:13px; display:flex; justify-content:space-between; }}
  input[type=range] {{ width:100%; margin:10px 0; accent-color:var(--accent); }}
  .err {{ color:#ff9aa9; font-size:13px; margin-top:8px; }}
</style>
</head>
<body>
  <h1>📺 {t("brand", active_lang)}</h1>
  <div class="sub" id="device">{t("web.connecting", active_lang)}</div>

  <div class="card">
    <input id="url" type="text" placeholder="{t("web.url_placeholder", active_lang)}" />
    <div class="row">
      <button class="primary" onclick="playUrl(false)">{t("web.play_on_tv", active_lang)}</button>
      <button onclick="playUrl(true)">{t("web.add_queue", active_lang)}</button>
    </div>
    <div class="err" id="err"></div>
  </div>

  <div class="card">
    <div class="title" id="title">{t("web.nothing_playing", active_lang)}</div>
    <div class="meta"><span id="state">{t("web.idle", active_lang)}</span><span id="time">0:00 / 0:00</span></div>
    <input id="seek" type="range" min="0" max="100" value="0" onchange="seekTo(this.value)" />
    <div class="row">
      <button onclick="post('/seek',{{delta:-15}})">⏪ 15s</button>
      <button class="primary" id="toggleBtn" onclick="post('/toggle')">⏯ {t("web.play_pause", active_lang)}</button>
      <button onclick="post('/seek',{{delta:15}})">15s ⏩</button>
      <button class="danger" onclick="post('/stop')">⏹ {t("web.stop", active_lang)}</button>
    </div>
    <div class="meta" style="margin-top:12px"><span>{t("web.volume", active_lang)}</span><span id="volLbl">100%</span></div>
    <input id="vol" type="range" min="0" max="100" value="100" onchange="post('/volume',{{volume:this.value/100}})" />
  </div>

<script>
const L = {strings_json};
const fmt = s => {{ s = Math.max(0, Math.floor(s||0)); const h=Math.floor(s/3600), m=Math.floor((s%3600)/60), sec=s%60; return h?`${{h}}:${{String(m).padStart(2,'0')}}:${{String(sec).padStart(2,'0')}}`:`${{m}}:${{String(sec).padStart(2,'0')}}`; }};
const TOKEN_KEY = 'titubeTvToken';
let tokenAsked = false;
// Sends the receiver's access token when one was entered, and asks for it once if the receiver answers 401.
async function api(path, init={{}}, ask=false) {{
  for (let attempt = 0; ; attempt++) {{
    const headers = Object.assign({{}}, init.headers || {{}});
    const token = sessionStorage.getItem(TOKEN_KEY);
    if (token) headers['X-TiTube-Token'] = token;
    const r = await fetch(path, Object.assign({{}}, init, {{headers}}));
    if (r.status !== 401 || attempt > 0 || (tokenAsked && !ask)) {{
      if (r.status === 401) document.getElementById('err').textContent = L.tokenRequired;
      return r;
    }}
    tokenAsked = true;
    const entered = (window.prompt(L.tokenPrompt) || '').trim();
    if (!entered) {{ document.getElementById('err').textContent = L.tokenRequired; return r; }}
    sessionStorage.setItem(TOKEN_KEY, entered);
  }}
}}
async function post(path, body={{}}) {{
  const r = await api(path, {{method:'POST', headers:{{'Content-Type':'application/json'}}, body:JSON.stringify(body)}}, true);
  if (r.status === 401) return;
  const d = await r.json().catch(()=>({{}}));
  if (!r.ok) document.getElementById('err').textContent = d.error || L.error;
  else document.getElementById('err').textContent = '';
  if (d.state) render(d);
}}
async function playUrl(queue) {{
  const url = document.getElementById('url').value.trim();
  if (!url) return;
  await post(queue ? '/queue' : '/play', {{url}});
  document.getElementById('url').value = '';
}}
function seekTo(v) {{ post('/seek', {{seconds: Number(v)}}); }}
function render(s) {{
  document.getElementById('device').textContent = s.deviceName || 'TiTube TV';
  document.getElementById('title').textContent = s.title || L.nothingPlaying;
  document.getElementById('state').textContent = s.isBuffering ? L.loading : ({{idle:L.idle,loading:L.loading,playing:L.playing,paused:L.paused,error:L.error}}[s.state] || s.state);
  document.getElementById('time').textContent = `${{fmt(s.position)}} / ${{fmt(s.duration)}}`;
  const sk = document.getElementById('seek');
  sk.max = Math.max(1, Math.floor(s.duration || 0));
  if (document.activeElement !== sk) sk.value = Math.floor(s.position || 0);
  document.getElementById('toggleBtn').textContent = s.isPlaying ? L.pause : L.resume;
  const vol = Math.round((s.volume ?? 1) * 100);
  document.getElementById('volLbl').textContent = s.muted ? L.muted : `${{vol}}%`;
  const vr = document.getElementById('vol');
  if (document.activeElement !== vr) vr.value = vol;
  if (s.error) document.getElementById('err').textContent = s.error;
}}
async function poll() {{
  try {{ const r = await api('/status'); if (r.ok) render(await r.json()); }} catch {{}}
}}
poll();
setInterval(poll, 1200);
</script>
</body>
</html>
"""


def _host_name(value: str) -> str:
    """The name or address in a Host header, without its port."""
    text = value.strip().lower()
    if text.startswith("["):
        end = text.find("]")
        return text[1:end] if end > 0 else ""
    if text.count(":") == 1:
        text = text.split(":", 1)[0]
    return text.rstrip(".")


def is_trusted_host(value: str | None) -> bool:
    """Whether a request was addressed to this receiver rather than to a domain rebound to its address.

    A web page whose domain an attacker re-resolves to this receiver (DNS rebinding) runs as same-origin,
    but its browser still sends the attacker's domain as Host, so only names this receiver answers to pass.
    """
    if value is None or not value.strip():
        return True  # Only HTTP/1.0 clients omit Host; browsers always send it.
    host = _host_name(value)
    if not host:
        return False
    try:
        ipaddress.ip_address(host)
        return True
    except ValueError:
        pass
    own = socket.gethostname().lower().rstrip(".")
    return (
        host in ("localhost", own, own.split(".")[0])
        or host.endswith((".local", ".localhost"))
        or host in ALLOWED_HOSTS
    )


def is_allowed_origin(origin: str | None, host: str | None) -> bool:
    """Whether a browser request comes from the receiver's own web remote or the configured CORS origin.

    Native apps and command-line clients send no Origin; browsers send one on every cross-site POST.
    """
    if origin is None:
        return True
    origin = origin.strip()
    if CORS_ORIGIN and origin == CORS_ORIGIN:
        return True
    parsed = urllib.parse.urlparse(origin)
    return parsed.scheme in ("http", "https") and bool(host) and parsed.netloc.lower() == (host or "").strip().lower()


def is_json_content_type(value: str | None) -> bool:
    return (value or "").split(";", 1)[0].strip().lower() == "application/json"


def make_handler(controller: MpvController):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format: str, *args: Any) -> None:
            LOG.info("%s - %s", self.address_string(), format % args)

        def _is_loopback(self) -> bool:
            ip = (self.client_address[0] or "").strip()
            return ip in ("127.0.0.1", "::1", "::ffff:127.0.0.1")

        def _is_authorized(self) -> bool:
            if not API_TOKEN or self._is_loopback():
                return True
            header = self.headers.get("X-TiTube-Token", "").strip()
            if not header:
                auth = self.headers.get("Authorization", "").strip()
                if auth.lower().startswith("bearer "):
                    header = auth[7:].strip()
            return bool(header) and hmac.compare_digest(header, API_TOKEN)

        def _reject_untrusted(self, post: bool = False) -> bool:
            """Answers and returns True when a request may come from a hostile web page rather than a TiTube client."""
            host = self.headers.get("Host")
            if not is_trusted_host(host):
                LOG.warning("Refused request for unexpected host %r from %s", host, self.client_address[0])
                self.close_connection = True  # The body is never read, so the connection cannot carry another request.
                self._send_json(HTTPStatus.FORBIDDEN, {"error": t("api.forbidden")})
                return True
            if not post:
                return False
            if not is_allowed_origin(self.headers.get("Origin"), host):
                LOG.warning("Refused cross-site request from origin %r", self.headers.get("Origin"))
                self.close_connection = True
                self._send_json(HTTPStatus.FORBIDDEN, {"error": t("api.forbidden")})
                return True
            # A page can send a form or text/plain POST to any address without asking first; a JSON body needs a
            # CORS preflight that only TITUBE_TV_CORS_ORIGIN passes. Local scripts (hotkeys) may still post without a body.
            if not self._is_loopback() and not is_json_content_type(self.headers.get("Content-Type")):
                self.close_connection = True
                self._send_json(HTTPStatus.UNSUPPORTED_MEDIA_TYPE, {"error": t("api.json_required")})
                return True
            return False

        def _write_cors_headers(self) -> None:
            if CORS_ORIGIN:
                self.send_header("Access-Control-Allow-Origin", CORS_ORIGIN)
                self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization, X-TiTube-Token")
                self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")

        def _send_json(self, code: int, payload: dict[str, Any]) -> None:
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("X-Content-Type-Options", "nosniff")
            self._write_cors_headers()
            self.end_headers()
            self.wfile.write(body)

        def _send_html(self, html: str) -> None:
            body = html.encode("utf-8")
            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("X-Frame-Options", "DENY")
            self.end_headers()
            self.wfile.write(body)

        def _read_json(self) -> dict[str, Any]:
            try:
                length = int(self.headers.get("Content-Length", "0") or "0")
            except ValueError:
                return {}
            if length <= 0:
                return {}
            raw = self.rfile.read(min(length, MAX_BODY_BYTES))
            try:
                parsed = json.loads(raw.decode("utf-8"))
                return parsed if isinstance(parsed, dict) else {}
            except ValueError:
                return {}

        def do_OPTIONS(self) -> None:
            if self._reject_untrusted():
                return
            self.send_response(HTTPStatus.NO_CONTENT)
            self._write_cors_headers()
            self.send_header("Content-Length", "0")
            self.end_headers()

        def _media(self, head: bool = False) -> None:
            session = controller.streams.session
            parts = self.path.split("/")
            if (
                self.client_address[0] != "127.0.0.1"
                or not session
                or len(parts) != 4
                or parts[2] != session[0]
                or parts[3] not in ("0", "1")
                or int(parts[3]) >= len(session[2])
            ):
                self.send_error(404)
                return
            try:
                controller.streams.serve(self, session, int(parts[3]), head)
            except (ConnectionResetError, BrokenPipeError):
                self.close_connection = True
            except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
                LOG.warning("Media unavailable for %s (%s)", session[1].video_id, type(exc).__name__)
                self.close_connection = True
                controller._fallback_stream(session)

        def do_HEAD(self) -> None:
            if not is_trusted_host(self.headers.get("Host")):
                self.send_error(403)
                return
            if self.path.startswith("/media/"):
                self._media(head=True)
            else:
                self.send_error(404)

        def do_GET(self) -> None:
            if self._reject_untrusted():
                return
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path
            if path.startswith("/media/"):
                self._media()
                return
            if path == "/":
                self._send_html(render_web_remote_html())
                return
            if path in ("/health", "/info"):
                caps = ["play", "pause", "seek", "volume", "speed", "sponsorblock", "queue", "search", "history"]
                if find_cec_device():
                    caps.append("cec")
                if TV_WOL_MAC:
                    caps.append("wol")
                self._send_json(
                    HTTPStatus.OK,
                    {
                        "app": "TiTubeTV",
                        "version": __version__,
                        "name": DEVICE_NAME,
                        "hostname": socket.gethostname(),
                        "port": PORT,
                        "language": current_language(),
                        "cecAvailable": find_cec_device() is not None,
                        "wolAvailable": bool(TV_WOL_MAC),
                        "capabilities": caps,
                    },
                )
                return
            if not self._is_authorized():
                self._send_json(HTTPStatus.UNAUTHORIZED, {"error": t("api.unauthorized")})
                return
            if path == "/status":
                self._send_json(HTTPStatus.OK, controller.status())
            elif path == "/history":
                self._send_json(HTTPStatus.OK, {"items": load_history()})
            elif path == "/search":
                qs = urllib.parse.parse_qs(parsed.query)
                query = (qs.get("q") or [""])[0]
                mode = (qs.get("mode") or ["video"])[0]
                language = (qs.get("language") or [""])[0].strip()
                limit_raw = (qs.get("limit") or ["8"])[0]
                try:
                    limit = int(limit_raw)
                except ValueError:
                    limit = 8
                try:
                    items = search_youtube(query, mode=mode, limit=limit, language=language)
                except SearchUnavailable as exc:
                    self._send_json(HTTPStatus.BAD_GATEWAY, {"error": str(exc)})
                else:
                    self._send_json(HTTPStatus.OK, {"items": items})
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Not found"})

        def do_POST(self) -> None:
            if self._reject_untrusted(post=True):
                return
            if not self._is_authorized():
                self.close_connection = True
                self._send_json(HTTPStatus.UNAUTHORIZED, {"error": t("api.unauthorized")})
                return
            path = urllib.parse.urlparse(self.path).path
            body = self._read_json()

            if path == "/prepare" and not self._is_loopback():
                self.send_error(403)
                return
            if path in ("/play", "/queue", "/prepare"):
                extracted = extract_video_link(
                    video_id=body.get("videoID") or body.get("video_id"),
                    url=body.get("url") or body.get("sharedText"),
                )
                if not extracted:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": t("api.invalid_link")})
                    return
                vid, parsed_start = extracted
                start = float(body["startSeconds"]) if "startSeconds" in body and body["startSeconds"] is not None else parsed_start
                item = QueueItem(
                    video_id=vid,
                    title=str(body.get("title") or "")[:300],
                    start_seconds=max(0.0, start),
                    max_height=int(body.get("maxHeight") or DEFAULT_MAX_HEIGHT),
                    sponsor_block=bool(body.get("sponsorBlock", True)),
                    audio_only=body.get("audioOnly") is True,
                )
                if path == "/prepare":
                    controller.streams.prepare(item, "focus")
                    self._send_json(HTTPStatus.OK, {"ok": True})
                    return
                try:
                    result = controller.enqueue(item) if path == "/queue" else controller.play(item)
                except ValueError as exc:
                    self._send_json(HTTPStatus.TOO_MANY_REQUESTS, {"error": str(exc)})
                else:
                    self._send_json(HTTPStatus.OK, result)
            elif path == "/pause":
                self._send_json(HTTPStatus.OK, controller.set_paused(True))
            elif path == "/resume":
                self._send_json(HTTPStatus.OK, controller.set_paused(False))
            elif path == "/toggle":
                self._send_json(HTTPStatus.OK, controller.toggle_pause())
            elif path == "/stop":
                self._send_json(HTTPStatus.OK, controller.stop())
            elif path == "/next":
                self._send_json(HTTPStatus.OK, controller.play_next())
            elif path == "/seek":
                secs = body.get("seconds")
                delta = body.get("delta")
                self._send_json(
                    HTTPStatus.OK,
                    controller.seek(
                        seconds=float(secs) if secs is not None else None,
                        delta=float(delta) if delta is not None else None,
                    ),
                )
            elif path == "/volume":
                vol = body.get("volume")
                muted = body.get("muted")
                self._send_json(
                    HTTPStatus.OK,
                    controller.set_volume(
                        volume=float(vol) if vol is not None else None,
                        muted=bool(muted) if muted is not None else None,
                    ),
                )
            elif path == "/volume/delta":
                delta = float(body.get("delta", 5))
                self._send_json(HTTPStatus.OK, controller.adjust_volume(delta))
            elif path == "/mute/toggle":
                self._send_json(HTTPStatus.OK, controller.toggle_mute())
            elif path == "/speed":
                if "speed" not in body:
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": t("api.speed_required")})
                    return
                self._send_json(HTTPStatus.OK, controller.set_speed(float(body["speed"])))
            elif path == "/tv/on":
                # Prefer configured TV MAC if set to prevent arbitrary LAN Wake-on-LAN broadcasts.
                ok_wol = send_wol_packet(TV_WOL_MAC or body.get("mac"))
                ok_cec = wake_tv_via_cec()
                ok = ok_wol or ok_cec
                self._send_json(
                    HTTPStatus.OK if ok else HTTPStatus.SERVICE_UNAVAILABLE,
                    {"ok": ok, "wol": ok_wol, "cec": ok_cec},
                )
            elif path == "/tv/off":
                controller.stop()
                ok = standby_tv_via_cec()
                self._send_json(
                    HTTPStatus.OK if ok else HTTPStatus.SERVICE_UNAVAILABLE,
                    {"ok": ok, "cecAvailable": find_cec_device() is not None},
                )
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Not found"})

    return Handler


def main() -> None:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(message)s",
    )
    controller = MpvController()
    server = ThreadingHTTPServer((HOST, PORT), make_handler(controller))
    server.daemon_threads = True

    def handle_signal(signum: int, _frame: Any) -> None:
        LOG.info("Signal %d received, shutting down...", signum)
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    LOG.info("TiTube TV (%s) listening on http://%s:%d (DISPLAY=%s)", DEVICE_NAME, HOST, PORT, DISPLAY)
    try:
        server.serve_forever()
    finally:
        controller.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
