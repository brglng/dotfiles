-- Neovim driver for run_c_indent.sh (Vim uses c_indent_driver.vim).

local out = vim.env.C_INDENT_OUT

local function lua_indentexpr_ready()
    return vim.bo.indentexpr:find('treesitter_indent', 1, true) ~= nil
end

local function load(file)
    vim.cmd('silent edit! ' .. vim.fn.fnameescape(file))
    for _ = 1, 5 do
        pcall(vim.wait, 5000, lua_indentexpr_ready, 20)
        if lua_indentexpr_ready() then
            break
        end
    end
    if not lua_indentexpr_ready() then
        error('Lua indentexpr not installed: ' .. vim.bo.indentexpr)
    end
    vim.bo.shiftwidth = 2
    vim.bo.softtabstop = 2
    vim.bo.tabstop = 8
    vim.bo.expandtab = true
end

local function type_keys_noremap(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), 'ntx', false)
end

local function run()
    -- 1. Explicit reindent (gg=G): preprocessors snap to col 0, ordinary code
    --    after preprocessors keeps usual indentation.
    load(out .. '/full.cpp')
    vim.cmd('normal! gg=G')
    vim.cmd('silent write')

    -- 2. Typing '#' on untouched auto-indent snaps to col 0, and ordinary code
    --    typed right after preprocessor lines gets usual indentation.
    load(out .. '/typing_snap.cpp')
    vim.fn.cursor(1, 1)
    type_keys_noremap('o#define FOO 1<CR>int a = 1;<CR>#ifdef BAR<CR>int b = 2;<CR>#endif<CR>int c = 3;<Esc>')
    assert(vim.fn.search('foo(a,', 'w') > 0, 'foo(a, not found')
    type_keys_noremap('o#ifdef BAR<CR>b,<CR>#endif<CR>c);<Esc>')
    vim.cmd('silent write')

    -- 3. Manual Space/Tab before or after '#' in insert mode is preserved,
    --    and multi-line '#' continuations copy previous indent then restore
    --    surrounding block indent afterward.
    load(out .. '/typing_manual.cpp')
    assert(vim.fn.search('#if FOO', 'w') > 0, '#if FOO not found')
    type_keys_noremap('o  #define INDENTED_BY_SPACE(x) (x)<Esc>')
    assert(vim.fn.search('void f() {', 'w') > 0, 'void f() { not found')
    type_keys_noremap('o  #define EXTRA_INDENT 1<Esc>')
    assert(vim.fn.search('int anchor1;', 'w') > 0, 'int anchor1; not found')
    type_keys_noremap('o#define AFTER_INDENT<C-t>(x)<Esc>')
    assert(vim.fn.search('if (1) {', 'w') > 0, 'if (1) { not found')
    local cr = vim.keycode('<CR>')
    local esc = vim.keycode('<Esc>')
    vim.api.nvim_feedkeys('o#define N(x) \\' .. cr .. '  bar(x); \\' .. cr .. 'baz(x)' .. cr .. 'int nested_after = 2;' .. esc, 'ntx', false)
    vim.cmd('silent write')

    local report = {
        vim.api.nvim_exec2('verbose setlocal indentexpr?', { output = true }).output,
        vim.api.nvim_exec2('verbose setlocal indentkeys?', { output = true }).output,
    }
    vim.fn.writefile(vim.split(table.concat(report, '\n'), '\n'), out .. '/info.txt')
end

local ok, err = xpcall(run, debug.traceback)
if not ok then
    vim.fn.writefile(vim.split(tostring(err), '\n'), out .. '/error.txt')
end
vim.cmd('qall!')
