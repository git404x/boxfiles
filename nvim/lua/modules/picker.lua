-- Lightweight native file, grep, and buffer pickers (fd + ripgrep + quickfix).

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

local function pick_buffer()
  local bufs = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[b].buflisted then
      local name = vim.api.nvim_buf_get_name(b)
      bufs[#bufs + 1] = {
        id = b,
        label = name ~= "" and vim.fn.fnamemodify(name, ":.") or ("[Buffer " .. b .. "]"),
      }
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
end

local map = vim.keymap.set
map("n", "<leader>ff", find_files, { desc = "Find files in workspace" })
map("n", "<leader>fs", function() live_grep("") end, { desc = "Grep string in workspace" })
map("n", "<leader>fc", function() live_grep(vim.fn.expand("<cword>")) end, { desc = "Grep word under cursor" })
map("n", "<leader>fb", pick_buffer, { desc = "Switch open buffer" })
