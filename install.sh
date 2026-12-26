#!/bin/bash
set -e

# Everything lands in a temp folder that cleans up after itself, even if we bail halfway.
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

WINDOWS_SHA256="a799270de65987271edf473f5fbfb2670011d21ce1bccafbe2ddd17775196497"
MACOS_SHA256="a9a3090e7eaf0eb8ddb50ede407b50401a298eb77b5b8f7cb98ea17bd4f0406d"

verify_sha256() {
    local actual
    if command -v sha256sum &> /dev/null; then
        actual="$(sha256sum < "$1" | cut -d' ' -f1)"
    else
        actual="$(shasum -a 256 < "$1" | cut -d' ' -f1)"
    fi

    if [[ "$actual" != "$2" ]]; then
        echo "Checksum mismatch for $(basename "$1"): expected $2, got $actual"
        exit 1
    fi
}

# -------------------------
# Linux
# -------------------------
if [[ "$OSTYPE" == "linux-gnu"* ]]; then
    if ! command -v wine &> /dev/null; then
        echo "Wine not installed. Install it first."
        exit 1
    fi

    echo "Downloading Windows installer..."
    curl -fL -o "$WORKDIR/DuckWorld-installer.exe" https://archive.org/download/duck-world-installer_202312/DuckWorld-installer.exe
    verify_sha256 "$WORKDIR/DuckWorld-installer.exe" "$WINDOWS_SHA256"

    echo "Running silent install with Wine..."
    # No stdin for wine: with curl | bash, that's this very script and it would eat the rest of it.
    wine "$WORKDIR/DuckWorld-installer.exe" /S < /dev/null

    INSTALL_DIR="${WINEPREFIX:-$HOME/.wine}/drive_c/Program Files (x86)/DuckWorld"
    TARGET="$INSTALL_DIR/DuckWorld_Data/Managed"
fi

# -------------------------
# macOS
# -------------------------
if [[ "$OSTYPE" == "darwin"* ]]; then
    echo "Downloading macOS version..."
    curl -fL -o "$WORKDIR/DuckWorld.dmg" https://archive.org/download/duck-world-installer_202312/DuckWorld.app.dmg
    verify_sha256 "$WORKDIR/DuckWorld.dmg" "$MACOS_SHA256"

    hdiutil attach "$WORKDIR/DuckWorld.dmg"
    cp -R /Volumes/DuckWorld/DuckWorld.app /Applications/
    hdiutil detach /Volumes/DuckWorld

    TARGET="/Applications/DuckWorld.app/Contents/Resources/Data/Managed"
fi

if [[ -z "${TARGET:-}" ]]; then
    echo "Unsupported OS: $OSTYPE"
    exit 1
fi

# -------------------------
# DLL patch
# -------------------------
DLL="$TARGET/Assembly-CSharp.dll"
if [[ ! -f "$DLL" ]]; then
    echo "DuckWorld was not found at $TARGET"
    exit 1
fi

echo "Downloading patched DLL..."
curl -fL -o "$WORKDIR/Assembly-CSharp.dll" https://github.com/WhiteMCWizard/DuckWorld-Offline/releases/latest/download/Assembly-CSharp.dll

echo "Copying DLL..."
# Keep an existing backup: by now the current DLL could be a patched one.
if [[ ! -e "$DLL.original" ]]; then
    cp "$DLL" "$DLL.original"
fi
cp "$WORKDIR/Assembly-CSharp.dll" "$DLL"

echo "Done!"
