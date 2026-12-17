#!/usr/bin/env bash
# Builds a flashable Calliope mini 1/2 hex against THIS checkout of microbit-dal.
#
# microbit-dal is a library; it only compiles as part of an application. This script
# copies a staged yotta application (default: the Blocks editor's DAL runtime,
# blocks-runtime-dal, with all other yotta modules and the target already installed)
# into a per-checkout build directory in WSL, puts this checkout in as its
# yotta_modules/microbit-dal, and runs `yotta build` in the pext/yotta Docker image,
# offline. The hex files are copied to build/obeya/ in this checkout (gitignored).
#
# Run it inside WSL, from the checkout's root. From Git Bash or PowerShell on Windows:
#   wsl.exe --cd "$PWD" -e bash .obeya/build-hex.sh                  # Blocks runtime, incremental
#   wsl.exe --cd "$PWD" -e bash .obeya/build-hex.sh --clean          # after a header change
#   wsl.exe --cd "$PWD" -e bash .obeya/build-hex.sh --app <dir>      # your own test program
#
# Options:
#   --clean          throw the previous build away first (needed after a header/layout change)
#   --app <dir>      build the .cpp/.h files in <dir> (a WSL path, or relative to the
#                    checkout) as the application instead of the Blocks runtime's source/,
#                    e.g. a main.cpp that exercises a change and prints over serial
#   --microbit <dir> use the microbit wrapper (uBit) from <dir> instead of the staged one
#                    (calliope-mini/microbit#v2.2.0-rc6-calliope.rc5)
# Environment: DAL_TEST_APP names another staged yotta application (a WSL path).
set -euo pipefail

DAL="$(cd "$(dirname "$0")/.." && pwd)"
APP_SRC="${DAL_TEST_APP:-$HOME/cdev-build-blocks-dal}"
IMAGE="pext/yotta:update-yotta3"

clean=0; app=""; microbit=""
while [ $# -gt 0 ]; do
  case "$1" in
    --clean) clean=1 ;;
    --app) app="$(cd "$2" && pwd)"; shift ;;
    --microbit) microbit="$(cd "$2" && pwd)"; shift ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

if [ ! -f "$APP_SRC/module.json" ] || [ ! -d "$APP_SRC/yotta_modules" ] || [ ! -d "$APP_SRC/yotta_targets" ]; then
  echo "No staged yotta application at $APP_SRC (module.json, yotta_modules/, yotta_targets/)." >&2
  exit 2
fi

# One build directory per checkout and application, so workers never share one.
KEY="$(printf '%s|%s|%s' "$DAL" "$app" "$microbit" | md5sum | cut -c1-12)"
WORK="$HOME/.cache/obeya-dal-build/$KEY"
OUT="$DAL/build/obeya"
mkdir -p "$WORK/app"
[ "$clean" = 1 ] && rm -rf "$WORK/app/build"

# The application with its other modules and target ...
rsync -a --delete --exclude /build --exclude /yotta_modules/microbit-dal --exclude .git \
  "$APP_SRC/" "$WORK/app/"
if [ -n "$app" ]; then
  rsync -a --delete --exclude .git "$app/" "$WORK/app/source/"
fi
if [ -n "$microbit" ]; then
  rsync -a --delete --exclude /build --exclude .git "$microbit/" "$WORK/app/yotta_modules/microbit/"
fi
# ... and this checkout as its microbit-dal. Copied, not mounted: building on /mnt/* is
# slow, and its clock skew makes make skip objects whose headers changed.
mkdir -p "$WORK/app/yotta_modules/microbit-dal"
rsync -a --delete --exclude /build --exclude .git --exclude /yotta_modules --exclude /yotta_targets \
  --exclude /.obeya --exclude /downloads --exclude /screenshots \
  "$DAL/" "$WORK/app/yotta_modules/microbit-dal/"

echo "=== yotta build: ${app:-$(basename "$APP_SRC")} with microbit-dal from $DAL ==="
status=0
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$WORK/app":/src "$IMAGE" \
  bash -c 'cd /src && git config --global --add safe.directory "*" 2>/dev/null; yotta --plain build' \
  > "$WORK/build.log" 2>&1 || status=$?
grep -E "error:|Linking CXX executable" "$WORK/build.log" | cut -c1-240 || true
if [ "$status" != 0 ]; then
  echo "=== BUILD FAILED (exit $status). Full log: $WORK/build.log. Last lines: ===" >&2
  tail -40 "$WORK/build.log" | cut -c1-400 >&2
  exit 1
fi

mkdir -p "$OUT"
rm -f "$OUT"/*.hex
cp "$WORK"/app/build/*/source/*.hex "$OUT/"
cp "$WORK/build.log" "$OUT/build.log"
echo "=== OK: hex files in $OUT (flash the *-combined.hex) ==="
ls -l "$OUT"/*.hex
