-- Dark minimal theme with muted gray italic comments and clean statusline.

local function apply_highlights()
  local hl = vim.api.nvim_set_hl

  hl(0, "Normal", { bg = "NONE" })
  hl(0, "NormalNC", { bg = "NONE" })
  hl(0, "SignColumn", { bg = "NONE" })
  hl(0, "EndOfBuffer", { fg = "#3b4252", bg = "NONE" })

  -- Explicitly muted gray italic comments across terminal palettes
  hl(0, "Comment", { fg = "#6e7681", ctermfg = 243, italic = true })
  hl(0, "SpecialComment", { fg = "#8b949e", ctermfg = 245, italic = true })
  hl(0, "@comment", { link = "Comment" })

  hl(0, "LineNr", { fg = "#4b5263", ctermfg = 240 })
  hl(0, "CursorLine", { bg = "#1c2026", ctermbg = 235 })
  hl(0, "CursorLineNr", { fg = "#e5c07b", ctermfg = 221, bold = true })
  hl(0, "Visual", { bg = "#2b323d", ctermbg = 237 })

  hl(0, "Pmenu", { fg = "#c9d1d9", bg = "#181c23", ctermbg = 234 })
  hl(0, "PmenuSel", { fg = "#ffffff", bg = "#2d3748", ctermbg = 238, bold = true })
  hl(0, "NormalFloat", { fg = "#d0d7de", bg = "#181c23", ctermbg = 234 })
  hl(0, "FloatBorder", { fg = "#4b5263", bg = "NONE", ctermfg = 240 })

  hl(0, "StatusLine", { fg = "#c9d1d9", bg = "#1b1f27", ctermbg = 235 })
  hl(0, "StatusLineNC", { fg = "#6e7681", bg = "#15181e", ctermbg = 234 })

  hl(0, "Directory", { fg = "#61afef", ctermfg = 75, bold = true })
  hl(0, "DiagnosticError", { fg = "#e06c75", ctermfg = 204 })
  hl(0, "DiagnosticWarn", { fg = "#e5c07b", ctermfg = 221 })
  hl(0, "DiagnosticInfo", { fg = "#61afef", ctermfg = 75 })
  hl(0, "DiagnosticHint", { fg = "#56b6c2", ctermfg = 73 })

  -- File tree groups
  hl(0, "BoxTreeRoot", { fg = "#98c379", ctermfg = 114, bold = true })
  hl(0, "BoxTreeDir", { fg = "#61afef", ctermfg = 75, bold = true })
  hl(0, "BoxTreeArrow", { fg = "#6e7681", ctermfg = 243 })
  hl(0, "BoxTreeExec", { fg = "#98c379", ctermfg = 114 })
  hl(0, "BoxTreeLink", { fg = "#56b6c2", ctermfg = 73, italic = true })
  hl(0, "BoxTreeHidden", { fg = "#6e7681", ctermfg = 243 })
end

for _, cs in ipairs({ "habamax", "slate", "default" }) do
  if pcall(vim.cmd.colorscheme, cs) then
    break
  end
end
apply_highlights()

vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("BoxThemeHL", { clear = true }),
  callback = apply_highlights,
})

function _G.BoxStatusline()
  if vim.bo.filetype == "boxtree" then
    return " Files %= %l/%L "
  end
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

vim.opt.statusline = "%!v:lua.BoxStatusline()"
