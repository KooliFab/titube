import os
import sys
import unittest
from pathlib import Path
import subprocess
from subprocess import CompletedProcess
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from titube_tv import i18n, server


class EmbeddedPlaybackTests(unittest.TestCase):
    def setUp(self):
        with patch.object(server.threading.Thread, "start"):
            self.controller = server.MpvController()

    def test_player_uses_the_gtk_child_window_on_x11(self):
        item = server.QueueItem("aqz-KE-bpKQ")
        with (
            patch.object(self.controller, "_playback_window_id", return_value=12345),
            patch.object(self.controller, "_kill_mpv"),
            patch.object(server.os.path, "exists", return_value=False),
            patch.object(server, "ensure_hdmi_audio_if_available"),
            patch.object(server, "hdmi_device_without_sound_server", return_value="alsa/plughw:0,3"),
            patch.object(server.subprocess, "Popen") as launch,
        ):
            self.controller._spawn_mpv(item)

        command = launch.call_args.args[0]
        self.assertIn("--wid=12345", command)
        self.assertIn("--input-vo-keyboard=no", command)
        self.assertIn("--audio-device=alsa/plughw:0,3", command)
        self.assertIn(f"--hwdec={server.HWDEC_MODE}", command)
        self.assertNotIn("--fs", command)

    def test_player_falls_back_to_fullscreen_window_on_wayland(self):
        item = server.QueueItem("aqz-KE-bpKQ")
        with (
            patch.dict(os.environ, {"WAYLAND_DISPLAY": "wayland-0"}, clear=False),
            patch.object(self.controller, "_kill_mpv"),
            patch.object(server.os.path, "exists", return_value=False),
            patch.object(server, "ensure_hdmi_audio_if_available"),
            patch.object(server, "hdmi_device_without_sound_server", return_value=None),
            patch.object(server.subprocess, "Popen") as launch,
        ):
            self.controller._spawn_mpv(item)

        command = launch.call_args.args[0]
        self.assertIn("--fs", command)
        self.assertFalse(any(arg.startswith("--wid=") for arg in command))

    def test_cast_can_start_the_gtk_app(self):
        with (
            patch.dict(os.environ, {"WAYLAND_DISPLAY": ""}, clear=False),
            patch.object(server, "read_surface", side_effect=[None, 12345]),
            patch.object(server.subprocess, "Popen") as launch,
        ):
            self.assertEqual(self.controller._playback_window_id(), 12345)

        self.assertEqual(launch.call_args.args[0][1:3], ["-m", "titube_tv.home_ui"])
        self.assertTrue(launch.call_args.kwargs["start_new_session"])

    def test_music_uses_an_audio_stream_without_enabling_video(self):
        item = server.QueueItem("aqz-KE-bpKQ", audio_only=True)
        with (
            patch.object(self.controller, "_playback_window_id", return_value=12345),
            patch.object(self.controller, "_kill_mpv"),
            patch.object(server.os.path, "exists", return_value=False),
            patch.object(server, "ensure_hdmi_audio_if_available"),
            patch.object(server, "hdmi_device_without_sound_server", return_value=None),
            patch.object(server.subprocess, "Popen") as launch,
        ):
            self.controller._spawn_mpv(item)

        command = launch.call_args.args[0]
        self.assertIn("--no-video", command)
        self.assertIn("--ytdl-format=bestaudio[ext=m4a]/bestaudio/best", command)
        self.assertFalse(any(arg.startswith("--vf=") for arg in command))

    def spawn_command(self, item):
        with (
            patch.object(self.controller, "_playback_window_id", return_value=12345),
            patch.object(server.os.path, "exists", return_value=False),
            patch.object(server, "ensure_hdmi_audio_if_available"),
            patch.object(server, "hdmi_device_without_sound_server", return_value=None),
            patch.object(server.subprocess, "Popen") as launch,
        ):
            self.controller._spawn_mpv(item)
        return launch.call_args.args[0]

    def test_high_frame_rate_video_is_halved_and_the_limit_can_be_disabled(self):
        video = server.QueueItem("aqz-KE-bpKQ")
        with patch.object(server, "MAX_FPS", 30):
            command = self.spawn_command(video)
        self.assertIn("--vf=lavfi=[fps=fps='if(gt(source_fps,30),source_fps/2,source_fps)']", command)
        with patch.object(server, "MAX_FPS", 0):
            command = self.spawn_command(video)
        self.assertFalse(any(arg.startswith("--vf=") for arg in command))

    def test_stopping_preserves_the_queue_and_resuming_keeps_audio_mode(self):
        video = server.QueueItem("aqz-KE-bpKQ", sponsor_block=False)
        music = server.QueueItem("dQw4w9WgXcQ", "Music Track", sponsor_block=False, audio_only=True)
        with (
            patch.object(server.threading.Thread, "start"),
            patch.object(self.controller, "_spawn_mpv"),
            patch.object(self.controller, "_kill_mpv"),
            patch.object(server, "save_history_entry") as save_history,
        ):
            started = self.controller.play(video)
            self.assertFalse(started["audioOnly"])
            self.assertIsNotNone(started["presentationID"])
            enqueued = self.controller.enqueue(music)
            self.assertTrue(enqueued["enqueued"])
            self.assertEqual(enqueued["presentationID"], started["presentationID"])
            stopped = self.controller.stop()
            self.assertEqual(stopped["state"], "idle")
            self.assertEqual(stopped["queue"], [music.to_dict()])
            waiting = self.controller.enqueue(video)
            self.assertTrue(waiting["enqueued"])
            self.assertEqual(waiting["state"], "idle")
            resumed = self.controller.play_next()

        self.assertEqual(resumed["videoID"], music.video_id)
        self.assertTrue(resumed["audioOnly"])
        self.assertIsNone(resumed["presentationID"])
        self.assertEqual(resumed["queue"], [video.to_dict()])
        save_history.assert_called_with(music.video_id, "Music Track", audio_only=True)


class HDMIAudioTests(unittest.TestCase):
    def test_dummy_output_uses_the_connected_x86_hdmi_device(self):
        sinks = "60\tauto_null\tPipeWire\tfloat32le 2ch 48000Hz\tSUSPENDED\n"
        playback_devices = (
            "card 0: PCH [HDA Intel PCH], device 0: ALC283 Analog [ALC283 Analog]\n"
            "card 0: PCH [HDA Intel PCH], device 3: HDMI 0 [HDMI 0]\n"
            "card 0: PCH [HDA Intel PCH], device 7: HDMI 1 [LG SDQHD]\n"
        )
        with patch.object(
            server.subprocess,
            "run",
            side_effect=[
                CompletedProcess("pactl", 0, sinks),
                CompletedProcess("aplay", 0, playback_devices),
            ],
        ):
            self.assertEqual(server.hdmi_device_without_sound_server(), "alsa/plughw:0,7")

    def test_dummy_output_detects_raspberry_pi_vc4_hdmi(self):
        sinks = "60\tauto_null\tPipeWire\tfloat32le 2ch 48000Hz\tSUSPENDED\n"
        playback_devices = (
            "card 0: vc4hdmi0 [vc4-hdmi-0], device 0: MAI PCM i2s-hifi-0 [MAI PCM i2s-hifi-0]\n"
            "card 1: vc4hdmi1 [vc4-hdmi-1], device 0: MAI PCM i2s-hifi-0 [MAI PCM i2s-hifi-0]\n"
        )
        with patch.object(
            server.subprocess,
            "run",
            side_effect=[
                CompletedProcess("pactl", 0, sinks),
                CompletedProcess("aplay", 0, playback_devices),
            ],
        ):
            self.assertEqual(server.hdmi_device_without_sound_server(), "alsa/plughw:0,0")

    def test_a_real_output_keeps_the_sound_server(self):
        sinks = "42\talsa_output.pci-0000_00_1b.0.hdmi-stereo\tPipeWire\tfloat32le 2ch 48000Hz\tSUSPENDED\n"
        with patch.object(server.subprocess, "run", return_value=CompletedProcess("pactl", 0, sinks)) as run:
            self.assertIsNone(server.hdmi_device_without_sound_server())
        run.assert_called_once()


class LocalizationTests(unittest.TestCase):
    def test_defaults_to_english_and_supports_french(self):
        with patch.dict(os.environ, {"TITUBE_TV_LANG": "en"}, clear=False):
            self.assertEqual(i18n.current_language(), "en")
            self.assertEqual(i18n.t("nav.home"), "Home")
            self.assertIn("Play on TV", server.render_web_remote_html())

        with patch.dict(os.environ, {"TITUBE_TV_LANG": "fr_CA.UTF-8"}, clear=False):
            self.assertEqual(i18n.current_language(), "fr")
            self.assertEqual(i18n.t("nav.home"), "Accueil")
            self.assertIn("Lire sur la TV", server.render_web_remote_html())


if __name__ == "__main__":
    unittest.main()


class StderrTailTests(unittest.TestCase):
    def test_a_chatty_child_never_blocks_on_its_stderr_pipe(self):
        script = "import sys\nfor i in range(4000):\n    sys.stderr.write('warning %04d '.ljust(60, 'x') + '\\n')\nsys.stderr.write('last line\\n')"
        proc = subprocess.Popen([sys.executable, "-c", script], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        tail = server.StderrTail(proc.stderr, max_lines=3)
        self.assertEqual(proc.wait(timeout=10), 0)
        lines = tail.text(wait=5).splitlines()
        self.assertEqual(len(lines), 3)
        self.assertEqual(lines[-1], "last line")
        self.assertTrue(proc.stderr.closed)

    def test_a_failing_monitor_tick_does_not_stop_the_loop(self):
        with patch.object(server.threading.Thread, "start"):
            controller = server.MpvController()
        ticks = []

        def tick():
            ticks.append(1)
            if len(ticks) == 1:
                raise RuntimeError("boom")
            controller._stop_event.set()

        with patch.object(server.time, "sleep"), patch.object(controller, "_monitor_tick", side_effect=tick):
            with self.assertLogs(server.LOG, level="ERROR"):
                controller._monitor_loop()
        self.assertEqual(len(ticks), 2)


class WebRemoteTokenTests(unittest.TestCase):
    def test_web_remote_sends_the_access_token_on_every_request(self):
        html = server.render_web_remote_html("en")
        self.assertIn("X-TiTube-Token", html)
        self.assertNotIn("fetch('/status')", html)
        self.assertEqual(html.count("await fetch("), 1)
        self.assertIn(i18n.t("web.token_prompt", "fr"), server.render_web_remote_html("fr"))


class RequestOriginTests(unittest.TestCase):
    """Web pages must not drive the receiver: DNS rebinding, cross-site POSTs and form posts are refused."""

    def setUp(self):
        import http.client
        import threading

        self.http = http.client
        self.controller = unittest.mock.MagicMock()
        self.controller.stop.return_value = {"state": "idle"}
        self.controller.status.return_value = {"state": "idle"}
        handler = server.make_handler(self.controller)
        self.lan = False
        handler._is_loopback = lambda _self: not self.lan
        self.httpd = server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.port = self.httpd.server_address[1]
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()
        self.addCleanup(self.httpd.server_close)
        self.addCleanup(self.httpd.shutdown)

    def request(self, method, path, headers=None, body=None):
        conn = self.http.HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.putrequest(method, path, skip_host=True, skip_accept_encoding=True)
        for name, value in (headers or {}).items():
            conn.putheader(name, value)
        data = body.encode() if body is not None else b""
        conn.putheader("Content-Length", str(len(data)))
        conn.endheaders(data)
        response = conn.getresponse()
        response.read()
        conn.close()
        return response.status

    def test_host_names_the_receiver_answers_to(self):
        hostname = server.socket.gethostname()
        for host in ("192.168.1.50:8765", "[fe80::1]:8765", "127.0.0.1", "localhost:8765", "tv.local", hostname):
            self.assertTrue(server.is_trusted_host(host), host)
        for host in ("attacker.example:8765", "tv.local.attacker.example", "[bad"):
            self.assertFalse(server.is_trusted_host(host), host)
        with patch.object(server, "ALLOWED_HOSTS", frozenset({"tv.vpn.example"})):
            self.assertTrue(server.is_trusted_host("tv.vpn.example:8765"))

    def test_a_rebound_domain_cannot_read_or_drive_the_receiver(self):
        self.assertEqual(self.request("GET", "/status", {"Host": "attacker.example:8765"}), 403)
        self.assertEqual(self.request("POST", "/stop", {"Host": "attacker.example:8765"}), 403)
        self.controller.stop.assert_not_called()
        self.assertEqual(self.request("GET", "/status", {"Host": f"127.0.0.1:{self.port}"}), 200)

    def test_cross_site_posts_are_refused_even_on_the_receiver_itself(self):
        headers = {"Host": f"127.0.0.1:{self.port}", "Origin": "https://attacker.example"}
        self.assertEqual(self.request("POST", "/stop", headers), 403)
        self.controller.stop.assert_not_called()

    def test_lan_posts_need_a_json_body_but_local_hotkeys_do_not(self):
        self.lan = True
        host = {"Host": "tv.local:8765"}
        form = dict(host, **{"Content-Type": "text/plain"})
        self.assertEqual(self.request("POST", "/stop", form, '{"x":1}'), 415)
        self.assertEqual(self.request("POST", "/stop", host), 415)
        self.controller.stop.assert_not_called()
        web_remote = dict(host, **{"Content-Type": "application/json", "Origin": "http://tv.local:8765"})
        self.assertEqual(self.request("POST", "/stop", web_remote, "{}"), 200)
        app = dict(host, **{"Content-Type": "application/json; charset=utf-8"})
        self.assertEqual(self.request("POST", "/stop", app, "{}"), 200)
        self.lan = False
        self.assertEqual(self.request("POST", "/stop", {"Host": f"127.0.0.1:{self.port}"}), 200)
        self.assertEqual(self.controller.stop.call_count, 3)
