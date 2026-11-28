--- CMake call-argument indent rules for Neovim.
---
--- M.get(lnum) claims every line that sits inside a still open '(' (plus
--- standalone ')' lines closing one) and returns -1 for everything else, so
--- block keywords and statements between calls fall back to treesitter
--- (see brglng.treesitter_indent).
---
--- Rules (sw = 'shiftwidth'):
---
--- * Opener style, decided from the call's opener line:
---     - nothing after '('                         -> shiftwidth style
---     - the command is an object command (see below) and the text after
---       '(' is exactly `obj` or `obj KEYWORD`, where obj is one word that
---       is not ALL-CAPS and KEYWORD is [A-Z][A-Z0-9_]* -> shiftwidth style
---     - anything else                             -> hanging style
---   Shiftwidth style: first line = opener indent + sw, ')' = opener indent.
---   Hanging style: first line and ')' = column right after '('.
---
---       target_link_libraries(a PUBLIC      install(TARGETS foo
---         b                                         DESTINATION bin)
---       )
---
---   Object commands: vim.b.brglng_cmake_object_commands, else
---   vim.g.brglng_cmake_object_commands, else default_object_commands.  A
---   list of command names (case-insensitive); an entry ending with '*'
---   matches by prefix ('target_*').
---
--- * A following argument line copies the indent of the previous argument
---   line of the same call (same nesting depth), so custom indentation is
---   respected.
---
--- * Keyword sections (plain commands only; not in block-command conditions
---   or bare ( ) groups): a line that is a lone ALL-CAPS word opens a
---   section, its values go one sw deeper.  A line `KW value...` aligns
---   following lines to the column of its first value.  A later keyword
---   line goes back to the indent of the previous keyword line of the call,
---   or to the call's first-line indent when there is none.
---
---       target_link_libraries(a
---         PUBLIC
---           b
---         PRIVATE c
---                 d
---       )
local M = {}

local max_walk = 500

local default_object_commands = {
    'target_*',
    'add_dependencies',
    'set_target_properties',
    'add_executable',
    'add_library',
    'add_custom_target',
}

local block_cmd = {
    ['if'] = true,
    ['elseif'] = true,
    ['while'] = true,
    ['foreach'] = true,
    ['function'] = true,
    ['macro'] = true,
    ['block'] = true,
}

local function getline(lnum)
    return vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, false)[1] or ''
end

local function trim(text)
    return (text:gsub('^[ \t]*', ''):gsub('[ \t]*$', ''))
end

--- Scan one line, ignoring parens inside strings, escapes, single-line
--- bracket arguments and comments.  Returns the line without its comment and
--- a list of { char, byte index (0-based) }.
local function scan(line)
    local n = #line
    local i = 1
    local parens = {}
    local in_str = false
    while i <= n do
        local c = line:sub(i, i)
        if in_str then
            if c == '\\' then
                i = i + 1
            elseif c == '"' then
                in_str = false
            end
        elseif c == '\\' then
            i = i + 1
        elseif c == '"' then
            in_str = true
        elseif c == '#' then
            n = i - 1
            break
        elseif c == '[' and line:find('^%[=*%[', i) then
            local eq = line:match('^%[(=*)%[', i)
            local close = line:find(']' .. eq .. ']', i, true)
            if not close then
                break
            end
            i = close + #eq + 1
        elseif c == '(' or c == ')' then
            parens[#parens + 1] = { c, i - 1 }
        end
        i = i + 1
    end
    return line:sub(1, n), parens
end

local function words(lnum)
    local text = scan(getline(lnum))
    return trim(text)
end

local function is_kw_lone(text)
    return text:match('^[A-Z][A-Z0-9_]*$') ~= nil
end

local function is_kw_values(text)
    return text:match('^[A-Z][A-Z0-9_]*[ \t]+%S') ~= nil
end

local function prevnonblank(lnum)
    return vim.fn.prevnonblank(lnum)
end

--- Innermost '(' still open at the end of line pnum: lnum, byte (0-based),
--- or nil.
local function find_opener(pnum)
    local pend = 0
    local l = pnum
    while l > 0 and pnum - l < max_walk do
        local _, parens = scan(getline(l))
        for k = #parens, 1, -1 do
            if parens[k][1] == ')' then
                pend = pend + 1
            elseif pend > 0 then
                pend = pend - 1
            else
                return l, parens[k][2]
            end
        end
        l = l - 1
    end
    return nil
end

local function is_object_command(cmd)
    local names = vim.b.brglng_cmake_object_commands
        or vim.g.brglng_cmake_object_commands
        or default_object_commands
    cmd = cmd:lower()
    for _, name in ipairs(names) do
        name = name:lower()
        if name:sub(-1) == '*' then
            if cmd:sub(1, #name - 1) == name:sub(1, -2) then
                return true
            end
        elseif cmd == name then
            return true
        end
    end
    return false
end

--- `obj` or `obj KEYWORD` with obj a single non-ALL-CAPS word.
local function is_object_shape(rest)
    local tok_end
    if rest:sub(1, 1) == '"' then
        local i = 2
        while i <= #rest do
            local c = rest:sub(i, i)
            if c == '\\' then
                i = i + 2
            elseif c == '"' then
                tok_end = i
                break
            else
                i = i + 1
            end
        end
        if not tok_end then
            return false
        end
    else
        local _, e = rest:find('^[^ \t()"]+')
        if not e then
            return false
        end
        tok_end = e
        if rest:sub(1, e):match('^[A-Z][A-Z0-9_]*$') then
            return false
        end
    end
    local remainder = rest:sub(tok_end + 1)
    return remainder == '' or remainder:match('^[ \t]+[A-Z][A-Z0-9_]*$') ~= nil
end

local function context(olnum, ocol)
    local raw = getline(olnum)
    local text = scan(raw)
    local cmd = text:sub(1, ocol):match('^[ \t]*([A-Za-z_][A-Za-z0-9_]*)[ \t]*$')
    local rest = trim(text:sub(ocol + 2))
    local plain = cmd ~= nil and not block_cmd[cmd:lower()]
    local base = vim.fn.indent(olnum)
    if rest == ''
        or (plain and is_object_command(cmd) and is_object_shape(rest)) then
        return { first = base + vim.fn.shiftwidth(), close = base, sections = plain }
    end
    local hang = vim.fn.strdisplaywidth(raw:sub(1, ocol + 1))
    return { first = hang, close = hang, sections = plain }
end

--- Non-comment lines in (olnum, pnum] that start directly inside the call.
local function arg_lines(olnum, ocol, pnum)
    local depth = 1
    local _, oparens = scan(getline(olnum))
    for _, p in ipairs(oparens) do
        if p[2] > ocol then
            depth = depth + (p[1] == '(' and 1 or -1)
        end
    end
    local args = {}
    for l = olnum + 1, pnum do
        local text, parens = scan(getline(l))
        if depth == 1 and text:find('%S') then
            args[#args + 1] = l
        end
        for _, p in ipairs(parens) do
            depth = depth + (p[1] == '(' and 1 or -1)
        end
    end
    return args
end

function M.get(lnum)
    local pnum = prevnonblank(lnum - 1)
    if pnum == 0 then
        return -1
    end
    local olnum, ocol = find_opener(pnum)
    if not olnum then
        return -1
    end
    local ctx = context(olnum, ocol)
    local cur = words(lnum)
    local is_close = cur:match('^%)[) \t]*$') ~= nil
    local is_kw = ctx.sections and (is_kw_lone(cur) or is_kw_values(cur))

    if is_close then
        return ctx.close
    end

    local args = arg_lines(olnum, ocol, pnum)

    if is_kw then
        for k = #args, 1, -1 do
            local t = words(args[k])
            if is_kw_lone(t) or is_kw_values(t) then
                return vim.fn.indent(args[k])
            end
        end
        return ctx.first
    end

    if #args == 0 then
        return ctx.first
    end

    local prev = args[#args]
    if ctx.sections then
        local t = words(prev)
        if is_kw_lone(t) then
            return vim.fn.indent(prev) + vim.fn.shiftwidth()
        elseif is_kw_values(t) then
            local raw = getline(prev)
            local _, e = raw:find('^[ \t]*[A-Z][A-Z0-9_]*[ \t]+')
            return vim.fn.strdisplaywidth(raw:sub(1, e))
        end
    end
    return vim.fn.indent(prev)
end

return M
