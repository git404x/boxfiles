if exists('b:current_syntax')
  finish
endif

syntax case match

syntax match dotenvComment /^\s*#.*$/ contains=@Spell
syntax match dotenvInlineComment /\s\+#.*$/ contains=@Spell
syntax match dotenvExport /^\s*export\>/ nextgroup=dotenvKey skipwhite
syntax match dotenvKey /^[A-Za-z_][A-Za-z0-9_.-]*\ze=/ nextgroup=dotenvEq
syntax match dotenvEq /=/ contained
syntax region dotenvDoubleStr start=+"+ skip=+\\"+ end=+"+ contains=dotenvVar
syntax region dotenvSingleStr start=+'+ end=+'+
syntax match dotenvVar /\${[A-Za-z0-9_:-]\+}\|\$[A-Za-z_][A-Za-z0-9_]*/

highlight default link dotenvComment Comment
highlight default link dotenvInlineComment Comment
highlight default link dotenvExport Keyword
highlight default link dotenvKey Identifier
highlight default link dotenvEq Operator
highlight default link dotenvDoubleStr String
highlight default link dotenvSingleStr String
highlight default link dotenvVar Special

let b:current_syntax = 'dotenv'
