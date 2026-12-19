import os
import sys
import unittest
from pathlib import Path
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
