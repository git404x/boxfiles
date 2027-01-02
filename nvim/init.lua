if vim.g.loaded_box_nvim then
  return
end
vim.g.loaded_box_nvim = 1

-- Allow running standalone via `nvim -u <repo>/nvim/init.lua` as well as /etc/xdg/nvim
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
if not vim.tbl_contains(vim.opt.runtimepath:get(), root) then
  vim.opt.runtimepath:prepend(root)
end

require("config.options")
require("config.theme")
require("config.keymaps")
require("config.autocmds")

require("modules.tree")
require("modules.pairs")
require("modules.lint")
require("modules.picker")
