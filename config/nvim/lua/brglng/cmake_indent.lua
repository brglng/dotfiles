--- CMake indent rules for Neovim.
---
--- M.get(lnum) claims call arguments and the block structure (treesitter
--- parses incomplete blocks, as they exist while typing, as ERROR nodes and
--- indents them wrongly).  It returns -1, keeping the line's current
--- indentation, for lines that start inside a multi-line quoted argument,
--- bracket argument or bracket comment, and for end/middle keywords without a
--- matching opener.
---
--- Rules (sw = 'shiftwidth'):
---
--- * Lines outside any open '(' follow the block structure.  The previous
---   statement is the one ending on the last code line above (multiline
---   calls count from their first line):
---     - after if/elseif/else/foreach/while/function/macro/block -> its
---       indent + sw
---     - after anything else                          -> its indent
---     - a line starting with endif/endforeach/endwhile/endfunction/
---       endmacro/endblock/else/elseif (with or without '(') -> indent of the
---       matching opener (or of the else/elseif line before it)
---   Command names are case-insensitive.
---
--- Lines inside a still open '(' (plus standalone ')' lines closing one)
--- follow the call-argument rules:
---
--- * Opener style, decided from the call's opener line:
---     - nothing after '('                         -> shiftwidth style
---     - the command is an object command (see below) and the text after
---       '(' is exactly `obj` or `obj KEYWORD`, where obj is one word that
---       is not ALL-CAPS and KEYWORD is [A-Z][A-Z0-9_]* -> shiftwidth style
---     - anything else                             -> hanging style
---   Shiftwidth style: first line = opener indent + sw, ')' = opener indent.
---   Hanging style: first line = column right after '(', ')' = opener indent
---   (or column right after '(' for bare '(' groups).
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
    'set_source_files_properties',
    'set_tests_properties',
    'set_package_properties',
    'add_executable',
    'add_library',
    'add_custom_target',
    'project',
    'source_group',
    'find_package',
    'fetchcontent_declare',
    'externalproject_add',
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

local block_begin = {
    ['if'] = true,
    ['while'] = true,
    ['foreach'] = true,
    ['function'] = true,
    ['macro'] = true,
    ['block'] = true,
}

local block_middle = {
    ['else'] = true,
    ['elseif'] = true,
}

local block_end = {
    ['endif'] = true,
    ['endwhile'] = true,
    ['endforeach'] = true,
    ['endfunction'] = true,
    ['endmacro'] = true,
    ['endblock'] = true,
}

local function getline(lnum)
    return vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, false)[1] or ''
end

-- Per-M.get() map from 1-based line number to the continuing multi-line
-- literal prefix on that line:
--   nil    : line does not start inside a multi-line literal
--   true   : entire line is inside a continuing multi-line literal
--   number : 1-based inclusive byte index where the continuing literal closes
local literal_prefix = {}

--- Scan lines 1..upto in pure Lua to record which lines start inside a
--- multi-line quoted argument ("..."), bracket argument ([=*[...]=*]), or
--- bracket comment (#[=*[...]=*]).  Avoids calling vim.treesitter inside
--- indentexpr.
local function scan_literals(upto)
    literal_prefix = {}
    local lines = vim.api.nvim_buf_get_lines(0, 0, upto, false)
    local state = nil -- nil | 'quote' | 'bracket'
    local close_delim = nil

    for l = 1, #lines do
        local line = lines[l]
        local n = #line
        local i = 1
        local started_in = state ~= nil
        local prefix_recorded = false

        if not started_in and not line:find('["%[]') then
            i = n + 1
        end

        while i <= n do
            if state == 'quote' then
                local j = line:find('[\\"]', i)
                if not j then
                    break
                end
                if line:sub(j, j) == '\\' then
                    i = j + 2
                else
                    state = nil
                    if started_in and not prefix_recorded then
                        literal_prefix[l] = j
                        prefix_recorded = true
                    end
                    i = j + 1
                end
            elseif state == 'bracket' then
                local pos = line:find(close_delim, i, true)
                if not pos then
                    break
                end
                local end_byte = pos + #close_delim - 1
                state = nil
                close_delim = nil
                if started_in and not prefix_recorded then
                    literal_prefix[l] = end_byte
                    prefix_recorded = true
                end
                i = end_byte + 1
            else
                local j = line:find('[\\"#%[]', i)
                if not j then
                    break
                end
                local c = line:sub(j, j)
                if c == '\\' then
                    i = j + 2
                elseif c == '"' then
                    state = 'quote'
                    i = j + 1
                elseif c == '#' then
                    local eq = line:match('^%[(=*)%[', j + 1)
                    if eq then
                        state = 'bracket'
                        close_delim = ']' .. eq .. ']'
                        i = j + 3 + #eq
                    else
                        break
                    end
                else -- '['
                    local eq = line:match('^%[(=*)%[', j)
                    if eq then
                        state = 'bracket'
                        close_delim = ']' .. eq .. ']'
                        i = j + 2 + #eq
                    else
                        i = j + 1
                    end
                end
            end
        end

        if started_in and not prefix_recorded then
            literal_prefix[l] = true
        end
    end
end

--- Line lnum with the part that continues a multi-line literal blanked
--- (byte positions are kept), so the scanner sees only code.
local function code(lnum)
    local line = getline(lnum)
    local pref = literal_prefix[lnum]
    if not pref then
        return line
    end
    if pref == true then
        return ''
    end
    return string.rep(' ', pref) .. line:sub(pref + 1)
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
    local text = scan(code(lnum))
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
        local _, parens = scan(code(l))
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
    local text = scan(code(olnum))
    local cmd = text:sub(1, ocol):match('^[ \t]*([A-Za-z_][A-Za-z0-9_]*)[ \t]*$')
    local rest = trim(text:sub(ocol + 2))
    local plain = cmd ~= nil and not block_cmd[cmd:lower()]
    local base = vim.fn.indent(olnum)
    if rest == ''
        or (plain and is_object_command(cmd) and is_object_shape(rest)) then
        return { first = base + vim.fn.shiftwidth(), close = base, sections = plain }
    end
    local hang = vim.fn.strdisplaywidth(raw:sub(1, ocol + 1))
    return { first = hang, close = cmd ~= nil and base or hang, sections = plain }
end

--- Non-comment lines in (olnum, pnum] that start directly inside the call.
local function arg_lines(olnum, ocol, pnum)
    local depth = 1
    local _, oparens = scan(code(olnum))
    for _, p in ipairs(oparens) do
        if p[2] > ocol then
            depth = depth + (p[1] == '(' and 1 or -1)
        end
    end
    local args = {}
    for l = olnum + 1, pnum do
        local text, parens = scan(code(l))
        if depth == 1 and text:find('%S') then
            args[#args + 1] = l
        end
        for _, p in ipairs(parens) do
            depth = depth + (p[1] == '(' and 1 or -1)
        end
    end
    return args
end

--- Lowercased command name at the start of text (comment-stripped and
--- trimmed) when followed by '(', a blank or the end of text; nil otherwise.
local function command_name(text)
    local name, after = text:match('^([%a_][%w_]*)(.?)')
    if name and (after == '' or after:match('[%s(]')) then
        return name:lower()
    end
    return nil
end

--- Last line above lnum holding code (not blank, not comment-only), or 0.
local function prev_code_line(lnum)
    local l = lnum - 1
    while l > 0 and lnum - l < max_walk do
        if words(l) ~= '' then
            return l
        end
        l = l - 1
    end
    return 0
end

--- First line of the statement ending on code line l (l ends outside any
--- open paren).
local function statement_start(l)
    local bal = 0
    local k = l
    while k > 1 and l - k < max_walk do
        local _, parens = scan(code(k))
        for _, p in ipairs(parens) do
            bal = bal + (p[1] == ')' and 1 or -1)
        end
        if bal <= 0 then
            return k
        end
        k = k - 1
    end
    return k
end

--- Indent of the opener (or else/elseif line) of the block that contains
--- the statement ending on code line l, pairing end keywords on the way
--- up; nil when there is none.
local function block_opener_indent(l)
    local depth = 0
    local first = l
    while l > 0 and first - l < max_walk do
        local s = statement_start(l)
        local name = command_name(words(s))
        if name and block_end[name] then
            depth = depth + 1
        elseif name and block_begin[name] then
            if depth == 0 then
                return vim.fn.indent(s)
            end
            depth = depth - 1
        elseif name and block_middle[name] and depth == 0 then
            return vim.fn.indent(s)
        end
        l = prev_code_line(s)
    end
    return nil
end

--- Indent of a line that does not sit inside an open paren.
local function statement_indent(lnum)
    local last = prev_code_line(lnum)
    if last == 0 then
        return 0
    end
    local s = statement_start(last)
    local base = vim.fn.indent(s)
    local cur = command_name(words(lnum))
    if cur and (block_end[cur] or block_middle[cur]) then
        return block_opener_indent(last) or -1
    end
    local name = command_name(words(s))
    if name and (block_begin[name] or block_middle[name]) then
        return base + vim.fn.shiftwidth()
    end
    return base
end

function M.get(lnum)
    scan_literals(lnum)
    if literal_prefix[lnum] then
        return -1
    end
    local pnum = prevnonblank(lnum - 1)
    if pnum == 0 then
        return 0
    end
    local olnum, ocol = find_opener(pnum)
    if not olnum then
        return statement_indent(lnum)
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
