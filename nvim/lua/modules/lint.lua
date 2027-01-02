-- Async zero-daemon diagnostics (ignores .env files safely to avoid shellcheck SC2034 noise).

local ns = vim.api.nvim_create_namespace("box_nvim_lint")

vim.diagnostic.config({
  virtual_text = {
    prefix = "●",
    spacing = 2,
    format = function(d)
      local msg = (d.message or ""):gsub("%s+", " ")
      if #msg > 64 then
        msg = msg:sub(1, 61) .. "..."
      end
      return msg
    end,
  },
  signs = true,
  underline = true,
  update_in_insert = false,
  severity_sort = true,
})

local function set_diags(buf, items)
  if vim.api.nvim_buf_is_valid(buf) then
    vim.diagnostic.set(ns, buf, items, {})
  end
end

local function buf_text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") .. "\n"
end

local function is_env_file(buf)
  if vim.bo[buf].filetype == "dotenv" then
    return true
  end
  local base = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t")
  return base == ".env" or base:match("^%.env%.") ~= nil or base:match("%.env$") ~= nil or base:match("%.env%.") ~= nil
end

-- Minimal structural check for .env files (zero unused-variable noise)
local function lint_dotenv(buf)
  local diags = {}
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for idx, raw in ipairs(lines) do
    local s = raw:match("^%s*(.-)%s*$")
    if s ~= "" and s:sub(1, 1) ~= "#" then
      local body = s:gsub("^export%s+", "")
      local k, v = body:match("^([A-Za-z_][A-Za-z0-9_.-]*)=(.*)$")
      if not k then
        diags[#diags + 1] = {
          lnum = idx - 1,
          col = 0,
          severity = vim.diagnostic.severity.WARN,
          source = "dotenv",
          message = "Expected KEY=VALUE entry",
        }
      elseif #v >= 1 and (v:sub(1, 1) == '"' or v:sub(1, 1) == "'") then
        local q = v:sub(1, 1)
        if #v == 1 or v:sub(-1) ~= q then
          diags[#diags + 1] = {
            lnum = idx - 1,
            col = 0,
            severity = vim.diagnostic.severity.ERROR,
            source = "dotenv",
            message = "Unclosed " .. q .. " quote",
          }
        end
      end
    end
  end
  set_diags(buf, diags)
end

-- Preserve newlines while stripping JSONC comments and trailing commas so line numbers match
local function strip_jsonc_lua(src)
  local out = {}
  local i, n = 1, #src
  local in_str, esc = false, false

  while i <= n do
    local c = src:sub(i, i)
    if in_str then
      out[#out + 1] = c
      if esc then
        esc = false
      elseif c == "\\" then
        esc = true
      elseif c == '"' then
        in_str = false
      end
      i = i + 1
    elseif c == '"' then
      in_str = true
      out[#out + 1] = c
      i = i + 1
    elseif c == "/" and src:sub(i + 1, i + 1) == "/" then
      i = i + 2
      while i <= n and src:sub(i, i) ~= "\n" do
        i = i + 1
      end
    elseif c == "/" and src:sub(i + 1, i + 1) == "*" then
      i = i + 2
      while i < n and src:sub(i, i + 1) ~= "*/" do
        if src:sub(i, i) == "\n" then
          out[#out + 1] = "\n"
        end
        i = i + 1
      end
      i = i + 2
    else
      out[#out + 1] = c
      i = i + 1
    end
  end

  local pass1 = table.concat(out)
  out, in_str, esc, i, n = {}, false, false, 1, #pass1
  while i <= n do
    local c = pass1:sub(i, i)
    if in_str then
      out[#out + 1] = c
      if esc then
        esc = false
      elseif c == "\\" then
        esc = true
      elseif c == '"' then
        in_str = false
      end
      i = i + 1
    elseif c == '"' then
      in_str = true
      out[#out + 1] = c
      i = i + 1
    elseif c == "," then
      local j = i + 1
      while j <= n and pass1:sub(j, j):match("[ \t\r\n]") do
        j = j + 1
      end
      local nxt = pass1:sub(j, j)
      if nxt == "}" or nxt == "]" then
        i = i + 1
      else
        out[#out + 1] = c
        i = i + 1
      end
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  return table.concat(out)
end

local function lint_sh(buf)
  if is_env_file(buf) then
    lint_dotenv(buf)
    return
  end
  local text = buf_text(buf)
  local fname = vim.api.nvim_buf_get_name(buf)
  local cwd = fname ~= "" and vim.fn.fnamemodify(fname, ":p:h") or vim.fn.getcwd()
  if vim.fn.executable("shellcheck") == 1 then
    vim.system({ "shellcheck", "-f", "json1", "-x", "-" }, { stdin = text, cwd = cwd, text = true }, function(res)
      vim.schedule(function()
        local diags = {}
        local ok, parsed = pcall(vim.json.decode, res.stdout or "{}")
        if ok and parsed and parsed.comments then
          local sev_map = {
            error = vim.diagnostic.severity.ERROR,
            warning = vim.diagnostic.severity.WARN,
            info = vim.diagnostic.severity.INFO,
            style = vim.diagnostic.severity.HINT,
          }
          for _, c in ipairs(parsed.comments) do
            diags[#diags + 1] = {
              lnum = math.max((c.line or 1) - 1, 0),
              col = math.max((c.column or 1) - 1, 0),
              end_lnum = math.max((c.endLine or c.line or 1) - 1, 0),
              end_col = math.max((c.endColumn or c.column or 1) - 1, 0),
              severity = sev_map[c.level] or vim.diagnostic.severity.WARN,
              source = "shellcheck",
              code = c.code and ("SC" .. tostring(c.code)) or nil,
              message = c.message or "shellcheck warning",
            }
          end
        end
        set_diags(buf, diags)
      end)
    end)
  elseif vim.fn.executable("bash") == 1 then
    vim.system({ "bash", "-n" }, { stdin = text, text = true }, function(res)
      vim.schedule(function()
        local diags = {}
        for line in (res.stderr or ""):gmatch("[^\r\n]+") do
          local ln, msg = line:match("line (%d+): (.+)$")
          if ln then
            diags[#diags + 1] = {
              lnum = math.max(tonumber(ln) - 1, 0),
              col = 0,
              severity = vim.diagnostic.severity.ERROR,
              source = "bash -n",
              message = msg,
            }
          end
        end
        set_diags(buf, diags)
      end)
    end)
  end
end

local function lint_caddy(buf)
  if vim.fn.executable("caddy") ~= 1 then
    return
  end
  local text = buf_text(buf)
  text = text:gsub("{{[A-Za-z0-9_]*PORT}}", "8080"):gsub("{{[A-Za-z0-9_]+}}", "example.com")
  local tmp = vim.fn.tempname()
  local f = io.open(tmp, "w")
  if not f then
    return
  end
  f:write(text)
  f:close()

  vim.system({ "caddy", "validate", "--adapter", "caddyfile", "--config", tmp }, { text = true }, function(res)
    os.remove(tmp)
    vim.schedule(function()
      local diags = {}
      if res.code ~= 0 then
        local out = (res.stderr or "") .. "\n" .. (res.stdout or "")
        local esc_tmp = vim.pesc(tmp)
        for line in out:gmatch("[^\r\n]+") do
          local ln, msg = line:match(esc_tmp .. ":(%d+):%s*(.+)$")
          if not ln then
            ln = line:match(esc_tmp .. ":(%d+)")
            msg = line:gsub("^Error:%s*", "")
          end
          if ln then
            diags[#diags + 1] = {
              lnum = math.max(tonumber(ln) - 1, 0),
              col = 0,
              severity = vim.diagnostic.severity.ERROR,
              source = "caddy",
              message = msg or line,
            }
          end
        end
        if #diags == 0 and out ~= "" then
          local err_line = out:match("(Error:[^\r\n]+)") or "caddy validation failed"
          diags[1] = {
            lnum = 0,
            col = 0,
            severity = vim.diagnostic.severity.ERROR,
            source = "caddy",
            message = err_line,
          }
        end
      end
      set_diags(buf, diags)
    end)
  end)
end

local function lint_json(buf, is_jsonc)
  local text = buf_text(buf)
  if is_jsonc then
    text = strip_jsonc_lua(text)
  end
  if vim.fn.executable("jq") == 1 then
    vim.system({ "jq", "empty" }, { stdin = text, text = true }, function(res)
      vim.schedule(function()
        local diags = {}
        if res.code ~= 0 then
          local msg = (res.stderr or "Invalid JSON"):gsub("%s+$", "")
          local ln, col = msg:match("line (%d+), column (%d+)")
          diags[1] = {
            lnum = ln and math.max(tonumber(ln) - 1, 0) or 0,
            col = col and math.max(tonumber(col) - 1, 0) or 0,
            severity = vim.diagnostic.severity.ERROR,
            source = is_jsonc and "jsonc/jq" or "jq",
            message = msg,
          }
        end
        set_diags(buf, diags)
      end)
    end)
  else
    local ok, err = pcall(vim.json.decode, text)
    set_diags(buf, ok and {} or {
      { lnum = 0, col = 0, severity = vim.diagnostic.severity.ERROR, source = "json", message = tostring(err) },
    })
  end
end

local function lint_lua(buf)
  local fn, err = loadstring(buf_text(buf), "@" .. vim.api.nvim_buf_get_name(buf))
  if fn then
    set_diags(buf, {})
    return
  end
  local ln, msg = tostring(err):match(":(%d+):%s*(.+)$")
  set_diags(buf, {
    {
      lnum = ln and math.max(tonumber(ln) - 1, 0) or 0,
      col = 0,
      severity = vim.diagnostic.severity.ERROR,
      source = "luajit",
      message = msg or tostring(err),
    },
  })
end

local function lint_systemd(buf)
  local diags, section, cont = {}, false, false
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for idx, line in ipairs(lines) do
    local s = line:match("^%s*(.-)%s*$")
    if cont then
      cont = s:sub(-1) == "\\"
    elseif s == "" or s:sub(1, 1) == "#" or s:sub(1, 1) == ";" then
      -- comment or blank
    elseif s:sub(1, 1) == "[" then
      if not s:match("^%[[A-Za-z0-9_.-]+%]$") then
        diags[#diags + 1] = {
          lnum = idx - 1, col = 0,
          severity = vim.diagnostic.severity.ERROR,
          source = "unit",
          message = "Malformed section header",
        }
      else
        section = true
      end
    else
      if not section then
        diags[#diags + 1] = {
          lnum = idx - 1, col = 0,
          severity = vim.diagnostic.severity.WARN,
          source = "unit",
          message = "Key outside any [Section]",
        }
      elseif not s:match("^[A-Za-z0-9_.%-]+%s*=") then
        diags[#diags + 1] = {
          lnum = idx - 1, col = 0,
          severity = vim.diagnostic.severity.ERROR,
          source = "unit",
          message = "Expected Key=Value entry",
        }
      end
      cont = s:sub(-1) == "\\"
    end
  end
  set_diags(buf, diags)
end

local function lint_python(buf)
  if vim.fn.executable("python3") ~= 1 then
    return
  end
  local tmp = vim.fn.tempname() .. ".py"
  local f = io.open(tmp, "w")
  if not f then
    return
  end
  f:write(buf_text(buf))
  f:close()

  vim.system({ "python3", "-m", "py_compile", tmp }, { text = true }, function(res)
    os.remove(tmp)
    vim.schedule(function()
      local diags = {}
      if res.code ~= 0 then
        local out = res.stderr or ""
        local ln = out:match("line (%d+)")
        diags[1] = {
          lnum = ln and math.max(tonumber(ln) - 1, 0) or 0,
          col = 0,
          severity = vim.diagnostic.severity.ERROR,
          source = "python3",
          message = out:gsub("%s+$", ""),
        }
      end
      set_diags(buf, diags)
    end)
  end)
end

local function run_lint(buf)
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  if vim.api.nvim_buf_line_count(buf) > 5000 then
    return
  end
  local ft = vim.bo[buf].filetype
  if is_env_file(buf) then
    lint_dotenv(buf)
  elseif ft == "sh" or ft == "bash" then
    lint_sh(buf)
  elseif ft == "caddy" then
    lint_caddy(buf)
  elseif ft == "json" then
    lint_json(buf, false)
  elseif ft == "jsonc" then
    lint_json(buf, true)
  elseif ft == "lua" then
    lint_lua(buf)
  elseif ft == "systemd" then
    lint_systemd(buf)
  elseif ft == "python" then
    lint_python(buf)
  else
    set_diags(buf, {})
  end
end

local lint_au = vim.api.nvim_create_augroup("BoxModuleLint", { clear = true })
vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "FileType", "InsertLeave" }, {
  group = lint_au,
  callback = function(ev)
    run_lint(ev.buf)
  end,
})
