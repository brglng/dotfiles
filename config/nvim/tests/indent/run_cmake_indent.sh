#!/bin/sh
# Headless CMake indent fixture test for Vim and Neovim.
#
# Usage: run_cmake_indent.sh [vim] [nvim]   (default: both)
#
# Vim runs with a minimal setup (this config on 'runtimepath', filetype
# plugin indent on) and cmake_indent_driver.vim.  Neovim runs the real config
# (init.lua) and cmake_indent_driver.lua, so the treesitter fallback and the
# FileType autocmd are exercised as in daily use.

set -u

here=$(cd "$(dirname "$0")" && pwd)
nvim_dir=$(cd "$here/../.." && pwd)
fixtures="$here/cmake"
editors=${*:-vim nvim}
status=0

# A $VIMRUNTIME/$VIM inherited from a Neovim session would point Vim at the
# Neovim runtime (and vice versa); let each editor find its own.
unset VIMRUNTIME VIM

run_editor() {
    editor=$1
    out=$2
    case $editor in
        vim)
            CMAKE_INDENT_OUT=$out vim -N -u NONE -i NONE -n -es \
                --cmd "set runtimepath^=$nvim_dir runtimepath+=$nvim_dir/after" \
                --cmd 'filetype plugin indent on' \
                -S "$here/cmake_indent_driver.vim" </dev/null >/dev/null 2>&1
            ;;
        nvim)
            CMAKE_INDENT_OUT=$out BRGLNG_DOTFILES_DIR=$(cd "$nvim_dir/../.." && pwd) \
                nvim --headless -i NONE -n -u "$nvim_dir/init.lua" \
                "$out/full.cmake" -c "luafile $here/cmake_indent_driver.lua" \
                </dev/null >/dev/null 2>&1
            ;;
        *)
            echo "unknown editor: $editor" >&2
            return 1
            ;;
    esac
}

for editor in $editors; do
    out=$(mktemp -d "${TMPDIR:-/tmp}/cmake-indent-$editor.XXXXXX")
    cp "$fixtures/expected.cmake" "$out/full.cmake"
    cp "$fixtures/custom.input.cmake" "$out/custom.cmake"
    cp "$fixtures/typing_custom.input.cmake" "$out/typing_custom.cmake"
    cp "$fixtures/control_flow.input.cmake" "$out/control_flow.cmake"
    cp "$fixtures/bare_keyword.input.cmake" "$out/bare_keyword.cmake"
    cp "$fixtures/literal.input.cmake" "$out/literal.cmake"

    run_editor "$editor" "$out"

    failed=0
    if [ -f "$out/error.txt" ]; then
        echo "[$editor] driver error:"
        cat "$out/error.txt"
        failed=1
    fi
    checks="full:expected custom:custom.expected
        typing_custom:typing_custom.expected
        control_flow:control_flow.expected
        bare_keyword:bare_keyword.expected"
    # Multi-line literals are detected through the treesitter tree, which
    # only Neovim has.
    if [ "$editor" = nvim ]; then
        checks="$checks literal:literal.expected"
    fi
    for check in $checks; do
        actual="$out/${check%%:*}.cmake"
        expected="$fixtures/${check#*:}.cmake"
        if diff -u "$expected" "$actual"; then
            echo "[$editor] ${check%%:*}: ok"
        else
            echo "[$editor] ${check%%:*}: FAILED"
            failed=1
        fi
    done

    if [ "$failed" -eq 0 ]; then
        rm -rf "$out"
    else
        [ -f "$out/info.txt" ] && echo "[$editor] indentexpr/indentkeys: $(tr '\n' ' ' < "$out/info.txt")"
        echo "[$editor] outputs kept in $out"
        status=1
    fi
done

exit $status
