-- Clean pure-Lua auto-pairs for quotes, brackets, braces, Backspace, and Enter.

local PAIRS = {
  ["("] = ")",
  ["["] = "]",
  ["{"] = "}",
  ['"'] = '"',
  ["'"] = "'",
  ["`"] = "`",
}

local QUOTES = { ['"'] = true, ["'"] = true, ["`"] = true }
local BRACKETS = { ["("] = ")", ["["] = "]", ["{"] = "}" }
local CLOSERS = { [")"] = true, ["]"] = true, ["}"] = true }

local function surroundings()
  local pos = vim.api.nvim_win_get_cursor(0)
  local line = vim.api.nvim_get_current_line()
  local col = pos[2]
  local prev = col > 0 and line:sub(col, col) or ""
  local next_ch = col < #line and line:sub(col + 1, col + 1) or ""
  return prev, next_ch
end

local function is_escaped()
  local pos = vim.api.nvim_win_get_cursor(0)
  local col = pos[2]
  if col == 0 then
    return false
  end
  local line = vim.api.nvim_get_current_line():sub(1, col)
  local bs = 0
  for i = #line, 1, -1 do
    if line:sub(i, i) == "\\" then
      bs = bs + 1
    else
      break
    end
  end
  return (bs % 2) == 1
end

local function enabled()
  return vim.bo.buftype == "" and vim.fn.reg_recording() == "" and vim.fn.reg_executing() == ""
end

local map = vim.keymap.set

for q, _ in pairs(QUOTES) do
  map("i", q, function()
    if not enabled() or is_escaped() then
      return q
    end
    local prev, next_ch = surroundings()
    if next_ch == q then
      return "<Right>"
    end
    if prev:match("[%w_]") or prev == q then
      return q
    end
    if next_ch == "" or next_ch:match("[%s%)%]%},;:]") then
      return q .. q .. "<Left>"
    end
    return q
  end, { expr = true, silent = true, desc = "Auto-pair quote " .. q })
end

for open, close in pairs(BRACKETS) do
  map("i", open, function()
    if not enabled() or is_escaped() then
      return open
    end
    local _, next_ch = surroundings()
    if next_ch == "" or next_ch:match("[%s%)%]%},;:]") then
      return open .. close .. "<Left>"
    end
    return open
  end, { expr = true, silent = true, desc = "Auto-pair bracket " .. open })
end

for close, _ in pairs(CLOSERS) do
  map("i", close, function()
    if not enabled() then
      return close
    end
    local _, next_ch = surroundings()
    if next_ch == close then
      return "<Right>"
    end
    return close
  end, { expr = true, silent = true, desc = "Skip closing " .. close })
end

map("i", "<BS>", function()
  if not enabled() or vim.fn.pumvisible() == 1 then
    return "<BS>"
  end
  local prev, next_ch = surroundings()
  if PAIRS[prev] and PAIRS[prev] == next_ch then
    return "<BS><Del>"
  end
  return "<BS>"
end, { expr = true, silent = true, desc = "Delete matching empty pair" })

map("i", "<CR>", function()
  if not enabled() or vim.fn.pumvisible() == 1 then
    return "<CR>"
  end
  local prev, next_ch = surroundings()
  if BRACKETS[prev] and BRACKETS[prev] == next_ch then
    return "<CR><Esc>O"
  end
  return "<CR>"
end, { expr = true, silent = true, desc = "Expand bracket pair on newline" })
