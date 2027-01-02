-- General keymaps (clean subset of dotfiles/config/nvim/lua/config/keymaps.lua)

local map = vim.keymap.set

-- Insert convenience motions
map("i", "jk", "<Esc>", { silent = true, desc = "Exit insert mode" })
map("i", "<C-b>", "<Esc>^i", { desc = "Beginning of line" })
map("i", "<C-e>", "<End>", { desc = "End of line" })
map("i", "<C-h>", "<Left>", { desc = "Move left" })
map("i", "<C-l>", "<Right>", { desc = "Move right" })
map("i", "<C-j>", "<Down>", { desc = "Move down" })
map("i", "<C-k>", "<Up>", { desc = "Move up" })

-- Buffers, exit, highlights, increments
map("n", "<A-x>", "<cmd>bdelete<CR>", { silent = true, desc = "Close buffer" })
map("n", "<leader>xx", "<cmd>q!<CR>", { silent = true, desc = "Force quit" })
map("n", "<leader>nh", "<cmd>nohlsearch<CR>", { silent = true, desc = "Clear search highlights" })
map("n", "<leader>+", "<C-a>", { desc = "Increment number" })
map("n", "<leader>-", "<C-x>", { desc = "Decrement number" })

-- Window splits
map("n", "<leader>wv", "<C-w>v", { desc = "Split vertically" })
map("n", "<leader>wh", "<C-w>s", { desc = "Split horizontally" })
map("n", "<leader>we", "<C-w>=", { desc = "Equalize splits" })
map("n", "<leader>wx", "<cmd>close<CR>", { silent = true, desc = "Close current split" })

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

-- Tabs
map("n", "<leader>to", "<cmd>tabnew<CR>", { silent = true, desc = "Open new tab" })
map("n", "<leader>tx", "<cmd>tabclose<CR>", { silent = true, desc = "Close current tab" })
map("n", "<leader>tn", "<cmd>tabnext<CR>", { silent = true, desc = "Next tab" })
map("n", "<leader>tp", "<cmd>tabprevious<CR>", { silent = true, desc = "Previous tab" })
map("n", "<leader>tf", "<cmd>tabnew %<CR>", { silent = true, desc = "Current buffer in new tab" })

-- Wrap toggles & visual-wrap motions
map("n", "<leader>uw", function()
  vim.opt_local.wrap = not vim.opt_local.wrap:get()
  vim.notify("Soft Wrap " .. (vim.opt_local.wrap:get() and "ON" or "OFF"), vim.log.levels.INFO)
end, { desc = "Toggle soft wrap" })

for lhs, g_lhs in pairs({ j = "gj", k = "gk", ["0"] = "g0", ["^"] = "g^", ["$"] = "g$" }) do
  map({ "n", "x" }, lhs, function()
    local apply = (lhs ~= "j" and lhs ~= "k") or (vim.v.count == 0)
    return (vim.g.visual_wrap_nav and apply) and g_lhs or lhs
  end, { expr = true, silent = true })
end

-- Diagnostics
map("n", "[d", function() vim.diagnostic.jump({ count = -1 }) end, { desc = "Previous diagnostic" })
map("n", "]d", function() vim.diagnostic.jump({ count = 1 }) end, { desc = "Next diagnostic" })
map("n", "<leader>d", vim.diagnostic.open_float, { desc = "Show line diagnostics" })
map("n", "<leader>q", vim.diagnostic.setloclist, { desc = "Diagnostics to loclist" })
