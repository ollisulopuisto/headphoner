# Installer window (Direction A)

Selkeä's installer window for every app that ships a .dmg (Selkeä, MAC.md,
Installer window), taken from Kuulas's `packaging/dmg/`. `restyle.py`,
`capture.py` and `test_layout.py` are Kuulas's, unchanged.

The PNG contains no app icon, Applications icon, or filename label. Finder draws
those from the actual files, and its labels stay black on a picture background,
so they sit on the two light wells.

- `welcome-headphoner.png` is 4096 × 2160 at 72 dpi, the 775-point composition
  anchored top-left on flat `#171a20`. The bar is the app icon's green `#63e29a`.
  Regenerate it on a Mac with `python3 packaging/dmg/render_backgrounds.py`
  (Pillow, development only; the system font SF instead of Kuulas's DejaVu Sans).
- `release.yml` builds the DMG from the notarized app, runs
  `restyle.py IMAGE Headphoner.app welcome-headphoner.png`, then signs,
  notarizes and staples the DMG. Sparkle updates keep using the ZIP.
- Only the app and Applications are at the root; any other visible file
  fails the build.
- `DMG_WELCOME_CAPTURE_LOG=1` (set in the release job) prints the mounted DMG's
  Finder window as base64 PNG between `DMG_WELCOME_PNG_BEGIN/END` markers in the
  run log. A screenshot still needs a person to look at it; the real check is
  mounting the released DMG in Finder and dragging the app to Applications.
