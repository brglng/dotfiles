local M = {}

local c_auto_indent = {}

local LITERAL_TYPES = {
    comment = true,
    string_literal = true,
    string_content = true,
    raw_string_literal = true,
    raw_string_content = true,
    char_literal = true,
}

local ALIGN_DELIMS = {
    argument_list = '(',
    parameter_list = '(',
    initializer_list = '{',
    template_argument_list = '<',
    template_parameter_list = '<',
}

local BEGIN_TYPES = {
    compound_statement = true,
    field_declaration_list = true,
    case_statement = true,
    enumerator_list = true,
    compound_literal_expression = true,
    init_declarator = true,
    for_statement = true,
    while_statement = true,
    if_statement = true,
    else_clause = true,
    condition_clause = true,
    field_initializer_list = true,
}

local function continues_with_backslash(line)
    return line ~= nil and line:match('\\%s*$') ~= nil
end

local function get_line(buf, lnum)
    if lnum < 1 then
        return nil
    end
    return vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1]
end

local function parse_buffer(buf)
    local ok, parser = pcall(vim.treesitter.get_parser, buf)
    if ok and parser then
        pcall(function()
            parser:parse()
        end)
    end
end

local function is_in_comment_or_string(buf, lnum, col)
    local ok, node = pcall(vim.treesitter.get_node, {
        bufnr = buf,
        pos = { lnum - 1, col },
    })
    if not ok then
        return false
    end
    while node do
        if LITERAL_TYPES[node:type()] then
            return true
        end
        node = node:parent()
    end
    return false
end

local function is_preproc_line(buf, lnum)
    local l = lnum
    while l > 1 and continues_with_backslash(get_line(buf, l - 1)) do
        l = l - 1
    end
    local line = get_line(buf, l)
    if not line then
        return false
    end
    local hash_col = line:find('^%s*#')
    if not hash_col then
        return false
    end
    local first_hash = line:find('#', 1, true)
    return not is_in_comment_or_string(buf, l, first_hash - 1)
end

local function prev_code_lnum(buf, lnum)
    local l = vim.fn.prevnonblank(lnum - 1)
    while l > 0 do
        if not is_preproc_line(buf, l) then
            return l
        end
        l = vim.fn.prevnonblank(l - 1)
    end
    return 0
end

local function record_auto_indent(buf, lnum, ret)
    local cur = get_line(buf, lnum) or ''
    if cur:match('^%s*$') then
        c_auto_indent[buf] = { lnum = lnum, indent = ret, manual = false }
    end
    return ret
end

local CLOSE_TO_OPEN = {
    [')'] = '(',
    [']'] = '[',
    ['}'] = '{',
}

--- Scan non-preprocessor lines above lnum for the deepest still-unclosed
--- '(' or '[' delimiter (used when a preprocessor directive splits a call or
--- subscript expression and causes tree-sitter to emit an ERROR node).
local function find_unclosed_paren_indent(buf, lnum)
    local floor = math.max(1, lnum - 200)
    local pend = { ['('] = 0, ['['] = 0, ['{'] = 0 }
    for l = lnum - 1, floor, -1 do
        local line = get_line(buf, l) or ''
        if line:match('%S') and not is_preproc_line(buf, l) then
            local stripped = line:gsub('//.*$', '')
            local in_dq, in_sq = false, false
            local events = {}
            local last_code = 0
            local i = 1
            while i <= #stripped do
                local ch = stripped:sub(i, i)
                if in_dq then
                    if ch == '\\' then
                        i = i + 2
                    else
                        if ch == '"' then in_dq = false end
                        i = i + 1
                    end
                elseif in_sq then
                    if ch == '\\' then
                        i = i + 2
                    else
                        if ch == "'" then in_sq = false end
                        i = i + 1
                    end
                elseif ch == '"' then
                    in_dq = true
                    last_code = i
                    i = i + 1
                elseif ch == "'" then
                    in_sq = true
                    last_code = i
                    i = i + 1
                elseif ch == ' ' or ch == '	' then
                    i = i + 1
                else
                    last_code = i
                    if ch == '(' or ch == '[' or ch == '{' or CLOSE_TO_OPEN[ch] then
                        events[#events + 1] = { ch = ch, col = i }
                    end
                    i = i + 1
                end
            end
            for j = #events, 1, -1 do
                local ev = events[j]
                local open_ch = CLOSE_TO_OPEN[ev.ch]
                if open_ch then
                    pend[open_ch] = pend[open_ch] + 1
                elseif pend[ev.ch] > 0 then
                    pend[ev.ch] = pend[ev.ch] - 1
                elseif ev.ch == '(' or ev.ch == '[' then
                    if last_code > ev.col then
                        return vim.fn.virtcol({ l, ev.col + 1 }) - 1
                    end
                    return vim.fn.indent(l) + vim.fn.shiftwidth()
                elseif ev.ch == '{' then
                    return nil
                end
            end
        end
    end
    return nil
end

local function is_raw_string_continuation(buf, lnum)
    local ok, node = pcall(vim.treesitter.get_node, {
        bufnr = buf,
        pos = { lnum - 1, 0 },
    })
    if not ok then
        return false
    end
    while node do
        local t = node:type()
        if t == 'raw_string_literal' or t == 'raw_string_content' then
            local sr = node:range()
            return sr < lnum - 1
        end
        node = node:parent()
    end
    return false
end

local function indent_from_enclosing_node(buf, node, target_row)
    while node do
        local sr, sc, er, _ = node:range()
        if sr < target_row and er >= target_row then
            local t = node:type()
            local delim = ALIGN_DELIMS[t]
            if delim then
                local open_line = get_line(buf, sr + 1) or ''
                local after = open_line:sub(sc + 2)
                if after:match('%S') and not after:match('^%s*//') then
                    return vim.fn.virtcol({ sr + 1, sc + 2 }) - 1
                end
                return vim.fn.indent(sr + 1) + vim.fn.shiftwidth()
            end
            if BEGIN_TYPES[t] then
                return vim.fn.indent(sr + 1) + vim.fn.shiftwidth()
            end
        end
        node = node:parent()
    end
    return nil
end

local function indent_after_preproc(buf, lnum)
    local prev_code = prev_code_lnum(buf, lnum)
    if prev_code == 0 then
        return 0
    end

    local paren_ind = find_unclosed_paren_indent(buf, lnum)
    if paren_ind ~= nil then
        return paren_ind
    end

    local target_row = lnum - 1
    local ok, node = pcall(vim.treesitter.get_node, {
        bufnr = buf,
        pos = { target_row, 0 },
    })
    if ok and node then
        local ind = indent_from_enclosing_node(buf, node, target_row)
        if ind ~= nil then
            return ind
        end
    end

    local prev_line = get_line(buf, prev_code) or ''
    local stripped = prev_line:gsub('//.*$', ''):gsub('%s+$', '')
    local ok_prev, prev_node = pcall(vim.treesitter.get_node, {
        bufnr = buf,
        pos = { prev_code - 1, math.max(#stripped - 1, 0) },
    })
    if ok_prev and prev_node then
        local ind = indent_from_enclosing_node(buf, prev_node, target_row)
        if ind ~= nil then
            return ind
        end
    end

    if stripped:sub(-1) == '{' then
        return vim.fn.indent(prev_code) + vim.fn.shiftwidth()
    end
    return vim.fn.indent(prev_code)
end

--- Attach buffer-local insert-mode trackers for C/C++ preprocessor lines so
--- manual Space/Tab indentation before or after '#' is preserved in insert
--- mode while untouched auto-indent snaps '#' to column 0.
function M.attach_c(buf)
    local group = vim.api.nvim_create_augroup('brglng-c-indent-' .. buf, { clear = true })
    vim.api.nvim_create_autocmd('InsertCharPre', {
        group = group,
        buffer = buf,
        callback = function()
            if vim.v.char == ' ' or vim.v.char == '	' then
                local st = c_auto_indent[buf]
                if st and st.lnum == vim.fn.line('.') then
                    st.manual = true
                end
            end
        end,
    })
    vim.api.nvim_create_autocmd({ 'InsertLeave', 'BufWipeout' }, {
        group = group,
        buffer = buf,
        callback = function()
            c_auto_indent[buf] = nil
        end,
    })
end

--- Treesitter supplies bracket indentation; Lua handles C/C++ line splices
--- (removed before syntax-tree nodes) and preprocessor alignment/post-preproc
--- recovery.  cmake runs the call-argument rules of brglng.cmake_indent first
--- and falls back to the treesitter engine for everything they do not claim.
function M.indentexpr()
    local lnum = vim.v.lnum
    local ft = vim.bo.filetype
    if ft == 'cmake' then
        local claimed = require('brglng.cmake_indent').get(lnum)
        if claimed >= 0 then
            return claimed
        end
    end
    if ft == 'c' or ft == 'cpp' then
        local buf = vim.api.nvim_get_current_buf()
        if lnum > 1 then
            local previous = get_line(buf, lnum - 1)
            if continues_with_backslash(previous) then
                return record_auto_indent(buf, lnum, vim.fn.indent(lnum - 1))
            end
        end

        parse_buffer(buf)
        if is_raw_string_continuation(buf, lnum) then
            return -1
        end

        local cur = get_line(buf, lnum) or ''
        local first_hash = cur:find('#', 1, true)
        if first_hash and cur:match('^%s*#')
            and not is_in_comment_or_string(buf, lnum, first_hash - 1)
        then
            if vim.fn.mode() == 'i' then
                local st = c_auto_indent[buf]
                if cur:match('^%s*#$')
                    and st
                    and st.lnum == lnum
                    and not st.manual
                    and vim.fn.indent(lnum) == st.indent
                then
                    return 0
                end
                return -1
            end
            return 0
        end

        local prev_nb = vim.fn.prevnonblank(lnum - 1)
        local after_preproc = prev_nb > 0 and is_preproc_line(buf, prev_nb)
        if after_preproc then
            if cur:match('^%s*$') then
                return record_auto_indent(buf, lnum, indent_after_preproc(buf, lnum))
            end
            local paren_ind = find_unclosed_paren_indent(buf, lnum)
            if paren_ind ~= nil then
                return record_auto_indent(buf, lnum, paren_ind)
            end
        end

        local ok, indentexpr = pcall(function()
            return require('nvim-treesitter').indentexpr()
        end)
        if ok and indentexpr >= 0 then
            return record_auto_indent(buf, lnum, indentexpr)
        end
        if after_preproc then
            return record_auto_indent(buf, lnum, indent_after_preproc(buf, lnum))
        end
        return ok and indentexpr or -1
    end

    local ok, indentexpr = pcall(function()
        return require('nvim-treesitter').indentexpr()
    end)
    if ok then
        return indentexpr
    end
    return -1
end

return M
