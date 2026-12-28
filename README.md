<p align="center">
  <img src="assets/clean-caches-256.png?v=1" width="112" alt="Clean Caches icon">
</p>

<h1 align="center">Clean Caches</h1>

<p align="center">
  A disk cleaner for KDE on CachyOS and Arch, and for Windows 10 and 11. It
  clears caches that apps rebuild or download again, and tells you what each
  step freed.
</p>

<p align="center">
  <img alt="Bash 4.4+" src="https://emblem.xdan.cc/badge.svg?label=bash&amp;message=4.4%2B&amp;look=connected&amp;labelColor=%233D3D3D&amp;color=%2314566B&amp;icon=gnubash">
  <img alt="PowerShell 5.1+" src="https://emblem.xdan.cc/badge.svg?label=powershell&amp;message=5.1%2B&amp;look=connected&amp;labelColor=%233D3D3D&amp;color=%2314566B&amp;icon=material-symbols:terminal">
  <img alt="Platform: Linux | Windows" src="https://emblem.xdan.cc/badge.svg?label=platform&amp;message=Linux%20%7C%20Windows&amp;look=connected&amp;labelColor=%233D3D3D&amp;color=%2314566B&amp;icon=linux">
  <img alt="License: MIT" src="https://emblem.xdan.cc/badge.svg?label=license&amp;message=MIT&amp;look=connected&amp;labelColor=%233D3D3D&amp;color=%2314566B&amp;icon=material-symbols:license">
</p>

<p align="center">
  <img src="docs/start.png?v=1" alt="The start of a dry run, listing the trash, thumbnail and browser caches it would clear" width="49%">
  <img src="docs/summary.png?v=1" alt="The end of a dry run, with the total it would reclaim" width="49%">
</p>

---

The screenshots show a dry run in a test home folder on Linux. The Windows
version prints the same kind of report.

## What it clears

### Linux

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

### Windows

Three steps need administrator rights and run first, so the Windows prompt
appears right away:

1. Files in the Windows temp folder that are older than 7 days
2. Windows Update downloads and the Delivery Optimization cache. Update downloads
   stay if an update is being installed or waits for a restart.
3. Blue screen dumps and system error reports older than 7 days

Ten steps run as you:

1. Recycle Bin, on every drive
2. Explorer's thumbnail and icon caches
3. Browser caches: Edge, Chrome, Chromium, Brave, Vivaldi, Opera, Firefox, LibreWolf
4. Media apps: Spotify's song and web caches (also the Store version), VLC cover art
5. Chat apps: Discord, Slack, Teams
6. Developer caches: npm, npx, pnpm, Yarn, node-gyp, pip, uv, Go, Cargo, NuGet, Bun,
   Deno, Zig, Electron, Cypress
7. Installers downloaded by Scoop, Chocolatey and winget
8. Steam's web cache
9. Your temporary files older than 3 days
10. Crash dumps and error reports older than 7 days

`-Deep` adds DirectX, NVIDIA, AMD and Intel shader caches, Gradle, Playwright
browsers and LM Studio's updater. Playwright needs `npx playwright install`
before its next run.

## What it leaves alone

- Documents, downloads, settings, browser profiles and logins are not on its list.
- Before it deletes a cache folder, it checks the path against a fixed list of
  places it may touch.
- If a browser, Spotify or another app with its own check is open, its cache is
  skipped and the script says so.
- AUR build folders are skipped while a package manager is running.
- On Windows it does not follow links out of a cache folder. If a cache folder is
  itself a link to another place, it is left alone and the script says so.
- On Windows, files that a program has open are skipped and counted. In the temp
  folders, a whole folder stays if anything in it is newer or open.
- On Windows it does not touch the registry, event logs, restore points, prefetch
  or the component store. Spotify's offline downloads stay too.

Emptying the Recycle Bin is permanent. Use `--dry-run` first if you are not sure
what is in there.

## Requirements

Linux:

- Bash 4.4 or newer, with the usual GNU tools (`find`, `du`, `awk`, `numfmt`)
- Konsole, for the app menu entry
- Optional: `pacman-contrib` for the package cache step, `flatpak` for the
  runtime step. A step is skipped if its tool is missing.

The system steps are written for Arch and CachyOS.

Windows:

- Windows 10 or 11. The Windows PowerShell 5.1 that comes with it is enough, and
  PowerShell 7 works too.

## Install

Both archives are on the [latest release](https://github.com/AquaDanCookie/Clean-Caches/releases/latest) page.

### Linux

Download `Clean-Caches-v1.1.0-linux.tar.gz`, then:

```bash
tar xzf Clean-Caches-v1.1.0-linux.tar.gz
cd Clean-Caches-v1.1.0-linux
./install.sh
```

This copies the script to `~/.local/bin/clean-caches` and adds **Clean Cache &
Temp Files** to the app menu. It does not need root. Run `./install.sh
--uninstall` to remove it.

### Windows

1. Download `Clean-Caches-v1.1.0-windows.zip`, right-click it and choose
   **Extract All**.
2. Open the extracted folder and double-click `install.cmd`. Windows may warn
   that the file came from the internet, because it is not signed.
3. Open the Start menu, type `Clean Cache` and start **Clean Cache Preview (No
   Deleting)** first.

This copies the program to `%LOCALAPPDATA%\Programs\clean-caches` and adds four
entries to the Start menu: the normal run, the preview, a run without
administrator rights and a deep clean. It does not need administrator rights. To
remove it, run `install.cmd -Uninstall` in a terminal in the extracted folder.

You can also skip the install and run `clean-caches.cmd` from the extracted
folder.

## Usage

### Linux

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

### Windows

Start it from the Start menu, or run `clean-caches.cmd` in a terminal.

| Command | What it does |
|---|---|
| `clean-caches` | Offers the steps that need administrator rights, then cleans your own caches |
| `clean-caches -DryRun` | Shows what would be removed and deletes nothing |
| `clean-caches -NoSystem` | Never asks for administrator rights |
| `clean-caches -SystemOnly` | Runs only the steps that need administrator rights |
| `clean-caches -Deep` | Also clears GPU shader caches and slow-to-rebuild caches |
| `clean-caches -NoPause` | Exits without waiting for Enter |

The Linux spellings, such as `--dry-run`, work too. An option it does not know
stops the script before it deletes anything.

The last run is logged to `%LOCALAPPDATA%\clean-caches\last-run.log`.

## How it uses sudo

Three wrong passwords lock sudo for 10 minutes on a default Arch setup, so the
script opens the sudo prompt at most once per run. It checks for a lockout first, and it
never calls sudo without a real terminal. If you decline or the password is
refused, your user caches are still cleaned.

## How it uses administrator rights on Windows

The script asks you in the terminal first, then opens one Windows prompt for all
three system steps. If you decline either one, your own caches are still cleaned.
It never opens the prompt in a dry run, or when nobody is at the terminal to
answer.

## Tests

`tests/linux.sh` cleans a fake home folder and `tests/windows.ps1` cleans a fake
profile. Both are filled with decoy documents, logins and links, and the tests
check that exactly the expected files are gone.

The Windows version was tested this way in GitHub's Windows runner, with
PowerShell 5.1 and 7. It has not been run on a personal PC yet, so run the
preview first and read what it lists.

## Known limitations

- Explorer keeps some thumbnail and icon files open. Those are skipped.
- On Windows, only the default cache folders are cleaned. If you moved one with a
  setting such as `PIP_CACHE_DIR`, or point `TEMP` somewhere else, that place is
  left alone.
- `--purge-pkg-cache` and `--check-sudo` exist only on Linux, and so do the
  Wine, emulator and Flatpak steps.

## License

[MIT](LICENSE)
