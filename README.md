# prusaslicer-selkies

The PrusaSlicer desktop app in a browser tab. It runs in a container on the
upstream [Selkies](https://github.com/selkies-project/selkies) base image,
which streams it to the browser and answers its open and save dialogs from the
browser's own file pickers.

```sh
docker run -d --name prusaslicer --shm-size=1g -p 8080:8080 \
  -e PASSWD=change-me \
  -v prusaslicer-home:/home/ubuntu \
  ghcr.io/depau/prusaslicer-selkies:2.9.8
```

Open `https://<host>:8080`, accept the self-signed certificate and log in as
`ubuntu` with that password.

## Tags

One tag per PrusaSlicer release, for `linux/amd64` and `linux/arm64`:

| Tag | PrusaSlicer |
|---|---|
| `2.9.8`, `latest` | the newest 2.x release |
| `2.9.4` | the newest release the [RatOS](https://os.ratrig.com) G-code postprocessor accepts |

Tags are rebuilt weekly with the base image's updates; pin a digest for a fixed
image.

## Settings

Everything [Selkies' settings](https://docs.selkies.io/latest/settings) list
can be set from the environment. The ones that matter here:

| Variable | Default | |
|---|---|---|
| `PASSWD` | (none) | The login password. The container does not start without one unless `SELKIES_ENABLE_BASIC_AUTH=false`. |
| `SELKIES_ENABLE_BASIC_AUTH` | `true` | `false` behind a proxy that does its own authentication. |
| `SELKIES_ENABLE_HTTPS` | `true` | `false` behind a proxy that terminates TLS. |
| `SELKIES_FILE_DIALOGS` | `true` | PrusaSlicer's open and save dialogs open the browser's file pickers. |
| `SELKIES_FILE_TRANSFERS` | `upload,download` | The side menu's file manager, on `~/Desktop`. |
| `PRUSASLICER_PRINTER_TAB_IN_BROWSER` | (unset) | `1`: the Physical Printer tab opens the printer's page in a browser tab instead of inside PrusaSlicer. The browser must reach the printer itself, and gets no API key or password from PrusaSlicer. |
| `PRUSASLICER_PRINTABLES_TAB_IN_BROWSER` | (unset) | `1`: the Printables tab opens printables.com in a browser tab instead. Its buttons that send a model to PrusaSlicer only work in the built-in tab. |
| `SELKIES_UI_LAYOUT` | `wish,default,edge` | The dashboard's layouts, the first one shown until a browser picks another: the toolbar, then the sidebar (whose handle covers PrusaSlicer's left toolbar) and the edge button. |

The session is PrusaSlicer alone: its main window fills the browser tab without
a frame, and closing it starts it again. PrusaSlicer lays itself out for the
DPI it starts with, so when a browser connects with another one (a HiDPI
screen), it is restarted at the new DPI, unless it holds unsaved changes.

PrusaSlicer's configuration lives in `/home/ubuntu/.config/PrusaSlicer`; keep
`/home/ubuntu` on a volume. For hardware OpenGL, pass the GPU's render node
(`--device /dev/dri`); without one, Mesa renders in software.

## How it is built

PrusaSlicer and its dependency bundle are built from source as upstream does
(statically, with `deps/`), on Debian trixie like the Selkies base.

The bundle's wxWidgets, Prusa's fork of 3.2.6, opens GTK's own file dialog,
which would show the container's files. [The patch in
`patches/wxwidgets`](patches/wxwidgets/gtk-native-file-chooser.patch) backports
wxWidgets 3.3's switch to `GtkFileChooserNative`, so with `GTK_USE_PORTAL=1`
the dialogs go to the desktop portal, which Selkies serves from the browser.
PrusaSlicer 3 moves to wxWidgets 3.3 and will not need it.

Selkies 2.3.1 answers those dialogs in two ways GTK 3 does not expect (it
broadcasts the answer, and leaves out the file list when the dialog is
cancelled), so [a small preload](shim/portal-response.c) adapts them for
PrusaSlicer until Selkies answers as xdg-desktop-portal does.

The two `PRUSASLICER_*_TAB_IN_BROWSER` switches come from [a small patch to
PrusaSlicer](patches/prusaslicer/tabs-in-browser.patch). Links reach the
browser only through a Selkies that serves the desktop portal's OpenURI, which
Selkies 2.3.1 does not yet.

To build one release locally:

```sh
docker build --build-arg PRUSASLICER_VERSION=2.9.8 -t prusaslicer-selkies:2.9.8 .
```

## License

The build files are under the AGPL-3.0, like PrusaSlicer. The wxWidgets patch
is under the wxWindows licence.
