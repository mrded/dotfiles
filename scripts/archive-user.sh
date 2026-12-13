#!/bin/bash
# Hide a macOS user from the login window and Finder, then delete caches and
# other rebuildable data from their home folder.

[ -z "$1" ] && echo "Usage: sudo $0 /Users/<name>" && exit 1
[ "$(id -u)" -ne 0 ] && echo "Must be run with sudo" && exit 1

HOME_DIR="${1%/}"
USER_NAME="$(basename "$HOME_DIR")"

[ -d "$HOME_DIR" ] || { echo "Not found: $HOME_DIR"; exit 1; }

# Hide from login window and Finder
dscl . create "/Users/$USER_NAME" IsHidden 1
chflags hidden "$HOME_DIR"

# Delete caches and rebuildable data
cd "$HOME_DIR" || exit 1
rm -rf \
  Library/Caches \
  Library/Logs \
  Library/Developer \
  Library/Containers/com.docker.docker \
  "Library/Application Support/Claude" \
  "Library/Application Support/com.apple.container" \
  .cache .npm .nvm .bun .pnpm-store .Trash \
  2>/dev/null

du -sh "$HOME_DIR"
