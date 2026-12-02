"""Visual styles shared by the GTK TV interface and loading overlay."""

TV_CSS = b"""
@define-color tv_background #0d1117;
@define-color tv_rail #131a23;
@define-color tv_surface #1b2531;
@define-color tv_text #f3f7fa;
@define-color tv_muted #acbacc;
@define-color tv_accent #59e0c2;

window.titube {
    background-color: @tv_background;
    color: @tv_text;
    font-family: Sans;
}
.titube .screen-overlay { background-color: @tv_background; }
.titube label { color: @tv_text; }
.titube .resize-grip {
    background-color: @tv_surface;
    border-top-left-radius: 6px;
}
.titube .resize-grip label {
    color: @tv_muted;
    font-size: 16px;
}
.titube .brand {
    color: @tv_accent;
    font-size: 25px;
    font-weight: 800;
}
.titube .rail { background-color: @tv_rail; }
.titube .screen-title {
    font-size: 36px;
    font-weight: 800;
}
.titube .muted { color: @tv_muted; }
.titube .hint {
    color: @tv_muted;
    font-size: 14px;
}
.titube .message {
    color: @tv_muted;
    font-size: 18px;
}
.titube .error { color: #ffb4aa; }
.titube button.tv-button,
.titube button.video-card,
.titube entry.search-entry {
    background-image: none;
    background-color: @tv_surface;
    color: @tv_text;
    border: 3px solid transparent;
    border-radius: 12px;
    box-shadow: none;
    outline-style: none;
    text-shadow: none;
    transition: none;
}
.titube button.tv-button {
    padding: 7px 13px;
    min-height: 29px;
    font-size: 16px;
    font-weight: 700;
}
.titube button.rail-button {
    background-color: transparent;
    padding: 9px 12px;
}
.titube button.active {
    background-color: #203934;
}
.titube button.active label { color: @tv_accent; }
.titube button.primary {
    background-color: #245247;
}
.titube button.tv-button:hover,
.titube button.video-card:hover { background-color: #273746; }
.titube button.tv-button:focus,
.titube button.video-card:focus,
.titube entry.search-entry:focus { border-color: @tv_accent; }
.titube entry.search-entry {
    padding: 7px 12px;
    font-size: 22px;
    min-height: 33px;
}
.titube button.video-card {
    padding: 0;
    border-radius: 8px;
}
.titube .thumbnail { background-color: #253344; }
.titube .thumbnail-icon { color: #6c8095; }
.titube .duration {
    background-color: #101820;
    border-radius: 5px;
    padding: 3px 6px;
    margin: 7px;
    font-size: 13px;
    font-weight: 700;
}
.titube .card-title {
    font-size: 17px;
    font-weight: 700;
}
.titube .card-channel {
    color: @tv_muted;
    font-size: 14px;
}
.titube scrollbar,
.titube scrollbar trough {
    background-color: @tv_background;
    border: none;
}
.titube scrollbar slider {
    background-color: #50637a;
    border-color: @tv_background;
}
popover.titube-menu { background-color: @tv_rail; }
.titube .playback-title {
    font-size: 26px;
    font-weight: 700;
}
.titube .playback-artwork {
    background-color: @tv_surface;
    color: @tv_accent;
}
.titube .video-preview { background-color: #090e15; }
.titube .playback-clock {
    color: @tv_muted;
    font-size: 19px;
}
.titube .queue-list { background-color: @tv_background; }
.titube .queue-list row {
    background-color: @tv_surface;
    border: 3px solid transparent;
    border-radius: 8px;
    margin-bottom: 5px;
    padding: 8px 12px;
    outline-style: none;
}
.titube .queue-list row:focus { border-color: @tv_accent; }
.titube .queue-title { font-size: 18px; }
.titube scale highlight,
.titube progressbar progress {
    background-image: none;
    background-color: @tv_accent;
}
.titube spinner { color: @tv_accent; }
.titube .loading-title {
    font-size: 32px;
    font-weight: 800;
}
"""
