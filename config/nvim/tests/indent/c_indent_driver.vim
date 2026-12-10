" Vim driver for run_c_indent.sh (Neovim uses c_indent_driver.lua).

function! s:Load(file) abort
  execute 'silent edit! ' . fnameescape(a:file)
  setlocal shiftwidth=2 softtabstop=2 tabstop=8 expandtab
  setlocal cinoptions=Ls,l1,g0,N-s,E-s,t0,(0,u0,U1,w1,Ws,m1,j1,J1,)10000,*10000
endfunction

function! s:Run() abort
  let l:out = $C_INDENT_OUT

  " 1. Explicit reindent (gg=G): preprocessors snap to col 0, ordinary code
  "    after preprocessors keeps usual indentation.
  call s:Load(l:out . '/full.cpp')
  normal! gg=G
  silent write

  " 2. Typing '#' on untouched auto-indent snaps to col 0, and ordinary code
  "    typed right after preprocessor lines gets usual indentation.
  call s:Load(l:out . '/typing_snap.cpp')
  call feedkeys("1Go#define FOO 1\<CR>int a = 1;\<CR>#ifdef BAR\<CR>int b = 2;\<CR>#endif\<CR>int c = 3;\<Esc>", 'ntx')
  call feedkeys("/foo(a,\<CR>o#ifdef BAR\<CR>b,\<CR>#endif\<CR>c);\<Esc>", 'ntx')
  silent write

  " 3. Manual Space/Tab before or after '#' in insert mode is preserved,
  "    and multi-line '#' continuations copy previous indent then restore
  "    surrounding block indent afterward.
  call s:Load(l:out . '/typing_manual.cpp')
  call feedkeys("/#if FOO\<CR>o  #define INDENTED_BY_SPACE(x) (x)\<Esc>", 'ntx')
  call feedkeys("/void f() {\<CR>o  #define EXTRA_INDENT 1\<Esc>", 'ntx')
  call feedkeys("/int anchor1;\<CR>o#define AFTER_INDENT\<C-t>(x)\<Esc>", 'ntx')
  call feedkeys("/if (1) {\<CR>o#define N(x) \\\<CR>  bar(x); \\\<CR>baz(x)\<CR>int nested_after = 2;\<Esc>", 'ntx')
  silent write

  call writefile([&l:indentexpr, &l:indentkeys], l:out . '/info.txt')
endfunction

try
  call s:Run()
catch
  call writefile([v:exception, v:throwpoint], $C_INDENT_OUT . '/error.txt')
endtry
qall!
