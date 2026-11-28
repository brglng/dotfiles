" Vim only; Neovim sets its cmake defaults from Lua (init.lua).
if has('nvim')
  finish
endif

" New (empty) cmake files default to shiftwidth=2.
if line('$') == 1 && getline(1) ==# ''
  setlocal shiftwidth=2
  let b:undo_ftplugin = get(b:, 'undo_ftplugin', '')
        \ . (exists('b:undo_ftplugin') ? '|' : '') . 'setlocal shiftwidth<'
endif
