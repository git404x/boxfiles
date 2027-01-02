-- Core Neovim options (lightweight mirror of dotfiles/config/nvim/lua/config/options.lua)

-- Skip heavy/external runtime providers (Node.js, Python, Ruby, Perl)
vim.g.loaded_node_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_python3_provider = 0

-- Disable built-in netrw in favor of modules.tree
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

vim.g.mapleader = " "
vim.g.maplocalleader = "\\"

local opt = vim.opt

-- Appearance & gutters
opt.termguicolors = true
opt.background = "dark"
opt.signcolumn = "yes"
opt.cursorline = true
opt.number = true
opt.relativenumber = true
opt.scrolloff = 6
opt.mouse = "a"

-- Tabs & indentation
opt.tabstop = 2
opt.softtabstop = 2
opt.shiftwidth = 2
opt.expandtab = true
opt.autoindent = true
opt.smartindent = true

-- Wrapping
opt.wrap = true
opt.linebreak = true
opt.breakindent = true
vim.g.visual_wrap_nav = true

-- Search & splits
opt.ignorecase = true
opt.smartcase = true
opt.hlsearch = true
opt.incsearch = true
opt.splitright = true
opt.splitbelow = true
opt.backspace = "indent,eol,start"

-- Clean state files (never leave root-owned swap leftovers)
opt.swapfile = false
opt.backup = false
opt.writebackup = false

-- Avoid interactive :trust prompts when running headless checks/scripts
opt.exrc = (#vim.api.nvim_list_uis() > 0)

-- Persistent undo when state dir is writable (works cleanly under sudo/root too)
local undo_dir = vim.fn.stdpath("state") .. "/undo"
if pcall(vim.fn.mkdir, undo_dir, "p") and vim.fn.filewritable(undo_dir) == 2 then
  opt.undodir = undo_dir
  opt.undofile = true
end

-- Fast ripgrep integration for :grep and quickfix
if vim.fn.executable("rg") == 1 then
  opt.grepprg = "rg --vimgrep --smart-case --hidden --glob '!.git/*'"
  opt.grepformat = "%f:%l:%c:%m"
end

-- Manual <C-n>/<C-p> completion only (zero noisy auto-popups)
opt.complete = ".,w,b,u"
opt.completeopt = { "menuone", "noselect" }
opt.pumheight = 10
opt.updatetime = 300
opt.timeout = true
opt.timeoutlen = 450

-- OSC52 clipboard over SSH without stalling on missing X11/Wayland helpers
if vim.env.SSH_TTY and vim.ui.clipboard and vim.ui.clipboard.osc52 then
  vim.g.clipboard = {
    name = "OSC 52",
    copy = {
      ["+"] = vim.ui.clipboard.osc52.copy("+"),
      ["*"] = vim.ui.clipboard.osc52.copy("*"),
    },
    paste = {
      ["+"] = vim.ui.clipboard.osc52.paste("+"),
      ["*"] = vim.ui.clipboard.osc52.paste("*"),
    },
  }
elseif vim.fn.has("clipboard") == 1 then
  opt.clipboard:append("unnamedplus")
end
