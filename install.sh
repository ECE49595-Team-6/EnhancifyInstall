#!/usr/bin/env bash
# Copyright 2022 khanhas.
# Copyright 2023-present Spicetify contributors.
# Refactored for Safety and Best Practices

# Exit on error, undefined variables, and pipe failures
set -euo pipefail

# Get the directory where the script actually resides
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"

# Prevent running directly from the Home directory to avoid catastrophes
if [ "$SCRIPT_DIR" = "$HOME" ]; then
    echo "Error: Please do not run this script directly from your Home directory." >&2
    echo "Place the Enhancify files in their own folder, then run the script from inside there." >&2
    exit 1
fi

override_root=0
tag=""

# Argument parsing
for arg in "$@"; do
    case "$arg" in
        "--root") override_root=1 ;;
        -*)
            echo "Invalid option: $arg" >&2
            exit 1
            ;;
        *)
            tag="$arg"
            ;;
    esac
done

# Corrected logical check for root
is_root() {
    [ "$(id -u)" -eq 0 ]
}

if is_root && [ "$override_root" -eq 0 ]; then
    echo "This script was run under sudo or as root. It will now exit." >&2
    echo "Please execute the script without root access to avoid problems with Spicetify." >&2
    echo "To override this behavior, pass the '--root' parameter." >&2
    exit 1
fi

# Wipe existing log idiomatically
: > "$SCRIPT_DIR/install.log"

log() {
    echo "$1"
    echo "[$(date +'%H:%M:%S %Y-%m-%d')] $1" >> "$SCRIPT_DIR/install.log"
}

case "$(uname -sm)" in
    "Darwin x86_64") target="darwin-amd64" ;;
    "Darwin arm64") target="darwin-arm64" ;;
    "Linux x86_64") target="linux-amd64" ;;
    "Linux aarch64") target="linux-arm64" ;;
    *) 
        log "Unsupported platform $(uname -sm). x86_64 and arm64 binaries for Linux and Darwin are available."
        exit 1
        ;;
esac

# Check for dependencies robustly
for dep in curl tar grep sed cut; do
    if ! command -v "$dep" >/dev/null 2>&1; then
        log "Error: Dependency '$dep' is not installed!"
        exit 1
    fi
done

# Download URI and parsing latest tag safely using GitHub API
releases_uri="https://github.com/spicetify/cli/releases"
if [ -z "$tag" ]; then
    log "Fetching latest release tag..."
    tag=$(curl -s "https://api.github.com/repos/spicetify/cli/releases/latest" | grep -o '"tag_name": *"[^"]*"' | cut -d'"' -f4)
    if [ -z "$tag" ]; then
        log "Error: Failed to fetch the latest Spicetify tag."
        exit 1
    fi
fi

# Remove 'v' prefix if present
tag="${tag#v}"

log "FETCHING Version $tag"

download_uri="$releases_uri/download/v$tag/spicetify-$tag-$target.tar.gz"

# Locations
spicetify_install="$HOME/.spicetify"
exe="$spicetify_install/spicetify"
tar_file="$spicetify_install/spicetify.tar.gz"

# Installing
if [ ! -d "$spicetify_install" ]; then
    log "CREATING $spicetify_install"
    mkdir -p "$spicetify_install"
fi

log "DOWNLOADING $download_uri"
curl --fail --location --progress-bar --output "$tar_file" "$download_uri"

log "EXTRACTING $tar_file"
tar xzf "$tar_file" -C "$spicetify_install"

log "SETTING EXECUTABLE PERMISSIONS TO $exe"
chmod +x "$exe"

log "REMOVING $tar_file"
rm -f "$tar_file"

notfound() {
    cat << EOINFO
Manually add the directory to your \$PATH through your shell profile:
export SPICETIFY_INSTALL="$spicetify_install"
export PATH="\$PATH:$spicetify_install"
EOINFO
}

endswith_newline() {
    [ "$(tail -c 1 "$1" | wc -l)" -eq 1 ]
}

check() {
    local default_path="export PATH=\"\$PATH:$spicetify_install\""
    local shellrc="$HOME/$1"

    if [ "$1" = ".zshrc" ] && [ -n "${ZDOTDIR:-}" ]; then
        shellrc="$ZDOTDIR/$1"
    fi

    if [ ! -f "$shellrc" ]; then
        log "CREATING $shellrc"
        touch "$shellrc"
    fi

    if [ -f "$shellrc" ]; then
        if ! grep -q "$spicetify_install" "$shellrc"; then
            log "APPENDING $spicetify_install to PATH in $shellrc"
            if ! endswith_newline "$shellrc"; then
                echo >> "$shellrc"
            fi
            echo "${2:-$default_path}" >> "$shellrc"
            export PATH="$spicetify_install:$PATH"
        else
            log "Spicetify path already set in $shellrc, continuing..."
            export PATH="$spicetify_install:$PATH"
        fi
    else
        notfound
    fi
}

case "${SHELL:-}" in
    *zsh) check ".zshrc" ;;
    *bash)
        [ -f "$HOME/.bashrc" ] && check ".bashrc"
        [ -f "$HOME/.bash_profile" ] && check ".bash_profile"
    ;;
    *fish) check ".config/fish/config.fish" "fish_add_path $spicetify_install" ;;
    *) notfound ;;
esac

echo
log "Spicetify v$tag was installed successfully."

# ---- Enhancify Installation

# Ensure spicetify is available in current session
if ! command -v spicetify >/dev/null 2>&1; then
    export PATH="$spicetify_install:$PATH"
fi

if ! command -v spicetify >/dev/null 2>&1; then
    log "Error: spicetify command not found. Cannot proceed with Enhancify installation."
    exit 1
fi

log "Fetching Spicetify configuration path..."
# Running spicetify -c might fail if it's the first run; initialize if necessary
if ! SPICETIFY_PATH="$(spicetify -c 2>/dev/null)"; then
    log "Initializing Spicetify for the first time..."
    spicetify >/dev/null 2>&1 || true
    SPICETIFY_PATH="$(spicetify -c)"
fi

if [ -z "$SPICETIFY_PATH" ]; then
    log "Error: Could not determine Spicetify config path."
    exit 1
fi

DIR="$(dirname "$SPICETIFY_PATH")"
ENHANCIFY_FOLDER="CustomApps/Enhancify"
FULL_PATH="$DIR/$ENHANCIFY_FOLDER"

log "INSTALLING Enhancify to $FULL_PATH..."

if [ -d "$FULL_PATH" ]; then 
    log "Removing existing Enhancify installation..."
    rm -rf "$FULL_PATH"
fi

mkdir -p "$FULL_PATH"

# Safely copy files instead of moving them, ignoring the script itself and the log
for item in "$SCRIPT_DIR"/*; do
    item_name="$(basename "$item")"
    # Ensure it's actually an existing file/folder (in case glob is empty)
    if [ -e "$item" ] && [ "$item_name" != "$SCRIPT_NAME" ] && [ "$item_name" != "install.log" ]; then
        cp -r "$item" "$FULL_PATH/"
    fi
done

log "Applying Enhancify configuration..."
spicetify config custom_apps Enhancify
spicetify apply

log "Enhancify installation complete!"
