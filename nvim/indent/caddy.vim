if exists('b:did_indent')
  finish
endif
let b:did_indent = 1

setlocal indentexpr=GetCaddyIndent()
setlocal indentkeys=0{,0},!^F,o,O,e

if exists('*GetCaddyIndent')
  finish
endif

function! GetCaddyIndent() abort
  let lnum = prevnonblank(v:lnum - 1)
  if lnum == 0
    return 0
  endif
  let ind = indent(lnum)
  let prevline = substitute(getline(lnum), '#.*$', '', '')
  let curline = substitute(getline(v:lnum), '#.*$', '', '')
  if prevline =~# '{\s*$'
    let ind += shiftwidth()
  endif
  if curline =~# '^\s*}'
    let ind -= shiftwidth()
  endif
  return ind < 0 ? 0 : ind
endfunction
