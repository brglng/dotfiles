#!/bin/bash
# Standalone Lua fixture suite; never processes files outside its temporary root.
set -eu
[[ "$(/usr/bin/uname -s)" == Darwin ]] || { echo 'macOS metadata tests require Darwin' >&2; exit 1; }
source_dir=$(cd "$(dirname "$0")/.." && pwd -P)
root=$(mktemp -d "${TMPDIR:-/tmp}/decrypt-lua-tests.XXXXXX")
root=$(cd "$root" && pwd -P)
trap 'rm -rf "$root"' EXIT
nvim --headless -u NONE -l "$source_dir/tests/decrypt_files.lua" "$source_dir/decrypt_files.lua" "$root"
echo 'All isolated Lua decryption fixture tests passed.'
