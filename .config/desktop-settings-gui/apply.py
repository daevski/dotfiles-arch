#!/usr/bin/env python3
"""Write session settings from ~/.config/desktop-settings-gui/settings.toml and reload."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tomllib
from pathlib import Path

SETTINGS_DIR = Path.home() / ".config" / "desktop-settings-gui"
SETTINGS_TOML = SETTINGS_DIR / "settings.toml"
WALLPAPER_FILE = SETTINGS_DIR / "wallpaper"

NIRI_CONFIG = Path.home() / ".config" / "niri" / "config.kdl"
WAYBAR_CSS = Path.home() / ".config" / "waybar" / "style.css"
ROFI_PALETTE = Path.home() / ".config" / "rofi" / "neon-flow.rasi"
MAKO_CONFIG = Path.home() / ".config" / "mako" / "config"
GTK3_INI = Path.home() / ".config" / "gtk-3.0" / "settings.ini"
GTK4_INI = Path.home() / ".config" / "gtk-4.0" / "settings.ini"
FONTCONFIG = Path.home() / ".config" / "fontconfig" / "fonts.conf"
ALACRITTY = Path.home() / ".config" / "alacritty" / "alacritty.toml"

FOCUS_RING_ALPHA = "b3"

PALETTE_KEYS = [
    "bg-darkest",
    "bg-dark",
    "bg-medium",
    "surface",
    "border",
    "muted",
    "text",
    "text-secondary",
    "purple",
    "cyan",
    "lime",
    "blue",
    "green",
    "yellow",
    "orange",
    "pink",
    "red",
    "teal",
]

FAMILY_KEYS = ["gtk", "waybar", "alacritty", "mako"]
SIZE_KEYS = ["gtk", "waybar", "waybar-power", "alacritty", "mako"]
FONT_TARGETS = [
    ("gtk", "GTK apps"),
    ("waybar", "Waybar"),
    ("alacritty", "Alacritty"),
    ("mako", "Notifications"),
]
OFFSET_KEYS = SIZE_KEYS  # old [fonts.offsets] migration

DEFAULT_WALLPAPER = (
    "/home/david/SynologyDrive/system/wallpapers/anime/"
    "digital-art-artwork-women-cityscape-wallpaper-59b0881d51fa2dfbf647a81ff071b6dd.jpg"
)

DEFAULT_PALETTE = {
    "bg-darkest": "#0d1117",
    "bg-dark": "#161b22",
    "bg-medium": "#21262d",
    "surface": "#30363d",
    "border": "#484f58",
    "muted": "#6e7681",
    "text": "#e6edf3",
    "text-secondary": "#7d8590",
    "purple": "#bc8cff",
    "cyan": "#80c8ff",
    "lime": "#c7ff7f",
    "blue": "#58a6ff",
    "green": "#7ee787",
    "yellow": "#f0e68c",
    "orange": "#ff9f68",
    "pink": "#ff6ec7",
    "red": "#ff7b72",
    "teal": "#56d4dd",
}

DEFAULT_FONTS = {
    "family": {
        "gtk": "Syne",
        "waybar": "Syne Mono",
        "alacritty": "Syne Mono",
        "mako": "Syne",
    },
    "size": {
        "gtk": 11,
        "waybar": 12,
        "waybar-power": 17,
        "alacritty": 11,
        "mako": 11,
    },
}

MANAGED_RE = re.compile(
    r"/\* settings-managed-start \*/.*?/\* settings-managed-end \*/",
    re.DOTALL,
)
MAKO_APPEARANCE_RE = re.compile(
    r"# settings-managed-start\n.*?# settings-managed-end\n",
    re.DOTALL,
)
MAKO_URGENCY_RE = re.compile(
    r"# settings-managed-urgency-start\n.*?# settings-managed-urgency-end\n",
    re.DOTALL,
)
NIRI_GRADIENT_RE = re.compile(
    r'^(\s*)active-gradient from="#[0-9A-Fa-f]+" to="#[0-9A-Fa-f]+" angle=45',
    re.MULTILINE,
)


class ApplyError(Exception):
    pass


def norm_hex(value: str) -> str:
    v = value.strip().lower()
    if not v.startswith("#"):
        v = "#" + v
    if len(v) == 4:
        v = "#" + "".join(c * 2 for c in v[1:])
    if len(v) < 7:
        raise ApplyError(f"invalid color {value!r}")
    return v[:7]


def family_for(cfg: dict, target: str) -> str:
    families = cfg["fonts"]["family"]
    if isinstance(families, str):
        if target == "alacritty":
            return "Syne Mono"
        return families
    return str(families.get(target) or families.get("gtk") or "Syne")


def size_for(cfg: dict, target: str) -> int:
    sizes = cfg["fonts"]["size"]
    if isinstance(sizes, dict):
        return max(6, int(sizes.get(target, 11)))
    base = int(sizes)
    offsets = cfg["fonts"].get("offsets") or {}
    return max(6, base + int(offsets.get(target, 0)))


def toml_str(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def dumps(cfg: dict) -> str:
    fonts = cfg["fonts"]
    palette = cfg["palette"]
    lines = [
        "# Settings source of truth. The GUI and apply.py write program configs from this file.",
        "",
        f"wallpaper = {toml_str(cfg['wallpaper'])}",
        "",
        "[fonts.family]",
    ]
    for key in FAMILY_KEYS:
        lines.append(f"{key} = {toml_str(family_for(cfg, key))}")
    lines += ["", "[fonts.size]"]
    for key in SIZE_KEYS:
        lines.append(f"{key} = {size_for(cfg, key)}")
    lines += ["", "[palette]"]
    for key in PALETTE_KEYS:
        lines.append(f"{key} = {toml_str(norm_hex(palette[key]))}")
    lines.append("")
    return "\n".join(lines)


def defaults(wallpaper: str | None = None) -> dict:
    return {
        "wallpaper": wallpaper or DEFAULT_WALLPAPER,
        "fonts": {
            "family": dict(DEFAULT_FONTS["family"]),
            "size": dict(DEFAULT_FONTS["size"]),
        },
        "palette": dict(DEFAULT_PALETTE),
    }


def _normalize_fonts(fonts: dict) -> dict:
    result = defaults()["fonts"]
    fam = fonts.get("family")
    if isinstance(fam, dict):
        for key in FAMILY_KEYS:
            if key in fam and str(fam[key]).strip():
                result["family"][key] = str(fam[key])
    elif isinstance(fam, str) and fam.strip():
        for key in FAMILY_KEYS:
            result["family"][key] = fam
        result["family"]["alacritty"] = "Syne Mono"
    sizes = fonts.get("size")
    offsets = fonts.get("offsets") or {}
    if isinstance(sizes, dict):
        for key in SIZE_KEYS:
            if key in sizes:
                result["size"][key] = max(6, int(sizes[key]))
    elif sizes is not None:
        base = int(sizes)
        for key in SIZE_KEYS:
            result["size"][key] = max(6, base + int(offsets.get(key, 0)))
    return result


def load() -> dict:
    if not SETTINGS_TOML.exists():
        return defaults()
    data = tomllib.loads(SETTINGS_TOML.read_text())
    cfg = defaults(data.get("wallpaper"))
    cfg["fonts"] = _normalize_fonts(data.get("fonts") or {})
    palette = data.get("palette") or {}
    for key in PALETTE_KEYS:
        if key in palette:
            cfg["palette"][key] = norm_hex(str(palette[key]))
    return cfg


def save(cfg: dict) -> None:
    SETTINGS_DIR.mkdir(parents=True, exist_ok=True)
    SETTINGS_TOML.write_text(dumps(cfg))
    WALLPAPER_FILE.write_text(cfg["wallpaper"].rstrip() + "\n")


def _replace_ini_key(path: Path, key: str, value: str, section: str = "[Settings]") -> None:
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"{section}\n{key}={value}\n")
        return
    text = path.read_text()
    pattern = re.compile(rf"^{re.escape(key)}=.*$", re.MULTILINE)
    if pattern.search(text):
        path.write_text(pattern.sub(f"{key}={value}", text, count=1))
        return
    if section in text:
        path.write_text(text.replace(section, f"{section}\n{key}={value}", 1))
    else:
        path.write_text(text + f"\n{section}\n{key}={value}\n")


def apply_wallpaper(cfg: dict) -> None:
    path = Path(cfg["wallpaper"])
    if not path.is_file():
        raise ApplyError(f"wallpaper not found: {path}")
    WALLPAPER_FILE.write_text(str(path) + "\n")
    script = SETTINGS_DIR / "wallpaper.sh"
    # wallpaper.sh execs swaybg and is meant to stay running for niri
    # startup. Do not wait here or the Settings GUI freezes.
    subprocess.Popen(
        [str(script)],
        start_new_session=True,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def apply_gtk(cfg: dict) -> None:
    value = f"{family_for(cfg, 'gtk')} {size_for(cfg, 'gtk')}"
    _replace_ini_key(GTK3_INI, "gtk-font-name", value)
    _replace_ini_key(GTK4_INI, "gtk-font-name", value)


def apply_fontconfig(cfg: dict) -> None:
    if not FONTCONFIG.exists():
        raise ApplyError(f"missing {FONTCONFIG}")
    family = family_for(cfg, "gtk")
    text, n = re.subn(
        r"(<family>sans-serif</family>\s*<prefer><family>)[^<]+(</family></prefer>)",
        rf"\g<1>{family}\2",
        FONTCONFIG.read_text(),
        count=1,
    )
    if n != 1:
        raise ApplyError("could not update fontconfig sans-serif prefer")
    FONTCONFIG.write_text(text)
    subprocess.run(["fc-cache"], check=False)


def apply_alacritty(cfg: dict) -> None:
    if not ALACRITTY.exists():
        raise ApplyError(f"missing {ALACRITTY}")
    family = family_for(cfg, "alacritty")
    size = size_for(cfg, "alacritty")
    text = ALACRITTY.read_text()
    text, n1 = re.subn(
        r'^(normal\.family\s*=\s*)".*"',
        rf'\1"{family}"',
        text,
        count=1,
        flags=re.MULTILINE,
    )
    text, n2 = re.subn(
        r'^(bold\.family\s*=\s*)".*"',
        rf'\1"{family}"',
        text,
        count=1,
        flags=re.MULTILINE,
    )
    text, n3 = re.subn(
        r'^(italic\.family\s*=\s*)".*"',
        rf'\1"{family}"',
        text,
        count=1,
        flags=re.MULTILINE,
    )
    text, n4 = re.subn(
        r"^(size\s*=\s*)[0-9.]+",
        rf"\g<1>{size}.0",
        text,
        count=1,
        flags=re.MULTILINE,
    )
    if min(n1, n2, n3, n4) < 1:
        raise ApplyError("could not update Alacritty [font]")
    ALACRITTY.write_text(text)


def waybar_managed_block(cfg: dict) -> str:
    p = cfg["palette"]
    family = family_for(cfg, "waybar")
    size = size_for(cfg, "waybar")
    power = size_for(cfg, "waybar-power")
    return (
        "/* settings-managed-start */\n"
        f"@define-color nf-cyan {p['cyan']};\n"
        f"@define-color nf-purple {p['purple']};\n"
        f"@define-color nf-lime {p['lime']};\n"
        f"@define-color nf-text {p['text']};\n"
        "\n"
        "* {\n"
        f'    font-family: "{family}", "Source Code Pro", monospace;\n'
        f"    font-size: {size}px;\n"
        "}\n"
        "\n"
        "#custom-power {\n"
        '    font-family: "Adwaita Mono", "Source Code Pro", monospace;\n'
        f"    font-size: {power}px;\n"
        "}\n"
        "/* settings-managed-end */"
    )


def apply_waybar(cfg: dict) -> None:
    if not WAYBAR_CSS.exists():
        raise ApplyError(f"missing {WAYBAR_CSS}")
    text = WAYBAR_CSS.read_text()
    block = waybar_managed_block(cfg)
    if not MANAGED_RE.search(text):
        raise ApplyError("waybar style.css is missing the settings-managed block")
    WAYBAR_CSS.write_text(MANAGED_RE.sub(block, text, count=1))
    subprocess.run(["pkill", "-SIGUSR2", "waybar"], check=False)


def rofi_palette_file(cfg: dict) -> str:
    p = cfg["palette"]
    return f"""// Neon Flow color palette — generated by ~/.config/desktop-settings-gui/apply.py
* {{
  base:                 {p['bg-darkest']};
  mantle:               {p['bg-dark']};
  crust:                {p['bg-medium']};
  surface0:             {p['surface']};
  surface1:             {p['border']};
  overlay0:             {p['muted']};

  text:                 {p['text']};
  subtext0:             {p['text-secondary']};
  subtext1:             {p['border']};

  green:                {p['green']};
  teal:                 {p['teal']};
  sky:                  {p['cyan']};
  sapphire:             {p['blue']};
  blue:                 {p['blue']};
  lavender:             {p['purple']};
  mauve:                {p['purple']};

  red:                  {p['red']};
  maroon:               {p['pink']};
  peach:                {p['orange']};
  yellow:               {p['yellow']};

  lime:                 {p['lime']};
  cyan:                 {p['cyan']};

  background:           @base;
  foreground:           @text;
  lightbg:              @mantle;
  lightfg:              @text;
}}
"""


def apply_rofi(cfg: dict) -> None:
    ROFI_PALETTE.parent.mkdir(parents=True, exist_ok=True)
    ROFI_PALETTE.write_text(rofi_palette_file(cfg))


def mako_appearance_block(cfg: dict) -> str:
    p = cfg["palette"]
    font = f"{family_for(cfg, 'mako')} {size_for(cfg, 'mako')}"
    return (
        "# settings-managed-start\n"
        f"font={font}\n"
        f"background-color={p['bg-dark']}\n"
        f"text-color={p['text']}\n"
        f"border-color={p['blue']}\n"
        "# settings-managed-end\n"
    )


def mako_urgency_block(cfg: dict) -> str:
    p = cfg["palette"]
    return (
        "# settings-managed-urgency-start\n"
        "[urgency=low]\n"
        f"border-color={p['border']}\n"
        f"background-color={p['bg-darkest']}\n"
        "\n"
        "[urgency=normal]\n"
        f"border-color={p['blue']}\n"
        f"background-color={p['bg-dark']}\n"
        "\n"
        "[urgency=critical]\n"
        f"border-color={p['red']}\n"
        f"background-color={p['bg-dark']}\n"
        "default-timeout=0\n"
        "# settings-managed-urgency-end\n"
    )


def apply_mako(cfg: dict) -> None:
    if not MAKO_CONFIG.exists():
        raise ApplyError(f"missing {MAKO_CONFIG}")
    text = MAKO_CONFIG.read_text()
    if not MAKO_APPEARANCE_RE.search(text) or not MAKO_URGENCY_RE.search(text):
        raise ApplyError("mako config is missing settings-managed markers")
    text = MAKO_APPEARANCE_RE.sub(mako_appearance_block(cfg), text, count=1)
    text = MAKO_URGENCY_RE.sub(mako_urgency_block(cfg), text, count=1)
    MAKO_CONFIG.write_text(text)
    subprocess.run(["makoctl", "reload"], check=False)


def apply_niri(cfg: dict) -> None:
    if not NIRI_CONFIG.exists():
        raise ApplyError(f"missing {NIRI_CONFIG}")
    purple = norm_hex(cfg["palette"]["purple"]) + FOCUS_RING_ALPHA
    cyan = norm_hex(cfg["palette"]["cyan"]) + FOCUS_RING_ALPHA
    text = NIRI_CONFIG.read_text()
    replacement = rf'\1active-gradient from="{purple}" to="{cyan}" angle=45'
    new, n = NIRI_GRADIENT_RE.subn(replacement, text, count=1)
    if n != 1:
        raise ApplyError("could not update Niri active-gradient")
    NIRI_CONFIG.write_text(new)
    subprocess.run(
        ["niri", "msg", "action", "load-config-file"],
        check=False,
    )


def apply(cfg: dict, *, wallpaper: bool, fonts: bool, colors: bool) -> None:
    save(cfg)
    if wallpaper:
        apply_wallpaper(cfg)
    if fonts:
        apply_gtk(cfg)
        apply_fontconfig(cfg)
        apply_alacritty(cfg)
    if fonts or colors:
        apply_waybar(cfg)
        apply_mako(cfg)
    if colors:
        apply_rofi(cfg)
        apply_niri(cfg)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wallpaper", action="store_true")
    parser.add_argument("--fonts", action="store_true")
    parser.add_argument("--colors", action="store_true")
    parser.add_argument(
        "--reset-defaults",
        action="store_true",
        help="Restore Neon Flow fonts and palette; keep the current wallpaper.",
    )
    args = parser.parse_args(argv)

    cfg = load()
    if args.reset_defaults:
        wallpaper = cfg["wallpaper"]
        cfg = defaults(wallpaper)

    specified = args.wallpaper or args.fonts or args.colors
    do_wallpaper = args.wallpaper if specified else True
    do_fonts = args.fonts if specified else True
    do_colors = args.colors if specified else True
    if args.reset_defaults:
        do_fonts = True
        do_colors = True

    try:
        apply(cfg, wallpaper=do_wallpaper, fonts=do_fonts, colors=do_colors)
    except ApplyError as exc:
        print(f"desktop-settings-gui: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
