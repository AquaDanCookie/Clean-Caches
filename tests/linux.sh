#!/usr/bin/env bash
# Runs the bash version in a fake home folder full of decoys and checks that
# exactly the expected files are gone.
#   tests/linux.sh [path to clean-caches]
set -euo pipefail

script=$(realpath "${1:-$(dirname "$0")/../clean-caches}")
base=$(mktemp -d)
trap 'rm -rf -- "$base"' EXIT
home="$base/home [1] user"
stubs=$base/stubs
failures=0

# These would reach outside the fake home, so stand-ins record any call.
mkdir -p "$stubs"
for tool in sudo gio flatpak paccache kbuildsycoca6 journalctl; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\nexit 1\n' "$tool" "$base" > "$stubs/$tool"
done
printf '#!/bin/sh\necho "Nothing unused to uninstall"\n' > "$stubs/flatpak"
chmod +x "$stubs"/*

check() {
    if "${@:2}"; then echo "ok    $1"; else echo "FAIL  $1"; failures=$((failures + 1)); fi
}

normal=(
    ".local/share/Trash/files/old thing.txt"
    ".local/share/Trash/info/old thing.txt.trashinfo"
    ".cache/thumbnails/large/a.png"
    ".cache/chromium/Default/Cache/data [1] *.bin"
    ".cache/mozilla/firefox/ab.default/cache2/x"
    ".cache/spotify/Data/aa/song"
    ".cache/spotify/Browser/Code Cache/x"
    ".cache/pip/http/x"
    ".cache/uv/archive/x"
    ".npm/_cacache/x"
    ".cargo/registry/cache/index/a.crate"
    ".cache/yay/pkg/PKGBUILD"
    ".cache/icon-cache.kcache"
    ".cache/ksycoca6_en_x"
)
deep=(".cache/mesa_shader_cache/ab/x" ".cache/nvidia/GLCache/x")
keep=(
    "Documents/letter.odt" "Documents/[draft] notes.txt" "Downloads/setup.run"
    "Documents/vault/secret.txt" ".config/chromium/Default/Login Data"
    ".config/chromium/Default/Cookies" ".mozilla/firefox/ab.default/logins.json"
    ".cache/spotify/Browser/Cookies" ".cache/fish/completions/x" ".cache/unknown-app/x"
    ".cargo/bin/tool" ".cargo/credentials.toml" ".ssh/id_ed25519" ".npm/_logs/x"
)

list() { (cd "$home" && find . -type f ! -path './.local/state/*' -printf '%P\n' | LC_ALL=C sort); }

run() {
    env -i HOME="$home" PATH="$stubs:/usr/bin:/bin" TERM=dumb LANG=C.UTF-8 USER="$(id -un)" \
        XDG_RUNTIME_DIR="$base" XDG_STATE_HOME="$home/.local/state" XDG_DATA_HOME="$home/.local/share" \
        XDG_CACHE_HOME="$home/.cache" XDG_CONFIG_HOME="$home/.config" \
        bash "$script" --no-system --no-pause "$@" < /dev/null
}

# removed <name> <expected path>...
removed() {
    local name=$1; shift
    printf '%s\n' "$@" | sed '/^$/d' | LC_ALL=C sort > "$base/expected"
    list > "$base/after"
    LC_ALL=C comm -23 "$base/before" "$base/after" > "$base/gone"
    if ! diff "$base/expected" "$base/gone"; then
        echo "FAIL  $name"; failures=$((failures + 1))
    else
        echo "ok    $name ($(wc -l < "$base/gone") files removed)"
    fi
}

for f in "${normal[@]}" "${deep[@]}" "${keep[@]}"; do
    mkdir -p "$home/$(dirname "$f")"
    head -c 6000 /dev/zero > "$home/$f"
done
ln -s "$home/Documents/vault" "$home/.cache/pip/link"
ln -s "$home/Documents/vault" "$home/.cache/go-build"
list > "$base/before"

status=0; run --dry-rum > "$base/out" || status=$?
check "a mistyped option stops the script" [ "$status" -eq 2 ]
removed "a mistyped option removes nothing" ""

run --dry-run --deep | tee "$base/out"
check "dry run says so" grep -q 'Nothing was deleted' "$base/out"
removed "dry run removes nothing" ""

run | tee "$base/out"
check "normal run finishes" grep -q 'Reclaimed by this run' "$base/out"
removed "normal run" "${normal[@]}"

run --deep | tee "$base/out"
removed "deep run" "${normal[@]}" "${deep[@]}"

check "sudo was never called" bash -c '! grep -q "^sudo" "$1" 2>/dev/null' _ "$base/calls"
if (( failures )); then echo "$failures check(s) failed"; exit 1; fi
echo "All checks passed"
