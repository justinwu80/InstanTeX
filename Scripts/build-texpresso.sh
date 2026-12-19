#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor/texpresso"
REPO_URL="${TEXPRESSO_REPO:-https://github.com/let-def/texpresso.git}"
REVISION="${TEXPRESSO_REF:-e8df7709077b2f86f6e16e6c86ceefb86de06f8d}"
PATCH="$ROOT/Scripts/texpresso-live.patch"

echo "==> InstanTeX: building TeXpresso"

if [[ "${1:-}" != --local ]]; then
  if ! command -v brew >/dev/null 2>&1; then
    echo "Homebrew is required. Install from https://brew.sh" >&2
    exit 1
  fi

  echo "==> Ensuring dependencies (mupdf-tools, SDL2, pkg-config)"
  brew list mupdf-tools >/dev/null 2>&1 || brew install mupdf-tools
  brew list mupdf >/dev/null 2>&1 || brew install mupdf || true
  brew list sdl2 >/dev/null 2>&1 || brew install sdl2
  brew list pkg-config >/dev/null 2>&1 || brew install pkg-config

  if [[ ! -d "$VENDOR/.git" ]]; then
    echo "==> Fetching TeXpresso $REVISION"
    git init "$VENDOR"
    git -C "$VENDOR" remote add origin "$REPO_URL"
    git -C "$VENDOR" fetch --depth 1 origin "$REVISION"
    git -C "$VENDOR" checkout --detach FETCH_HEAD
    git -C "$VENDOR" submodule update --init --recursive
  fi
fi

if [[ ! -f "$VENDOR/src/frontend/driver.c" ]]; then
  echo "TeXpresso source is missing. Run Scripts/build-texpresso.sh to fetch it." >&2
  exit 1
fi
if git -C "$VENDOR" apply --reverse --check "$PATCH" 2>/dev/null; then
  echo "==> InstanTeX live preview patch is already applied"
else
  # Git applies the patch atomically and leaves an incompatible checkout untouched.
  git -C "$VENDOR" apply "$PATCH"
fi

echo "==> Compiling texpresso + texpresso-xetex"
make -C "$VENDOR" texpresso
make -C "$VENDOR" texpresso-xetex

BIN="$VENDOR/build/texpresso"
XE="$VENDOR/build/texpresso-xetex"

if [[ ! -x "$BIN" || ! -x "$XE" ]]; then
  echo "Build finished but binaries missing under $VENDOR/build" >&2
  ls -la "$VENDOR/build" || true
  exit 1
fi

# Convenience copies for InstanTeX locator + app packaging
mkdir -p "$ROOT/.build/texpresso"
cp -f "$BIN" "$XE" "$ROOT/.build/texpresso/"
chmod +x "$ROOT/.build/texpresso/texpresso" "$ROOT/.build/texpresso/texpresso-xetex"
printf '6\n' > "$VENDOR/build/texpresso.preview"
cp -f "$VENDOR/build/texpresso.preview" "$ROOT/.build/texpresso/"

echo "==> TeXpresso ready:"
echo "    $BIN"
echo "    $XE"
echo "    (also copied to $ROOT/.build/texpresso/)"
