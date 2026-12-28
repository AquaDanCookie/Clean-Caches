<p align="center">
  <img src="assets/clean-caches-256.png?v=1" width="112" alt="Clean Caches icon">
</p>

<h1 align="center">Clean Caches</h1>

<p align="center">
  A disk cleaner for KDE on CachyOS and Arch. It clears caches that apps
  rebuild or download again, and tells you what each step freed.
</p>

<p align="center">
  <img alt="Bash 4.4+" src="https://emblem.xdan.cc/badge.svg?label=bash&amp;message=4.4%2B&amp;look=connected&amp;labelColor=%233D3D3D&amp;color=%2314566B&amp;icon=gnubash">
  <img alt="Platform: Linux" src="https://emblem.xdan.cc/badge.svg?label=platform&amp;message=Linux&amp;look=connected&amp;labelColor=%233D3D3D&amp;color=%2314566B&amp;icon=linux">
  <img alt="License: MIT" src="https://emblem.xdan.cc/badge.svg?label=license&amp;message=MIT&amp;look=connected&amp;labelColor=%233D3D3D&amp;color=%2314566B&amp;icon=material-symbols:license">
</p>

<p align="center">
  <img src="docs/start.png?v=1" alt="The start of a dry run, listing the trash, thumbnail and browser caches it would clear" width="49%">
  <img src="docs/summary.png?v=1" alt="The end of a dry run, with the total it would reclaim" width="49%">
</p>

---

The screenshots show a dry run in a test home folder.

## What it clears

A normal run goes through 12 steps:

1. Recycle Bin, including the trash on other drives
2. Thumbnails
3. Browser caches: Chromium, Firefox, Tor Browser, Chrome, Brave, Falkon, LibreWolf
4. Media apps: Spotify's song and web caches, mpv, Audacious, VLC
5. Developer caches: uv, pip, Go, npm, Bun, Cargo, pnpm, Zig, Deno, Electron, Cypress
6. AUR sources and build folders from paru, yay and Shelly
7. The pacman package cache, keeping the 2 newest versions of each installed package
8. Installers downloaded by Lutris, winetricks, Wine and ProtonPlus
9. Emulator and Steam caches
10. Journal entries and crash dumps older than 7 days
11. Small per-app caches, including KDE's own
12. Flatpak runtimes that no installed app uses

`--deep` adds GPU shader caches and a few caches that are slow to rebuild. The
next game or app launch is slower while they come back.

## What it leaves alone

- Documents, downloads, settings, browser profiles and logins are not on its list.
- Before it deletes a cache folder, it checks the path against a fixed list of
  places it may touch.
- If a browser, Spotify or another app with its own check is open, its cache is
  skipped and the script says so.
- AUR build folders are skipped while a package manager is running.

Emptying the Recycle Bin is permanent. Use `--dry-run` first if you are not sure
what is in there.

## Requirements

- Bash 4.4 or newer, with the usual GNU tools (`find`, `du`, `awk`, `numfmt`)
- Konsole, for the app menu entry
- Optional: `pacman-contrib` for the package cache step, `flatpak` for the
  runtime step. A step is skipped if its tool is missing.

The system steps are written for Arch and CachyOS.

## Install

Download the archive from the [latest release](https://github.com/AquaDanCookie/Clean-Caches/releases/latest), then:

```bash
tar xzf Clean-Caches-v1.0.0.tar.gz
cd Clean-Caches-v1.0.0
./install.sh
```

This copies the script to `~/.local/bin/clean-caches` and adds **Clean Cache &
Temp Files** to the app menu. It does not need root. Run `./install.sh
--uninstall` to remove it.

## Usage

Start it from the app menu, or run it in a terminal. Right-click the menu entry
for a preview, a run without a password, or a deep clean.

| Command | What it does |
|---|---|
| `clean-caches` | Cleans your user caches, then offers the steps that need root |
| `clean-caches --dry-run` | Shows what would be removed and deletes nothing |
| `clean-caches --no-system` | Never asks for a password |
| `clean-caches --system-only` | Runs only the package cache, journal and crash dump steps |
| `clean-caches --deep` | Also clears GPU shader caches and slow-to-rebuild app caches |
| `clean-caches --purge-pkg-cache` | Drops every cached package instead of keeping 2 versions |
| `clean-caches --check-sudo` | Reports whether sudo is locked or ready |
| `clean-caches --no-pause` | Exits without waiting for Enter |

The last run is logged to `~/.local/state/clean-caches/last-run.log`.

## How it uses sudo

Three wrong passwords lock sudo for 10 minutes on a default Arch setup, so the
script opens the sudo prompt at most once per run. It checks for a lockout first, and it
never calls sudo without a real terminal. If you decline or the password is
refused, your user caches are still cleaned.

## License

[MIT](LICENSE)
