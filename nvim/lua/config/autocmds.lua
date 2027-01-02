-- Clean general autocommands (cursor restore, yank feedback, resize, directory open).

local augroup = vim.api.nvim_create_augroup("BoxConfigAutocmds", { clear = true })

-- Restore cursor to last known position on buffer open
vim.api.nvim_create_autocmd("BufReadPost", {
  group = augroup,
  callback = function(ev)
    if vim.bo[ev.buf].filetype == "gitcommit" or vim.bo[ev.buf].buftype ~= "" then
      return
    end
    local mark = vim.api.nvim_buf_get_mark(ev.buf, '"')
    local count = vim.api.nvim_buf_line_count(ev.buf)
    if mark[1] > 0 and mark[1] <= count then
      pcall(vim.api.nvim_win_set_cursor, 0, mark)
    end
  end,
})

-- Brief visual confirmation on yank
vim.api.nvim_create_autocmd("TextYankPost", {
  group = augroup,
  callback = function()
    vim.highlight.on_yank({ timeout = 140 })
  end,
})

-- Equalize splits cleanly on terminal resize
vim.api.nvim_create_autocmd("VimResized", {
  group = augroup,
  callback = function()
    vim.cmd("tabdo wincmd =")
  end,
})

-- Open file tree cleanly if nvim is started on a directory path (`nvim .`)
vim.api.nvim_create_autocmd("VimEnter", {
  group = augroup,
  callback = function()
    local arg0 = vim.fn.argv(0)
    if arg0 ~= "" and vim.fn.isdirectory(arg0) == 1 then
      local ok, tree = pcall(require, "modules.tree")
      if ok then
        local abs = vim.fn.fnamemodify(arg0, ":p"):gsub("/+$", "")
        if abs == "" then
          abs = "/"
        end
        vim.cmd("enew")
        tree.open_root(abs)
      end
    end
  end,
})
