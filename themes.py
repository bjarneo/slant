#!/usr/bin/python3 -I
"""Index the installed themes for Slant and keep small copies of their images.

Usage: themes.py <omarchy-path> [--backgrounds]

Writes index.json to the cache directory. Prints "changed" each time the file
differs from the one before, so the overlay reads it again. The index comes
first. The image copies follow at a low priority.

With --backgrounds it prints the backgrounds of the current theme instead, as
one line of JSON. A second line follows if some copies were missing.
"""

import concurrent.futures
import fcntl
import hashlib
import json
import locale
import os
import subprocess
import sys
import time
import tomllib

# Bump this to rebuild every entry after a change to the entry format.
VERSION = 2
IMAGES = (".jpg", ".jpeg", ".png", ".gif", ".bmp", ".webp")
VIDEOS = (".mp4", ".m4v", ".mov", ".webm", ".mkv", ".avi")
# Largest box for each copy. An image keeps its aspect ratio.
SIZES = {"hero": "2560x1600", "strip": "1280x800", "preview": "1024x640"}
# An image copy that no theme needs stays this long after its last use.
KEEP_SECONDS = 30 * 24 * 3600
JOBS = max(1, min(4, (os.cpu_count() or 2) // 2))
SWATCHES = ("red", "orange", "yellow", "green", "cyan", "blue", "magenta", "brown")
ANSI = {"red": 1, "green": 2, "yellow": 3, "blue": 4, "magenta": 5, "cyan": 6, "muted": 8}

HOME = os.path.expanduser("~")
CONFIG = os.path.join(HOME, ".config/omarchy")
CURRENT = os.path.join(HOME, ".local/state/omarchy/current")
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.join(HOME, ".cache"), "omarchy/slant")
INDEX = os.path.join(CACHE, "index.json")


def stamp(path):
    try:
        st = os.stat(path)
    except OSError:
        return ""
    return f"{path}:{st.st_size}:{st.st_mtime_ns}"


def listing(path):
    try:
        return os.listdir(path)
    except OSError:
        return []


def find_backgrounds(name, roots):
    """The backgrounds in the order of omarchy-theme-set: the user's own
    additions, then the theme's, each in the order that sort gives."""
    folders = [[os.path.join(CONFIG, "backgrounds", name)], [os.path.join(r, "backgrounds") for r in roots]]
    found = []
    for group in folders:
        files = {}
        for folder in reversed(group):
            for entry in listing(folder):
                path = os.path.join(folder, entry)
                if entry.lower().endswith(IMAGES + VIDEOS) and os.path.isfile(path):
                    files[entry] = path
        found += [files[entry] for entry in sorted(files, key=locale.strxfrm)]
    return found


def find_preview(roots):
    for root in roots:
        names = {n.lower(): n for n in listing(root) if n.lower().startswith("preview.")}
        for ext in IMAGES:
            if "preview" + ext in names:
                return os.path.join(root, names["preview" + ext])
    return ""


def read_toml(path):
    try:
        with open(path, "rb") as f:
            return tomllib.load(f)
    except (OSError, ValueError):
        return {}


def from_alacritty(root):
    colors = read_toml(os.path.join(root, "alacritty.toml")).get("colors", {})
    if not isinstance(colors, dict):
        return {}
    primary, normal, bright = (colors.get(k) if isinstance(colors.get(k), dict) else {} for k in ("primary", "normal", "bright"))
    out = {**normal, "background": primary.get("background"), "foreground": primary.get("foreground")}
    out.update({"accent": normal.get("blue"), "muted": bright.get("black"), "bright_foreground": bright.get("white")})
    return out


def as_hex(value):
    text = str(value or "").strip().lower()
    if text.startswith("0x"):
        text = "#" + text[2:]
    digits = text[1:]
    if not text.startswith("#") or not digits or any(c not in "0123456789abcdef" for c in digits):
        return ""
    if len(digits) == 3:
        return "#" + "".join(c * 2 for c in digits)
    return "#" + digits[:6] if len(digits) in (6, 8) else ""


def channels(color):
    return [int(color[i:i + 2], 16) for i in (1, 3, 5)]


def blend(a, b, amount):
    return "#" + "".join(f"{round(x + (y - x) * amount):02x}" for x, y in zip(channels(a), channels(b)))


def luminance(color):
    linear = [c / 3294.6 if c <= 10 else ((c / 255 + 0.055) / 1.055) ** 2.4 for c in channels(color)]
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]


def contrast(a, b):
    hi, lo = sorted((luminance(a), luminance(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


def palette(roots):
    raw = {}
    for root in roots:
        raw = read_toml(os.path.join(root, "colors.toml")) or from_alacritty(root)
        if raw:
            break

    def pick(*keys):
        for key in keys:
            found = as_hex(raw.get(key)) or (as_hex(raw.get(f"color{ANSI[key]}")) if key in ANSI else "")
            if found:
                return found
        return ""

    bg = pick("background", "bg") or "#16161e"
    light = luminance(bg) > 0.35
    fg = pick("foreground", "fg") or ("#1a1b26" if light else "#c0caf5")
    accent = pick("accent", "blue") or fg
    muted = pick("muted")
    if not muted or contrast(muted, bg) < 4.5:
        muted = blend(bg, fg, 0.68)
    return {
        "bg": bg,
        "fg": fg,
        "bright": pick("bright_foreground", "bright_fg") or fg,
        "accent": accent,
        # Text on the accent color takes the side that reads best.
        "ink": max((bg, fg, "#000000", "#ffffff"), key=lambda c: contrast(c, accent) + (1 if c == bg else 0)),
        "muted": muted,
        "raised": pick("lighter_background", "lighter_bg", "selection") or blend(bg, fg, 0.12),
        "swatches": [c for c in (pick(k) for k in SWATCHES) if c],
    }


def copy_path(kind, source):
    if not source:
        return ""
    digest = hashlib.md5(f"{SIZES[kind]}\t{stamp(source)}".encode("utf-8", "surrogateescape")).hexdigest()
    return os.path.join(CACHE, f"{digest}.jpg")


def entry_for(name, stock, old):
    roots = [r for r in (os.path.join(CONFIG, "themes", name), os.path.join(stock, name)) if os.path.isdir(r)]
    marks = [stamp(os.path.join(CONFIG, "backgrounds", name))]
    for root in roots:
        marks += [stamp(root), stamp(os.path.join(root, "backgrounds")), stamp(os.path.join(root, "colors.toml"))]
    if old:
        marks += [stamp(old["background"]), stamp(old["shot"])]
        if old["sig"] == "|".join(marks):
            return old

    backgrounds = find_backgrounds(name, roots)
    background = backgrounds[0] if backgrounds else ""
    # A theme without a preview shows its next wallpaper in that place.
    stills = [b for b in backgrounds if not b.lower().endswith(VIDEOS)]
    shot = find_preview(roots) or next((b for b in stills if b != background), stills[0] if stills else "")
    marks = marks[:1 + 3 * len(roots)] + [stamp(background), stamp(shot)]
    return {
        "name": name,
        "sig": "|".join(marks),
        "background": background,
        "video": background.lower().endswith(VIDEOS),
        "shot": shot,
        "hero": copy_path("hero", background),
        "strip": copy_path("strip", background),
        "preview": copy_path("preview", shot),
        **palette(roots),
    }


def run(command):
    return subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                          timeout=60, env={**os.environ, "VIPS_CONCURRENCY": "1"}).returncode == 0


def shrink(source, target, size):
    part = f"{target}.{os.getpid()}.part.jpg"
    try:
        if run(["vipsthumbnail", source, "--size", size + ">", "--path", f"{part}[Q=82,strip]"]):
            os.replace(part, target)
            return True
    except (OSError, subprocess.TimeoutExpired):
        pass
    if os.path.exists(part):
        os.unlink(part)
    return False


def copy_images(entry):
    """Make the missing copies of one theme. The strip comes from the hero, as
    a small JPEG decodes many times faster than a 6K wallpaper."""
    source = entry["background"]
    still = ""
    if source and not os.path.exists(entry["hero"]):
        if entry["video"]:
            still = entry["hero"] + f".{os.getpid()}.still.jpg"
            try:
                run(["ffmpegthumbnailer", "-i", source, "-o", still, "-s", "2560", "-q", "9"])
            except (OSError, subprocess.TimeoutExpired):
                pass
        shrink(still or source, entry["hero"], SIZES["hero"])
        if still and os.path.exists(still):
            os.unlink(still)
    if source and os.path.exists(entry["hero"]) and not os.path.exists(entry["strip"]):
        shrink(entry["hero"], entry["strip"], SIZES["strip"])
    if entry["shot"] and not os.path.exists(entry["preview"]):
        same = entry["shot"] == source and os.path.exists(entry["hero"])
        shrink(entry["hero"] if same else entry["shot"], entry["preview"], SIZES["preview"])


def mark_ready(entries, files):
    for entry in entries:
        entry["ready"] = {k: os.path.basename(entry[k]) in files for k in SIZES if entry[k]}


def publish(entries, previous):
    mark_ready(entries, set(listing(CACHE)))
    text = json.dumps({"version": VERSION, "themes": entries}, separators=(",", ":"))
    if text != previous:
        part = f"{INDEX}.{os.getpid()}"
        with open(part, "w", encoding="utf-8", errors="surrogateescape") as f:
            f.write(text)
        os.replace(part, INDEX)
        print("changed", flush=True)
    return text


def source_of(path, name, stock):
    """The file in the theme's own folder that omarchy-theme-set copied to
    `path`. The copy gets a new time at each switch. The source does not, so
    its small images stay valid."""
    for root in (os.path.join(CONFIG, "themes", name), os.path.join(stock, name)):
        source = os.path.join(root, "backgrounds", os.path.basename(path))
        try:
            if os.path.getsize(source) == os.path.getsize(path):
                return source
        except OSError:
            pass
    return path


def has_intro(path):
    if path.lower().endswith(VIDEOS):
        return False
    folder, name = os.path.split(path)
    stem, _ = os.path.splitext(name)
    intros = os.path.join(folder, "intros")
    return any(os.path.isfile(os.path.join(intros, stem + ext)) for ext in VIDEOS)


def current_backgrounds(stock):
    try:
        with open(os.path.join(CURRENT, "theme.name"), encoding="utf-8", errors="surrogateescape") as f:
            name = f.read().strip()
    except OSError:
        name = ""
    active = os.path.realpath(os.path.join(CURRENT, "background"))
    entries, current = {}, ""
    # The order of the built-in picker: the theme's files, then the user's own.
    for folder in (os.path.join(CURRENT, "theme/backgrounds"), os.path.join(CONFIG, "backgrounds", name)):
        for file in sorted(listing(folder), key=locale.strxfrm):
            path = os.path.join(folder, file)
            if not name or file in entries or not file.lower().endswith(IMAGES + VIDEOS) or not os.path.isfile(path):
                continue
            source = source_of(path, name, stock)
            real = os.path.realpath(path)
            entries[file] = {"name": file, "path": path, "realPath": real, "background": source, "shot": "", "preview": "",
                             "video": file.lower().endswith(VIDEOS), "hasIntro": has_intro(real),
                             **{k: copy_path(k, source) for k in ("hero", "strip")}}
            if real == active:
                current = file
    return {"theme": name, "current": current, "palette": palette([os.path.join(CURRENT, "theme")]),
            "items": list(entries.values())}


def print_backgrounds(stock):
    data = current_backgrounds(stock)
    mark_ready(data["items"], set(listing(CACHE)))
    print(json.dumps(data, separators=(",", ":")), flush=True)
    missing = [e for e in data["items"] if not all(e["ready"].values())]
    if missing:
        with concurrent.futures.ThreadPoolExecutor(JOBS) as pool:
            list(pool.map(copy_images, missing))
        mark_ready(data["items"], set(listing(CACHE)))
        print(json.dumps(data, separators=(",", ":")), flush=True)
    for entry in data["items"]:
        for kind, ready in entry["ready"].items():
            if ready:
                os.utime(entry[kind])


def main():
    locale.setlocale(locale.LC_ALL, "")
    arguments = [a for a in sys.argv[1:] if a != "--backgrounds"]
    omarchy = arguments[0] if arguments else os.environ.get("OMARCHY_PATH", "/usr/share/omarchy")
    os.makedirs(CACHE, exist_ok=True)
    if "--backgrounds" in sys.argv:
        print_backgrounds(os.path.join(omarchy, "themes"))
        return

    try:
        with open(INDEX, encoding="utf-8", errors="surrogateescape") as f:
            previous = f.read()
        data = json.loads(previous)
        old = {e["name"]: e for e in data["themes"]} if data["version"] == VERSION else {}
    except (OSError, ValueError, KeyError, TypeError):
        previous, old = "", {}

    listed = subprocess.run([os.path.join(omarchy, "bin/omarchy-theme-list"), "--folders"], capture_output=True,
                            text=True, errors="surrogateescape", env={**os.environ, "OMARCHY_PATH": omarchy})
    names = [n for n in listed.stdout.split("\n") if n]
    if listed.returncode != 0 or not names:
        sys.exit("themes.py: omarchy-theme-list gave no themes")

    entries = [entry_for(name, os.path.join(omarchy, "themes"), old.get(name)) for name in names]
    previous = publish(entries, previous)

    # One process makes copies at a time. Another one stops here, and its index
    # is already written.
    lock = open(os.path.join(CACHE, "lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return

    missing = [e for e in entries if not all(e["ready"].values())]
    if missing:
        os.nice(19)
        shown = time.monotonic()
        with concurrent.futures.ThreadPoolExecutor(JOBS) as pool:
            for _ in concurrent.futures.as_completed([pool.submit(copy_images, e) for e in missing]):
                if time.monotonic() - shown > 4:
                    previous = publish(entries, previous)
                    shown = time.monotonic()
        previous = publish(entries, previous)

    wanted = {os.path.basename(e[k]) for e in entries for k in SIZES if e[k]}
    for name in listing(CACHE):
        path = os.path.join(CACHE, name)
        try:
            if name.endswith(".jpg") and name not in wanted and time.time() - os.path.getmtime(path) > KEEP_SECONDS:
                os.unlink(path)
        except OSError:
            pass


if __name__ == "__main__":
    main()
