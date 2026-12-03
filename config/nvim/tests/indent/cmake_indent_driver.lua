-- Neovim driver for run_cmake_indent.sh (Vim uses cmake_indent_driver.vim).
--
-- Runs inside the real config.  $CMAKE_INDENT_OUT holds copies of the
-- fixtures (full.cmake, custom.cmake, typing_custom.cmake,
-- control_flow.cmake, bare_keyword.cmake, literal.cmake); each is indented
-- in place and written back for diffing.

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

--- Like type_keys(), but ignores mappings so insert-mode plugins
--- (autopairs, completion) cannot alter the typed text.
local function type_keys_noremap(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), 'ntx', false)
end

--- indentexpr and indentkeys must be last set from Lua (never from one of
--- our Vimscript files), and indentkeys must carry the block keywords.
local function check_option_origin()
    local report = {}
    for _, opt in ipairs({ 'indentexpr', 'indentkeys' }) do
        local text = vim.api.nvim_exec2('verbose setlocal ' .. opt .. '?', { output = true }).output
        report[#report + 1] = text
        if not text:find('Last set from Lua', 1, true) then
            error(opt .. ' not set from Lua:\n' .. text)
        end
        if opt == 'indentkeys' and not text:find('=~endif', 1, true) then
            error('indentkeys lacks =~endif:\n' .. text)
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

    -- 4. Retype the unindented control-flow lines into an empty buffer: block
    --    bodies indent on <CR>, end/middle commands dedent while typed.
    load(out .. '/control_flow.cmake')
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, {})
    for k, line in ipairs(lines) do
        lines[k] = line:gsub('<', '<lt>')
    end
    type_keys_noremap('i' .. table.concat(lines, '<CR>') .. '<Esc>')
    vim.cmd('silent write')

    -- 5. Bare end/middle names (no '(') dedent on their last letter: <Esc>
    --    right after the name does not reindent.
    load(out .. '/bare_keyword.cmake')
    type_keys_noremap('Goendif<Esc>oEndForEach<Esc>oif(C)<CR>y()<CR>else<Esc>'
        .. 'a()<CR>z()<CR>endif<Esc>')
    vim.cmd('silent write')

    -- 6. Lines inside multi-line bracket/quoted arguments and bracket
    --    comments are left to the treesitter fallback, which keeps their
    --    indentation; the code around them is reindented.
    load(out .. '/literal.cmake')
    vim.cmd('normal! gg=G')
    vim.cmd('silent write')

    local report = check_option_origin()
    vim.fn.writefile(vim.split(table.concat(report, '\n'), '\n'), out .. '/info.txt')
end

local ok, err = xpcall(run, debug.traceback)
if not ok then
    vim.fn.writefile(vim.split(tostring(err), '\n'), out .. '/error.txt')
end
vim.cmd('qall!')
