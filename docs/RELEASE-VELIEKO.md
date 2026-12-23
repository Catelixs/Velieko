# Velieko: release notes

Last public version: **1.5.1** (build 30).

## Waiting for the next version

Nothing yet.

## 1.5.1 (23 December 2026, bug patch)

### Fixes
- Damaged settings: the notice now stays until the next Save (before, another message replaced it at once), and there is also a notice when no backup could help.
- Misty River is 9 MB instead of 24 MB, so the download is about 15 MB smaller.
- The on/off switch next to a wallpaper's name says what it does.
- On a first start no message about "a lighter version of your video" appears for a built-in wallpaper.

## 1.5.0 (23 December 2026)

### New
- Search fonts by name for the clock: only the fonts that match stay in the list, and Return picks the first.
- Five new wallpapers: Mountain Cloud, Misty River, Thunderstorm, Lava Lake and The Sun. All are CC0 or public domain.
- When the Mac is offline, Velieko says so kindly: at the weather on the clock, when finding your town,
  and when looking for updates. Weather and updates start again by themselves once the Mac is online.
- Nuviko has a new symbol in the family list.

### Fixes
- A video with the name of one you just removed could take over its old name (only when the home folder sits under /private).
- An update always replaces the real app, also when Velieko was opened through a shortcut.
- Switching or saving while the wallpaper was hidden kept an invisible window with its video in memory.
- Pressing "Show" several times when finding your town asked the internet every time; now once.

Before releasing: `/bughunt` and `/stresstest` over the whole app, then a go from the owner.
