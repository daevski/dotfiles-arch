#!/usr/bin/env python3
"""Settings window: wallpaper, fonts, colors, and audio devices."""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

SETTINGS_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SETTINGS_DIR))

try:
    import gi

    gi.require_version("Gtk", "3.0")
    gi.require_version("Gdk", "3.0")
    from gi.repository import Gdk, GdkPixbuf, GLib, Gtk, Pango
except (ImportError, ValueError, AttributeError):
    msg = "Install python-gobject: pacman -S --needed python-gobject"
    print(f"desktop-settings-gui: PyGObject is missing. {msg}", file=sys.stderr)
    subprocess.run(["notify-send", "Settings", msg], check=False)
    raise SystemExit(1)

import apply as settings

WALLPAPERS = Path.home() / "SynologyDrive" / "system" / "wallpapers"
PREVIEW_MAX = 1920

ACCENT_KEYS = ("purple", "cyan", "lime")
MORE_KEYS = (
    "bg-darkest",
    "bg-dark",
    "bg-medium",
    "surface",
    "border",
    "muted",
    "text",
    "text-secondary",
    "blue",
    "green",
    "yellow",
    "orange",
    "pink",
    "red",
    "teal",
)
COLOR_LABELS = {
    "purple": "Purple (Niri from, window name)",
    "cyan": "Cyan (Niri to, default underline)",
    "lime": "Lime (pkgs / kernel / config-sync)",
    "bg-darkest": "Background darkest",
    "bg-dark": "Background dark",
    "bg-medium": "Background medium",
    "surface": "Surface",
    "border": "Border",
    "muted": "Muted",
    "text": "Text",
    "text-secondary": "Text secondary",
    "blue": "Blue (Mako / Rofi)",
    "green": "Green",
    "yellow": "Yellow",
    "orange": "Orange",
    "pink": "Pink",
    "red": "Red",
    "teal": "Teal",
}


def hex_to_rgba(value: str) -> Gdk.RGBA:
    h = settings.norm_hex(value)[1:]
    color = Gdk.RGBA()
    color.red = int(h[0:2], 16) / 255
    color.green = int(h[2:4], 16) / 255
    color.blue = int(h[4:6], 16) / 255
    color.alpha = 1.0
    return color


def rgba_to_hex(color: Gdk.RGBA) -> str:
    r = max(0, min(255, round(color.red * 255)))
    g = max(0, min(255, round(color.green * 255)))
    b = max(0, min(255, round(color.blue * 255)))
    return f"#{r:02x}{g:02x}{b:02x}"


def _pactl_list(kind: str) -> list[tuple[str, str]]:
    """Return (description, name) pairs for Pulse sinks or sources."""
    try:
        text = subprocess.check_output(["pactl", "list", kind], text=True)
    except (OSError, subprocess.CalledProcessError):
        return []
    devices: list[tuple[str, str]] = []
    name = ""
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("Name:"):
            name = stripped.split(":", 1)[1].strip()
        elif stripped.startswith("Description:") and name:
            desc = stripped.split(":", 1)[1].strip()
            monitor = "monitor" in name.lower() or desc.lower().startswith(
                "monitor of"
            )
            if kind != "sources" or not monitor:
                devices.append((desc, name))
            name = ""
    return devices


def _pactl_default(kind: str) -> str:
    cmd = "get-default-sink" if kind == "sinks" else "get-default-source"
    try:
        return subprocess.check_output(["pactl", cmd], text=True).strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def _pactl_set_default(kind: str, name: str) -> None:
    if kind == "sinks":
        subprocess.run(["pactl", "set-default-sink", name], check=False)
        inputs = subprocess.check_output(
            ["pactl", "list", "short", "sink-inputs"], text=True
        )
        for line in inputs.splitlines():
            ident = line.split()[0] if line.split() else ""
            if ident:
                subprocess.run(
                    ["pactl", "move-sink-input", ident, name], check=False
                )
        return
    subprocess.run(["pactl", "set-default-source", name], check=False)
    outputs = subprocess.check_output(
        ["pactl", "list", "short", "source-outputs"], text=True
    )
    for line in outputs.splitlines():
        ident = line.split()[0] if line.split() else ""
        if ident:
            subprocess.run(
                ["pactl", "move-source-output", ident, name], check=False
            )


def _tab_box() -> Gtk.Box:
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
    box.set_border_width(16)
    return box


class SettingsWindow(Gtk.ApplicationWindow):
    def __init__(self, app: Gtk.Application):
        super().__init__(application=app, title="Settings")
        self.set_default_size(460, 620)
        self.cfg = settings.load()
        self.color_buttons: dict[str, Gtk.ColorButton] = {}
        self.font_buttons: dict[str, Gtk.FontButton] = {}
        self._wallpaper_pixbuf: GdkPixbuf.Pixbuf | None = None
        self._preview_key: tuple | None = None
        self._applied_appearance: tuple | None = None
        self._install_preview_css()

        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        root.set_border_width(8)
        self.add(root)

        self.notebook = Gtk.Notebook()
        self.notebook.append_page(self._wallpaper_tab(), Gtk.Label(label="Wallpaper"))
        self.notebook.append_page(self._fonts_tab(), Gtk.Label(label="Fonts"))
        self.notebook.append_page(self._colors_tab(), Gtk.Label(label="Colors"))
        self.notebook.append_page(self._audio_tab(), Gtk.Label(label="Audio"))
        root.pack_start(self.notebook, True, True, 0)

        buttons = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        buttons.set_halign(Gtk.Align.END)
        buttons.set_border_width(8)
        reset = Gtk.Button(label="Reset Neon Flow")
        reset.connect("clicked", self.on_reset)
        close_btn = Gtk.Button(label="Close")
        close_btn.connect("clicked", self.on_close)
        apply_btn = Gtk.Button(label="Apply")
        apply_btn.get_style_context().add_class("suggested-action")
        apply_btn.connect("clicked", self.on_apply)
        buttons.pack_start(reset, False, False, 0)
        buttons.pack_start(close_btn, False, False, 0)
        buttons.pack_start(apply_btn, False, False, 0)
        root.pack_start(buttons, False, False, 0)

        self._applied_appearance = self._appearance_snapshot()
        self.connect("delete-event", self.on_delete)
        self.connect("key-press-event", self.on_key_press)

    def _install_preview_css(self) -> None:
        css = Gtk.CssProvider()
        css.load_from_data(
            b"#settings-preview { background-color: #21262d; border: 1px solid #484f58; }"
        )
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(),
            css,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION,
        )

    def _wallpaper_tab(self) -> Gtk.Box:
        box = _tab_box()
        backdrop = Gtk.EventBox()
        backdrop.set_name("settings-preview")
        backdrop.set_hexpand(True)
        backdrop.set_vexpand(True)
        backdrop.connect("size-allocate", self._on_preview_allocate)
        self.preview = Gtk.Image()
        self.preview.set_halign(Gtk.Align.CENTER)
        self.preview.set_valign(Gtk.Align.CENTER)
        backdrop.add(self.preview)
        self.preview_backdrop = backdrop
        box.pack_start(backdrop, True, True, 0)
        self.wallpaper_label = Gtk.Label(xalign=0)
        self.wallpaper_label.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
        box.pack_start(self.wallpaper_label, False, False, 0)
        browse = Gtk.Button(label="Browse…")
        browse.connect("clicked", self.on_browse)
        box.pack_start(browse, False, False, 0)
        self._refresh_preview()
        return box

    def _fonts_tab(self) -> Gtk.Box:
        box = _tab_box()
        hint = Gtk.Label(
            label="Each app keeps its own family and size. The power icon stays Adwaita Mono at Waybar size + 5.",
            xalign=0,
        )
        hint.set_line_wrap(True)
        box.pack_start(hint, False, False, 0)

        for key, title in settings.FONT_TARGETS:
            row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            label = Gtk.Label(label=title, xalign=0)
            label.set_size_request(130, -1)
            button = Gtk.FontButton()
            button.set_show_style(False)
            family = settings.family_for(self.cfg, key)
            size = settings.size_for(self.cfg, key)
            button.set_font_name(f"{family} {size}")
            button.set_title(title)
            self.font_buttons[key] = button
            row.pack_start(label, False, False, 0)
            row.pack_start(button, True, True, 0)
            box.pack_start(row, False, False, 0)
        return box

    def _color_button_row(self, key: str) -> Gtk.Box:
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        label = Gtk.Label(label=COLOR_LABELS[key], xalign=0)
        button = Gtk.ColorButton()
        button.set_rgba(hex_to_rgba(self.cfg["palette"][key]))
        button.set_use_alpha(False)
        button.set_title(COLOR_LABELS[key])
        self.color_buttons[key] = button
        row.pack_start(label, True, True, 0)
        row.pack_start(button, False, False, 0)
        return row

    def _colors_tab(self) -> Gtk.Widget:
        box = _tab_box()
        for key in ACCENT_KEYS:
            box.pack_start(self._color_button_row(key), False, False, 0)

        expander = Gtk.Expander(label="More palette tokens")
        extra = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        extra.set_border_width(8)
        for key in MORE_KEYS:
            extra.pack_start(self._color_button_row(key), False, False, 0)
        expander.add(extra)
        box.pack_start(expander, False, False, 0)

        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scroll.add(box)
        return scroll

    def _audio_combo_row(self, title: str) -> tuple[Gtk.Box, Gtk.ComboBoxText]:
        row = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        label = Gtk.Label(label=title, xalign=0)
        combo = Gtk.ComboBoxText()
        combo.set_hexpand(True)
        row.pack_start(label, False, False, 0)
        row.pack_start(combo, False, False, 0)
        return row, combo

    def _audio_tab(self) -> Gtk.Box:
        box = _tab_box()
        hint = Gtk.Label(
            label="Pick the default output and input. Volume stays on the bar; changes apply immediately.",
            xalign=0,
        )
        hint.set_line_wrap(True)
        box.pack_start(hint, False, False, 0)

        out_row, self.output_combo = self._audio_combo_row("Output")
        in_row, self.input_combo = self._audio_combo_row("Input")
        box.pack_start(out_row, False, False, 0)
        box.pack_start(in_row, False, False, 0)

        refresh = Gtk.Button(label="Refresh devices")
        refresh.set_halign(Gtk.Align.START)
        refresh.connect("clicked", lambda _b: self._reload_audio_devices())
        box.pack_start(refresh, False, False, 0)

        self._audio_ready = False
        self.output_combo.connect("changed", self.on_output_changed)
        self.input_combo.connect("changed", self.on_input_changed)
        self._reload_audio_devices()
        return box

    def _reload_audio_devices(self) -> None:
        self._audio_ready = False
        self._fill_audio_combo(self.output_combo, "sinks")
        self._fill_audio_combo(self.input_combo, "sources")
        self._audio_ready = True

    def _fill_audio_combo(self, combo: Gtk.ComboBoxText, kind: str) -> None:
        combo.remove_all()
        default = _pactl_default(kind)
        active = 0
        for index, (desc, name) in enumerate(_pactl_list(kind)):
            combo.append(name, desc)
            if name == default:
                active = index
        if combo.get_model() and len(combo.get_model()) > 0:
            combo.set_active(active)

    def on_output_changed(self, combo: Gtk.ComboBoxText) -> None:
        ident = combo.get_active_id()
        if self._audio_ready and ident:
            _pactl_set_default("sinks", ident)

    def on_input_changed(self, combo: Gtk.ComboBoxText) -> None:
        ident = combo.get_active_id()
        if self._audio_ready and ident:
            _pactl_set_default("sources", ident)

    def _refresh_preview(self) -> None:
        path = Path(self.cfg["wallpaper"])
        self.wallpaper_label.set_text(str(path))
        self._preview_key = None
        if not path.is_file():
            self._wallpaper_pixbuf = None
            self.preview.clear()
            return
        try:
            pixbuf = GdkPixbuf.Pixbuf.new_from_file_at_scale(
                str(path), PREVIEW_MAX, PREVIEW_MAX, True
            )
        except GLib.Error:
            self._wallpaper_pixbuf = None
            self.preview.clear()
            return
        self._wallpaper_pixbuf = pixbuf
        alloc = self.preview_backdrop.get_allocation()
        if alloc.width > 32 and alloc.height > 32:
            self._scale_preview(alloc.width, alloc.height)

    def _on_preview_allocate(self, _widget: Gtk.Widget, allocation) -> None:
        if self._wallpaper_pixbuf is None:
            return
        width = allocation.width
        height = allocation.height
        key = (width, height, self.cfg["wallpaper"])
        if key == self._preview_key or width < 32 or height < 32:
            return
        self._preview_key = key
        self._scale_preview(width, height)

    def _scale_preview(self, width: int, height: int) -> None:
        pixbuf = self._wallpaper_pixbuf
        if pixbuf is None:
            return
        pad = 16
        area_w = max(1, width - pad)
        area_h = max(1, height - pad)
        scale = min(area_w / pixbuf.get_width(), area_h / pixbuf.get_height())
        dw = max(1, round(pixbuf.get_width() * scale))
        dh = max(1, round(pixbuf.get_height() * scale))
        self.preview.set_from_pixbuf(
            pixbuf.scale_simple(dw, dh, GdkPixbuf.InterpType.BILINEAR)
        )

    def _sync_font_buttons(self, cfg: dict) -> None:
        for key, button in self.font_buttons.items():
            button.set_font_name(
                f"{settings.family_for(cfg, key)} {settings.size_for(cfg, key)}"
            )

    def _appearance_snapshot(self) -> tuple:
        cfg = self._collect()
        families = tuple(sorted(cfg["fonts"]["family"].items()))
        sizes = tuple(sorted((k, int(v)) for k, v in cfg["fonts"]["size"].items()))
        palette = tuple(sorted(cfg["palette"].items()))
        return families, sizes, palette

    def _is_dirty(self) -> bool:
        return self._appearance_snapshot() != self._applied_appearance

    def _confirm_discard(self) -> bool:
        if not self._is_dirty():
            return True
        dialog = Gtk.MessageDialog(
            transient_for=self,
            flags=0,
            message_type=Gtk.MessageType.QUESTION,
            buttons=Gtk.ButtonsType.NONE,
            text="Close without applying font and color changes?",
        )
        dialog.format_secondary_text(
            "Wallpaper and audio already took effect. Fonts and colors on this window have not."
        )
        dialog.add_button("Keep editing", Gtk.ResponseType.CANCEL)
        dialog.add_button("Close without applying", Gtk.ResponseType.ACCEPT)
        response = dialog.run()
        dialog.destroy()
        return response == Gtk.ResponseType.ACCEPT

    def on_close(self, *_args) -> None:
        self.close()

    def on_delete(self, *_args) -> bool:
        return not self._confirm_discard()

    def on_key_press(self, _widget: Gtk.Widget, event: Gdk.EventKey) -> bool:
        if event.keyval == Gdk.KEY_Escape:
            self.close()
            return True
        return False

    def _collect(self) -> dict:
        cfg = settings.load()
        cfg["wallpaper"] = self.cfg["wallpaper"]
        for key, button in self.font_buttons.items():
            desc = Pango.FontDescription(button.get_font_name())
            family = desc.get_family() or settings.family_for(self.cfg, key)
            size = desc.get_size() / Pango.SCALE
            if size <= 0:
                size = settings.size_for(self.cfg, key)
            cfg["fonts"]["family"][key] = family
            cfg["fonts"]["size"][key] = int(round(size))
        cfg["fonts"]["size"]["waybar-power"] = cfg["fonts"]["size"]["waybar"] + 5
        for key, button in self.color_buttons.items():
            cfg["palette"][key] = rgba_to_hex(button.get_rgba())
        return cfg

    def _run_apply(self, cfg: dict, **kwargs) -> bool:
        try:
            settings.apply(cfg, **kwargs)
            self.cfg = cfg
            if kwargs.get("fonts") or kwargs.get("colors"):
                self._applied_appearance = self._appearance_snapshot()
            return True
        except settings.ApplyError as exc:
            dialog = Gtk.MessageDialog(
                transient_for=self,
                flags=0,
                message_type=Gtk.MessageType.ERROR,
                buttons=Gtk.ButtonsType.OK,
                text=str(exc),
            )
            dialog.run()
            dialog.destroy()
            return False

    def on_browse(self, _button: Gtk.Button) -> None:
        existing = getattr(self, "_wallpaper_dialog", None)
        if existing is not None:
            existing.present()
            return
        dialog = Gtk.FileChooserDialog(
            title="Wallpaper",
            action=Gtk.FileChooserAction.OPEN,
        )
        dialog.set_transient_for(self)
        dialog.set_modal(True)
        dialog.add_button("_Cancel", Gtk.ResponseType.CANCEL)
        dialog.add_button("_Select", Gtk.ResponseType.ACCEPT)
        dialog.set_default_response(Gtk.ResponseType.ACCEPT)
        current = Path(self.cfg["wallpaper"])
        if current.parent.is_dir():
            start = current.parent
        elif WALLPAPERS.is_dir():
            start = WALLPAPERS
        else:
            start = Path.home()
        dialog.set_current_folder(str(start))
        filt = Gtk.FileFilter()
        filt.set_name("Images")
        filt.add_mime_type("image/jpeg")
        filt.add_mime_type("image/png")
        filt.add_mime_type("image/webp")
        filt.add_pattern("*.jpg")
        filt.add_pattern("*.jpeg")
        filt.add_pattern("*.png")
        filt.add_pattern("*.webp")
        dialog.add_filter(filt)
        dialog.connect("response", self._on_wallpaper_response)
        self._wallpaper_dialog = dialog
        dialog.show_all()

    def _on_wallpaper_response(self, dialog: Gtk.Dialog, response: int) -> None:
        filename = dialog.get_filename() if response == Gtk.ResponseType.ACCEPT else None
        self._wallpaper_dialog = None
        dialog.hide()
        dialog.destroy()
        if response != Gtk.ResponseType.ACCEPT or not filename:
            return
        GLib.idle_add(self._apply_chosen_wallpaper, filename)

    def _apply_chosen_wallpaper(self, filename: str) -> bool:
        self.cfg["wallpaper"] = filename
        self._refresh_preview()
        cfg = self._collect()
        cfg["wallpaper"] = filename
        self._run_apply(cfg, wallpaper=True, fonts=False, colors=False)
        return False

    def on_apply(self, _button: Gtk.Button) -> None:
        self._run_apply(self._collect(), wallpaper=False, fonts=True, colors=True)
        self.present()

    def on_reset(self, _button: Gtk.Button) -> None:
        wallpaper = self.cfg["wallpaper"]
        cfg = settings.defaults(wallpaper)
        self.cfg = cfg
        self._sync_font_buttons(cfg)
        for key, button in self.color_buttons.items():
            button.set_rgba(hex_to_rgba(cfg["palette"][key]))
        self._run_apply(cfg, wallpaper=False, fonts=True, colors=True)
        self.present()


class SettingsApp(Gtk.Application):
    def __init__(self):
        super().__init__(application_id="dev.daevski.custom-settings")

    def do_activate(self):
        win = self.props.active_window
        if not win:
            win = SettingsWindow(self)
            win.show_all()
        win.present()


def main() -> int:
    return SettingsApp().run(sys.argv)


if __name__ == "__main__":
    raise SystemExit(main())
