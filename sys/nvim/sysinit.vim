if filereadable($VIM . '/sysinit.vim')
  execute 'source' fnameescape($VIM . '/sysinit.vim')
endif

lua require('box_nvim')
