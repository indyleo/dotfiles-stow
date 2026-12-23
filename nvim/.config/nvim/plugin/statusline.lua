-- statusline.lua
local api, fn, uv = vim.api, vim.fn, vim.uv or vim.loop

-- ========================
-- Theme colors
-- ========================
local fallback_palette = {
  bg0 = "#0a0612", -- dark0
  bg1 = "#1a122e", -- dark1
  bg2 = "#322d46", -- dark2
  bg3 = "#46435a", -- dark3
  bg4 = "#5e5e73", -- dark4
  fg0 = "#e2f1f8", -- light0
  fg1 = "#e2f1f8", -- light1
  fg2 = "#cad6e0", -- light2
  fg3 = "#a6aebb", -- light3
  fg4 = "#7e8293", -- light4
  red = "#ff9f1c", -- bright_red
  green = "#52eb9e", -- bright_green
  yellow = "#f5bc69", -- bright_yellow
  blue = "#4deeea", -- bright_blue
  purple = "#d94f90", -- bright_purple
  aqua = "#50ecc4", -- bright_aqua
  orange = "#ff9f1c", -- bright_orange
  gray = "#7e8293", -- gray
}

local function palette()
  return _G.__colorscheme_palette or fallback_palette
end

-- Bold mode labels; Neovide looks better with a flatter style.
local bold_labels = not (vim.g.neovide or vim.g.neovide_version)

-- ========================
-- Highlight groups
-- ========================
-- Filetype icon colors are cached per-filetype against the current palette's
-- background, so the cache is cleared whenever the palette changes.
local ft_hl_cache = {}
local aerial_hl_cache = {}

local function apply_highlights()
  local c = palette()

  local groups = {
    -- Mode segments: dark text on the mode's accent color.
    StatusLineNormal = { fg = c.bg0, bg = c.green, bold = bold_labels },
    StatusLineInsert = { fg = c.bg0, bg = c.blue, bold = bold_labels },
    StatusLineVisual = { fg = c.bg0, bg = c.purple, bold = bold_labels },
    StatusLineReplace = { fg = c.bg0, bg = c.red, bold = bold_labels },
    StatusLineCommand = { fg = c.bg0, bg = c.yellow, bold = bold_labels },
    StatusLineTerminal = { fg = c.bg0, bg = c.orange, bold = bold_labels },
    StatusLineMulticursor = { fg = c.bg0, bg = c.orange, bold = bold_labels },
    StatusLineInactive = { fg = c.bg4, bg = c.bg1, bold = bold_labels },

    -- Content segments: accent text on the statusline's dark background.
    StatusLineGit = { fg = c.green, bg = c.bg0, bold = bold_labels },
    StatusLineDiagerror = { fg = c.red, bg = c.bg0, bold = bold_labels },
    StatusLineDiagwarn = { fg = c.yellow, bg = c.bg0, bold = bold_labels },
    StatusLineDiaginfo = { fg = c.blue, bg = c.bg0, bold = bold_labels },

    StatusLineMain = { fg = c.fg1, bg = c.bg2, bold = bold_labels },
    StatusLineFiletype = { fg = c.purple, bg = c.bg0, bold = bold_labels },
    StatusLineEncoding = { fg = c.fg3, bg = c.bg0, bold = bold_labels },

    -- Aerial symbol path: dim parents, the symbol you're in stands out.
    StatusLineAerial = { fg = c.fg3, bg = c.bg0 },
    StatusLineAerialSep = { fg = c.bg4, bg = c.bg0 },
    StatusLineAerialCurrent = { fg = c.yellow, bg = c.bg0, bold = bold_labels },
  }

  for group, hl in pairs(groups) do
    api.nvim_set_hl(0, group, hl)
  end

  ft_hl_cache = {}
  aerial_hl_cache = {}
end

apply_highlights()

-- If theme.lua hasn't run yet, re-apply once the palette becomes available.
if not _G.__colorscheme_palette then
  vim.api.nvim_create_autocmd("VimEnter", {
    once = true,
    callback = function()
      vim.schedule(function()
        apply_highlights()
        vim.cmd.redrawstatus()
      end)
    end,
  })
end

-- ========================
-- Mode mapping
-- ========================
local mode_map = {
  n = { name = "NORMAL", hl = "Normal" },
  i = { name = "INSERT", hl = "Insert" },
  v = { name = "VISUAL", hl = "Visual" },
  V = { name = "V-LINE", hl = "Visual" },
  ["\22"] = { name = "V-BLOCK", hl = "Visual" }, -- CTRL-V
  R = { name = "REPLACE", hl = "Replace" },
  c = { name = "COMMAND", hl = "Command" },
  t = { name = "TERMINAL", hl = "Terminal" },
  s = { name = "SELECT", hl = "Visual" },
  S = { name = "S-LINE", hl = "Visual" },
  ["\19"] = { name = "S-BLOCK", hl = "Visual" }, -- CTRL-S
  ["r"] = { name = "PROMPT", hl = "Replace" },
  ["!"] = { name = "SHELL", hl = "Command" },
}

local function mode_display()
  local m = fn.mode()
  local mode_info = mode_map[m] or { name = m, hl = "Normal" }
  return mode_info.name, "StatusLine" .. mode_info.hl
end

-- ========================
-- Async Git info (cached with TTL, single-flight per cwd)
-- ========================
local git_cache = {}
local GIT_CACHE_TTL = 5000 -- 5 seconds

-- Mark every entry stale instead of dropping it: git_info keeps showing the last value while the refresh runs.
local function invalidate_git_cache()
  for _, entry in pairs(git_cache) do
    entry.time = 0
  end
end

local function git_info()
  local cwd = fn.getcwd()
  local cache = git_cache[cwd]

  if cache and (uv.now() - cache.time) < GIT_CACHE_TTL then
    return cache.value
  end

  if cache and cache.fetching then
    return cache.value or ""
  end

  if fn.executable "git" == 0 then
    git_cache[cwd] = { value = "", time = uv.now() }
    return ""
  end

  local old_value = cache and cache.value or ""
  git_cache[cwd] = { value = old_value, time = cache and cache.time or 0, fetching = true }

  vim.system({ "git", "rev-parse", "--abbrev-ref", "HEAD" }, { cwd = cwd }, function(res)
    if res.code ~= 0 then
      git_cache[cwd] = { value = "", time = uv.now(), fetching = false }
      return
    end

    local branch = vim.trim(res.stdout)
    vim.system({ "git", "status", "--porcelain" }, { cwd = cwd }, function(st)
      local stats = { added = 0, modified = 0, deleted = 0 }

      for line in st.stdout:gmatch "[^\r\n]+" do
        local status = line:sub(1, 2)
        if status:match "^[AM]" then
          stats.added = stats.added + 1
        end
        if status:match "^.M" then
          stats.modified = stats.modified + 1
        end
        if status:match "^.D" then
          stats.deleted = stats.deleted + 1
        end
      end

      local result = string.format(" %s", branch)
      if stats.added > 0 or stats.modified > 0 or stats.deleted > 0 then
        result = result .. string.format(" +%d ~%d -%d ", stats.added, stats.modified, stats.deleted)
      end

      git_cache[cwd] = { value = result, time = uv.now(), fetching = false }
      vim.schedule(vim.cmd.redrawstatus)
    end)
  end)

  return old_value
end

-- ========================
-- Diagnostics with icons (fixed, ordered iteration)
-- ========================
local diag_order = {
  vim.diagnostic.severity.ERROR,
  vim.diagnostic.severity.WARN,
  vim.diagnostic.severity.INFO,
  vim.diagnostic.severity.HINT,
}

local diag_icons = {
  [vim.diagnostic.severity.ERROR] = "󰅚 ",
  [vim.diagnostic.severity.WARN] = "󰀪 ",
  [vim.diagnostic.severity.INFO] = " ",
  [vim.diagnostic.severity.HINT] = " ",
}

local diag_hl = {
  [vim.diagnostic.severity.ERROR] = "StatusLineDiagerror",
  [vim.diagnostic.severity.WARN] = "StatusLineDiagwarn",
  [vim.diagnostic.severity.INFO] = "StatusLineDiaginfo",
  [vim.diagnostic.severity.HINT] = "StatusLineDiaginfo",
}

local function diagnostics()
  local diags = vim.diagnostic.count(0)
  local parts = {}

  for _, severity in ipairs(diag_order) do
    local count = diags[severity] or 0
    if count > 0 then
      table.insert(parts, string.format("%%#%s# %s%d", diag_hl[severity], diag_icons[severity], count))
    end
  end

  return #parts > 0 and (" " .. table.concat(parts, " ") .. " ") or ""
end

-- ========================
-- File info with icon
-- ========================
local function file_info()
  local name = fn.expand "%:t"
  if name == "" then
    name = "[No Name]"
  end

  local modified = vim.bo.modified and "[+]" or ""
  local readonly = vim.bo.readonly and " " or ""

  return string.format(" %s%s%s ", name, modified, readonly)
end

-- ========================
-- File type (icon highlight cached per-filetype)
-- ========================
local function filetype()
  local ft = vim.bo.filetype
  if ft == "" then
    return ""
  end

  local ok, devicons = pcall(require, "nvim-web-devicons")
  if not ok then
    return string.format(" %s ", ft)
  end

  if not ft_hl_cache[ft] then
    local icon, color = devicons.get_icon_color_by_filetype(ft, { default = true })
    api.nvim_set_hl(0, "StatusLineFtIcon", { fg = color, bg = palette().bg0 })
    ft_hl_cache[ft] = icon
  end

  return string.format(" %%#StatusLineFtIcon#%s %%#StatusLineFiletype# %s ", ft_hl_cache[ft], ft)
end

-- ========================
-- File encoding and format
-- ========================
local function encoding()
  local enc = vim.bo.fileencoding ~= "" and vim.bo.fileencoding or vim.o.encoding
  local format = vim.bo.fileformat
  return string.format(" %s[%s] ", enc:upper(), format)
end

-- ========================
-- Cursor position with percentage
-- ========================
local function position()
  local line = fn.line "."
  local col = fn.col "."
  local total = fn.line "$"
  local percent = math.floor((line / total) * 100)
  return string.format(" %d:%d %d%%%% ", line, col, percent)
end

-- ========================
-- LSP status
-- ========================
local function lsp_status()
  local clients = vim.lsp.get_clients { bufnr = 0 }
  if #clients == 0 then
    return ""
  end

  local names = {}
  for _, client in ipairs(clients) do
    table.insert(names, client.name)
  end

  return string.format(" LSP[%s] ", table.concat(names, ","))
end

-- ========================
-- Aerial symbol path (plugin/aerial.lua)
-- ========================
-- Where the cursor is, like "Class › method", right after the LSP segment.
-- Only the innermost symbols are shown, and the whole segment is the first
-- thing dropped when the window is too narrow (the %< marker).
local aerial_max_items = 3
local aerial_max_name = 24

-- Kind icons take their color from aerial's own AerialIcon<Kind> groups, on
-- the statusline's background.
local function aerial_icon_group(kind)
  local group = "StatusLineAerialIcon" .. kind
  if not aerial_hl_cache[kind] then
    local fg = api.nvim_get_hl(0, { name = "AerialIcon" .. kind, link = false }).fg
    api.nvim_set_hl(0, group, { fg = fg or palette().fg3, bg = palette().bg0 })
    aerial_hl_cache[kind] = true
  end
  return group
end

local function aerial_label(name)
  if fn.strchars(name) > aerial_max_name then
    name = fn.strcharpart(name, 0, aerial_max_name - 1) .. "…"
  end
  return (name:gsub("%%", "%%%%"))
end

local function aerial_path()
  if not _G.aerial_statusline then
    return ""
  end

  local path = _G.aerial_statusline()
  if #path == 0 then
    return ""
  end

  local first = math.max(1, #path - aerial_max_items + 1)
  local parts = {}

  if first > 1 then
    table.insert(parts, "%#StatusLineAerialSep#… › ")
  end

  for i = first, #path do
    local item = path[i]
    local current = i == #path

    table.insert(
      parts,
      string.format(
        "%%#%s#%s %%#%s#%s",
        aerial_icon_group(item.kind),
        (item.icon or ""):gsub("%%", "%%%%"),
        current and "StatusLineAerialCurrent" or "StatusLineAerial",
        aerial_label(item.name)
      )
    )

    if not current then
      table.insert(parts, "%#StatusLineAerialSep# › ")
    end
  end

  return "%<%#StatusLineAerial# " .. table.concat(parts) .. " "
end

-- ========================
-- Multicursor count (plugin/multicursor.lua)
-- ========================
local function multicursor()
  local mc = package.loaded["multicursor"]
  local count = mc and mc.count() or 0
  return count > 1 and string.format("%%#StatusLineMulticursor# MC ×%d ", count) or ""
end

-- ========================
-- Statusline builder
-- ========================
function _G.status_line()
  local mode, mode_hl = mode_display()
  local git = git_info()
  local diag = diagnostics()
  local file = file_info()
  local ft = filetype()
  local enc = encoding()
  local pos = position()
  local lsp = lsp_status()
  local symbols = aerial_path()

  return table.concat {
    "%#" .. mode_hl .. "# " .. mode .. " ",
    multicursor(),
    "%#StatusLineGit#" .. git,
    "%#StatusLineMain#" .. file,
    diag,
    lsp,
    symbols,
    "%=%#StatusLineFiletype#" .. ft,
    "%#StatusLineEncoding#" .. enc,
    "%#StatusLineMain#" .. pos,
  }
end

function _G.status_line_inactive()
  local file = fn.expand "%:t"
  if file == "" then
    file = "[No Name]"
  end
  return "%#StatusLineInactive# " .. file .. " %="
end

-- ========================
-- Apply and Auto-refresh (guarded against re-sourcing)
-- ========================
local group = api.nvim_create_augroup("StatuslineCustom", { clear = true })

api.nvim_create_autocmd({ "WinEnter", "BufEnter" }, {
  group = group,
  callback = function()
    vim.wo.statusline = "%!v:lua.status_line()"
  end,
})

api.nvim_create_autocmd({ "WinLeave" }, {
  group = group,
  callback = function()
    vim.wo.statusline = "%!v:lua.status_line_inactive()"
  end,
})

-- Refresh highlights and window option when the colorscheme changes.
-- Scheduled so the colorscheme's own ColorScheme handler (which regenerates
-- _G.__colorscheme_palette) runs first, regardless of sourcing order.
api.nvim_create_autocmd("ColorScheme", {
  group = group,
  callback = function()
    vim.schedule(function()
      apply_highlights()
      vim.wo.statusline = "%!v:lua.status_line()"
    end)
  end,
})

-- Redraw promptly on LSP/diagnostic changes rather than waiting on the timer
api.nvim_create_autocmd({ "LspAttach", "LspDetach", "DiagnosticChanged" }, {
  group = group,
  callback = function()
    vim.cmd.redrawstatus()
  end,
})

-- Clear git cache on file write
api.nvim_create_autocmd({ "BufWritePost" }, {
  group = group,
  callback = function()
    invalidate_git_cache()
    vim.cmd.redrawstatus()
  end,
})

-- Periodic git refresh (single timer, survives re-sourcing this file)
if not _G.__statusline_git_timer then
  _G.__statusline_git_timer = uv.new_timer()
  _G.__statusline_git_timer:start(
    5000,
    5000,
    vim.schedule_wrap(function()
      invalidate_git_cache()
      vim.cmd.redrawstatus()
    end)
  )
end

-- Apply to the current window immediately (autocmds handle future ones).
vim.wo.statusline = "%!v:lua.status_line()"
