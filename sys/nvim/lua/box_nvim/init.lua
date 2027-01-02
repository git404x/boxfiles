if vim.g.loaded_box_nvim then
  return
end
vim.g.loaded_box_nvim = 1

-- Skip unused heavy language providers (especially Node.js)
vim.g.loaded_node_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_python3_provider = 0

vim.g.mapleader = " "
vim.g.maplocalleader = "\\"

-- Built-in netrw tree drawer settings
vim.g.netrw_banner = 0
vim.g.netrw_liststyle = 3
vim.g.netrw_browse_split = 4
vim.g.netrw_altv = 1
vim.g.netrw_winsize = 26
vim.g.netrw_keepdir = 0

local opt = vim.opt
opt.termguicolors = true
opt.background = "dark"
opt.signcolumn = "yes"
opt.cursorline = true
opt.number = true
opt.relativenumber = true
opt.scrolloff = 6
opt.mouse = "a"

opt.tabstop = 2
opt.softtabstop = 2
opt.shiftwidth = 2
opt.expandtab = true
opt.autoindent = true
opt.smartindent = true

opt.wrap = true
opt.linebreak = true
opt.breakindent = true
vim.g.visual_wrap_nav = true

opt.ignorecase = true
opt.smartcase = true
opt.hlsearch = true
opt.incsearch = true

opt.splitright = true
opt.splitbelow = true
opt.swapfile = false
opt.backup = false
opt.writebackup = false
opt.exrc = (#vim.api.nvim_list_uis() > 0)

-- Persist undo safely when state dir is writable (works cleanly under sudo/root too)
local undo_dir = vim.fn.stdpath("state") .. "/undo"
if pcall(vim.fn.mkdir, undo_dir, "p") and vim.fn.filewritable(undo_dir) == 2 then
  opt.undodir = undo_dir
  opt.undofile = true
end

-- Fast grep & completion options (zero daemons)
if vim.fn.executable("rg") == 1 then
  opt.grepprg = "rg --vimgrep --smart-case --hidden --glob '!.git/*'"
  opt.grepformat = "%f:%l:%c:%m"
end
opt.complete = ".,w,b,u"
opt.completeopt = { "menuone", "noselect", "noinsert" }
opt.pumheight = 10
opt.updatetime = 300
opt.timeout = true
opt.timeoutlen = 450

-- OSC52 copy works cleanly over SSH without hanging xclip/xsel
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
end

for _, cs in ipairs({ "habamax", "slate", "default" }) do
  if pcall(vim.cmd.colorscheme, cs) then
    break
  end
end
vim.api.nvim_set_hl(0, "Normal", { bg = "NONE" })

-- Lightweight native statusline with live diagnostic counts
function _G.BoxStatusline()
  local mode = vim.api.nvim_get_mode().mode
  local fname = vim.fn.expand("%:~:.")
  if fname == "" then
    fname = "[No Name]"
  end
  local flags = (vim.bo.modified and " [+]" or "") .. (vim.bo.readonly and " [RO]" or "")
  local ft = vim.bo.filetype ~= "" and vim.bo.filetype or "plain"
  local errs = #vim.diagnostic.get(0, { severity = vim.diagnostic.severity.ERROR })
  local warns = #vim.diagnostic.get(0, { severity = vim.diagnostic.severity.WARN })
  local diag = (errs + warns > 0) and string.format(" | E:%d W:%d", errs, warns) or ""
  return string.format(" [%s] %s%s %%= %s%s | %%l:%%c %%p%%%% ", mode, fname, flags, ft, diag)
end
opt.statusline = "%!v:lua.BoxStatusline()"

-- Restore cursor position on reopen
local au = vim.api.nvim_create_augroup("BoxNvimCore", { clear = true })
vim.api.nvim_create_autocmd("BufReadPost", {
  group = au,
  callback = function(ev)
    local mark = vim.api.nvim_buf_get_mark(ev.buf, '"')
    local lines = vim.api.nvim_buf_line_count(ev.buf)
    if mark[1] > 0 and mark[1] <= lines then
      pcall(vim.api.nvim_win_set_cursor, 0, mark)
    end
  end,
})

-- Filetype-specific completion keywords + lightweight pure-Lua popup suggestions
local ft_keywords = {
  caddy = {
    "reverse_proxy", "handle", "handle_path", "handle_errors", "route",
    "header", "header_up", "header_down", "respond", "rewrite", "redir",
    "tls", "alpn", "import", "encode", "file_server", "root", "try_files",
    "remote_ip", "websocket", "path", "method", "{remote_host}", "http/1.1",
  },
  systemd = {
    "[Unit]", "[Container]", "[Pod]", "[Service]", "[Install]",
    "Description=", "After=", "Wants=", "Requires=", "Image=",
    "ContainerName=", "Pod=", "StartWithPod=false", "Exec=", "Environment=",
    "EnvironmentFile=", "PublishPort=", "Volume=", "Tmpfs=", "ReadOnly=true",
    "DropCapability=ALL", "NoNewPrivileges=true", "PodmanArgs=", "User=",
    "Group=", "Restart=on-failure", "RestartSec=5s", "WantedBy=multi-user.target",
  },
  sysctl = {
    "kernel.unprivileged_bpf_disabled", "kernel.kptr_restrict",
    "kernel.dmesg_restrict", "kernel.yama.ptrace_scope", "fs.suid_dumpable",
    "fs.protected_hardlinks", "fs.protected_symlinks", "net.ipv4.ip_forward",
    "net.ipv4.tcp_syncookies", "vm.swappiness", "vm.page-cluster",
    "vm.vfs_cache_pressure", "vm.watermark_scale_factor",
    "vm.watermark_boost_factor",
  },
}

local prev_cursor_col = -1
vim.api.nvim_create_autocmd("InsertEnter", {
  group = au,
  callback = function()
    prev_cursor_col = vim.api.nvim_win_get_cursor(0)[2]
  end,
})

vim.api.nvim_create_autocmd("TextChangedI", {
  group = au,
  callback = function()
    local bt = vim.bo.buftype
    if bt ~= "" or vim.fn.pumvisible() == 1 then
      prev_cursor_col = vim.api.nvim_win_get_cursor(0)[2]
      return
    end
    local pos = vim.api.nvim_win_get_cursor(0)
    local col = pos[2]
    local grew = col > prev_cursor_col
    prev_cursor_col = col
    if not grew then
      return
    end

    local line = vim.api.nvim_get_current_line():sub(1, col)
    local prefix = line:match("[%w_%-%.%[%{]+$")
    if not prefix or #prefix < 2 then
      return
    end

    local startcol = col - #prefix + 1
    local seen, items = {}, {}
    local p_low = prefix:lower()

    for _, word in ipairs(ft_keywords[vim.bo.filetype] or {}) do
      if word:lower():find(p_low, 1, true) == 1 and word ~= prefix and not seen[word] then
        seen[word] = true
        items[#items + 1] = { word = word, menu = "[" .. vim.bo.filetype .. "]" }
      end
    end

    local buf_lines = vim.api.nvim_buf_get_lines(0, 0, math.min(vim.api.nvim_buf_line_count(0), 1500), false)
    for _, l in ipairs(buf_lines) do
      for w in l:gmatch("[%w_][%w_%-%.]+") do
        if #items >= 20 then
          break
        end
        if w ~= prefix and #w > #prefix and w:lower():find(p_low, 1, true) == 1 and not seen[w] then
          seen[w] = true
          items[#items + 1] = { word = w, menu = "[buf]" }
        end
      end
      if #items >= 20 then
        break
      end
    end

    if #items > 0 then
      vim.fn.complete(startcol, items)
    end
  end,
})

-- Tree explorer toggle helper (netrw drawer)
local function toggle_tree(focus_current)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == "netrw" then
      pcall(vim.api.nvim_win_close, win, true)
      return
    end
  end
  if focus_current and vim.fn.expand("%") ~= "" then
    vim.cmd("Lexplore %:p:h")
  else
    vim.cmd("Lexplore")
  end
end

vim.api.nvim_create_autocmd("FileType", {
  group = au,
  pattern = "netrw",
  callback = function(ev)
    local bopts = { buffer = ev.buf, silent = true, nowait = true }
    vim.keymap.set("n", "q", "<cmd>close<CR>", bopts)
    vim.keymap.set("n", "l", "<CR>", { buffer = ev.buf, remap = true, silent = true })
    vim.keymap.set("n", "h", "-", { buffer = ev.buf, remap = true, silent = true })
  end,
})

-- Native zero-dependency file, grep, and buffer pickers
local function find_files()
  local bin = vim.fn.executable("fd") == 1 and "fd" or (vim.fn.executable("fdfind") == 1 and "fdfind" or nil)
  local cmd = bin
      and { bin, "--type", "f", "--hidden", "--exclude", ".git" }
    or { "find", ".", "-path", "*/.git", "-prune", "-o", "-type", "f", "-print" }

  vim.system(cmd, { text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        vim.notify("File search failed", vim.log.levels.WARN)
        return
      end
      local files = {}
      for f in (res.stdout or ""):gmatch("[^\r\n]+") do
        files[#files + 1] = (f:gsub("^%./", ""))
      end
      if #files == 0 then
        vim.notify("No files found", vim.log.levels.INFO)
        return
      end
      vim.ui.select(files, { prompt = "Find file:" }, function(choice)
        if choice then
          vim.cmd("edit " .. vim.fn.fnameescape(choice))
        end
      end)
    end)
  end)
end

local function live_grep(query)
  if not query or query == "" then
    query = vim.fn.input("Grep: ")
  end
  if query == "" then
    return
  end
  vim.cmd("silent grep! " .. vim.fn.shellescape(query))
  vim.cmd("copen")
end

-- Keymaps matching dotfiles ergonomics
local map = vim.keymap.set
map("i", "jk", function()
  return vim.fn.pumvisible() == 1 and "<C-e><Esc>" or "<Esc>"
end, { expr = true, silent = true, desc = "Exit insert mode" })

map("i", "<Tab>", function()
  return vim.fn.pumvisible() == 1 and "<C-n>" or "<Tab>"
end, { expr = true, silent = true, desc = "Next completion or Tab" })

map("i", "<S-Tab>", function()
  return vim.fn.pumvisible() == 1 and "<C-p>" or "<S-Tab>"
end, { expr = true, silent = true, desc = "Prev completion" })

map("i", "<C-j>", function()
  return vim.fn.pumvisible() == 1 and "<C-n>" or "<Down>"
end, { expr = true, silent = true, desc = "Next suggestion or Down" })

map("i", "<C-k>", function()
  return vim.fn.pumvisible() == 1 and "<C-p>" or "<Up>"
end, { expr = true, silent = true, desc = "Prev suggestion or Up" })

map("i", "<CR>", function()
  if vim.fn.pumvisible() == 1 and vim.fn.complete_info({ "selected" }).selected ~= -1 then
    return "<C-y>"
  end
  return "<CR>"
end, { expr = true, silent = true, desc = "Confirm suggestion or newline" })

map("i", "<C-b>", "<Esc>^i", { desc = "Beginning of line" })
map("i", "<C-e>", "<End>", { desc = "End of line" })
map("i", "<C-h>", "<Left>", { desc = "Move left" })
map("i", "<C-l>", "<Right>", { desc = "Move right" })

map("n", "<A-x>", "<cmd>bdelete<CR>", { silent = true, desc = "Close buffer" })
map("n", "<leader>xx", "<cmd>q!<CR>", { silent = true, desc = "Force quit" })
map("n", "<leader>nh", "<cmd>nohlsearch<CR>", { silent = true, desc = "Clear search highlight" })
map("n", "<leader>+", "<C-a>", { desc = "Increment number" })
map("n", "<leader>-", "<C-x>", { desc = "Decrement number" })

-- Window & tab splits
map("n", "<leader>wv", "<C-w>v", { desc = "Split vertically" })
map("n", "<leader>wh", "<C-w>s", { desc = "Split horizontally" })
map("n", "<leader>we", "<C-w>=", { desc = "Equalize splits" })
map("n", "<leader>wx", "<cmd>close<CR>", { silent = true, desc = "Close split" })
map("n", "<leader>to", "<cmd>tabnew<CR>", { silent = true, desc = "New tab" })
map("n", "<leader>tx", "<cmd>tabclose<CR>", { silent = true, desc = "Close tab" })
map("n", "<leader>tn", "<cmd>tabnext<CR>", { silent = true, desc = "Next tab" })
map("n", "<leader>tp", "<cmd>tabprevious<CR>", { silent = true, desc = "Previous tab" })
map("n", "<leader>tf", "<cmd>tabnew %<CR>", { silent = true, desc = "Buffer in new tab" })

local maximized = false
map("n", "<leader>sm", function()
  if maximized then
    vim.cmd("wincmd =")
    maximized = false
  else
    vim.cmd("wincmd |")
    vim.cmd("wincmd _")
    maximized = true
  end
end, { desc = "Toggle maximize split" })

-- Explorer, find, & grep
map("n", "<leader>ee", function() toggle_tree(false) end, { silent = true, desc = "Toggle file tree" })
map("n", "<leader>ef", function() toggle_tree(true) end, { silent = true, desc = "File tree on current dir" })
map("n", "<leader>ff", find_files, { desc = "Find files" })
map("n", "<leader>fs", function() live_grep("") end, { desc = "Grep workspace" })
map("n", "<leader>fc", function() live_grep(vim.fn.expand("<cword>")) end, { desc = "Grep word under cursor" })
map("n", "<leader>fb", function()
  local bufs = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[b].buflisted then
      local name = vim.api.nvim_buf_get_name(b)
      bufs[#bufs + 1] = { id = b, label = name ~= "" and vim.fn.fnamemodify(name, ":.") or ("[Buffer " .. b .. "]") }
    end
  end
  vim.ui.select(bufs, {
    prompt = "Buffers:",
    format_item = function(item) return item.label end,
  }, function(choice)
    if choice then
      vim.api.nvim_set_current_buf(choice.id)
    end
  end)
end, { desc = "Switch buffer" })

-- Visual-wrap friendly motions
for lhs, g_lhs in pairs({ j = "gj", k = "gk", ["0"] = "g0", ["^"] = "g^", ["$"] = "g$" }) do
  map({ "n", "x" }, lhs, function()
    local prefix = (lhs == "j" or lhs == "k") and (vim.v.count == 0) or true
    return (vim.g.visual_wrap_nav and prefix) and g_lhs or lhs
  end, { expr = true, silent = true })
end

-- Wrap toggles
map("n", "<leader>uw", function()
  vim.opt_local.wrap = not vim.opt_local.wrap:get()
  vim.notify("Soft Wrap " .. (vim.opt_local.wrap:get() and "ON" or "OFF"))
end, { desc = "Toggle soft wrap" })

-- Load lightweight async syntax diagnostics
require("box_nvim.lint")
