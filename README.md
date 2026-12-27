# Slant

Slant is a full-screen, skewed picker for the themes and the wallpapers of
[Omarchy](https://omarchy.org). The wallpapers move with parallax while you
press `Tab`.

![The theme picker, with the Romakase theme selected](docs/themes.jpg)

The theme picker shows the first wallpaper of each theme. The overlay takes the
colors of the theme you look at.

![The wallpaper picker, with a train in a misty forest selected](docs/wallpapers.jpg)

The wallpaper picker shows the wallpapers of the theme you use now. The selected
one is large and in the middle.

Slant replaces the built-in theme picker and wallpaper picker. The image menus
of other commands still open in the built-in picker.

## Install

Slant runs on Omarchy with the Omarchy shell. It was tested with Omarchy 4.6.0.
It needs no other packages.

```bash
omarchy plugin add https://github.com/bjarneo/slant.git --enable
```

The command shows a warning and asks you to confirm, because a plugin runs
inside your shell. Then press `Super+Ctrl+Space` to open the wallpaper picker.

After the install, Slant makes small copies of your wallpapers in the
background. Until the copies are ready, a picture can show late.

### Update

```bash
omarchy plugin update bjarneo.slant
omarchy restart shell
```

### Turn off or remove

Each of these commands brings the built-in pickers back:

```bash
omarchy plugin disable bjarneo.slant
omarchy plugin remove bjarneo.slant
```

To delete the small copies too, run `rm -r ~/.cache/omarchy/slant`.

### Install a release archive

Each [release](https://github.com/bjarneo/slant/releases) has an archive with
only the plugin files. Use it if you do not want a git checkout:

```bash
mkdir -p ~/.config/omarchy/plugins
curl -fsSL https://github.com/bjarneo/slant/releases/latest/download/slant.tar.gz |
  tar -xz -C ~/.config/omarchy/plugins
omarchy restart shell
omarchy plugin enable bjarneo.slant
```

`omarchy plugin update` does not update this copy. To update it, run the same
commands again.

## Use

- **Wallpapers:** press `Super+Ctrl+Space`.
- **Themes:** press `Super+Ctrl+T`, then select "Choose".

You can also open them with a command, for example from a key binding:

```bash
omarchy-shell shell summon omarchy.image-picker '{"source":"backgrounds"}'
omarchy-shell shell summon omarchy.image-picker '{"source":"themes"}'
```

| Input | Result |
| --- | --- |
| `Tab`, `Right`, wheel | Go to the next item |
| `Shift+Tab`, `Left` | Go to the previous item |
| Any text | Search by name |
| `Enter`, click on the wallpaper | Apply the theme or the wallpaper |
| Click on a slice | Go to that item |
| `Delete` | Delete a theme that you installed. This key does nothing in the wallpaper picker. |
| `Escape` | Clear the search, then close |

## How it stays fast

- One number, `position` in `Deck.qml`, drives all motion. A deck at rest draws
  no frames.
- Each slice is one shader pass. The shader cuts the skewed edges and moves the
  wallpaper, so there are no masks and no layers.
- The slices are a fixed pool. One step gives one slice a new image, and the
  others keep their images.
- `themes.py` keeps small copies of the images in `~/.cache/omarchy/slant`. The
  first run makes them at a low priority. Expect about 0.4 MB for each theme.
- Slant makes the copies for the wallpapers 3 seconds after a theme switch. It
  removes a copy that no theme uses after 30 days.
- Full-size copies load only for the item you stop on and its 2 neighbors. All
  images leave memory 30 seconds after the overlay closes.

## Change it

- The layout and motion math is in `DeckModel.js`. `LEAN` sets the angle, and
  `parallax()` sets the depth.
- After a change to a file in `shaders/`, run `shaders/build.sh`.
- After a change to a QML or JavaScript file, run `omarchy restart shell`. The
  shell keeps the old copy of every file but `Main.qml` until it restarts.
- To run the tests:

  ```bash
  node --test tests/
  python3 -m unittest discover tests
  ```

## Make a release

1. Change `version` in `manifest.json`.
2. Commit the change and push it to `master`.
3. Push a tag with the same version:

   ```bash
   git tag v0.2.0
   git push origin v0.2.0
   ```

The release workflow runs the tests, makes the archive and publishes the
release. It stops if the tag and the manifest do not match.

`omarchy plugin add` and `omarchy plugin update` use the last commit on
`master`, not the last release. Keep `master` ready to use.

## License

Slant uses the [MIT license](LICENSE).
