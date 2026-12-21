-- git-conflict.lua
-- Detect, highlight and resolve git merge conflict markers, in the spirit of
-- akinsho/git-conflict.nvim. Works on the buffer text itself (no git calls
-- except for the project-wide list). Keymaps live in lua/keymaps.lua.
if vim.g.loaded_git_conflict_plugin then
  return
end
vim.g.loaded_git_conflict_plugin = true

local api, fn, uv = vim.api, vim.fn, vim.uv

-- ========================
-- Configuration
-- ========================
local config = {
  enabled = true,
  max_lines = 50000, -- bigger buffers are not scanned
  debounce_ms = 150,
  disable_diagnostics = true, -- while a buffer has conflicts
  labels = { current = "Current Changes", incoming = "Incoming Changes", base = "Base" },
  priority = 90,
  -- How the project-wide list is shown: a command string, a function, or nil
  -- (nil = :Trouble qflist when plugin/trouble.lua is loaded, else :copen).
  list_opener = nil,
}

-- ========================
-- State
-- ========================
local M = {}
package.loaded["git-conflict"] = M

local ns = api.nvim_create_namespace "git_conflict"
local group = api.nvim_create_augroup("GitConflictCustom", { clear = true })

local state = {} -- [buf] = { tick = n, conflicts = {...} }
local timers = {} -- [buf] = uv timer
local diag_off = {} -- [buf] = true when this plugin turned diagnostics off

-- ========================
-- Highlights
-- ========================
local fallback_palette = {
  bg0 = "#0a0612",
  bg2 = "#322d46",
  fg1 = "#e2f1f8",
  gray = "#7e8293",
  green = "#52eb9e",
  blue = "#4deeea",
  purple = "#d94f90",
  dark_green = "#1c3f35",
  dark_aqua = "#1c403e",
}

local function hex_to_rgb(hex)
  return tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
end

-- `amount` of `top` over `base`, as a hex colour.
local function blend(top, base, amount)
  local tr, tg, tb = hex_to_rgb(top)
  local br, bg, bb = hex_to_rgb(base)
  local function mix(a, b)
    return math.floor(a * amount + b * (1 - amount) + 0.5)
  end
  return string.format("#%02x%02x%02x", mix(tr, br), mix(tg, bg), mix(tb, bb))
end

local function apply_highlights()
  local palette = _G.__colorscheme_palette or fallback_palette
  local function color(key)
    return palette[key] or fallback_palette[key]
  end
  local bg0 = color "bg0"
  api.nvim_set_hl(0, "GitConflictCurrent", { bg = color "dark_green" })
  api.nvim_set_hl(0, "GitConflictIncoming", { bg = color "dark_aqua" })
  api.nvim_set_hl(0, "GitConflictAncestor", { bg = blend(color "purple", bg0, 0.2) })
  api.nvim_set_hl(0, "GitConflictCurrentLabel", { fg = color "fg1", bg = blend(color "green", bg0, 0.4), bold = true })
  api.nvim_set_hl(0, "GitConflictIncomingLabel", { fg = color "fg1", bg = blend(color "blue", bg0, 0.4), bold = true })
  api.nvim_set_hl(0, "GitConflictAncestorLabel", { fg = color "fg1", bg = blend(color "purple", bg0, 0.4), bold = true })
  api.nvim_set_hl(0, "GitConflictMarker", { fg = color "gray", bg = color "bg2" })
end

-- ========================
-- Scanning
-- ========================
-- A conflict is { start, ancestor?, middle, finish, ours, theirs, base? } with
-- 0-based rows of the four marker lines, and the text after each marker.
local function scan_lines(lines)
  local found = {}
  local current
  for i, line in ipairs(lines) do
    local row = i - 1
    if line:find "^<<<<<<<[ \t\r]" or line:find "^<<<<<<<$" then
      current = { start = row, ours = vim.trim(line:sub(9)) }
    elseif current then
      if (line:find "^|||||||[ \t\r]" or line:find "^|||||||$") and not current.middle then
        current.ancestor, current.base = row, vim.trim(line:sub(9))
      elseif line:find "^=======[ \t\r]*$" and not current.middle then
        current.middle = row
      elseif (line:find "^>>>>>>>[ \t\r]" or line:find "^>>>>>>>$") and current.middle then
        current.finish, current.theirs = row, vim.trim(line:sub(9))
        found[#found + 1] = current
        current = nil
      end
    end
  end
  return found
end

local function eligible(buf)
  return config.enabled and api.nvim_buf_is_valid(buf) and api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == ""
end

-- ========================
-- Decoration
-- ========================
local function decorate(buf, conflicts)
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local function line(row, hl)
    pcall(api.nvim_buf_set_extmark, buf, ns, row, 0, { line_hl_group = hl, priority = config.priority })
  end
  local function label(row, hl, text)
    pcall(api.nvim_buf_set_extmark, buf, ns, row, 0, {
      line_hl_group = hl,
      virt_text = { { "  " .. text, hl } },
      virt_text_pos = "eol",
      hl_mode = "combine",
      priority = config.priority,
    })
  end
  for _, c in ipairs(conflicts) do
    label(c.start, "GitConflictCurrentLabel", config.labels.current)
    for row = c.start + 1, (c.ancestor or c.middle) - 1 do
      line(row, "GitConflictCurrent")
    end
    if c.ancestor then
      label(c.ancestor, "GitConflictAncestorLabel", config.labels.base)
      for row = c.ancestor + 1, c.middle - 1 do
        line(row, "GitConflictAncestor")
      end
    end
    line(c.middle, "GitConflictMarker")
    for row = c.middle + 1, c.finish - 1 do
      line(row, "GitConflictIncoming")
    end
    label(c.finish, "GitConflictIncomingLabel", config.labels.incoming)
  end
end

local function set_diagnostics(buf, has_conflicts)
  if not config.disable_diagnostics then
    return
  end
  if has_conflicts and not diag_off[buf] and vim.diagnostic.is_enabled { bufnr = buf } then
    diag_off[buf] = true
    pcall(vim.diagnostic.enable, false, { bufnr = buf })
  elseif not has_conflicts and diag_off[buf] then
    diag_off[buf] = nil
    pcall(vim.diagnostic.enable, true, { bufnr = buf })
  end
end

local function fire(event, buf, count)
  api.nvim_exec_autocmds("User", { pattern = event, data = { buf = buf, count = count }, modeline = false })
end

-- Rescan `buf`, redecorate, and announce detection / resolution.
function M.refresh(buf)
  buf = (buf == nil or buf == 0) and api.nvim_get_current_buf() or buf
  if not eligible(buf) then
    if state[buf] then
      state[buf] = nil
      pcall(api.nvim_buf_clear_namespace, buf, ns, 0, -1)
      set_diagnostics(buf, false)
    end
    return {}
  end
  local tick = api.nvim_buf_get_changedtick(buf)
  local cached = state[buf]
  if cached and cached.tick == tick then
    return cached.conflicts
  end
  local conflicts = {}
  if api.nvim_buf_line_count(buf) <= config.max_lines then
    conflicts = scan_lines(api.nvim_buf_get_lines(buf, 0, -1, false))
  end
  local before = cached and #cached.conflicts or 0
  state[buf] = { tick = tick, conflicts = conflicts }
  decorate(buf, conflicts)
  set_diagnostics(buf, #conflicts > 0)
  if before == 0 and #conflicts > 0 then
    fire("GitConflictDetected", buf, #conflicts)
  elseif before > 0 and #conflicts == 0 then
    fire("GitConflictResolved", buf, 0)
  end
  return conflicts
end

function M.conflicts(buf)
  return M.refresh(buf)
end

function M.count(buf)
  return #M.refresh(buf)
end

_G.git_conflict_count = M.count

local function schedule_refresh(buf)
  local timer = timers[buf]
  if not timer then
    timer = uv.new_timer()
    timers[buf] = timer
  end
  timer:stop()
  timer:start(
    config.debounce_ms,
    0,
    vim.schedule_wrap(function()
      pcall(M.refresh, buf)
    end)
  )
end

-- ========================
-- Resolving
-- ========================
local function slice(buf, from, to)
  return to >= from and api.nvim_buf_get_lines(buf, from, to + 1, false) or {}
end

local function replacement(buf, c, how)
  local ours = slice(buf, c.start + 1, (c.ancestor or c.middle) - 1)
  local theirs = slice(buf, c.middle + 1, c.finish - 1)
  if how == "ours" then
    return ours
  elseif how == "theirs" then
    return theirs
  elseif how == "both" then
    return vim.list_extend(ours, theirs)
  elseif how == "base" then
    return c.ancestor and slice(buf, c.ancestor + 1, c.middle - 1) or nil
  end
  return {}
end

local function conflict_at(conflicts, row)
  for _, c in ipairs(conflicts) do
    if row >= c.start and row <= c.finish then
      return c
    end
  end
end

local function notify(msg, level)
  vim.notify("git-conflict: " .. msg, level or vim.log.levels.INFO)
end

--- Resolve the conflict under the cursor (or all of them) in the current buffer.
---@param how "ours"|"theirs"|"both"|"none"|"base"
---@param all boolean?
function M.choose(how, all)
  local buf = api.nvim_get_current_buf()
  local conflicts = M.refresh(buf)
  if #conflicts == 0 then
    return notify "no conflicts in this buffer"
  end
  local targets = {}
  if all then
    targets = conflicts
  else
    local c = conflict_at(conflicts, api.nvim_win_get_cursor(0)[1] - 1)
    if not c then
      return notify("the cursor is not inside a conflict", vim.log.levels.WARN)
    end
    targets = { c }
  end
  if how == "base" then
    for _, c in ipairs(targets) do
      if not c.ancestor then
        return notify("no base section (set merge.conflictstyle = diff3)", vim.log.levels.WARN)
      end
    end
  end
  if not vim.bo[buf].modifiable then
    return notify("buffer is not modifiable", vim.log.levels.WARN)
  end
  local first = targets[1].start
  for i = #targets, 1, -1 do -- bottom-up so earlier rows stay valid
    local c = targets[i]
    api.nvim_buf_set_lines(buf, c.start, c.finish + 1, false, replacement(buf, c, how))
  end
  local last = math.max(0, api.nvim_buf_line_count(buf) - 1)
  api.nvim_win_set_cursor(0, { math.min(first, last) + 1, 0 })
  M.refresh(buf)
end

-- ========================
-- Navigation
-- ========================
local function go(count, backwards)
  local buf = api.nvim_get_current_buf()
  local conflicts = M.refresh(buf)
  if #conflicts == 0 then
    return notify "no conflicts in this buffer"
  end
  local row = api.nvim_win_get_cursor(0)[1] - 1
  local target, seen = nil, 0
  local first, last, step = 1, #conflicts, 1
  if backwards then
    first, last, step = #conflicts, 1, -1
  end
  for i = first, last, step do
    local start = conflicts[i].start
    if (backwards and start < row) or (not backwards and start > row) then
      seen = seen + 1
      target = conflicts[i]
      if seen == count then
        break
      end
    end
  end
  if not target then
    return notify(backwards and "no previous conflict" or "no next conflict")
  end
  vim.cmd "normal! m'"
  api.nvim_win_set_cursor(0, { target.start + 1, 0 })
  vim.cmd "normal! zv"
end

-- ========================
-- Project-wide list
-- ========================
local function open_list()
  local opener = config.list_opener
  if type(opener) == "function" then
    return opener()
  elseif type(opener) == "string" then
    return vim.cmd(opener)
  end
  vim.cmd(fn.exists ":Trouble" == 2 and "Trouble qflist open" or "copen")
end

local function loaded_buffer_items()
  local items = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if eligible(buf) then
      for _, c in ipairs(M.refresh(buf)) do
        items[#items + 1] = { bufnr = buf, lnum = c.start + 1, col = 1, text = "<<<<<<< " .. c.ours, type = "E" }
      end
    end
  end
  return items
end

local function set_list(items)
  if #items == 0 then
    return notify "no conflicts found"
  end
  fn.setqflist({}, " ", { title = "Git conflicts", items = items })
  open_list()
end

-- Every conflict marker in the repository's working tree, via git grep.
function M.list_qf()
  if fn.executable "git" ~= 1 then
    return set_list(loaded_buffer_items())
  end
  vim.system({ "git", "grep", "-nI", "-E", "^<{7}( |$)" }, { text = true, cwd = fn.getcwd() }, function(res)
    vim.schedule(function()
      if res.code > 1 then -- not a repository, or git failed: use what is loaded
        return set_list(loaded_buffer_items())
      end
      local items = {}
      for line in (res.stdout or ""):gmatch "[^\n]+" do
        local file, lnum, text = line:match "^(.-):(%d+):(.*)$"
        if file then
          items[#items + 1] = { filename = file, lnum = tonumber(lnum), col = 1, text = vim.trim(text), type = "E" }
        end
      end
      set_list(items)
    end)
  end)
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

local function count_of(o)
  local n = tonumber(o.args)
  return math.max(1, n or (o.count > 0 and o.count or 1))
end

for name, how in pairs { Ours = "ours", Theirs = "theirs", Both = "both", None = "none", Base = "base" } do
  command("GitConflictChoose" .. name, function(o)
    M.choose(how, o.bang)
  end, ("Resolve the conflict under the cursor with %s (! = every conflict in the buffer)"):format(how), { bang = true })
end

command("GitConflictNext", function(o)
  go(count_of(o), false)
end, "Jump to the next conflict", { nargs = "?", count = true })

command("GitConflictPrev", function(o)
  go(count_of(o), true)
end, "Jump to the previous conflict", { nargs = "?", count = true })

command("GitConflictListQf", M.list_qf, "List every conflict of the repository in the quickfix list")

command("GitConflictRefresh", function()
  state[api.nvim_get_current_buf()] = nil
  M.refresh(0)
end, "Rescan the current buffer for conflict markers")

command("GitConflictToggle", function()
  config.enabled = not config.enabled
  for _, buf in ipairs(api.nvim_list_bufs()) do
    state[buf] = nil
    if api.nvim_buf_is_valid(buf) and api.nvim_buf_is_loaded(buf) then
      M.refresh(buf)
    end
  end
  notify("highlighting " .. (config.enabled and "enabled" or "disabled"))
end, "Toggle conflict detection and highlighting")

-- ========================
-- Autocommands
-- ========================
api.nvim_create_autocmd({ "BufReadPost", "BufWinEnter", "FocusGained", "FileChangedShellPost", "BufWritePost" }, {
  group = group,
  callback = function(ev)
    schedule_refresh(ev.buf)
  end,
})

api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
  group = group,
  callback = function(ev)
    if state[ev.buf] or api.nvim_buf_line_count(ev.buf) <= config.max_lines then
      schedule_refresh(ev.buf)
    end
  end,
})

api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
  group = group,
  callback = function(ev)
    local timer = timers[ev.buf]
    if timer then
      timer:stop()
      timer:close()
    end
    timers[ev.buf], state[ev.buf], diag_off[ev.buf] = nil, nil, nil
  end,
})

-- theme.lua sorts after this file, so wait for it before reading the palette.
api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, {
  group = group,
  callback = function()
    vim.schedule(apply_highlights)
  end,
})

apply_highlights()
