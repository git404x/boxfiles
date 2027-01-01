vim.filetype.add({
  filename = {
    Caddyfile = "caddy",
    ["journald.conf"] = "dosini",
  },
  pattern = {
    [".*%.caddy"] = "caddy",
    [".*%.container"] = "dosini",
    [".*%.pod"] = "dosini",
    [".*%.service"] = "dosini",
    [".*%.modules"] = "conf",
    [".*%.sysctl"] = "sysctl",
    [".*%.example%.jsonc"] = "jsonc",
    [".*%.jsonc%.example"] = "jsonc",
  },
})

vim.opt.tabstop = 2
vim.opt.softtabstop = 2
vim.opt.shiftwidth = 2
vim.opt.expandtab = true
