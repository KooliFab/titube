import os
import sys
import time
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
os.environ.setdefault("TITUBE_TV_LANG", "en")

try:
    from titube_tv import home_ui as tv_home
except ModuleNotFoundError as exc:
    if exc.name != "gi":
        raise
    tv_home = None


@unittest.skipUnless(tv_home and tv_home.Gtk.init_check()[0], "GTK 3 and a graphical display are required")
class TVHomeTests(unittest.TestCase):
    def setUp(self):
        for method in ("poll_status", "load_recents", "request_thumbnail"):
            patcher = patch.object(tv_home.TiTubeTVHome, method, return_value=None)
            patcher.start()
            self.addCleanup(patcher.stop)
        patcher = patch.object(tv_home.Gtk, "main_quit")
        patcher.start()
        self.addCleanup(patcher.stop)
        self.window = tv_home.TiTubeTVHome()
        self.addCleanup(self.window.destroy)

    def test_window_mode_resizes_the_playing_video_and_f11_restores_fullscreen(self):
        screen = self.window.get_screen()
        if not screen.supports_net_wm_hint(tv_home.Gdk.Atom.intern("_NET_WM_STATE_FULLSCREEN", False)):
            self.skipTest("A fullscreen-capable X11 window manager is required")

        def wait_until(condition):
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline:
                while tv_home.Gtk.events_pending():
                    tv_home.Gtk.main_iteration_do(False)
                if condition():
                    return
                time.sleep(0.01)
            self.fail("Window manager did not reach the expected state")

        def is_fullscreen():
            return bool(self.window.get_window().get_state() & tv_home.Gdk.WindowState.FULLSCREEN)

        wait_until(is_fullscreen)
        self.assertEqual(self.window.window_mode_button.get_label(), "Window Mode")
        self.assertFalse(self.window.resize_grip.get_visible())
        self.window.window_mode_button.clicked()
        wait_until(lambda: not is_fullscreen())
        self.assertEqual(self.window.window_mode_button.get_label(), "Fullscreen")
        self.assertTrue(self.window.get_decorated())
        self.assertTrue(self.window.get_resizable())
        self.assertTrue(self.window.resize_grip.get_mapped())

        press = tv_home.Gdk.EventButton()
        press.button = tv_home.Gdk.BUTTON_PRIMARY
        press.x_root, press.y_root, press.time = 780, 480, 42
        with patch.object(self.window, "begin_resize_drag") as resize_drag:
            self.assertTrue(self.window.on_resize_press(self.window.resize_grip, press))
        resize_drag.assert_called_once_with(tv_home.Gdk.WindowEdge.SOUTH_EAST, 1, 780, 480, 42)

        self.window.apply_status({"state": "playing", "playbackID": 1})
        video = self.window.video
        xid = video.get_window().get_xid()
        for width, height in ((800, 500), (720, 440)):
            self.window.resize(width, height)
            wait_until(lambda: (video.get_allocated_width(), video.get_allocated_height()) == (width, height))

        event = tv_home.Gdk.EventKey()
        event.keyval = tv_home.Gdk.KEY_F11
        self.assertTrue(self.window.on_key_press(self.window, event))
        wait_until(is_fullscreen)
        self.assertFalse(self.window.resize_grip.get_visible())
        self.assertEqual(self.window.screens.get_visible_child_name(), "video")
        self.assertEqual(video.get_window().get_xid(), xid)

    def test_artwork_on_the_home_card_does_not_intercept_pointer_events(self):
        self.window.finish_recents([{"videoID": "aqz-KE-bpKQ", "title": "Big Buck Bunny", "duration": 634}])
        card = self.window.recents.cards[0]
        artwork = card.image.get_parent()
        for decoration in (card.thumb_icon, card.image, card.duration):
            self.assertTrue(artwork.get_overlay_pass_through(decoration))

    def test_idle_queue_stays_accessible_and_can_resume(self):
        queue = [{"title": "First Track"}, {"title": "Second Track"}]
        self.window.apply_status({"state": "playing", "playbackID": 1, "queue": queue})
        self.window.show_page("playback")
        self.assertEqual(self.window.next_button.get_label(), "Next")

        self.window.apply_status({"state": "idle", "playbackID": 2, "queue": queue})
        self.assertEqual(self.window.page, "playback")
        self.assertTrue(self.window.sections["playback"].get_visible())
        self.assertEqual(self.window.next_button.get_label(), "Resume Queue")
        self.assertEqual(
            [row.get_child().get_text() for row in self.window.queue_list.get_children()],
            ["1.  First Track", "2.  Second Track"],
        )
        self.window.next_button.grab_focus()
        self.window.move_focus(0, 1)
        self.assertEqual(self.window.get_focus(), self.window.queue_list.get_row_at_index(0))
        with patch.object(self.window, "run_action") as action:
            self.window.next_button.clicked()
        action.assert_called_once_with("/next")

        self.window.apply_status({"state": "idle", "playbackID": 2, "queue": []})
        self.assertFalse(self.window.sections["playback"].get_visible())
        self.assertEqual(self.window.page, "home")

    def test_return_keeps_playing_and_next_does_not_interrupt_browsing(self):
        self.window.apply_status({"state": "playing", "playbackID": 1})
        self.assertEqual(self.window.screens.get_visible_child_name(), "video")
        with patch.object(self.window, "run_action") as action:
            self.assertTrue(self.window.on_player_key("Escape"))
        action.assert_not_called()
        self.assertEqual(self.window.screens.get_visible_child_name(), "browse")
        self.assertEqual(self.window.page, "playback")
        self.window.show_page("search")
        self.window.apply_status({"state": "loading", "playbackID": 2})
        self.assertEqual(self.window.screens.get_visible_child_name(), "browse")
        self.assertEqual(self.window.page, "search")

    def test_remote_back_key_reaches_playback_controls_and_home(self):
        self.window.apply_status({"state": "playing", "playbackID": 1})
        event = tv_home.Gdk.EventKey()
        event.keyval = tv_home.Gdk.KEY_Back

        with patch.object(self.window, "run_action") as action:
            self.assertTrue(self.window.on_key_press(self.window, event))
            self.assertEqual(self.window.screens.get_visible_child_name(), "browse")
            self.assertEqual(self.window.page, "playback")
            self.assertTrue(self.window.on_key_press(self.window, event))
            self.assertEqual(self.window.page, "home")
        action.assert_not_called()

    def test_escape_from_home_reopens_the_controls_for_a_background_video(self):
        status = {"state": "playing", "playbackID": 1}
        self.window.apply_status(status)
        self.window.show_page("home")
        event = tv_home.Gdk.EventKey()
        event.keyval = tv_home.Gdk.KEY_Escape

        with patch.object(self.window, "run_action") as action:
            self.assertTrue(self.window.on_key_press(self.window, event))
        self.assertEqual(self.window.page, "playback")
        self.assertEqual(self.window.status, status)
        action.assert_not_called()

    def test_explicit_cast_reveals_video_even_if_a_receiver_restart_reuses_the_playback_id(self):
        first = {"state": "playing", "playbackID": 1, "presentationID": "first"}
        self.window.apply_status(first)
        self.window.show_page("search")
        self.window.apply_status(first)
        self.assertEqual(self.window.screens.get_visible_child_name(), "browse")
        self.assertTrue(self.window.video.get_mapped())
        self.assertTrue(self.window.screens.get_visible())

        loading = {"state": "loading", "playbackID": 1, "presentationID": "new-cast"}
        self.window.apply_status(loading)
        self.assertEqual(self.window.screens.get_visible_child_name(), "loading")
        self.assertTrue(self.window.video.get_mapped())
        self.window.apply_status({**loading, "state": "playing"})
        self.assertEqual(self.window.screens.get_visible_child_name(), "video")
        self.assertFalse(self.window.screens.get_visible())
        self.assertTrue(self.window.video.get_mapped())

    def test_paused_video_remains_in_the_preview_and_goes_fullscreen_without_a_restart(self):
        paused = {"state": "paused", "playbackID": 1, "presentationID": "cast"}
        self.window.apply_status(paused)
        self.window.on_player_key("Escape")
        while tv_home.Gtk.events_pending():
            tv_home.Gtk.main_iteration_do(False)

        self.assertIsNotNone(self.window.video_preview_rect)
        self.assertTrue(self.window.video.get_mapped())
        self.assertEqual(self.window.pause_button.get_label(), "Resume")
        self.window.video_button.clicked()
        while tv_home.Gtk.events_pending():
            tv_home.Gtk.main_iteration_do(False)
        self.assertEqual(self.window.screens.get_visible_child_name(), "video")
        self.assertIsNone(self.window.video_preview_rect)
        self.assertEqual(self.window.status, paused)

    def test_music_has_its_own_results_and_uses_the_audio_player(self):
        music = self.window.search_pages["music"]
        videos = self.window.search_pages["search"]
        item = {"videoID": "dQw4w9WgXcQ", "title": "Music"}
        self.window.sections["music"].clicked()
        self.assertEqual(self.window.page, "music")
        music.apply_search(0, "primary", [item])
        self.assertTrue(music.results.cards[0].item["audioOnly"])
        self.assertEqual(videos.results.cards, [])
        self.window.apply_status({"state": "playing", "playbackID": 1, "audioOnly": True, **item})
        self.assertEqual(self.window.screens.get_visible_child_name(), "browse")
        self.assertEqual(self.window.page, "playback")
        self.assertEqual(self.window.playback_heading.get_text(), "Now Listening")
        self.assertTrue(self.window.playback_artwork.get_visible())
        self.assertFalse(self.window.video_preview.get_visible())


if __name__ == "__main__":
    unittest.main()
