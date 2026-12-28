# Changelog

## [1.1.0] (2026-12-28)

### Added

- A version for Windows 10 and 11, `clean-caches.ps1` with a `clean-caches.cmd` launcher. It runs in the Windows PowerShell 5.1 that comes with Windows and in PowerShell 7.
- It clears the Recycle Bin, thumbnails, browser, media, chat, developer, package manager and Steam caches, old temporary files and old crash reports, and shows what each step freed.
- With administrator rights it also clears old Windows temp files, update downloads and system crash dumps. It asks at most once per run, and never in a dry run.
- `-Deep` adds GPU shader caches, Gradle, Playwright browsers and LM Studio's updater.
- `install.cmd` copies the program to your user folder and adds a normal run, a preview, a run without administrator rights and a deep clean to the Start menu. `install.cmd -Uninstall` removes them.
- Tests that clean a fake home folder on Linux and a fake profile on Windows, and check that nothing else is gone.

### Changed

- The Linux archive is now named `Clean-Caches-v1.1.0-linux.tar.gz`. The Linux script itself is the same as in 1.0.0.

## [1.0.0] (2026-12-28)

First public release, for KDE on CachyOS and Arch.

### Added

- Clears browser, media, developer, AUR, pacman, Wine and emulator caches in 12 steps, and shows what each one freed.
- `--dry-run` lists what would go without deleting anything.
- Skips a browser's or app's cache while it is open, and leaves AUR build folders alone while a package manager is running.
- Opens the sudo prompt at most once, and checks for a lockout first.
- `--deep` also clears GPU shader caches.
- `install.sh` adds **Clean Cache & Temp Files** to the app menu without root.
