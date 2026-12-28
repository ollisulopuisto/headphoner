# Settings window

Settings follows Selkeä's Settings section: a toolbar of panes, the pane's name as the title, a window that takes the height of its pane, changes that apply at once, and the last pane remembered.

| Pane | Holds |
|---|---|
| General | Open at Login, updates (in builds with Sparkle) |
| Presets | EQ status and switch, the preset list, auto-switch by jack mode |
| Shortcuts | Global shortcuts |

## Where it differs from Selkeä

- **Lists scroll.** Presets has no fixed number of rows. The window grows to ten presets, then the list scrolls; Shortcuts scrolls when it is taller than 520 pt.
- **Shortcuts is a pane of its own.** It is not in Selkeä's list of panes, but its rows do not fit under the preset list.
- **No search field.** Three small panes do not need one.
- **No daily update check.** Headphoner goes online only when asked; see [update-design.md](update-design.md).

## Checked in CI

The `updater` job builds the Sparkle version (`./build-mac.sh --check-updater`: ad-hoc signature, a feed that does not exist), opens each pane, checks the window's width and that each pane has its own height, and keeps pictures as the `settings-panes` artifact. It does not fetch or install an update.

## Check on a Mac

Open each pane by click and with ⌘1 to ⌘3, and look at the height, the label column and light and dark. Close and reopen: the same pane returns. Import presets until the list passes ten rows. Switch pane while recording a shortcut: recording stops. Turn on Reduce motion: the height changes without animation.
