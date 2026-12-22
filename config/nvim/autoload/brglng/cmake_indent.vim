" CMake call-argument indent rules for Vim.
"
" brglng#cmake_indent#Get(lnum) claims every line that sits inside a still
" open '(' (plus standalone ')' lines closing one) and returns -1 for
" everything else, so block keywords and statements between calls keep using
" the caller's pipeline (after/indent/cmake.vim).
"
" Rules (sw = 'shiftwidth'):
"
" * Opener style, decided from the call's opener line:
"     - nothing after '('                         -> shiftwidth style
"     - the command is an object command (see below) and the text after '('
"       is exactly `obj` or `obj KEYWORD`, where obj is one word that is not
"       ALL-CAPS and KEYWORD is [A-Z][A-Z0-9_]*   -> shiftwidth style
"     - anything else                             -> hanging style
"   Shiftwidth style: first line = opener indent + sw, ')' = opener indent.
"   Hanging style: first line = column right after '(', ')' = opener indent
"   (or column right after '(' for bare '(' groups).
"
"       target_link_libraries(a PUBLIC      install(TARGETS foo
"         b                                         DESTINATION bin)
"       )
"
"   Object commands: b:brglng_cmake_object_commands, else
"   g:brglng_cmake_object_commands, else s:default_object_commands.  A list
"   of command names (case-insensitive); an entry ending with '*' matches by
"   prefix ('target_*').
"
" * A following argument line copies the indent of the previous argument
"   line of the same call (same nesting depth), so custom indentation is
"   respected.
"
" * Keyword sections (plain commands only; not in block-command conditions
"   or bare ( ) groups): a line that is a lone ALL-CAPS word opens a
"   section, its values go one sw deeper.  A line `KW value...` aligns
"   following lines to the column of its first value.  A later keyword line
"   goes back to the indent of the previous keyword line of the call, or to
"   the call's first-line indent when there is none.
"
"       target_link_libraries(a
"         PUBLIC
"           b
"         PRIVATE c
"                 d
"       )

if has('nvim')
  finish
endif

let s:max_walk = 500

let s:default_object_commands = [
      \ 'target_*', 'add_dependencies', 'set_target_properties',
      \ 'set_source_files_properties', 'set_tests_properties',
      \ 'set_package_properties', 'add_executable', 'add_library',
      \ 'add_custom_target', 'project', 'source_group', 'find_package',
      \ 'fetchcontent_declare', 'externalproject_add']

let s:block_cmd = '\c^\%(if\|elseif\|while\|foreach\|function\|macro\|block\)$'
let s:kw_lone = '^[A-Z][A-Z0-9_]*$'
let s:kw_values = '^[A-Z][A-Z0-9_]*[ \t]\+\S'

" Scan one line, ignoring parens inside strings, escapes, single-line bracket
" arguments and comments.  Returns {'text': line without comment,
" 'parens': [[char, byte index], ...]}.
function! s:Scan(line) abort
  let l:n = strlen(a:line)
  let l:i = 0
  let l:parens = []
  let l:in_str = 0
  while l:i < l:n
    let l:c = a:line[l:i]
    if l:in_str
      if l:c ==# '\'
        let l:i += 1
      elseif l:c ==# '"'
        let l:in_str = 0
      endif
    elseif l:c ==# '\'
      let l:i += 1
    elseif l:c ==# '"'
      let l:in_str = 1
    elseif l:c ==# '#'
      let l:n = l:i
      break
    elseif l:c ==# '[' && strpart(a:line, l:i) =~# '^\[=*\['
      let l:eq = matchstr(strpart(a:line, l:i), '^\[\zs=*\ze\[')
      let l:close = stridx(a:line, ']' . l:eq . ']', l:i)
      if l:close < 0
        break
      endif
      let l:i = l:close + strlen(l:eq) + 1
    elseif l:c ==# '(' || l:c ==# ')'
      call add(l:parens, [l:c, l:i])
    endif
    let l:i += 1
  endwhile
  return {'text': strpart(a:line, 0, l:n), 'parens': l:parens}
endfunction

function! s:Trim(text) abort
  return substitute(a:text, '^[ \t]*\(.\{-}\)[ \t]*$', '\1', '')
endfunction

" Innermost '(' still open at the end of line a:pnum: [lnum, byte] or [0, 0].
function! s:FindOpener(pnum) abort
  let l:pend = 0
  let l:l = a:pnum
  while l:l > 0 && a:pnum - l:l < s:max_walk
    let l:parens = s:Scan(getline(l:l)).parens
    let l:k = len(l:parens) - 1
    while l:k >= 0
      if l:parens[l:k][0] ==# ')'
        let l:pend += 1
      elseif l:pend > 0
        let l:pend -= 1
      else
        return [l:l, l:parens[l:k][1]]
      endif
      let l:k -= 1
    endwhile
    let l:l -= 1
  endwhile
  return [0, 0]
endfunction

function! s:IsObjectCommand(cmd) abort
  let l:names = get(b:, 'brglng_cmake_object_commands',
        \ get(g:, 'brglng_cmake_object_commands', s:default_object_commands))
  let l:cmd = tolower(a:cmd)
  for l:name in l:names
    let l:name = tolower(l:name)
    if l:name =~# '\*$'
      if stridx(l:cmd, l:name[:-2]) == 0
        return 1
      endif
    elseif l:cmd ==# l:name
      return 1
    endif
  endfor
  return 0
endfunction

" `obj` or `obj KEYWORD` with obj a single non-ALL-CAPS word.
function! s:IsObjectShape(rest) abort
  if a:rest !~# '^\%("\%(\\.\|[^"\\]\)*"\|[^ \t()"]\+\)\%([ \t]\+[A-Z][A-Z0-9_]*\)\=$'
    return 0
  endif
  return a:rest !~# '^[A-Z][A-Z0-9_]*\%([ \t]\|$\)'
endfunction

function! s:Context(olnum, ocol) abort
  let l:raw = getline(a:olnum)
  let l:text = s:Scan(l:raw).text
  let l:cmd = matchstr(strpart(l:text, 0, a:ocol),
        \ '^[ \t]*\zs[A-Za-z_][A-Za-z0-9_]*\ze[ \t]*$')
  let l:rest = s:Trim(strpart(l:text, a:ocol + 1))
  let l:plain = l:cmd !=# '' && l:cmd !~# s:block_cmd
  let l:base = indent(a:olnum)
  if l:rest ==# ''
        \ || (l:plain && s:IsObjectCommand(l:cmd) && s:IsObjectShape(l:rest))
    return {'first': l:base + shiftwidth(), 'close': l:base, 'sections': l:plain}
  endif
  let l:hang = strdisplaywidth(strpart(l:raw, 0, a:ocol + 1))
  return {'first': l:hang, 'close': l:cmd !=# '' ? l:base : l:hang, 'sections': l:plain}
endfunction

" Non-comment lines in (olnum, pnum] that start directly inside the call.
function! s:ArgLines(olnum, ocol, pnum) abort
  let l:depth = 1
  for l:p in s:Scan(getline(a:olnum)).parens
    if l:p[1] > a:ocol
      let l:depth += l:p[0] ==# '(' ? 1 : -1
    endif
  endfor
  let l:args = []
  let l:l = a:olnum + 1
  while l:l <= a:pnum
    let l:sc = s:Scan(getline(l:l))
    if l:depth == 1 && l:sc.text =~# '\S'
      call add(l:args, l:l)
    endif
    for l:p in l:sc.parens
      let l:depth += l:p[0] ==# '(' ? 1 : -1
    endfor
    let l:l += 1
  endwhile
  return l:args
endfunction

function! s:Words(lnum) abort
  return s:Trim(s:Scan(getline(a:lnum)).text)
endfunction

function! brglng#cmake_indent#Get(lnum) abort
  let l:pnum = prevnonblank(a:lnum - 1)
  if l:pnum == 0
    return -1
  endif
  let [l:olnum, l:ocol] = s:FindOpener(l:pnum)
  if l:olnum == 0
    return -1
  endif
  let l:ctx = s:Context(l:olnum, l:ocol)
  let l:cur = s:Words(a:lnum)
  let l:is_close = l:cur =~# '^)[) \t]*$'
  let l:is_kw = l:ctx.sections && (l:cur =~# s:kw_lone || l:cur =~# s:kw_values)

  if l:is_close
    return l:ctx.close
  endif

  let l:args = s:ArgLines(l:olnum, l:ocol, l:pnum)

  if l:is_kw
    for l:a in reverse(copy(l:args))
      let l:t = s:Words(l:a)
      if l:t =~# s:kw_lone || l:t =~# s:kw_values
        return indent(l:a)
      endif
    endfor
    return l:ctx.first
  endif

  if empty(l:args)
    return l:ctx.first
  endif

  let l:prev = l:args[-1]
  if l:ctx.sections
    let l:t = s:Words(l:prev)
    if l:t =~# s:kw_lone
      return indent(l:prev) + shiftwidth()
    elseif l:t =~# s:kw_values
      let l:raw = getline(l:prev)
      return strdisplaywidth(strpart(l:raw, 0,
            \ matchend(l:raw, '^[ \t]*[A-Z][A-Z0-9_]*[ \t]\+')))
    endif
  endif
  return indent(l:prev)
endfunction
