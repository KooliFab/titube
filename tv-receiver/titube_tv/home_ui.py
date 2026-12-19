#!/usr/bin/env python3
"""Fullscreen 10-foot GTK3 interface for TiTube TV."""

from __future__ import annotations

from collections import OrderedDict
from concurrent.futures import Future, ThreadPoolExecutor
import fcntl
import json
import os
import signal
import threading
from typing import Any, Callable
import urllib.parse
import urllib.request

import gi

gi.require_version("Gdk", "3.0")
gi.require_version("Gtk", "3.0")
try:
    gi.require_version("GdkX11", "3.0")
    from gi.repository import GdkX11  # noqa: E402
except ValueError:
    GdkX11 = None

from gi.repository import Gdk, GdkPixbuf, GLib, Gtk, Pango  # noqa: E402

from titube_tv.i18n import current_language, t
from titube_tv.loader_overlay import LoadingView
from titube_tv.style import TV_CSS
from titube_tv.surface import PID_FILE, SURFACE_FILE, publish_surface

API_BASE = os.environ.get("TITUBE_TV_API", "http://127.0.0.1:8765")
API_TOKEN = os.environ.get("TITUBE_TV_TOKEN", "").strip()
ACTIVE_STATES = {"loading", "playing", "paused"}
SEARCH_LIMIT = 12
THUMBNAIL_CACHE_SIZE = 60
CARD_GAP = 16
ARROW_KEYS = {
    "Left": (-1, 0),
    "Right": (1, 0),
    "Up": (0, -1),
    "Down": (0, 1),
}
BACK_KEYS = {"Escape", "Back", "XF86Back"}


def quick_searches() -> dict[str, tuple[tuple[str, str], ...]]:
    return {
        "music": (
            (t("quick.lofi"), "lofi hip hop radio beats to relax study"),
            (t("quick.jazz"), "relaxing jazz piano music"),
        ),
        "video": (
            (t("quick.fireplace"), "fireplace 4k crackling fire relaxing"),
            (t("quick.documentaries"), "nature documentary 4k"),
        ),
    }


def _api_headers(extra: dict[str, str] | None = None) -> dict[str, str]:
    headers = dict(extra or {})
    if API_TOKEN:
        headers["X-TiTube-Token"] = API_TOKEN
    return headers


def api_get(path: str, timeout: float = 3.0) -> dict[str, Any]:
    req = urllib.request.Request(API_BASE + path, headers=_api_headers())
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.load(resp)


def api_post(path: str, payload: dict[str, Any] | None = None) -> dict[str, Any]:
    req = urllib.request.Request(
        API_BASE + path,
        data=json.dumps(payload or {}).encode("utf-8"),
        headers=_api_headers({"Content-Type": "application/json"}),
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=12.0) as resp:
        return json.load(resp)


def fmt_duration(seconds: float) -> str:
    minutes, secs = divmod(max(0, int(seconds)), 60)
    hours, minutes = divmod(minutes, 60)
    return f"{hours}:{minutes:02d}:{secs:02d}" if hours else f"{minutes}:{secs:02d}"


def label(text: str, style: str = "", *, ellipsize: bool = False) -> Gtk.Label:
    widget = Gtk.Label(label=text, xalign=0)
    if style:
        widget.get_style_context().add_class(style)
    if ellipsize:
        widget.set_ellipsize(Pango.EllipsizeMode.END)
        widget.set_width_chars(1)
    return widget


def button(text: str, action: Callable[[], None], style: str = "") -> Gtk.Button:
    widget = Gtk.Button.new_with_label(text)
    widget.get_style_context().add_class("tv-button")
    if style:
        widget.get_style_context().add_class(style)
    widget.connect("clicked", lambda *_: action())
    return widget


def vertical(spacing: int = 0) -> Gtk.Box:
    return Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=spacing)


def horizontal(spacing: int = 10) -> Gtk.Box:
    return Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=spacing)


class VideoCard(Gtk.Button):
    def __init__(self, home: TiTubeTVHome, item: dict[str, Any]) -> None:
        super().__init__()
        self.home = home
        self.video_id = str(item["videoID"])
        self.item = item
        self.width = 220
        self.pixbuf: GdkPixbuf.Pixbuf | None = None
        self.thumbnail_task: Future[None] | None = None
        self.get_style_context().add_class("video-card")
        self.connect("clicked", lambda *_: home.play_item(self.item))
        self.connect("button-press-event", self.on_button_press)

        body = vertical()
        self.add(body)
        artwork = Gtk.Overlay()
        artwork.set_halign(Gtk.Align.CENTER)
        self.thumb_holder = Gtk.Box()
        self.thumb_holder.get_style_context().add_class("thumbnail")
        artwork.add(self.thumb_holder)
        self.thumb_icon = Gtk.Image.new_from_icon_name("video-x-generic-symbolic", Gtk.IconSize.DIALOG)
        self.thumb_icon.set_halign(Gtk.Align.CENTER)
        self.thumb_icon.set_valign(Gtk.Align.CENTER)
        self.thumb_icon.get_style_context().add_class("thumbnail-icon")
        self.image = Gtk.Image()
        self.image.set_halign(Gtk.Align.CENTER)
        self.image.set_valign(Gtk.Align.CENTER)
        self.duration = Gtk.Label()
        self.duration.get_style_context().add_class("duration")
        self.duration.set_no_show_all(True)
        self.duration.set_halign(Gtk.Align.END)
        self.duration.set_valign(Gtk.Align.END)
        for decoration in (self.thumb_icon, self.image, self.duration):
            artwork.add_overlay(decoration)
            artwork.set_overlay_pass_through(decoration, True)
        body.pack_start(artwork, False, False, 0)

        captions = vertical(2)
        captions.set_border_width(9)
        self.title = label("", "card-title", ellipsize=True)
        self.title.set_line_wrap(True)
        self.title.set_line_wrap_mode(Pango.WrapMode.WORD_CHAR)
        self.title.set_lines(2)
        self.title.set_size_request(-1, 46)
        self.title.set_yalign(0)
        captions.pack_start(self.title, False, False, 0)
        self.channel = label("", "card-channel", ellipsize=True)
        captions.pack_start(self.channel, False, False, 0)
        body.pack_start(captions, False, False, 0)
        self.update(item)
        self.set_thumbnail_size(self.width)

    def update(self, item: dict[str, Any]) -> None:
        self.item = item
        title = str(item.get("title") or self.video_id)
        self.title.set_text(title)
        self.get_accessible().set_name(title)
        self.channel.set_text(str(item.get("channel") or ""))
        duration = item.get("duration")
        shown = isinstance(duration, (int, float)) and 0 < duration < float("inf")
        self.duration.set_visible(shown)
        if shown:
            self.duration.set_text(fmt_duration(duration))

    def set_thumbnail_size(self, width: int) -> None:
        self.width = width
        self.thumb_holder.set_size_request(width, width * 9 // 16)
        if self.pixbuf is not None:
            self.set_pixbuf(self.pixbuf)

    def set_pixbuf(self, pixbuf: GdkPixbuf.Pixbuf) -> None:
        self.pixbuf = pixbuf
        height = self.width * 9 // 16
        width = self.width
        scale = min(width / pixbuf.get_width(), height / pixbuf.get_height())
        scaled = pixbuf.scale_simple(
            max(1, round(pixbuf.get_width() * scale)),
            max(1, round(pixbuf.get_height() * scale)),
            GdkPixbuf.InterpType.BILINEAR,
        )
        self.image.set_from_pixbuf(scaled)
        self.thumb_icon.set_no_show_all(True)
        self.thumb_icon.hide()

    def on_button_press(self, _widget: Gtk.Widget, event: Gdk.EventButton) -> bool:
        if event.button != 3:
            return False
        self.grab_focus()
        self.home.open_card_menu(self)
        return True


class VideoGrid(Gtk.ScrolledWindow):
    def __init__(self, home: TiTubeTVHome) -> None:
        super().__init__(hscrollbar_policy=Gtk.PolicyType.EXTERNAL, vscrollbar_policy=Gtk.PolicyType.AUTOMATIC)
        self.home = home
        self.set_overlay_scrolling(False)
        self.columns = 3
        self.thumbnail_width = 220
        self.layout_pending = False
        self.cards: list[VideoCard] = []
        self.grid = Gtk.Grid(column_spacing=CARD_GAP, row_spacing=CARD_GAP)
        self.grid.set_halign(Gtk.Align.START)
        self.grid.set_valign(Gtk.Align.START)
        self.grid.set_margin_start(3)
        self.grid.set_margin_top(4)
        self.grid.set_margin_bottom(8)
        self.add(self.grid)
        self.connect("size-allocate", self.schedule_layout)
        self.connect("map", self.schedule_layout)

    def schedule_layout(self, *_args: Any) -> None:
        if not self.layout_pending:
            self.layout_pending = True
            GLib.idle_add(self.update_layout)

    def update_layout(self) -> bool:
        self.layout_pending = False
        available_width = self.get_allocated_width()
        if not self.get_mapped() or available_width < 300:
            return False
        columns = 4 if available_width >= 1180 else 3
        width = min(390, max(100, (available_width - 26 - (columns - 1) * CARD_GAP) // columns - 6))
        if columns == self.columns and width == self.thumbnail_width:
            return False
        old_columns = self.columns
        self.columns, self.thumbnail_width = columns, width
        for card in self.cards:
            card.set_thumbnail_size(width)
        if old_columns != columns:
            self.reposition_cards()
        return False

    def reposition_cards(self) -> None:
        focused = self.home.get_focus()
        for index, card in enumerate(self.cards):
            self.grid.child_set_property(card, "left-attach", index % self.columns)
            self.grid.child_set_property(card, "top-attach", index // self.columns)
        if focused in self.cards:
            GLib.idle_add(self.scroll_to_card, focused)

    def set_items(self, items: list[dict[str, Any]]) -> None:
        previous = {card.video_id: card for card in self.cards}
        cards = []
        seen: set[str] = set()
        for item in items:
            if not isinstance(item, dict) or not item.get("videoID"):
                continue
            video_id = str(item["videoID"])
            if video_id in seen:
                continue
            seen.add(video_id)
            card = previous.pop(video_id, None)
            if card is None:
                card = VideoCard(self.home, item)
                card.set_thumbnail_size(self.thumbnail_width)
                index = len(cards)
                self.grid.attach(card, index % self.columns, index // self.columns, 1, 1)
                self.home.load_thumbnail(card)
                card.show_all()
            else:
                card.update(item)
            cards.append(card)

        for card in previous.values():
            if card.thumbnail_task is not None:
                card.thumbnail_task.cancel()
            self.grid.remove(card)
        self.cards = cards
        self.reposition_cards()

    def rows(self) -> list[list[Gtk.Widget]]:
        return [self.cards[i:i + self.columns] for i in range(0, len(self.cards), self.columns)]

    def scroll_to_card(self, card: VideoCard) -> bool:
        if card.get_parent() != self.grid or self.home.get_focus() != card:
            return False
        coords = card.translate_coordinates(self.grid, 0, 0)
        if coords:
            adjustment = self.get_vadjustment()
            top = coords[-1]
            bottom = top + card.get_allocated_height()
            adjustment.clamp_page(top, bottom)
        return False


class SearchPage(Gtk.Box):
    def __init__(self, home: TiTubeTVHome, name: str, mode: str, title: str, prompt: str) -> None:
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        self.home = home
        self.name = name
        self.mode = mode
        self.prompt = prompt
        self.search_generation = 0
        self.search_query = ""
        self.search_responses: dict[str, list[dict[str, Any]] | None] = {}
        self.search_tasks: list[Future[None]] = []

        self.pack_start(label(title, "screen-title"), False, False, 0)
        form = horizontal()
        self.entry = Gtk.Entry(placeholder_text=prompt)
        self.entry.set_width_chars(16)
        self.entry.get_style_context().add_class("search-entry")
        self.entry.connect("activate", lambda *_: self.trigger_search())
        form.pack_start(self.entry, True, True, 0)
        self.submit = button(t("search.submit"), self.trigger_search, "primary")
        form.pack_start(self.submit, False, False, 0)
        self.pack_start(form, False, False, 0)

        choices = horizontal(8)
        self.quick_buttons = []
        for btn_title, query in quick_searches()[mode]:
            control = button(btn_title, lambda q=query: self.quick_search(q))
            self.quick_buttons.append(control)
            choices.pack_start(control, False, False, 0)
        self.pack_start(choices, False, False, 0)

        state = horizontal()
        self.search_spinner = Gtk.Spinner()
        self.search_spinner.set_no_show_all(True)
        state.pack_start(self.search_spinner, False, False, 0)
        self.search_message = label("", "message", ellipsize=True)
        state.pack_start(self.search_message, True, True, 0)
        self.pack_start(state, False, False, 0)
        self.results = VideoGrid(home)
        self.pack_start(self.results, True, True, 0)

    def focus_rows(self) -> list[list[Gtk.Widget]]:
        return [[self.entry, self.submit], self.quick_buttons, *self.results.rows()]

    def quick_search(self, query: str) -> None:
        self.entry.set_text(query)
        self.trigger_search()

    def trigger_search(self) -> None:
        query = self.entry.get_text().strip()
        self.search_query = query
        self.search_generation += 1
        generation = self.search_generation
        for task in self.search_tasks:
            task.cancel()
        self.search_tasks = []
        self.search_responses = {}

        if self.home.page == self.name and isinstance(self.home.get_focus(), VideoCard):
            self.entry.grab_focus()
        self.home.page_focus.pop(self.name, None)
        self.results.set_items([])
        self.results.get_vadjustment().set_value(0)
        if not query:
            self.set_search_message(self.prompt)
            self.entry.grab_focus()
            return

        self.set_search_message(t("search.searching"), busy=True)
        lang = current_language()
        params = {"q": query, "mode": self.mode, "limit": str(SEARCH_LIMIT), "language": lang}
        path = "/search?" + urllib.parse.urlencode(params)
        self.search_tasks.append(self.home.search_executor.submit(self.fetch_search, generation, "primary", path))

    def fetch_search(self, generation: int, bucket: str, path: str) -> None:
        try:
            items = api_get(path, timeout=18.0).get("items", [])
        except (OSError, ValueError):
            items = None
        GLib.idle_add(self.apply_search, generation, bucket, items)

    def apply_search(self, generation: int, bucket: str, items: list[dict[str, Any]] | None) -> bool:
        if self.home.closed or generation != self.search_generation:
            return False
        self.search_responses[bucket] = items

        merged = {}
        for response_items in self.search_responses.values():
            for item in response_items or []:
                if isinstance(item, dict) and item.get("videoID"):
                    merged.setdefault(item["videoID"], {**item, "audioOnly": self.mode == "music"})

        had_cards = bool(self.results.cards)
        self.results.set_items(list(merged.values())[:SEARCH_LIMIT])
        focus = self.home.get_focus()
        search_controls = [self.entry, self.submit, *self.quick_buttons]
        if (
            self.home.page == self.name
            and not had_cards
            and self.results.cards
            and focus in search_controls
            and self.entry.get_text().strip() == self.search_query
        ):
            self.results.cards[0].grab_focus()

        if self.results.cards:
            count = len(self.results.cards)
            self.set_search_message(t("search.one_result") if count == 1 else t("search.many_results", count=count))
        elif items is None:
            self.set_search_message(t("search.unavailable"), error=True)
        else:
            self.set_search_message(t("search.empty"))
        return False

    def set_search_message(self, text: str, *, busy: bool = False, error: bool = False) -> None:
        self.search_message.set_text(text)
        context = self.search_message.get_style_context()
        if error:
            context.add_class("error")
        else:
            context.remove_class("error")
        self.search_spinner.set_visible(busy)
        if busy:
            self.search_spinner.start()
        else:
            self.search_spinner.stop()


class TiTubeTVHome(Gtk.Window):
    def __init__(self) -> None:
        super().__init__(title="TiTube TV Home")
        self.get_style_context().add_class("titube")
        self.set_default_size(960, 540)
        self.fullscreen()

        self.page = "home"
        self.prepare_timer = 0
        self.page_focus: dict[str, Gtk.Widget] = {}
        self.card_menu: Gtk.Popover | None = None
        self.menu_buttons: list[Gtk.Button] = []
        self.search_executor = ThreadPoolExecutor(max_workers=4)
        self.history_pending = False
        self.thumb_cache: OrderedDict[str, GdkPixbuf.Pixbuf] = OrderedDict()
        self.thumb_executor = ThreadPoolExecutor(max_workers=4)
        self.status: dict[str, Any] = {}
        self.poll_pending = False
        self.poll_failures = 0
        self.status_revision = 0
        self.play_pending = False
        self.next_pending = False
        self.play_return: tuple[str, Gtk.Widget | None] | None = None
        self.closed = False
        self.feedback_source = 0
        self.video_layout_source = 0
        self.video_preview_rect: tuple[int, int, int, int] | None = None
        self.video_bounds: tuple[int, int, int, int] | None = None

        self.connect("destroy", self.on_destroy)
        self.connect("delete-event", self.on_delete)
        self.connect("key-press-event", self.on_key_press)
        self.connect("set-focus", self.on_set_focus)

        root = horizontal(0)
        self.screens = Gtk.Stack(hhomogeneous=False, vhomogeneous=False)
        self.screens.get_style_context().add_class("screen-overlay")
        presentation = Gtk.Overlay()
        self.add(presentation)
        presentation.add(self.screens)

        self.video_layer = Gtk.Fixed()
        self.video = Gtk.DrawingArea()
        self.video_layer.put(self.video, -1, -1)
        presentation.add_overlay(self.video_layer)
        presentation.set_overlay_pass_through(self.video_layer, True)
        self.resize_grip = self.build_resize_grip()
        presentation.add_overlay(self.resize_grip)
        self.screens.add_named(root, "browse")
        self.loading = LoadingView(t("loading.video"), t("loading.default_subtitle"))
        self.screens.add_named(self.loading, "loading")
        self.screens.add_named(Gtk.Box(), "video")
        rail = self.build_rail()
        root.pack_start(rail, False, False, 0)

        main = vertical(7)
        main.set_margin_start(26)
        main.set_margin_end(26)
        main.set_margin_top(24)
        main.set_margin_bottom(14)
        root.pack_start(main, True, True, 0)

        self.stack = Gtk.Stack(hhomogeneous=False, vhomogeneous=False)
        main.pack_start(self.stack, True, True, 0)
        self.stack.add_named(self.build_home(), "home")
        self.search_pages = {
            "search": SearchPage(self, "search", "video", t("search.title"), t("search.prompt")),
            "music": SearchPage(self, "music", "music", t("search.music_title"), t("search.music_prompt")),
        }
        for name, page in self.search_pages.items():
            self.stack.add_named(page, name)
        self.stack.add_named(self.build_playback(), "playback")
        presentation.connect("size-allocate", self.resize_preview)
        self.connect("window-state-event", self.on_window_state)
        self.video_slot.connect("size-allocate", self.queue_video_layout)

        self.feedback = label("", "message", ellipsize=True)
        self.feedback.set_no_show_all(True)
        main.pack_start(self.feedback, False, False, 0)
        self.hint = label("", "hint", ellipsize=True)
        main.pack_start(self.hint, False, False, 0)

        self.show_all()
        self.update_window_mode(self.get_window().get_state())
        self.show_page("home")
        self.poll_status()
        self.status_source = GLib.timeout_add(750, self.poll_status)

    def build_rail(self) -> Gtk.Box:
        rail = vertical(8)
        rail.get_style_context().add_class("rail")
        rail.set_size_request(208, -1)
        rail.set_border_width(16)
        brand = label(t("brand"), "brand")
        brand.set_margin_start(8)
        brand.set_margin_top(12)
        brand.set_margin_bottom(28)
        rail.pack_start(brand, False, False, 0)

        self.sections = {
            "home": button(t("nav.home"), lambda: self.show_page("home"), "rail-button"),
            "search": button(t("nav.search"), lambda: self.show_page("search"), "rail-button"),
            "music": button(t("nav.music"), lambda: self.show_page("music"), "rail-button"),
            "playback": button(t("nav.now_playing"), lambda: self.show_page("playback"), "rail-button"),
        }
        self.sections["playback"].set_no_show_all(True)
        for control in self.sections.values():
            control.get_child().set_xalign(0)
            rail.pack_start(control, False, False, 0)
        rail.pack_start(Gtk.Box(), True, True, 0)

        wake = button(t("nav.wake_tv"), lambda: self.run_action("/tv/on", success=t("feedback.wake_sent")), "rail-button")
        self.window_mode_button = button(t("nav.window_mode"), self.toggle_window_mode, "rail-button")
        self.window_mode_button.set_tooltip_text(t("nav.window_mode_tooltip"))
        close = button(t("nav.quit"), self.close_window, "rail-button")
        for control in (wake, self.window_mode_button, close):
            control.get_child().set_xalign(0)
            rail.pack_start(control, False, False, 0)
        self.rail_buttons = [*self.sections.values(), wake, self.window_mode_button, close]
        return rail

    def toggle_window_mode(self) -> None:
        if self.get_window().get_state() & Gdk.WindowState.FULLSCREEN:
            self.unfullscreen()
        else:
            self.fullscreen()

    def on_window_state(self, _window: Gtk.Window, event: Gdk.EventWindowState) -> bool:
        self.update_window_mode(event.new_window_state)
        return False

    def update_window_mode(self, state: Gdk.WindowState) -> None:
        fullscreen = state & Gdk.WindowState.FULLSCREEN
        self.window_mode_button.set_label(t("nav.window_mode") if fullscreen else t("nav.fullscreen"))
        self.resize_grip.set_visible(not (state & (Gdk.WindowState.FULLSCREEN | Gdk.WindowState.MAXIMIZED)))

    def build_resize_grip(self) -> Gtk.EventBox:
        grip = Gtk.EventBox(halign=Gtk.Align.END, valign=Gtk.Align.END, above_child=True)
        grip.set_size_request(26, 26)
        grip.set_no_show_all(True)
        grip.get_style_context().add_class("resize-grip")
        grip.set_tooltip_text(t("resize.tooltip"))
        grip.get_accessible().set_name(t("resize.tooltip"))
        mark = Gtk.Label(label="◢")
        grip.add(mark)
        mark.show()
        grip.add_events(Gdk.EventMask.BUTTON_PRESS_MASK)
        grip.connect("button-press-event", self.on_resize_press)
        grip.connect("realize", self.set_resize_cursor)
        return grip

    def set_resize_cursor(self, grip: Gtk.EventBox) -> None:
        cursor = Gdk.Cursor.new_from_name(grip.get_display(), "se-resize")
        grip.get_window().set_cursor(cursor)

    def on_resize_press(self, _grip: Gtk.EventBox, event: Gdk.EventButton) -> bool:
        if event.button != Gdk.BUTTON_PRIMARY:
            return False
        self.begin_resize_drag(Gdk.WindowEdge.SOUTH_EAST, event.button, int(event.x_root), int(event.y_root), event.time)
        return True

    def build_home(self) -> Gtk.Box:
        page = vertical(12)
        page.pack_start(label(t("home.title"), "screen-title"), False, False, 0)
        self.home_message = label(t("home.loading"), "message", ellipsize=True)
        self.home_message.set_no_show_all(True)
        page.pack_start(self.home_message, False, False, 0)
        self.recents = VideoGrid(self)
        page.pack_start(self.recents, True, True, 0)
        return page

    def build_playback(self) -> Gtk.Box:
        page = vertical(12)
        self.playback_heading = label(t("playback.heading_video"), "screen-title")
        page.pack_start(self.playback_heading, False, False, 0)

        self.now_playing = horizontal(20)
        page.pack_start(self.now_playing, False, False, 0)
        details = vertical(10)
        details.set_valign(Gtk.Align.CENTER)
        self.now_playing.pack_start(details, True, True, 0)

        summary = horizontal(20)
        self.playback_artwork = Gtk.Image()
        self.playback_artwork.set_size_request(120, 120)
        self.playback_artwork.get_style_context().add_class("playback-artwork")
        self.playback_artwork.set_no_show_all(True)
        self.artwork_id: str | None = None
        self.artwork_task: Future[None] | None = None
        summary.pack_start(self.playback_artwork, False, False, 0)
        metadata = vertical(6)
        metadata.set_valign(Gtk.Align.CENTER)
        summary.pack_start(metadata, True, True, 0)
        details.pack_start(summary, False, False, 0)

        self.playback_title = label("", "playback-title", ellipsize=True)
        metadata.pack_start(self.playback_title, False, False, 0)
        self.playback_time = label("", "playback-clock")
        metadata.pack_start(self.playback_time, False, False, 0)
        self.playback_progress = Gtk.ProgressBar()
        self.playback_progress.set_no_show_all(True)
        metadata.pack_start(self.playback_progress, False, False, 0)

        controls = horizontal()
        self.pause_button = button(t("playback.pause"), lambda: self.run_action("/toggle"), "primary")
        self.player_buttons = [
            button(t("playback.seek_back"), lambda: self.run_action("/seek", {"delta": -15})),
            self.pause_button,
            button(t("playback.seek_forward"), lambda: self.run_action("/seek", {"delta": 15})),
        ]
        for control in self.player_buttons:
            controls.pack_start(control, False, False, 0)
        details.pack_start(controls, False, False, 0)

        options = horizontal()
        self.player_options = [
            button(t("playback.vol_down"), lambda: self.run_action("/volume/delta", {"delta": -10})),
            button(t("playback.vol_up"), lambda: self.run_action("/volume/delta", {"delta": 10})),
            button(t("playback.stop"), lambda: self.run_action("/stop")),
        ]
        for control in self.player_options:
            options.pack_start(control, False, False, 0)
        details.pack_start(options, False, False, 0)

        self.video_preview = vertical(6)
        self.video_slot = Gtk.Box()
        self.video_slot.get_style_context().add_class("video-preview")
        self.video_slot.set_size_request(240, 135)
        self.video_preview.pack_start(self.video_slot, False, False, 0)
        self.video_button = button(t("playback.expand_video"), self.show_video)
        self.video_preview.pack_start(self.video_button, False, False, 0)
        self.now_playing.pack_start(self.video_preview, False, False, 0)
        self.now_playing.show_all()
        self.now_playing.set_no_show_all(True)
        self.now_playing.hide()

        queue_header = horizontal()
        queue_header.pack_start(label(t("playback.up_next"), "playback-title"), True, True, 0)
        self.next_button = button(t("playback.next"), lambda: self.run_action("/next"), "primary")
        self.next_button.set_no_show_all(True)
        queue_header.pack_start(self.next_button, False, False, 0)
        page.pack_start(queue_header, False, False, 0)
        self.queue_empty = label(t("playback.queue_empty"), "message")
        page.pack_start(self.queue_empty, False, False, 0)

        self.queue_scroll = Gtk.ScrolledWindow()
        self.queue_scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.queue_list = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE, activate_on_single_click=False)
        self.queue_list.get_style_context().add_class("queue-list")
        self.queue_scroll.add(self.queue_list)
        self.queue_list.set_focus_vadjustment(self.queue_scroll.get_vadjustment())
        self.queue_scroll.show_all()
        self.queue_scroll.set_no_show_all(True)
        self.queue_scroll.hide()
        page.pack_start(self.queue_scroll, True, True, 0)
        self.queue_titles: list[str] = []
        return page

    def update_queue(self, queue: list[dict[str, Any]], active: bool) -> None:
        titles = [item.get("title") or item.get("videoID") or t("playback.default_video") for item in queue]
        if titles != self.queue_titles:
            focused = self.get_focus()
            focus_index = focused.get_index() if focused in self.queue_list.get_children() else None
            self.queue_titles = titles
            for row in self.queue_list.get_children():
                row.destroy()
            for index, title in enumerate(titles, start=1):
                row = Gtk.ListBoxRow(activatable=False, selectable=False, can_focus=True)
                row.add(label(f"{index}.  {title}", "queue-title", ellipsize=True))
                self.queue_list.add(row)
                row.show_all()
            if focus_index is not None and titles:
                self.queue_list.get_row_at_index(min(focus_index, len(titles) - 1)).grab_focus()
        self.queue_scroll.set_visible(bool(titles))
        self.queue_empty.set_visible(not titles)
        self.next_button.set_label(t("playback.next") if active else t("playback.resume_queue"))
        self.next_button.set_visible(bool(titles))
        self.sections["playback"].get_child().set_text(t("nav.now_playing") if active else t("nav.queue"))
        self.sections["playback"].set_visible(active or bool(titles))

    def focus_rows(self) -> list[list[Gtk.Widget]]:
        if self.page == "home":
            return self.recents.rows()
        if self.page in self.search_pages:
            return self.search_pages[self.page].focus_rows()
        rows = []
        if self.now_playing.get_visible():
            options = [*self.player_options, self.video_button] if self.video_preview.get_visible() else self.player_options
            rows = [self.player_buttons, options]
        if self.next_button.get_visible():
            rows.append([self.next_button])
            rows.extend([row] for row in self.queue_list.get_children())
        return rows

    def preferred_focus(self) -> Gtk.Widget:
        rows = self.focus_rows()
        previous = self.page_focus.get(self.page)
        if any(previous in row for row in rows):
            return previous
        return rows[0][0] if rows else self.sections[self.page]

    def show_page(self, page: str, focus: Gtk.Widget | None = None) -> None:
        if page == "playback" and not self.sections["playback"].get_visible():
            return
        self.page = page
        self.show_screen("browse")
        self.stack.set_visible_child_name(page)
        for name, control in self.sections.items():
            context = control.get_style_context()
            if name == page:
                context.add_class("active")
            else:
                context.remove_class("active")
        self.hint.set_text(
            {
                "home": t("hint.home"),
                "search": t("hint.search"),
                "music": t("hint.music"),
                "playback": t("hint.playback"),
            }[page]
        )
        target = focus if any(focus in row for row in self.focus_rows()) else self.preferred_focus()
        target.grab_focus()
        if page == "home":
            self.load_recents()

    def on_set_focus(self, _window: Gtk.Window, widget: Gtk.Widget | None) -> None:
        if self.prepare_timer:
            GLib.source_remove(self.prepare_timer)
            self.prepare_timer = 0
        if widget is None or not any(widget in row for row in self.focus_rows()):
            return
        self.page_focus[self.page] = widget
        if isinstance(widget, VideoCard):
            grid = self.recents if self.page == "home" else self.search_pages[self.page].results
            GLib.idle_add(grid.scroll_to_card, widget)
            self.prepare_timer = GLib.timeout_add(700, self.prepare_card, widget)

    def prepare_card(self, card: VideoCard) -> bool:
        self.prepare_timer = 0
        if self.get_focus() == card and self.is_active() and not self.play_pending:
            payload = {
                "videoID": card.video_id,
                "audioOnly": card.item.get("audioOnly") is True,
                "maxHeight": 1080,
            }

            def worker() -> None:
                try:
                    api_post("/prepare", payload)
                except (OSError, ValueError):
                    pass

            threading.Thread(target=worker, daemon=True).start()
        return False

    def on_key_press(self, _widget: Gtk.Widget, event: Gdk.EventKey) -> bool:
        key = Gdk.keyval_name(event.keyval) or ""
        if key == "F11":
            self.toggle_window_mode()
            return True
        if key == "XF86HomePage":
            self.on_home_key()
            return True
        if self.screens.get_visible_child_name() != "browse":
            return self.on_player_key(key.removeprefix("KP_"))
        focused = self.get_focus()
        if self.card_menu is not None:
            if key in BACK_KEYS:
                self.card_menu.popdown()
                return True
            if key in ("Up", "Down"):
                self.menu_buttons[key == "Down"].grab_focus()
                return True
            if key in ("Return", "KP_Enter") and focused in self.menu_buttons:
                focused.clicked()
                return True
            return False

        if key in BACK_KEYS:
            if self.page != "home":
                self.show_page("home")
            elif self.status.get("state") in ACTIVE_STATES:
                self.show_page("playback", self.pause_button)
            else:
                self.close_window()
            return True
        search_page = self.search_pages.get(self.page)
        if key == "slash" and (search_page is None or focused != search_page.entry):
            search_page = search_page or self.search_pages["search"]
            self.show_page(search_page.name, search_page.entry)
            return True
        if key in ("space", "Menu") and isinstance(focused, VideoCard):
            self.open_card_menu(focused)
            return True
        if key in ("Return", "KP_Enter") and isinstance(focused, Gtk.Button):
            focused.clicked()
            return True
        direction = ARROW_KEYS.get(key.removeprefix("KP_"))
        if direction is None:
            return False
        if search_page is not None and focused == search_page.entry and direction[0]:
            return False
        self.move_focus(*direction)
        return True

    def on_player_key(self, key: str) -> bool:
        if key in BACK_KEYS or key == "BackSpace":
            self.show_page("playback", self.pause_button)
        elif key in ("q", "Q", "XF86AudioStop"):
            self.run_action("/stop")
        elif key in ("space", "Return", "Enter"):
            self.run_action("/toggle")
        elif key in ("Left", "Right"):
            self.run_action("/seek", {"delta": -15 if key == "Left" else 15})
        elif key in ("Up", "Down"):
            self.run_action("/volume/delta", {"delta": 5 if key == "Up" else -5})
        elif key in ("m", "M"):
            self.run_action("/mute/toggle")
        else:
            return False
        return True

    def move_focus(self, dx: int, dy: int) -> None:
        focused = self.get_focus()
        rail = [control for control in self.rail_buttons if control.get_visible()]
        if focused in rail:
            if dx > 0:
                self.preferred_focus().grab_focus()
            elif dy:
                index = rail.index(focused) + dy
                rail[max(0, min(index, len(rail) - 1))].grab_focus()
            return

        rows = self.focus_rows()
        for index, row in enumerate(rows):
            if focused not in row:
                continue
            if dx:
                col = row.index(focused) + dx
                if col < 0:
                    self.sections[self.page].grab_focus()
                elif col < len(row):
                    row[col].grab_focus()
            else:
                next_row = index + dy
                if next_row < 0:
                    self.sections[self.page].grab_focus()
                elif next_row < len(rows):
                    center = self.widget_center_x(focused)
                    min(rows[next_row], key=lambda control: abs(self.widget_center_x(control) - center)).grab_focus()
            return
        self.preferred_focus().grab_focus()

    def widget_center_x(self, widget: Gtk.Widget) -> float:
        coords = widget.translate_coordinates(self, 0, 0)
        return (coords[-2] if coords else 0) + widget.get_allocated_width() / 2

    def open_card_menu(self, card: VideoCard) -> None:
        if self.card_menu is not None:
            return
        menu = Gtk.Popover.new(card)
        menu.get_style_context().add_class("titube")
        menu.get_style_context().add_class("titube-menu")
        panel = vertical(5)
        panel.set_border_width(8)
        for title, queue in ((t("menu.play"), False), (t("menu.add_queue"), True)):
            control = button(title, lambda add=queue: self.choose_card_action(card, add))
            self.menu_buttons.append(control)
            panel.pack_start(control, False, False, 0)
        menu.add(panel)
        menu.connect("closed", self.on_menu_closed, card)
        menu.connect("key-press-event", self.on_key_press)
        self.card_menu = menu
        panel.show_all()
        menu.popup()
        self.menu_buttons[0].grab_focus()

    def on_menu_closed(self, menu: Gtk.Popover, card: VideoCard) -> None:
        self.card_menu = None
        self.menu_buttons = []
        if card.get_mapped() and self.get_visible():
            card.grab_focus()
        menu.destroy()

    def choose_card_action(self, card: VideoCard, queue: bool) -> None:
        if self.card_menu is not None:
            self.card_menu.popdown()
        self.play_item(card.item, queue)

    def run_action(
        self, path: str, payload: dict[str, Any] | None = None, *, success: str = "", close: bool = False
    ) -> None:
        if path == "/next":
            if self.next_pending or not self.status.get("queue"):
                return
            self.next_pending = True

        def worker() -> None:
            try:
                status = api_post(path, payload)
            except (OSError, ValueError):
                status = None
            GLib.idle_add(self.finish_action, path, status, success, close)

        threading.Thread(target=worker, daemon=True).start()

    def finish_action(self, path: str, status: dict[str, Any] | None, success: str, close: bool) -> bool:
        if path == "/next":
            self.next_pending = False
        if self.closed:
            return False
        if status is None:
            self.show_feedback(t("feedback.action_unavailable"), True)
        else:
            if success:
                self.show_feedback(success)
            if close:
                self.destroy()
            elif "state" in status:
                self.status_revision += 1
                self.apply_status(status)
        return False

    def poll_status(self) -> bool:
        if self.poll_pending or self.closed:
            return not self.closed
        self.poll_pending = True
        revision = self.status_revision

        def worker() -> None:
            try:
                status = api_get("/status", timeout=2.0)
            except (OSError, ValueError):
                status = None
            GLib.idle_add(self.finish_poll, revision, status)

        threading.Thread(target=worker, daemon=True).start()
        return True

    def finish_poll(self, revision: int, status: dict[str, Any] | None) -> bool:
        self.poll_pending = False
        if self.closed or revision != self.status_revision:
            return False
        if status is None:
            self.poll_failures += 1
            if self.poll_failures == 3:
                self.apply_status({"state": "error"})
                self.show_feedback(t("feedback.receiver_unavailable"), True)
        else:
            self.poll_failures = 0
            self.apply_status(status)
        return False

    def apply_status(self, status: dict[str, Any], *, reveal_player: bool = False) -> None:
        if self.closed:
            return
        was_active = self.status.get("state") in ACTIVE_STATES
        new_playback = status.get("playbackID") != self.status.get("playbackID")
        presentation_id = status.get("presentationID")
        new_presentation = presentation_id is not None and presentation_id != self.status.get("presentationID")
        self.status = status
        state = status.get("state")
        active = state in ACTIVE_STATES
        audio = active and status.get("audioOnly") is True
        had_focus = self.get_focus() == self.sections["playback"]
        self.now_playing.set_visible(active)
        self.playback_heading.set_text(t("playback.heading_audio") if audio else t("playback.heading_video"))
        self.playback_artwork.set_visible(audio)
        self.video_preview.set_visible(active and not audio)
        self.update_playback_artwork(status.get("videoID") if audio else None)
        queue = status.get("queue") or []
        self.update_queue(queue, active)
        if active:
            title = status.get("title") or (t("playback.default_track") if audio else t("playback.default_video"))
            position = status.get("position") or 0
            duration = status.get("duration") or 0
            self.playback_title.set_text(title)
            self.playback_progress.set_visible(duration > 0)
            if duration > 0:
                self.playback_progress.set_fraction(max(0.0, min(1.0, position / duration)))
            clock = f"{fmt_duration(position)} / {fmt_duration(duration)}" if duration > 0 else fmt_duration(position)
            self.playback_time.set_text(t("playback.loading") if state == "loading" else clock)
            self.pause_button.set_label(t("playback.resume") if state == "paused" else t("playback.pause"))
            if self.play_return is None:
                self.play_return = (self.page, self.get_focus())
            fullscreen = self.screens.get_visible_child_name() != "browse"
            if reveal_player or new_presentation or not was_active or (new_playback and fullscreen):
                if self.card_menu is not None:
                    self.card_menu.popdown()
                self.clear_feedback()
                self.show_current_playback()
                self.present()
            elif fullscreen:
                self.show_current_playback()
        elif self.page == "playback" and queue and self.screens.get_visible_child_name() == "browse":
            self.play_return = None
        elif self.play_return is not None:
            self.restore_browsing(state == "error")
        elif self.page == "playback" or had_focus:
            self.show_page("home")
        if self.page == "playback" and self.screens.get_visible_child_name() == "browse":
            focus = self.get_focus()
            if focus not in self.rail_buttons and not any(focus in row for row in self.focus_rows()):
                self.preferred_focus().grab_focus()
        self.queue_video_layout()

    def show_current_playback(self) -> None:
        if self.status.get("audioOnly") is True:
            self.show_page("playback", self.pause_button)
        else:
            self.show_video()

    def show_screen(self, name: str) -> None:
        video = name == "video"
        self.screens.set_visible_child_name(name)
        self.screens.set_visible(not video)
        self.queue_video_layout()

    def resize_preview(self, _widget: Gtk.Widget, allocation: Gdk.Rectangle) -> None:
        compact = allocation.width < 900
        orientation = Gtk.Orientation.VERTICAL if compact else Gtk.Orientation.HORIZONTAL
        if self.now_playing.get_orientation() != orientation:
            self.now_playing.set_orientation(orientation)
            self.video_preview.set_halign(Gtk.Align.START if compact else Gtk.Align.FILL)
        width = max(180, min(368, allocation.width - 730))
        size = (width, width * 9 // 16)
        if self.video_slot.get_size_request() != size:
            self.video_slot.set_size_request(*size)
        self.queue_video_layout()

    def queue_video_layout(self, *_args: Any) -> None:
        if not self.closed and not self.video_layout_source:
            self.video_layout_source = GLib.idle_add(self.layout_video)

    def layout_video(self) -> bool:
        self.video_layout_source = 0
        screen = self.screens.get_visible_child_name()
        rect = None
        if (
            self.page == "playback"
            and screen == "browse"
            and self.video_slot.get_mapped()
            and self.status.get("state") in {"playing", "paused"}
        ):
            origin = self.video_slot.translate_coordinates(self.video_layer, 0, 0)
            if origin:
                rect = (*origin[-2:], self.video_slot.get_allocated_width(), self.video_slot.get_allocated_height())
        self.video_preview_rect = rect
        presentation = self.video_layer.get_parent()
        width, height = presentation.get_allocated_width(), presentation.get_allocated_height()
        bounds = rect or ((0, 0, width, height) if screen == "video" else (-width, -height, width, height))
        if bounds != self.video_bounds:
            self.video_bounds = bounds
            self.video_layer.move(self.video, *bounds[:2])
            self.video.set_size_request(*bounds[2:])
        return False

    def show_video(self) -> None:
        state = self.status.get("state")
        if state not in ACTIVE_STATES:
            return
        if state == "loading":
            self.loading.title.set_text(self.status.get("title") or t("loading.video"))
            self.show_screen("loading")
            self.set_focus(None)
        else:
            self.show_screen("video")
            self.set_focus(None)

    def load_recents(self) -> None:
        if self.history_pending:
            return
        self.history_pending = True
        if not self.recents.cards:
            self.home_message.set_text(t("home.loading"))
            self.home_message.show()

        def worker() -> None:
            try:
                items = api_get("/history").get("items", [])
            except (OSError, ValueError):
                items = None
            GLib.idle_add(self.finish_recents, items)

        threading.Thread(target=worker, daemon=True).start()

    def finish_recents(self, items: list[dict[str, Any]] | None) -> bool:
        self.history_pending = False
        if self.closed:
            return False
        if items is None:
            self.home_message.set_text(t("home.unavailable"))
            self.home_message.show()
            return False

        focused = self.get_focus()
        self.recents.set_items(items)
        self.home_message.set_text(t("home.empty"))
        self.home_message.set_visible(not self.recents.cards)
        if self.page == "home":
            if focused is None or (isinstance(focused, VideoCard) and focused not in self.recents.cards):
                self.preferred_focus().grab_focus()
        return False

    def load_thumbnail(self, card: VideoCard) -> None:
        def show(pixbuf: GdkPixbuf.Pixbuf) -> None:
            if card.get_parent() is not None:
                card.set_pixbuf(pixbuf)

        card.thumbnail_task = self.request_thumbnail(card.video_id, show, card.item.get("thumbnail"))

    def update_playback_artwork(self, video_id: str | None) -> None:
        if video_id == self.artwork_id:
            return
        self.artwork_id = video_id
        if self.artwork_task is not None:
            self.artwork_task.cancel()
            self.artwork_task = None
        self.playback_artwork.set_from_icon_name("audio-x-generic-symbolic", Gtk.IconSize.DIALOG)
        if not video_id:
            return

        def show(pixbuf: GdkPixbuf.Pixbuf) -> None:
            if self.artwork_id != video_id:
                return
            width, height = pixbuf.get_width(), pixbuf.get_height()
            side = min(width, height)
            square = pixbuf.new_subpixbuf((width - side) // 2, (height - side) // 2, side, side)
            self.playback_artwork.set_from_pixbuf(square.scale_simple(120, 120, GdkPixbuf.InterpType.BILINEAR))

        self.artwork_task = self.request_thumbnail(video_id, show)

    def request_thumbnail(
        self, video_id: str, show: Callable[[GdkPixbuf.Pixbuf], None], url: str | None = None
    ) -> Future[None] | None:
        if video_id in self.thumb_cache:
            self.thumb_cache.move_to_end(video_id)
            show(self.thumb_cache[video_id])
            return None
        url = url or f"https://i.ytimg.com/vi/{video_id}/mqdefault.jpg"

        def worker() -> None:
            try:
                req = urllib.request.Request(url, headers={"User-Agent": "TiTubeTV"})
                with urllib.request.urlopen(req, timeout=5.0) as resp:
                    data = resp.read(512 * 1024)
                loader = GdkPixbuf.PixbufLoader()
                loader.write(data)
                loader.close()
                pixbuf = loader.get_pixbuf()
                if pixbuf is not None:
                    GLib.idle_add(self.apply_thumbnail, video_id, pixbuf, show)
            except (OSError, ValueError, GLib.Error):
                pass

        return self.thumb_executor.submit(worker)

    def apply_thumbnail(
        self, video_id: str, pixbuf: GdkPixbuf.Pixbuf, show: Callable[[GdkPixbuf.Pixbuf], None]
    ) -> bool:
        if not self.closed:
            self.thumb_cache[video_id] = pixbuf
            self.thumb_cache.move_to_end(video_id)
            if len(self.thumb_cache) > THUMBNAIL_CACHE_SIZE:
                self.thumb_cache.popitem(last=False)
            show(pixbuf)
        return False

    def play_item(self, item: dict[str, Any], queue: bool = False) -> None:
        if self.play_pending:
            return
        self.play_pending = True
        page = self.page
        card = next(
            (
                widget
                for row in self.focus_rows()
                for widget in row
                if isinstance(widget, VideoCard) and widget.video_id == item["videoID"]
            ),
            None,
        )
        payload = {
            "videoID": item["videoID"],
            "title": item.get("title", ""),
            "startSeconds": 0,
            "maxHeight": 1080,
            "sponsorBlock": True,
            "audioOnly": item.get("audioOnly") is True,
        }
        if not queue:
            self.show_feedback(t("feedback.opening_track") if payload["audioOnly"] else t("feedback.opening_video"))

        def worker() -> None:
            try:
                status = api_post("/queue" if queue else "/play", payload)
            except (OSError, ValueError):
                status = None
            GLib.idle_add(self.finish_play, status, page, card, queue)

        threading.Thread(target=worker, daemon=True).start()

    def finish_play(
        self, status: dict[str, Any] | None, page: str, card: VideoCard | None, queue: bool
    ) -> bool:
        self.play_pending = False
        if self.closed:
            return False
        self.status_revision += 1
        if status is None or status.get("state") == "error" or status.get("error"):
            self.show_feedback(t("feedback.queue_failed") if queue else t("feedback.play_failed"), True)
            return False
        enqueued = queue and status.get("enqueued", True)
        if not enqueued and card is not None and status.get("state") in ACTIVE_STATES:
            self.play_return = (page, card)
        self.apply_status(status, reveal_player=not enqueued)
        if enqueued:
            self.show_feedback(t("feedback.queued"))
        elif status.get("state") not in ACTIVE_STATES:
            self.clear_feedback()
            self.load_recents()
        return False

    def restore_browsing(self, failed: bool) -> None:
        page, card = self.play_return
        self.play_return = None
        if page == "playback" and not self.sections["playback"].get_visible():
            page, card = "home", None
        self.show_page(page, card)
        if page != "home":
            self.load_recents()
        if failed:
            self.show_feedback(t("feedback.interrupted"), True)

    def on_home_key(self) -> bool:
        if self.closed:
            return False
        if self.status.get("state") in ACTIVE_STATES:
            if self.screens.get_visible_child_name() == "browse":
                self.show_current_playback()
            else:
                self.show_page("playback")
        else:
            self.destroy()
        return True

    def close_window(self) -> None:
        if self.status.get("state") in ACTIVE_STATES:
            self.run_action("/stop", close=True)
        else:
            self.destroy()

    def on_delete(self, *_args: Any) -> bool:
        self.close_window()
        return True

    def show_feedback(self, message: str, error: bool = False) -> bool:
        if self.closed:
            return False
        self.clear_feedback()
        self.feedback.set_text(message)
        context = self.feedback.get_style_context()
        if error:
            context.add_class("error")
        else:
            context.remove_class("error")
        self.feedback.show()
        self.feedback_source = GLib.timeout_add_seconds(5, self.expire_feedback)
        return False

    def expire_feedback(self) -> bool:
        self.feedback_source = 0
        self.feedback.hide()
        return False

    def clear_feedback(self) -> None:
        if self.feedback_source:
            GLib.source_remove(self.feedback_source)
        self.expire_feedback()

    def on_destroy(self, *_args: Any) -> None:
        self.closed = True
        GLib.source_remove(self.status_source)
        if self.video_layout_source:
            GLib.source_remove(self.video_layout_source)
        self.clear_feedback()
        self.search_executor.shutdown(wait=False, cancel_futures=True)
        self.thumb_executor.shutdown(wait=False, cancel_futures=True)
        Gtk.main_quit()


def _publish_x11_surface(window: Gdk.Window | None) -> None:
    if GdkX11 is None or window is None:
        return
    if isinstance(window, GdkX11.X11Window):
        publish_surface(window.get_xid())


def run_window() -> None:
    provider = Gtk.CssProvider()
    provider.load_from_data(TV_CSS)
    screen = Gdk.Screen.get_default()
    if screen is not None:
        Gtk.StyleContext.add_provider_for_screen(screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

    home = TiTubeTVHome()
    for sig in (signal.SIGTERM, signal.SIGINT):
        GLib.unix_signal_add(GLib.PRIORITY_HIGH, sig, lambda: (home.destroy(), False)[1])
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGUSR1, home.on_home_key)

    PID_FILE.parent.mkdir(parents=True, exist_ok=True)
    PID_FILE.write_text(str(os.getpid()), encoding="utf-8")
    try:
        _publish_x11_surface(home.video.get_window())
        Gtk.main()
    finally:
        SURFACE_FILE.unlink(missing_ok=True)
        PID_FILE.unlink(missing_ok=True)


def main() -> None:
    PID_FILE.parent.mkdir(parents=True, exist_ok=True)
    with PID_FILE.with_suffix(".lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        run_window()


if __name__ == "__main__":
    main()
