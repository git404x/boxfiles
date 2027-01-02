if exists('b:current_syntax')
  finish
endif

syntax case match

syntax match caddyComment /#.*$/ contains=@Spell
syntax region caddyString start=+"+ skip=+\\"+ end=+"+ contains=caddyPlaceholder,caddyTemplateVar
syntax match caddyPlaceholder /{\([A-Za-z0-9_.-]\+\)}/
syntax match caddyTemplateVar /{{[A-Za-z0-9_]\+}}/
syntax match caddyMatcher /@[A-Za-z0-9_-]\+/
syntax match caddySnippet /([A-Za-z0-9_-]\+)/
syntax match caddyBrace /[{}]/
syntax match caddyPort /:\d\+\>/
syntax match caddyPath /\S*\/[A-Za-z0-9_.*\/-]*/

syntax keyword caddyKeyword
  \ handle handle_path handle_errors route redir respond rewrite
  \ reverse_proxy header header_up header_down tls alpn import
  \ encode file_server root try_files basic_auth log abort php_fastcgi
  \ match not path method remote_ip header_regexp

syntax keyword caddySubopt
  \ on off yes no http https h2c websocket 200 204 301 302 403 404 502

highlight default link caddyComment Comment
highlight default link caddyString String
highlight default link caddyPlaceholder Special
highlight default link caddyTemplateVar PreProc
highlight default link caddyMatcher Identifier
highlight default link caddySnippet Function
highlight default link caddyBrace Delimiter
highlight default link caddyPort Number
highlight default link caddyPath Directory
highlight default link caddyKeyword Keyword
highlight default link caddySubopt Constant

let b:current_syntax = 'caddy'
