" Shared bracket-indent engine for Brglng dotfiles.
"
" Implements the same rules as the cmake indent file, generalized over
" bracket kinds and nesting depth ("multi-layer"):
"
" * A line whose deepest/latest still-unclosed bracket is followed by visible
"   text, and never closed on that line -> following lines hang-align at the
"   column right after that bracket.
" * The deepest unclosed bracket ending its line (nothing but whitespace
"   after) -> next lines use the default indent chain (+ 'shiftwidth').
"   Multi-layer rule: the DEEPEST/LATEST surviving bracket governs the mode.
" * Standalone closing-bracket line(s):
"     - previous line ends with an opener      -> same indent as previous line
"     - previous line hangs at a bracket column
"                                                -> aligned to that position
"     - otherwise                              -> one shiftwidth less
" * Everything else falls back to the language default expression (or -1 in
"   claim mode, letting the legacy cmake pipeline take over).
"
" Angle brackets are intentionally NOT scanned here (ambiguity of '<' '>').
" They are handled by the treesitter indent queries instead.

let s:max_walk = 500

let s:open_order = ['(', '[', '{']

let s:close_of = {
      \ '(': ')',
      \ '[': ']',
      \ '{': '}',
      \}

let s:open_of = {
      \ ')': '(',
      \ ']': '[',
      \ '}': '{',
      \}

function! s:NewState() abort
  return {'cm': 0, 'dq': 0, 'sq': 0, 'raw': '', 'pp': 0}
endfunction

function! s:InLiteral(st) abort
  return a:st.cm || a:st.dq || a:st.sq || !empty(a:st.raw)
endfunction

" Scan one physical line.  a:st is mutated; a:kinds e.g. ['(', '[', '{'].
" Returns {'events': [['o'|'c', col, char] ...], 'has_code': 0|1,
"          'last_code_col': col, 'is_preproc': 0|1} -- ignoring whitespace
" and content inside strings, character literals, block comments, and
" C/C++ preprocessor directives (including backslash continuations).
function! s:Scan(text, st, kinds, lang) abort
  let l:in_lit = s:InLiteral(a:st)
  if a:lang !=# 'cmake' && (a:st.pp || (!l:in_lit && a:text =~# '^\s*#'))
    let a:st.pp = a:text =~# '\\\s*$'
    return {'events': [], 'has_code': 0, 'last_code_col': -1, 'is_preproc': 1}
  endif

  let l:events = []
  let l:n = strlen(a:text)
  let l:i = 0
  let l:has_code = 0
  let l:last = -1
  while l:i < l:n
    let l:ch = a:text[l:i]

    if !empty(a:st.raw)
      let l:end_len = strlen(a:st.raw)
      if strpart(a:text, l:i, l:end_len) ==# a:st.raw
        let a:st.raw = ''
        let l:i += l:end_len
      else
        let l:i += 1
      endif
      continue
    elseif a:st.cm
      if strpart(a:text, l:i, 2) ==# '*/'
        let a:st.cm = 0
        let l:i += 2
      else
        let l:i += 1
      endif
      continue
    elseif a:st.dq
      if l:ch ==# '\'
        let l:i += 2
      else
        if l:ch ==# '"'
          let a:st.dq = 0
        endif
        let l:i += 1
      endif
      continue
    elseif a:st.sq
      if l:ch ==# '\'
        let l:i += 2
      else
        if l:ch ==# "'"
          let a:st.sq = 0
        endif
        let l:i += 1
      endif
      continue
    endif

    if l:ch ==# ' ' || l:ch ==# "\t"
      let l:i += 1
      continue
    endif

    " non-space outside comment/string regions
    let l:has_code = 1
    let l:last = l:i

    if a:lang ==# 'cpp' && l:ch ==# 'R' && l:i + 1 < l:n && a:text[l:i + 1] ==# '"'
      let l:m = matchlist(strpart(a:text, l:i), '^R"\([^\s()\\]\{0,16}\)(')
      if !empty(l:m)
        let a:st.raw = ')' . l:m[1] . '"'
        let l:i += strlen(l:m[0])
        continue
      endif
    endif

    if l:ch ==# '"'
      let a:st.dq = 1
      let l:i += 1
      continue
    elseif l:ch ==# "'"
      let a:st.sq = 1
      let l:i += 1
      continue
    elseif l:ch ==# '/' && l:i + 1 < l:n && a:text[l:i + 1] ==# '/'
      break
    elseif l:ch ==# '/' && l:i + 1 < l:n && a:text[l:i + 1] ==# '*'
      let a:st.cm = 1
      let l:i += 2
      continue
    endif

    if index(a:kinds, l:ch) >= 0
      call add(l:events, ['o', l:i, l:ch])
    elseif has_key(s:open_of, l:ch)
      call add(l:events, ['c', l:i, l:ch])
    endif
    let l:i += 1
  endwhile
  return {'events': l:events, 'has_code': l:has_code, 'last_code_col': l:last, 'is_preproc': 0}
endfunction

" Turn events into per-kind leftover stacks plus unmatched-close counts.
" Returns {'stacks': {openChar: [col,...] ascending},
"          'leftover': [[col,char], ...] ascending by col,
"          'um': {closeChar: count}}.
function! s:Stackify(events) abort
  let l:stacks = {}
  for k in s:open_order
    let l:stacks[k] = []
  endfor
  let l:um = {}
  for e in a:events
    if e[0] ==# 'o'
      call add(l:stacks[e[2]], e[1])
    else
      let ok = s:open_of[e[2]]
      if len(get(l:stacks, ok)) > 0
        call remove(l:stacks[ok], -1)
      else
        let l:um[e[2]] = get(l:um, e[2]) + 1
      endif
    endif
  endfor
  let l:leftover = []
  for k in s:open_order
    for c in l:stacks[k]
      call add(l:leftover, [c, k])
    endfor
  endfor
  call sort(l:leftover, {x, y -> x[0] - y[0]})
  return {'stacks': l:stacks, 'leftover': l:leftover, 'um': l:um}
endfunction

" Walk upward from pnum down to floor, pairing unclosed brackets across rows
" (nearest-match).  Returns {} when no enclosing span survives, else:
"   {'lnum', 'col', 'kind', 'trailing'}
" where col points at the deepest surviving opener on the anchor line.
function! s:FindContext(scans, floor, pnum) abort
  let l:pend = {')': 0, ']': 0, '}': 0}
  let l:l = a:pnum
  while l:l >= a:floor
    if !a:scans[l:l].has_code
      let l:l -= 1
      continue
    endif
    let r = s:Stackify(a:scans[l:l].events)

    " pending closes from below consume this row's leftovers, latest cols first
    for k in keys(r.stacks)
      let pc = get(l:pend, s:close_of[k])
      if pc <= 0 || empty(r.stacks[k])
        continue
      endif
      let pops = min([pc, len(r.stacks[k])])
      for _ in range(pops)
        call remove(r.stacks[k], -1)
      endfor
      let l:pend[s:close_of[k]] -= pops
    endfor

    " recompute merged survivors (ascending col)
    let l:survivors = []
    for k in s:open_order
      for c in r.stacks[k]
        call add(l:survivors, [c, k])
      endfor
    endfor
    call sort(l:survivors, {x, y -> x[0] - y[0]})

    if !empty(l:survivors)
      let chosen = l:survivors[-1]
      return {
            \ 'lnum': l:l,
            \ 'col': chosen[0],
            \ 'kind': chosen[1],
            \ 'trailing': a:scans[l:l].last_code_col > chosen[0],
            \}
    endif

    " everything below closed against rows above; carry unmatched closes up
    for ch in keys(r.um)
      let l:pend[ch] += r.um[ch]
    endfor
    let l:l -= 1
  endwhile
  return {}
endfunction

" Scan rows floor..hi ascending, returning {'scans': dict, 'end_state': st}.
" States assume clean start at floor (documented heuristic).
function! s:GatherScans(kinds, floor, hi, lang) abort
  let l:scans = {}
  let st = s:NewState()
  let l = a:floor
  while l <= a:hi
    let l:scans[l] = s:Scan(getline(l), st, a:kinds, a:lang)
    let l += 1
  endwhile
  return {'scans': l:scans, 'end_state': st}
endfunction

function! s:IsLogicalPreproc(lnum) abort
  let l = a:lnum
  while l > 1 && getline(l - 1) =~# '\\\s*$'
    let l -= 1
  endwhile
  return getline(l) =~# '^\s*#'
endfunction

function! s:PrevCodeLine(lnum, scans, floor) abort
  let l = prevnonblank(a:lnum - 1)
  while l > 0
    if has_key(a:scans, l)
      if !a:scans[l].is_preproc
        return l
      endif
    elseif !s:IsLogicalPreproc(l)
      return l
    endif
    let l = prevnonblank(l - 1)
  endwhile
  return 0
endfunction

function! s:RecordAutoIndent(lnum, lang, ret) abort
  if a:lang !=# 'cmake' && getline(a:lnum) =~# '^\s*$'
    let b:brglng_c_auto_indent = {'lnum': a:lnum, 'indent': a:ret, 'manual': 0}
  endif
  return a:ret
endfunction

function! brglng#indent_brackets#OnInsertCharPre() abort
  if v:char ==# ' ' || v:char ==# "\t"
    let l:st = get(b:, 'brglng_c_auto_indent', {})
    if get(l:st, 'lnum', -1) == line('.')
      let l:st.manual = 1
      let b:brglng_c_auto_indent = l:st
    endif
  endif
endfunction

function! brglng#indent_brackets#OnInsertLeave() abort
  if exists('b:brglng_c_auto_indent')
    unlet b:brglng_c_auto_indent
  endif
endfunction

function! brglng#indent_brackets#SetupCIndentAutocmds() abort
  augroup brglng_c_indent
    autocmd! * <buffer>
    autocmd InsertCharPre <buffer> call brglng#indent_brackets#OnInsertCharPre()
    autocmd InsertLeave <buffer> call brglng#indent_brackets#OnInsertLeave()
  augroup END
endfunction

" Absolute indent value of the char right after the bracket at byte col.
function! s:HangCol(lnum, col) abort
  return virtcol([a:lnum, a:col + 2]) - 1
endfunction

" Core engine.  kinds: list of open chars.  In cmake mode an unclaimed
" situation returns -1 so the legacy statement-tier pipeline takes over;
" otherwise the language fallback expression is used.
function! brglng#indent_brackets#Get(lnum, kinds, lang) abort
  if a:lnum <= 0
    return 0
  endif

  " C/C++ line splices disappear before bracket parsing; preserve the
  " physical indentation of the line immediately before the splice.
  if a:lang !=# 'cmake' && a:lnum > 1 && getline(a:lnum - 1) =~# '\\\s*$'
    return s:RecordAutoIndent(a:lnum, a:lang, indent(a:lnum - 1))
  endif

  let cur_raw = getline(a:lnum)
  let max_walk = get(g:, 'brglng_indent_brackets_max_walk', s:max_walk)

  if a:lang !=# 'cmake'
    let floor = max([1, a:lnum - 1 - max_walk])
    let gathered = a:lnum > 1
          \ ? s:GatherScans(a:kinds, floor, a:lnum - 1, a:lang)
          \ : {'scans': {}, 'end_state': s:NewState()}
    let scans = gathered.scans

    " Preprocessor directives align to column 0 on reindent (= / gg=G) and
    " when typing '#' on untouched auto-indent, while preserving manual
    " indentation in insert mode.
    if !s:InLiteral(gathered.end_state) && cur_raw =~# '^\s*#'
      if mode() ==# 'i'
        let l:st = get(b:, 'brglng_c_auto_indent', {})
        if cur_raw =~# '^\s*#$'
              \ && get(l:st, 'lnum', -1) == a:lnum
              \ && !get(l:st, 'manual', 0)
              \ && indent(a:lnum) == get(l:st, 'indent', -1)
          return 0
        endif
        return -1
      endif
      return 0
    endif

    let pnum = s:PrevCodeLine(a:lnum, scans, floor)
    if pnum == 0
      return s:RecordAutoIndent(a:lnum, a:lang, 0)
    endif
    if pnum < floor
      let floor = max([1, pnum - max_walk])
      let scans = s:GatherScans(a:kinds, floor, pnum, a:lang).scans
    endif
  else
    let pnum = prevnonblank(a:lnum - 1)
    if pnum == 0
      return 0
    endif
    let floor = max([1, pnum - max_walk])
    let scans = s:GatherScans(a:kinds, floor, pnum, a:lang).scans
  endif

  " ---- standalone closing brackets ----
  if cur_raw =~# '^\s*[\)\]}][\)\]},;\s]*\%(//.*\)\?$'
    let pr = s:Stackify(scans[pnum].events).leftover
    if !empty(pr) && scans[pnum].last_code_col == pr[-1][0]
      " previous line ends with an opener
      return s:RecordAutoIndent(a:lnum, a:lang, indent(pnum))
    endif
    let ctx = s:FindContext(scans, floor, pnum)
    if !empty(ctx) && ctx.trailing
      " previous line hangs at a bracket column
      return s:RecordAutoIndent(a:lnum, a:lang, s:HangCol(ctx.lnum, ctx.col))
    endif
    " C-family: brace scopes (incl. unbraced statements between) belong to
    " cindent; expression spans keep the simple dedent.
    if a:lang !=# 'cmake' && !empty(ctx) && ctx.kind ==# '{'
      return s:RecordAutoIndent(a:lnum, a:lang, cindent(a:lnum))
    endif
    return s:RecordAutoIndent(a:lnum, a:lang, max([indent(pnum) - shiftwidth(), 0]))
  endif

  " ---- ordinary lines ----
  let psur = s:Stackify(scans[pnum].events).leftover
  if !empty(psur)
    let chosen = psur[-1]
    if scans[pnum].last_code_col == chosen[0]
      " deepest opener ends the line: default indent chain
      return s:RecordAutoIndent(a:lnum, a:lang, indent(pnum) + shiftwidth())
    endif
    return s:RecordAutoIndent(a:lnum, a:lang, s:HangCol(pnum, chosen[0]))
  endif

  let ctx = s:FindContext(scans, floor, pnum)
  if !empty(ctx)
    if ctx.trailing
      return s:RecordAutoIndent(a:lnum, a:lang, s:HangCol(ctx.lnum, ctx.col))
    endif
    " C-family: statements inside a bare brace block progress via cindent
    " (nested scopes, unbraced if bodies, ...). cmake keeps the constant
    " default-indent chain.
    if a:lang !=# 'cmake' && ctx.kind ==# '{'
      return s:RecordAutoIndent(a:lnum, a:lang, cindent(a:lnum))
    endif
    " mid-chain under an empty-opener span: constant level
    return s:RecordAutoIndent(a:lnum, a:lang, indent(ctx.lnum) + shiftwidth())
  endif

  " unclaimed
  if a:lang ==# 'cmake'
    return -1
  elseif exists('*cindent')
    return s:RecordAutoIndent(a:lnum, a:lang, cindent(a:lnum))
  endif
  return -1
endfunction

function! brglng#indent_brackets#GetC(lnum) abort
  return brglng#indent_brackets#Get(a:lnum, ['(', '[', '{'], 'c')
endfunction

function! brglng#indent_brackets#GetCpp(lnum) abort
  return brglng#indent_brackets#Get(a:lnum, ['(', '[', '{'], 'cpp')
endfunction

" Used from the cmake indentexpr: claims bracket-driven spans only; -1 hands
" control back to the legacy statement-tier pipeline.
function! brglng#indent_brackets#GetCmakeClaim(lnum) abort
  return brglng#indent_brackets#Get(a:lnum, ['('], 'cmake')
endfunction
