-- Lightweight pure-Lua hierarchical sidebar file explorer (zero plugins, zero netrw).

local M = {}

local ns = vim.api.nvim_create_namespace("BoxTreeHL")

local state = {
  root = nil,
  buf = nil,
  last_edit_win = nil,
  show_hidden = true,
  expanded = {},
  nodes = {}, -- 1-based line -> { path, name, kind, depth }
}

local function norm_path(p)
  local abs = vim.fn.fnamemodify(p, ":p"):gsub("/+$", "")
  return abs == "" and "/" or abs
end

local function list_dir(dir)
  local dirs, files = {}, {}
  local handle = vim.uv.fs_scandir(dir)
  if not handle then
    return dirs, files
  end
  while true do
    local name, ftype = vim.uv.fs_scandir_next(handle)
    if not name then
      break
    end
    if state.show_hidden or name:sub(1, 1) ~= "." then
      local full = (dir == "/" and "" or dir) .. "/" .. name
      local kind = ftype
      if not kind or kind == "link" then
        local st = vim.uv.fs_stat(full)
        kind = st and st.type or (ftype or "file")
      end
      local entry = { name = name, path = full, kind = kind, is_link = (ftype == "link") }
      if kind == "directory" then
        dirs[#dirs + 1] = entry
      else
        files[#files + 1] = entry
      end
    end
  end
  table.sort(dirs, function(a, b) return a.name:lower() < b.name:lower() end)
  table.sort(files, function(a, b) return a.name:lower() < b.name:lower() end)
  return dirs, files
end

local function find_tree_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == "boxtree" then
      return win
    end
  end
  return nil
end

local function line_for_path(target)
  for lnum, node in ipairs(state.nodes) do
    if node.path == target then
      return lnum
    end
  end
  return nil
end

local function render(focus_path)
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end
  if not state.root then
    state.root = norm_path(vim.fn.getcwd())
  end

  local lines, hls, nodes = {}, {}, {}

  local root_label = vim.fn.fnamemodify(state.root, ":~")
  if root_label == "" then
    root_label = "/"
  end
  lines[1] = "  " .. root_label
  nodes[1] = { name = root_label, path = state.root, kind = "directory", depth = 0, is_root = true }
  hls[#hls + 1] = { lnum = 0, col = 0, end_col = #lines[1], group = "BoxTreeRoot" }

  local function walk(dir, depth)
    local dirs, files = list_dir(dir)
    local indent = string.rep("  ", depth)
    for _, d in ipairs(dirs) do
      local is_open = state.expanded[d.path] == true
      local arrow = is_open and " " or " "
      local icon = is_open and " " or " "
      local text = indent .. arrow .. icon .. d.name .. "/"
      local lnum = #lines + 1
      lines[lnum] = text
      nodes[lnum] = { name = d.name, path = d.path, kind = "directory", depth = depth }
      local a_end = #indent + #arrow
      hls[#hls + 1] = { lnum = lnum - 1, col = #indent, end_col = a_end, group = "BoxTreeArrow" }
      hls[#hls + 1] = { lnum = lnum - 1, col = a_end, end_col = #text, group = "BoxTreeDir" }
      if is_open then
        walk(d.path, depth + 1)
      end
    end
    for _, f in ipairs(files) do
      local icon = f.is_link and " " or "  󰈔 "
      local prefix = indent .. icon
      local text = prefix .. f.name
      local lnum = #lines + 1
      lines[lnum] = text
      nodes[lnum] = { name = f.name, path = f.path, kind = "file", depth = depth }
      if f.is_link then
        hls[#hls + 1] = { lnum = lnum - 1, col = #indent, end_col = #text, group = "BoxTreeLink" }
      elseif f.name:sub(1, 1) == "." then
        hls[#hls + 1] = { lnum = lnum - 1, col = #indent, end_col = #text, group = "BoxTreeHidden" }
      end
    end
  end

  walk(state.root, 1)
  state.nodes = nodes

  vim.bo[state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.bo[state.buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(state.buf, ns, 0, -1)
  for _, h in ipairs(hls) do
    vim.api.nvim_buf_add_highlight(state.buf, ns, h.group, h.lnum, h.col, h.end_col)
  end

  local win = find_tree_win()
  if win and focus_path then
    local target_lnum = line_for_path(focus_path)
    if target_lnum then
      pcall(vim.api.nvim_win_set_cursor, win, { target_lnum, 0 })
    end
  end
end

local function close_tree()
  local win = find_tree_win()
  if win then
    if #vim.api.nvim_tabpage_list_wins(0) == 1 then
      vim.cmd("enew")
    else
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
end

local function open_file(path, keep_open)
  local target_win = state.last_edit_win
  local tree_win = find_tree_win()
  if not target_win or not vim.api.nvim_win_is_valid(target_win) or target_win == tree_win then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if w ~= tree_win then
        target_win = w
        break
      end
    end
  end
  if not target_win or target_win == tree_win then
    vim.cmd("rightbelow vsplit")
    target_win = vim.api.nvim_get_current_win()
  end

  vim.api.nvim_set_current_win(target_win)
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  state.last_edit_win = target_win
  if not keep_open then
    close_tree()
  end
end

local function current_node()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  return state.nodes[row]
end

local function target_dir_for(node)
  if not node or node.is_root then
    return state.root
  end
  return node.kind == "directory" and node.path or vim.fn.fnamemodify(node.path, ":h")
end

local function bind_tree_keys(buf)
  local o = { buffer = buf, silent = true, nowait = true }
  local map = vim.keymap.set

  local function activate(keep_open)
    local n = current_node()
    if not n or n.is_root then
      return
    end
    if n.kind == "directory" then
      state.expanded[n.path] = not state.expanded[n.path]
      render(n.path)
    else
      open_file(n.path, keep_open)
    end
  end

  map("n", "<CR>", function() activate(false) end, o)
  map("n", "l", function() activate(false) end, o)
  map("n", "o", function() activate(false) end, o)
  map("n", "O", function() activate(true) end, o)

  map("n", "h", function()
    local n = current_node()
    if not n or n.is_root then
      return
    end
    if n.kind == "directory" and state.expanded[n.path] then
      state.expanded[n.path] = nil
      render(n.path)
    else
      local parent = vim.fn.fnamemodify(n.path, ":h")
      local pl = line_for_path(parent)
      if pl then
        vim.api.nvim_win_set_cursor(0, { pl, 0 })
      end
    end
  end, o)

  map("n", "-", function()
    state.root = norm_path(vim.fn.fnamemodify(state.root, ":h"))
    render(nil)
  end, o)

  map("n", ">", function()
    local n = current_node()
    if n and n.kind == "directory" then
      state.root = n.path
      render(nil)
    end
  end, o)

  map("n", "H", function()
    state.show_hidden = not state.show_hidden
    render(current_node() and current_node().path or nil)
  end, o)

  map("n", "a", function()
    local base = target_dir_for(current_node())
    local input = vim.fn.input("New file (trailing / for dir): ")
    if input == "" then
      return
    end
    local full = (base == "/" and "" or base) .. "/" .. input
    if input:sub(-1) == "/" then
      vim.fn.mkdir(full, "p")
      state.expanded[base] = true
      render(full:gsub("/+$", ""))
    else
      vim.fn.mkdir(vim.fn.fnamemodify(full, ":h"), "p")
      local f = io.open(full, "a")
      if f then
        f:close()
      end
      state.expanded[base] = true
      render(full)
    end
  end, o)

  map("n", "r", function()
    local n = current_node()
    if not n or n.is_root then
      return
    end
    local new_name = vim.fn.input("Rename " .. n.name .. " -> ", n.name)
    if new_name == "" or new_name == n.name then
      return
    end
    local new_path = vim.fn.fnamemodify(n.path, ":h") .. "/" .. new_name
    local ok, err = vim.uv.fs_rename(n.path, new_path)
    if not ok then
      vim.notify("Rename failed: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    render(new_path)
  end, o)

  map("n", "d", function()
    local n = current_node()
    if not n or n.is_root then
      return
    end
    local ans = vim.fn.input("Delete " .. n.name .. "? [y/N]: ")
    if ans:lower() ~= "y" and ans:lower() ~= "yes" then
      return
    end
    local ok, err = pcall(vim.fs.rm, n.path, { recursive = (n.kind == "directory") })
    if not ok then
      vim.notify("Delete failed: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    render(nil)
  end, o)

  map("n", "R", function() render(current_node() and current_node().path or nil) end, o)
  map("n", "q", close_tree, o)
end

local function ensure_tree_window(focus_path)
  local cur = vim.api.nvim_get_current_win()
  local cur_buf = vim.api.nvim_win_get_buf(cur)
  if vim.bo[cur_buf].filetype ~= "boxtree" then
    state.last_edit_win = cur
  end

  local win = find_tree_win()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    state.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[state.buf].buftype = "nofile"
    vim.bo[state.buf].bufhidden = "wipe"
    vim.bo[state.buf].swapfile = false
    vim.bo[state.buf].filetype = "boxtree"
    bind_tree_keys(state.buf)
  end

  if not win then
    vim.cmd("topleft vertical 32split")
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, state.buf)
    vim.wo[win].winfixwidth = true
    vim.wo[win].number = true
    vim.wo[win].relativenumber = true
    vim.wo[win].cursorline = true
    vim.wo[win].wrap = false
    vim.wo[win].signcolumn = "no"
    vim.wo[win].foldcolumn = "0"
  else
    vim.api.nvim_set_current_win(win)
  end

  render(focus_path)
end

function M.open_root(dir)
  state.root = norm_path(dir)
  ensure_tree_window(nil)
end

function M.toggle()
  if find_tree_win() then
    close_tree()
  else
    ensure_tree_window(nil)
  end
end

function M.find_file_toggle()
  local fname = vim.api.nvim_buf_get_name(0)
  if find_tree_win() and vim.bo.filetype == "boxtree" then
    close_tree()
    return
  end
  local abs = fname ~= "" and norm_path(fname) or nil
  if not state.root then
    state.root = norm_path(vim.fn.getcwd())
  end
  local prefix = state.root == "/" and "/" or (state.root .. "/")
  if abs and abs ~= state.root and abs:sub(1, #prefix) ~= prefix then
    state.root = norm_path(vim.fn.fnamemodify(abs, ":h"))
  end
  if abs then
    local p = vim.fn.fnamemodify(abs, ":h")
    while #p >= #state.root do
      state.expanded[p] = true
      if p == state.root or p == "/" then
        break
      end
      p = norm_path(vim.fn.fnamemodify(p, ":h"))
    end
  end
  ensure_tree_window(abs)
end

function M.collapse_all()
  state.expanded = {}
  if find_tree_win() then
    render(nil)
    local win = find_tree_win()
    if win then
      pcall(vim.api.nvim_win_set_cursor, win, { 1, 0 })
    end
  end
end

function M.refresh()
  if find_tree_win() then
    render(current_node() and current_node().path or nil)
  end
end

local map = vim.keymap.set
map("n", "<leader>ee", M.toggle, { silent = true, desc = "Toggle file explorer" })
map("n", "<leader>ef", M.find_file_toggle, { silent = true, desc = "Find current file in explorer" })
map("n", "<leader>ec", M.collapse_all, { silent = true, desc = "Collapse file explorer" })
map("n", "<leader>er", M.refresh, { silent = true, desc = "Refresh file explorer" })

return M
