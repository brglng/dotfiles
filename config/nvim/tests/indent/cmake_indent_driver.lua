-- Neovim driver for run_cmake_indent.sh (Vim uses cmake_indent_driver.vim).
--
-- Runs inside the real config.  $CMAKE_INDENT_OUT holds copies of the
-- fixtures (full.cmake, custom.cmake, typing_custom.cmake); each is
-- indented in place and written back for diffing.

local out = vim.env.CMAKE_INDENT_OUT

local function lua_indentexpr_ready()
    return vim.bo.indentexpr:find('treesitter_indent', 1, true) ~= nil
end

local function load(file)
    vim.cmd('silent edit! ' .. vim.fn.fnameescape(file))
    -- The real config installs the Lua indentexpr from a scheduled callback.
    -- Plugin config errors raised while lazy-loading (e.g. image.nvim without
    -- a terminal) must not abort the test, hence the retries.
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

local function type_keys(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), 'tx', false)
end

--- indentexpr must be last set from Lua, and neither indentexpr nor
--- indentkeys may be last set from one of our Vimscript files.
local function check_option_origin()
    local report = {}
    for _, opt in ipairs({ 'indentexpr', 'indentkeys' }) do
        local text = vim.api.nvim_exec2('verbose setlocal ' .. opt .. '?', { output = true }).output
        report[#report + 1] = text
        if opt == 'indentexpr' and not text:find('Last set from Lua', 1, true) then
            error(opt .. ' not set from Lua:\n' .. text)
        end
        if text:find('after/indent/cmake.vim', 1, true)
            or text:find('autoload/brglng/cmake_indent.vim', 1, true) then
            error(opt .. ' set from our Vimscript:\n' .. text)
        end
    end
    return report
end

local function run()
    -- 1. Strip all indentation, reindent everything.
    load(out .. '/full.cmake')
    vim.cmd([[silent! %s/^[ \t]\+//e]])
    vim.cmd('normal! gg=G')
    vim.cmd('silent write')

    -- 2. Reindent only the lines tagged '# reindent' in a pre-indented buffer
    --    (custom sibling indentation must be followed).
    load(out .. '/custom.cmake')
    for lnum = 1, vim.api.nvim_buf_line_count(0) do
        if vim.fn.getline(lnum):find('# reindent%s*$') then
            vim.cmd(lnum .. 'normal! ==')
        end
    end
    vim.cmd('silent write')

    -- 3. The first argument is hand-indented to 6 columns: <CR> at its end
    --    must not reindent it, and the next line copies it.
    load(out .. '/typing_custom.cmake')
    type_keys('GA<CR>b<Esc>')
    vim.cmd('silent write')

    local report = check_option_origin()
    vim.fn.writefile(vim.split(table.concat(report, '\n'), '\n'), out .. '/info.txt')
end

local ok, err = xpcall(run, debug.traceback)
if not ok then
    vim.fn.writefile(vim.split(tostring(err), '\n'), out .. '/error.txt')
end
vim.cmd('qall!')
