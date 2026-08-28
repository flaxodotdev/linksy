#!/bin/sh
# linksy install script — downloads a prebuilt binary for your platform.
# Usage: curl -fsSL https://raw.githubusercontent.com/flaxodotdev/linksy/main/install.sh | sh
#
# Or clone and build from source:
#   git clone https://github.com/flaxodotdev/linksy.git && cd linksy && zig build -Doptimize=ReleaseSafe
set -e

REPO="flaxodotdev/linksy"
INSTALL_DIR="${LINKSY_INSTALL_DIR:-$HOME/.local/bin}"

# --- Detect platform -------------------------------------------------------
OS="$(uname -s)"
ARCH="$(uname -m)"

case "$ARCH" in
    arm64|aarch64) arch="aarch64" ;;
    x86_64|amd64)  arch="x86_64"  ;;
    *)
        echo "error: unsupported architecture: $ARCH" >&2
        exit 1
        ;;
esac

case "$OS" in
    Darwin)            target="${arch}-macos" ;;
    Linux)             target="${arch}-linux" ;;
    *)
        echo "error: unsupported OS: $OS (linksy supports macOS and Linux)" >&2
        exit 1
        ;;
esac

echo "Detected platform: $target"

# --- Try prebuilt binary from GitHub releases ------------------------------
# Check for the latest release tag.
TAG="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" 2>/dev/null \
    | grep '"tag_name"' | head -1 | sed -E 's/.*"tag_name"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/')"

if [ -n "$TAG" ]; then
    URL="https://github.com/${REPO}/releases/download/${TAG}/linksy-${target}"
    echo "Downloading linksy ${TAG} for ${target}..."
    if curl -fsSL "$URL" -o /tmp/linksy-download; then
        mkdir -p "$INSTALL_DIR"
        mv /tmp/linksy-download "$INSTALL_DIR/linksy"
        chmod +x "$INSTALL_DIR/linksy"
        echo ""
        echo "Installed linksy to $INSTALL_DIR/linksy"
        echo "Make sure $INSTALL_DIR is on your PATH."
        echo ""
        echo "  linksy          # interactive TUI"
        echo "  linksy help      # see all commands"
        exit 0
    fi
    echo "Prebuilt binary not found for this release, trying main branch..."
fi

# --- Fallback: download from main branch raw binary ------------------------
URL="https://raw.githubusercontent.com/${REPO}/main/dist/${target}/bin/linksy"
echo "Downloading linksy (main) for ${target}..."
if curl -fsSL "$URL" -o /tmp/linksy-download 2>/dev/null; then
    mkdir -p "$INSTALL_DIR"
    mv /tmp/linksy-download "$INSTALL_DIR/linksy"
    chmod +x "$INSTALL_DIR/linksy"
    echo ""
    echo "Installed linksy to $INSTALL_DIR/linksy"
    echo "Make sure $INSTALL_DIR is on your PATH."
    exit 0
fi

# --- Fallback: build from source -------------------------------------------
echo ""
echo "No prebuilt binary available for $target."
echo "Building from source..."
echo ""

if ! command -v zig >/dev/null 2>&1; then
    echo "error: zig is not installed. Install Zig 0.16+ from https://ziglang.org" >&2
    exit 1
fi

TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

git clone --depth 1 "https://github.com/${REPO}.git" "$TMPDIR/linksy"
cd "$TMPDIR/linksy"
zig build -Doptimize=ReleaseSafe

mkdir -p "$INSTALL_DIR"
cp zig-out/bin/linksy "$INSTALL_DIR/linksy"
chmod +x "$INSTALL_DIR/linksy"

echo ""
echo "Installed linksy to $INSTALL_DIR/linksy"
echo "Make sure $INSTALL_DIR is on your PATH."
