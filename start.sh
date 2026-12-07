#!/usr/bin/env bash
# ======================================================================
#  StrixCharts launcher for Linux (and macOS). Run it with:  bash start.sh
#  First start: downloads a private copy of Python (about 300 MB) into
#  this folder. Nothing is installed system-wide. Later starts take a
#  few seconds.
# ======================================================================

# Started with "sh start.sh" instead of bash? Hand over to bash.
if [ -z "${BASH_VERSION:-}" ]; then exec bash "$0" "$@"; fi

set -u

# The folder this script is in, following one symlink if it was linked elsewhere.
_src="${BASH_SOURCE[0]:-$0}"
while [ -L "$_src" ]; do
  _dir="$(cd -P "$(dirname "$_src")" && pwd)"
  _src="$(readlink "$_src")"
  case "$_src" in /*) ;; *) _src="$_dir/$_src" ;; esac
done
cd -P "$(dirname "$_src")" || exit 1

UV_VERSION="0.13.6"
TOOLS="$PWD/.tools"
UV="$TOOLS/uv/uv"
PY="$PWD/.venv/bin/python"

# keep everything uv downloads inside this folder, and use the system certificate store
export UV_PYTHON_INSTALL_DIR="$TOOLS/python"
export UV_CACHE_DIR="$TOOLS/cache"
export UV_NATIVE_TLS=1
export UV_NO_CONFIG=1

say() { printf '  %s\n' "$*"; }

# Keep the window open on an error, but only when a person is watching.
pause_here() {
  if [ -t 0 ] && [ -t 1 ]; then
    printf '\n  Press Enter to close...'
    read -r _ || true
  fi
}

fail() {
  echo
  say "Something went wrong (see the messages above)."
  say "Check your internet connection and try again. If it keeps failing,"
  say 'delete the ".venv" and ".tools" folders next to start.sh and retry.'
  echo
  pause_here
  exit 1
}

# download <url> <destination>
download() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 3 --connect-timeout 20 -o "$2" "$1"
  elif command -v wget >/dev/null 2>&1; then
    wget -q -T 20 -O "$2" "$1"
  else
    say "Neither curl nor wget is installed, so nothing can be downloaded."
    say "Install one of them (for example: sudo apt install curl) and try again."
    return 1
  fi
}

# The uv build for this machine: uv-<target>.tar.gz
uv_target() {
  local os arch libc
  os="$(uname -s)"
  arch="$(uname -m)"
  libc="gnu"
  if [ "$os" = "Linux" ]; then
    # Alpine and other musl systems need their own build (their loader is named ld-musl-<arch>.so.1)
    if ls /lib/ld-musl-*.so.1 >/dev/null 2>&1 \
       || { command -v ldd >/dev/null 2>&1 && ldd --version 2>&1 | grep -qi musl; }; then
      libc="musl"
    fi
  fi
  case "$os:$arch" in
    Linux:x86_64)                     echo "x86_64-unknown-linux-$libc" ;;
    Linux:aarch64|Linux:arm64)        echo "aarch64-unknown-linux-$libc" ;;
    Linux:armv7l|Linux:armv7*)        echo "armv7-unknown-linux-gnueabihf" ;;
    Linux:i686|Linux:i386)            echo "i686-unknown-linux-$libc" ;;
    Linux:riscv64)                    echo "riscv64gc-unknown-linux-gnu" ;;
    Linux:ppc64le)                    echo "powerpc64le-unknown-linux-gnu" ;;
    Darwin:x86_64)                    echo "x86_64-apple-darwin" ;;
    Darwin:arm64)                     echo "aarch64-apple-darwin" ;;
    *) return 1 ;;
  esac
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | cut -d' ' -f1
  else
    echo ""   # nothing to check with; the download itself already succeeded
  fi
}

install_uv() {
  local target url tmp expect got
  if ! target="$(uv_target)"; then
    say "This computer's type ($(uname -s) $(uname -m)) is not one StrixCharts can set up automatically."
    say "Please open an issue at https://github.com/strix-systems/StrixCharts with this line."
    return 1
  fi
  url="https://github.com/astral-sh/uv/releases/download/$UV_VERSION/uv-$target.tar.gz"

  tmp="$(mktemp -d)" || return 1
  say "First start: downloading the setup tool (uv $UV_VERSION)..."
  if ! download "$url" "$tmp/uv.tar.gz"; then
    say "Could not download $url"
    rm -rf "$tmp"
    return 1
  fi
  expect=""
  if download "$url.sha256" "$tmp/uv.tar.gz.sha256" 2>/dev/null; then
    expect="$(cut -d' ' -f1 < "$tmp/uv.tar.gz.sha256" 2>/dev/null | tr -d '\r')"
  fi
  got="$(sha256_of "$tmp/uv.tar.gz")"
  if [ -z "$expect" ] || [ -z "$got" ]; then
    # No checksum file, or no tool to compare one with: say so rather than pretend it was checked.
    say "Could not verify the setup tool download (no checksum to compare it with); continuing."
  elif [ "$expect" != "$got" ]; then
    say "The setup tool download is damaged (checksum mismatch)."
    say "Tried $url"
    rm -rf "$tmp"
    return 1
  fi
  if ! tar -xzf "$tmp/uv.tar.gz" -C "$tmp" || [ ! -x "$tmp/uv-$target/uv" ]; then
    say "Could not unpack $url"
    rm -rf "$tmp"
    return 1
  fi
  mkdir -p "$TOOLS" && rm -rf "$TOOLS/uv" && mv "$tmp/uv-$target" "$TOOLS/uv"
  local ok=$?
  rm -rf "$tmp"
  [ "$ok" -eq 0 ] || return 1
}

echo
echo "  StrixCharts - order flow charts for Binance USDT-M futures"
echo "  ---------------------------------------------------------"
echo

# Already set up and up to date? Then just run.
if [ -x "$PY" ] && cmp -s "requirements.txt" ".venv/requirements.installed" 2>/dev/null; then
  :
else
  # Copied from another computer (a Windows uv, or an arm64 one on an x86_64 machine)? Fetch this machine's.
  if [ -x "$UV" ] && ! "$UV" --version >/dev/null 2>&1; then
    say "The setup tool in .tools does not run on this computer; fetching it again..."
    rm -rf "$TOOLS/uv"
  fi
  [ -x "$UV" ] || install_uv || fail

  # A .venv built on Windows (or on another machine) has no bin/python: start it over.
  if [ -d .venv ] && [ ! -x "$PY" ]; then
    say "The existing .venv was made on another system; rebuilding it..."
    rm -rf .venv
  fi

  if [ ! -x "$PY" ]; then
    say "Setting up a private Python for StrixCharts (one time only)..."
    "$UV" venv --quiet --python 3.13 --python-preference only-managed .venv || fail
  fi

  say "Installing components..."
  "$UV" pip install --quiet --python "$PY" -r requirements.txt || fail
  cp -f requirements.txt ".venv/requirements.installed" || fail
  say "Setup complete."
  echo
fi

"$PY" -m server "$@"
status=$?

# Ctrl+C while the app runs is a normal way to stop it, not an error.
case "$status" in
  0|130|143) exit "$status" ;;
esac

echo
say "StrixCharts stopped because of an error (see the messages above)."
say "Run start.sh again to start it. If it keeps happening, the"
say "messages above say what went wrong."
echo
pause_here
exit "$status"
