if filereadable($VIM . '/sysinit.vim')
  execute 'source' fnameescape($VIM . '/sysinit.vim')
endif

execute 'luafile' fnameescape(expand('<sfile>:p:h') . '/init.lua')
