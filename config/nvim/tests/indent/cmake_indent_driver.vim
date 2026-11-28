" Vim driver for run_cmake_indent.sh (Neovim uses cmake_indent_driver.lua).
"
" $CMAKE_INDENT_OUT holds copies of the fixtures (full.cmake, custom.cmake,
" typing_custom.cmake); each is indented in place and written back for
" diffing.

function! s:Load(file) abort
  execute 'silent edit! ' . fnameescape(a:file)
  setlocal shiftwidth=2 softtabstop=2 tabstop=8 expandtab
endfunction

function! s:Run() abort
  let l:out = $CMAKE_INDENT_OUT

  " 1. Strip all indentation, reindent everything.
  call s:Load(l:out . '/full.cmake')
  silent! %s/^[ \t]\+//e
  normal! gg=G
  silent write

  " 2. Reindent only the lines tagged '# reindent' in a pre-indented buffer
  "    (custom sibling indentation must be followed).
  call s:Load(l:out . '/custom.cmake')
  for l:lnum in range(1, line('$'))
    if getline(l:lnum) =~# '# reindent\s*$'
      execute l:lnum . 'normal! =='
    endif
  endfor
  silent write

  " 3. The first argument is hand-indented to 6 columns: <CR> at its end
  "    must not reindent it, and the next line copies it.
  call s:Load(l:out . '/typing_custom.cmake')
  call feedkeys("GA\<CR>b\<Esc>", 'tx')
  silent write

  call writefile([&l:indentexpr, &l:indentkeys], l:out . '/info.txt')
endfunction

try
  call s:Run()
catch
  call writefile([v:exception, v:throwpoint], $CMAKE_INDENT_OUT . '/error.txt')
endtry
qall!
