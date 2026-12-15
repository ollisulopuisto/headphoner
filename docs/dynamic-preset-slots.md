# Dynamic preset slots

Manage Presets shows imported profiles and one trailing Import row. Canceling an import, invalid input or replacing an existing profile does not add a row. Slots keep their numbers when another profile is removed. A successful import uses the lowest vacant number, then grows past the old ten-slot limit if needed. The first ten numbered defaults still work; higher slots can have custom shortcuts in the Shortcuts tab.

ProfilesV2 and ShortcutsV2 are saved independently. Each reads its V1 key until its first save, without compacting or renumbering. V1 is left untouched for rollback. Changes made after upgrading are not backported to the old app. New presets and shortcuts do not need to fit the old 32-bit assignment mask: assignment confirmation compares a sorted snapshot of slot IDs, including IDs above 32.

## Manual checks on a Mac

- Fresh preferences: close/skip Welcome and confirm one Import row. Cancel, try invalid text, then import valid text; only the success should add a row.
- Upgrade from V1 with a sparse profile, a custom name, a mode assignment, a custom shortcut and a cleared shortcut. Confirm all survive; import and change a shortcut, then quit/relaunch to check both V2 keys. Check the old keys still exist.
- Import through model, file and paste. Replace a profile, remove a profile and reopen. Check there is still one trailing row and a removed slot's neighbors keep their numbers and bindings.
- Import past ten and past 32. Assign a high slot on the built-in jack; confirm reassigning clears the other binding only after confirmation. Try a custom shortcut above ten, check its menu indicator and confirm the high-slot badge distinguishes EQ from bypass.

`./tests/run.sh` exercises high slot IDs and stale assignments everywhere and adds V1/V2 storage and shortcut migration fixtures on macOS. It does not click AppKit controls or exercise the physical jack.
