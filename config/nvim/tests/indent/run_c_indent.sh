#!/bin/sh
# Headless C/C++ indent fixture test for Vim and Neovim.
#
# Usage: run_c_indent.sh [vim] [nvim]   (default: both)

set -u

here=$(cd "$(dirname "$0")" && pwd)
nvim_dir=$(cd "$here/../.." && pwd)
fixtures="$here/c"
editors=${*:-vim nvim}
status=0

unset VIMRUNTIME VIM

run_editor() {
    editor=$1
    out=$2
    case $editor in
        vim)
            C_INDENT_OUT=$out vim -N -u NONE -i NONE -n -es \
                --cmd "set runtimepath^=$nvim_dir runtimepath+=$nvim_dir/after" \
                --cmd 'filetype plugin indent on' \
                -S "$here/c_indent_driver.vim" </dev/null >/dev/null 2>&1
            ;;
        nvim)
            C_INDENT_OUT=$out BRGLNG_DOTFILES_DIR=$(cd "$nvim_dir/../.." && pwd) \
                nvim --headless -i NONE -n -u "$nvim_dir/init.lua" \
                "$out/full.cpp" -c "luafile $here/c_indent_driver.lua" \
                </dev/null >/dev/null 2>&1
            ;;
        *)
            echo "unknown editor: $editor" >&2
            return 1
            ;;
    esac
}

for editor in $editors; do
    out=$(mktemp -d "${TMPDIR:-/tmp}/c-indent-$editor.XXXXXX")
    cp "$fixtures/full.input.cpp" "$out/full.cpp"
    cp "$fixtures/typing_snap.input.cpp" "$out/typing_snap.cpp"
    cp "$fixtures/typing_manual.input.cpp" "$out/typing_manual.cpp"

    run_editor "$editor" "$out"

    failed=0
    if [ -f "$out/error.txt" ]; then
        echo "[$editor] driver error:"
        cat "$out/error.txt"
        failed=1
    fi
    checks="full:full.expected
        typing_snap:typing_snap.expected
        typing_manual:typing_manual.expected"
    for check in $checks; do
        actual="$out/${check%%:*}.cpp"
        expected="$fixtures/${check#*:}.cpp"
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
