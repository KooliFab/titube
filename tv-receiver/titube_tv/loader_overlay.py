#!/usr/bin/env python3
"""Fullscreen GTK3 loading overlay shown while mpv and yt-dlp prepare playback."""

from __future__ import annotations

import signal
import sys

import gi

gi.require_version("Gdk", "3.0")
gi.require_version("Gtk", "3.0")
from gi.repository import Gdk, GLib, Gtk, Pango  # noqa: E402

from titube_tv.i18n import t
from titube_tv.style import TV_CSS


class LoadingView(Gtk.Box):
    def __init__(self, title: str, subtitle: str) -> None:
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=22)
        self.set_halign(Gtk.Align.CENTER)
        self.set_valign(Gtk.Align.CENTER)
        self.set_margin_start(64)
        self.set_margin_end(64)

        badge = Gtk.Label(label=t("brand"))
        badge.get_style_context().add_class("brand")
        self.pack_start(badge, False, False, 0)

        self.spinner = Gtk.Spinner()
        self.spinner.set_size_request(56, 56)
        self.spinner.set_halign(Gtk.Align.CENTER)
        self.pack_start(self.spinner, False, False, 8)

        self.title = Gtk.Label(label=title)
        self.title.get_style_context().add_class("loading-title")
        self.title.set_justify(Gtk.Justification.CENTER)
        self.title.set_line_wrap(True)
        self.title.set_max_width_chars(48)
        self.title.set_lines(2)
        self.title.set_ellipsize(Pango.EllipsizeMode.END)
        self.pack_start(self.title, False, False, 0)

        description = Gtk.Label(label=subtitle)
        description.get_style_context().add_class("message")
        self.pack_start(description, False, False, 0)

        self.connect("map", lambda *_: self.spinner.start())
        self.connect("unmap", lambda *_: self.spinner.stop())


def main() -> None:
    title = sys.argv[1].strip() if len(sys.argv) > 1 and sys.argv[1].strip() else t("loading.default_title")
    subtitle = sys.argv[2].strip() if len(sys.argv) > 2 and sys.argv[2].strip() else t("loading.default_subtitle")

    provider = Gtk.CssProvider()
    provider.load_from_data(TV_CSS)
    screen = Gdk.Screen.get_default()
    if screen is not None:
        Gtk.StyleContext.add_provider_for_screen(
            screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    win = Gtk.Window(type=Gtk.WindowType.TOPLEVEL)
    win.set_title(t("loading.window_title"))
    win.get_style_context().add_class("titube")
    win.set_decorated(False)
    win.fullscreen()
    win.add(LoadingView(title, subtitle))
    win.connect("destroy", Gtk.main_quit)

    for sig in (signal.SIGTERM, signal.SIGINT):
        GLib.unix_signal_add(GLib.PRIORITY_HIGH, sig, lambda: (win.destroy(), False)[1])

    win.show_all()
    Gtk.main()


if __name__ == "__main__":
    main()
