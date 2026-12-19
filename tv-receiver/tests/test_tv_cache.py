import io
import os
import sys
import tempfile
import threading
import time
import unittest
from collections import namedtuple
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from titube_tv.cache import BLOCK, DiskCache, Streams, profile


Usage = namedtuple("Usage", "total used free")


class CacheTests(unittest.TestCase):
    def setUp(self):
        usage = patch("titube_tv.cache.shutil.disk_usage", return_value=Usage(32 << 30, 1 << 30, 31 << 30))
        usage.start()
        self.addCleanup(usage.stop)
        self.item = SimpleNamespace(video_id="0123456789A", audio_only=False, max_height=1080, title="")
        self.key = profile(self.item)
        self.content = b"a" * BLOCK + b"end"
        self.track = {"id": "a" * 64, "size": len(self.content)}
        self.resolved = ([(self.track, "https://example.invalid/media", {})], time.time() + 60, "Title")
        self.resolver = Mock(return_value=self.resolved)
        with patch("titube_tv.cache.cache_mount", return_value=None):
            self.streams = Streams(self.resolver)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "cache"
        self.disk = self.streams.disk = DiskCache(self.root)
        self.disk.active = self.key
        self.addCleanup(self.stop_disk)

    def stop_disk(self):
        self.disk.closed.set()
        self.disk.worker.join(3)

    def read_range(self, header):
        handler = Mock(headers={"Range": header}, wfile=io.BytesIO())
        session = self.streams.session = ("token", self.item, [self.track], self.resolved)
        self.streams.serve(handler, session, 0)
        return handler.wfile.getvalue()

    def test_progressive_seek_restart_and_offline_replay(self):
        def origin(req, timeout):
            start, end = map(int, req.headers["Range"][6:].split("-"))
            response = io.BytesIO(self.content[start : end + 1])
            response.headers = {"Content-Range": f"bytes {start}-{end}/{len(self.content)}"}
            return response

        with patch("titube_tv.cache.urllib.request.urlopen", side_effect=origin) as fetch:
            self.assertEqual(self.read_range("bytes=-3"), b"end")
            self.wait_for(lambda: self.disk.manifest(self.key))
            self.assertFalse(self.disk.complete(self.key, [self.track]))
            self.assertEqual(self.read_range("bytes=3-5"), b"aaa")
            self.wait_for(lambda: self.disk.complete(self.key, [self.track]))
            self.assertEqual(fetch.call_count, 2)
        self.stop_disk()
        self.disk = self.streams.disk = DiskCache(self.root)
        self.resolver.reset_mock()
        self.streams.ready.clear()
        self.assertEqual(self.streams.open(self.item)[0], [self.track])
        self.assertEqual(self.read_range("bytes=0-"), self.content)
        self.resolver.assert_not_called()

    def wait_for(self, check):
        deadline = time.monotonic() + 3
        while not check():
            if time.monotonic() >= deadline:
                self.fail("Cache writer timed out")
            time.sleep(0.02)

    def test_prepare_and_click_share_extraction_and_expired_url_is_replaced(self):
        started, release = threading.Event(), threading.Event()

        def resolve(item, cancelled):
            started.set()
            release.wait(2)
            return self.resolved

        self.resolver.side_effect = resolve
        self.streams.prepare(self.item, "focus")
        self.assertTrue(started.wait(2))
        click = threading.Thread(target=self.streams.open, args=(self.item,))
        click.start()
        release.set()
        click.join(3)
        self.assertFalse(click.is_alive())
        self.resolver.assert_called_once()
        self.streams.ready[self.key] = ([], 0, "")
        self.assertEqual(self.streams.resolve(self.item), self.resolved)
        self.assertEqual(self.resolver.call_count, 2)

    def test_expiry_and_free_space_protect_current_media(self):
        self.stop_disk()
        self.root.mkdir(exist_ok=True)
        old = self.root / "abcdefghijk-720"
        old.mkdir()
        active = self.root / self.key
        active.mkdir()
        for folder in [old, active]:
            os.utime(folder, (0, 0))
        with patch("titube_tv.cache.shutil.disk_usage", return_value=Usage(9 << 30, 8 << 30, 1 << 30)):
            self.disk.maintain()
        self.assertFalse(old.exists())
        self.assertTrue(active.exists())
        self.assertLessEqual(self.disk.budget, 0)

    def test_server_refusal_refreshes_once(self):
        from urllib.error import HTTPError

        response = io.BytesIO(b"end")
        response.headers = {"Content-Range": f"bytes {BLOCK}-{BLOCK + 2}/{BLOCK + 3}"}
        with patch(
            "titube_tv.cache.urllib.request.urlopen",
            side_effect=[HTTPError("url", 403, "expired", {}, None), response],
        ):
            self.assertEqual(self.read_range("bytes=-3"), b"end")
        self.assertEqual(self.resolver.call_count, 2)


if __name__ == "__main__":
    unittest.main()
