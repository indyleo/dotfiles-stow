-- bufferline.lua
-- Keyboard-driven buffer tabline in the spirit of akinsho/bufferline.nvim.
-- Icons come from nvim-web-devicons, colors from the BufferLine* groups in
-- plugin/theme.lua. Keymaps live in lua/keymaps.lua.
if vim.g.loaded_bufferline_plugin then
  return
end
vim.g.loaded_bufferline_plugin = true

local api, fn = vim.api, vim.fn
local buffers = require("helpers.buffer-manager")

-- ========================
-- Configuration
-- ========================
local config = {
  ordinals = true, -- number each buffer (matches <leader>1..9)
  diagnostics = true, -- error/warning counts per buffer
  max_name_width = 24,
  pick_letters = "asdfjklghqwertyuiopzxcvbnmASDFJKLGHQWERTYUIOPZXCVBNM",
}

local icons = {
  indicator = "▎",
  separator = "▕",
  modified = "●",
  pinned = "󰐃",
  error = "󰅚",
  warn = "󰀪",
  left = "‹",
  right = "›",
}

-- ========================
-- State
-- ========================
local order = {} -- buffer numbers, in display order
local pinned = {} -- [buf] = true
local letters = nil -- [buf] = letter, only while picking
local last_current = nil -- stays highlighted while a float is focused
local icon_groups = {} -- cache of devicon highlight groups

-- ========================
-- Highlights
-- ========================
local fallback_palette = {
  bg0 = "#0a0612",
  bg2 = "#322d46",
  bg4 = "#5e5e73",
  fg3 = "#a6aebb",
  red = "#ff9f1c",
  green = "#52eb9e",
  yellow = "#f5bc69",
  aqua = "#50ecc4",
  orange = "#ff9f1c",
  purple = "#d94f90",
}

local function palette()
  return _G.__colorscheme_palette or fallback_palette
end

local function theme_hl(name)
  return api.nvim_get_hl(0, { name = name, link = false })
end

local selected_bg

local function apply_highlights()
  local c = palette()
  local normal = theme_hl "BufferLineBackground"
  local selected = theme_hl "BufferLineBufferSelected"
  selected_bg = selected.bg or c.bg2

  local inactive_fg = normal.fg or c.fg3
  local selected_fg = selected.fg or c.yellow
  local modified_fg = theme_hl("BufferLineModified").fg or c.orange
  local separator_fg = theme_hl("BufferLineSeparator").fg or c.bg0

  local groups = {
    -- No background: keeps the bar transparent like the rest of the theme.
    TabLineFill = { fg = c.bg4 },
    BufLineInactive = { fg = inactive_fg },
    BufLineSelected = { fg = selected_fg, bg = selected_bg, bold = true },
    BufLineIndicator = { fg = theme_hl("BufferLineIndicatorSelected").fg or c.yellow, bg = selected_bg },
    BufLineSeparator = { fg = separator_fg },
    BufLineModified = { fg = modified_fg },
    BufLineModifiedSel = { fg = modified_fg, bg = selected_bg },
    BufLinePick = { fg = c.purple, bold = true },
    BufLinePickSel = { fg = c.purple, bg = selected_bg, bold = true },
    BufLinePin = { fg = c.aqua },
    BufLinePinSel = { fg = c.aqua, bg = selected_bg },
    BufLineError = { fg = c.red },
    BufLineErrorSel = { fg = c.red, bg = selected_bg },
    BufLineWarn = { fg = c.yellow },
    BufLineWarnSel = { fg = c.yellow, bg = selected_bg },
    BufLineMore = { fg = c.aqua, bold = true },
    BufLineTab = { fg = inactive_fg },
    BufLineTabSel = { fg = c.bg0, bg = c.green, bold = true },
  }
  for name, hl in pairs(groups) do
    api.nvim_set_hl(0, name, hl)
  end
  icon_groups = {}
end

local function icon_for(path, is_selected)
  local ok, devicons = pcall(require, "nvim-web-devicons")
  if not ok then
    return nil
  end

  local name = fn.fnamemodify(path, ":t")
  local icon, color = devicons.get_icon_color(name, fn.fnamemodify(name, ":e"), { default = true })
  if not icon then
    return nil
  end

  color = color or palette().fg3
  local group = "BufLineIcon" .. color:gsub("#", "") .. (is_selected and "Sel" or "")
  if not icon_groups[group] then
    api.nvim_set_hl(0, group, { fg = color, bg = is_selected and selected_bg or nil })
    icon_groups[group] = true
  end
  return icon, group
end

-- ========================
-- Buffer list
-- ========================
local function is_shown(buf)
  return api.nvim_buf_is_valid(buf) and vim.bo[buf].buflisted and vim.bo[buf].buftype ~= "terminal" and vim.bo[buf].buftype ~= "quickfix"
end

-- Drop dead buffers, append new ones, keep pinned buffers on the left.
local function sync()
  local seen, pins, rest = {}, {}, {}

  local function add(buf)
    if not seen[buf] and is_shown(buf) then
      seen[buf] = true
      table.insert(pinned[buf] and pins or rest, buf)
    end
  end

  vim.iter(order):each(add)
  vim.iter(api.nvim_list_bufs()):each(add)

  for buf in pairs(pinned) do
    if not seen[buf] then
      pinned[buf] = nil
    end
  end

  order = vim.list_extend(pins, rest)
  return order
end

local function index_of(buf)
  for i, b in ipairs(order) do
    if b == buf then
      return i
    end
  end
end

local function current_buf()
  local cur = api.nvim_get_current_buf()
  if index_of(cur) then
    last_current = cur
  end
  return last_current
end

-- File names, with just enough parent directories to tell duplicates apart.
local function display_names()
  local parts, depth, names = {}, {}, {}

  for _, buf in ipairs(order) do
    parts[buf] = vim.split(api.nvim_buf_get_name(buf), "/", { trimempty = true })
    depth[buf] = 1
  end

  local function name_of(buf)
    local p = parts[buf]
    if #p == 0 then
      return "[No Name]"
    end
    return table.concat(p, "/", math.max(1, #p - depth[buf] + 1))
  end

  repeat
    local groups, changed = {}, false
    for _, buf in ipairs(order) do
      local name = name_of(buf)
      names[buf] = name
      groups[name] = groups[name] or {}
      table.insert(groups[name], buf)
    end
    for _, bufs in pairs(groups) do
      if #bufs > 1 then
        for _, buf in ipairs(bufs) do
          if depth[buf] < #parts[buf] then
            depth[buf] = depth[buf] + 1
            changed = true
          end
        end
      end
    end
  until not changed

  return names
end

-- ========================
-- Rendering
-- ========================
local function truncate(name)
  local max = config.max_name_width
  if api.nvim_strwidth(name) <= max then
    return name
  end
  return "…" .. fn.strcharpart(name, fn.strchars(name) - max + 1)
end

-- Build one buffer segment, returning its statusline string and screen width.
local function segment(buf, i, name, is_selected)
  local out, width = {}, 0
  local sel = is_selected and "Sel" or ""
  local base = is_selected and "BufLineSelected" or "BufLineInactive"

  local function push(text, group)
    out[#out + 1] = "%#" .. group .. "#" .. text:gsub("%%", "%%%%")
    width = width + api.nvim_strwidth(text)
  end

  if is_selected then
    push(icons.indicator, "BufLineIndicator")
  else
    push(" ", base)
  end

  if letters then
    push((letters[buf] or " ") .. " ", "BufLinePick" .. sel)
  elseif config.ordinals then
    push(i .. " ", base)
  end

  local icon, icon_group = icon_for(api.nvim_buf_get_name(buf), is_selected)
  if icon then
    push(icon .. " ", icon_group)
  end

  push(truncate(name), base)

  if config.diagnostics then
    local count = vim.diagnostic.count(buf)
    local errors = count[vim.diagnostic.severity.ERROR]
    local warns = count[vim.diagnostic.severity.WARN]
    if errors then
      push(" " .. icons.error .. " " .. errors, "BufLineError" .. sel)
    elseif warns then
      push(" " .. icons.warn .. " " .. warns, "BufLineWarn" .. sel)
    end
  end

  if pinned[buf] then
    push(" " .. icons.pinned, "BufLinePin" .. sel)
  end
  if vim.bo[buf].modified then
    push(" " .. icons.modified, "BufLineModified" .. sel)
  end

  push(" ", base)
  push(icons.separator, "BufLineSeparator")

  return table.concat(out), width
end

-- Vim tabpages, shown on the right only when there is more than one.
local function tabpages()
  local tabs = api.nvim_list_tabpages()
  if #tabs < 2 then
    return "", 0
  end

  local out, width = {}, 0
  for i, tab in ipairs(tabs) do
    local label = " " .. i .. " "
    local group = tab == api.nvim_get_current_tabpage() and "BufLineTabSel" or "BufLineTab"
    out[#out + 1] = "%#" .. group .. "#" .. label
    width = width + #label
  end
  return table.concat(out), width
end

function _G.buffer_line()
  sync()
  local current = current_buf()
  local names = display_names()

  local segments, widths, total = {}, {}, 0
  for i, buf in ipairs(order) do
    segments[i], widths[i] = segment(buf, i, names[buf], buf == current)
    total = total + widths[i]
  end

  local tabs, tabs_width = tabpages()
  local available = vim.o.columns - tabs_width
  local first, last = 1, #order

  -- Too many buffers: show a slice centred on the current one.
  if total > available then
    first = index_of(current) or 1
    last = first
    local used = widths[first]
    local budget = available - 12 -- room for both overflow markers
    local grew = true
    while grew do
      grew = false
      if last < #order and used + widths[last + 1] <= budget then
        last = last + 1
        used = used + widths[last]
        grew = true
      end
      if first > 1 and used + widths[first - 1] <= budget then
        first = first - 1
        used = used + widths[first]
        grew = true
      end
    end
  end

  local line = {}
  if first > 1 then
    line[#line + 1] = "%#BufLineMore# " .. (first - 1) .. " " .. icons.left .. " "
  end
  for i = first, last do
    line[#line + 1] = segments[i]
  end
  if last < #order then
    line[#line + 1] = "%#BufLineMore# " .. icons.right .. " " .. (#order - last) .. " "
  end
  line[#line + 1] = "%#TabLineFill#%<%=" .. tabs

  return table.concat(line)
end

-- Hide the bar when there is nothing worth showing (e.g. on the dashboard).
local function refresh()
  sync()
  local only = #order == 1 and order[1]
  local blank = only and api.nvim_buf_get_name(only) == "" and not vim.bo[only].modified
  local show = #api.nvim_list_tabpages() > 1 or (#order > 0 and not blank)

  local value = show and 2 or 0
  if vim.o.showtabline ~= value then
    vim.o.showtabline = value
  end
  vim.cmd.redrawtabline()
end

-- ========================
-- Actions
-- ========================
-- Never swap the buffer inside floats (terminal, fzf), quickfix, etc.
local function show(buf)
  if buf and fn.win_gettype() == "" and not vim.wo.winfixbuf then
    api.nvim_set_current_buf(buf)
  end
end

local function cycle(step)
  sync()
  if #order == 0 then
    return
  end
  local i = index_of(api.nvim_get_current_buf())
  if not i then
    show(order[step > 0 and 1 or #order])
    return
  end
  show(order[(i - 1 + step) % #order + 1])
end

-- Reorder the current buffer. Pinned and unpinned buffers don't mix.
local function move(step)
  sync()
  local i = index_of(api.nvim_get_current_buf())
  if not i then
    return
  end
  local j = i + step
  if order[j] and pinned[order[i]] == pinned[order[j]] then
    order[i], order[j] = order[j], order[i]
    refresh()
  end
end

-- 1..n picks by position, -1 picks the last buffer.
local function goto_index(n)
  sync()
  show(order[n < 0 and #order + n + 1 or n])
end

local function toggle_pin()
  sync()
  local buf = api.nvim_get_current_buf()
  if index_of(buf) then
    pinned[buf] = not pinned[buf] or nil
    refresh()
  end
end

-- Delete a buffer while keeping the window layout intact.
local function close(buf)
  local i = index_of(buf)
  local neighbor = i and (order[i + 1] or order[i - 1])

  return buffers.delete(buf, {
    alternate = neighbor,
    check_modified = true,
    silent_modified = true,
  })
end

local function close_many(filter)
  sync()
  local i = index_of(api.nvim_get_current_buf())
  if not i then
    return
  end

  local skipped = 0
  for j, buf in ipairs(vim.list_slice(order)) do
    if filter(j, i) and not pinned[buf] and not close(buf) then
      skipped = skipped + 1
    end
  end
  if skipped > 0 then
    vim.notify("Kept " .. skipped .. " buffer(s) with unsaved changes", vim.log.levels.WARN)
  end
  refresh()
end

-- Prefer the file's own first letter, otherwise the next free home-row key.
local function assign_letters()
  local used, result = {}, {}

  for _, buf in ipairs(order) do
    local first = fn.fnamemodify(api.nvim_buf_get_name(buf), ":t"):match "%a"
    first = first and first:lower()
    if first and not used[first] then
      result[buf], used[first] = first, true
    end
  end

  for _, buf in ipairs(order) do
    if not result[buf] then
      for letter in config.pick_letters:gmatch "." do
        if not used[letter] then
          result[buf], used[letter] = letter, true
          break
        end
      end
    end
  end

  return result
end

local function pick(action)
  sync()
  if #order == 0 then
    return
  end

  letters = assign_letters()
  vim.o.showtabline = 2
  vim.cmd.redrawtabline()

  local ok, char = pcall(fn.getcharstr)
  local target
  for buf, letter in pairs(letters) do
    if ok and letter == char then
      target = buf
    end
  end
  letters = nil

  if target then
    action(target)
  end
  refresh()
end

local function sort_by(key)
  sync()
  table.sort(order, function(a, b)
    local ka, kb = key(api.nvim_buf_get_name(a)), key(api.nvim_buf_get_name(b))
    if ka == kb then
      return a < b
    end
    return ka < kb
  end)
  refresh() -- sync() moves pinned buffers back to the front
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

command("BufferLineCycleNext", function()
  cycle(1)
end, "Next buffer in bufferline")

command("BufferLineCyclePrev", function()
  cycle(-1)
end, "Previous buffer in bufferline")

command("BufferLineMoveNext", function()
  move(1)
end, "Move buffer right")

command("BufferLineMovePrev", function()
  move(-1)
end, "Move buffer left")

command("BufferLineGoToBuffer", function(o)
  goto_index(tonumber(o.args) or 1)
end, "Go to buffer by position (-1 = last)", { nargs = 1 })

command("BufferLinePick", function()
  pick(show)
end, "Jump to a buffer by letter")

command("BufferLinePickClose", function()
  pick(function(buf)
    if not close(buf) then
      vim.notify("Buffer has unsaved changes", vim.log.levels.WARN)
    end
  end)
end, "Close a buffer by letter")

command("BufferLineTogglePin", toggle_pin, "Pin or unpin buffer")

command("BufferLineCloseOthers", function()
  close_many(function(j, i)
    return j ~= i
  end)
end, "Close all other unpinned buffers")

command("BufferLineCloseLeft", function()
  close_many(function(j, i)
    return j < i
  end)
end, "Close unpinned buffers to the left")

command("BufferLineCloseRight", function()
  close_many(function(j, i)
    return j > i
  end)
end, "Close unpinned buffers to the right")

command("BufferLineSortByName", function()
  sort_by(function(path)
    return fn.fnamemodify(path, ":t"):lower()
  end)
end, "Sort buffers by file name")

command("BufferLineSortByExtension", function()
  sort_by(function(path)
    return fn.fnamemodify(path, ":e"):lower()
  end)
end, "Sort buffers by extension")

command("BufferLineSortByDirectory", function()
  sort_by(function(path)
    return fn.fnamemodify(path, ":p:h")
  end)
end, "Sort buffers by directory")

-- ========================
-- Autocommands
-- ========================
local group = api.nvim_create_augroup("BufferLineCustom", { clear = true })

api.nvim_create_autocmd({ "BufAdd", "BufDelete", "BufEnter", "BufFilePost", "BufWritePost", "DiagnosticChanged", "TabEnter", "TabClosed", "VimResized" }, {
  group = group,
  callback = function()
    vim.schedule(refresh)
  end,
})

-- Neovim 0.13 replaced BufModifiedSet with OptionSet "modified".
local modified_event = fn.exists "##BufModifiedSet" == 1 and "BufModifiedSet" or "OptionSet"
api.nvim_create_autocmd(modified_event, {
  group = group,
  pattern = modified_event == "OptionSet" and "modified" or "*",
  callback = function()
    vim.schedule(refresh)
  end,
})

-- theme.lua sorts after this file, so wait for it before reading its colors.
-- Scheduled on ColorScheme too, so the theme's own handler runs first.
api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, {
  group = group,
  callback = function()
    vim.schedule(function()
      apply_highlights()
      refresh()
    end)
  end,
})

apply_highlights()
vim.o.tabline = "%!v:lua.buffer_line()"

if vim.v.vim_did_enter == 1 then
  refresh()
end

-- ========================
-- :Bdelete / :Bwipeout
-- ========================
local function delete_current(force)
  return buffers.delete_current({
    force = force,
    require_listed = true,
    check_modified = true,
    modified_message = "Buffer has unsaved changes. Use :Bdelete! to force.",
  })
end

local function wipeout_current(force)
  return buffers.delete_current({
    force = force,
    unload = true,
    require_listed = true,
    check_modified = true,
    modified_message = "Buffer has unsaved changes. Use :Bwipeout! to force.",
  })
end

local function delete_by_target(target, force)
  local buf = buffers.resolve_target(target)
  if buf == -1 or not api.nvim_buf_is_valid(buf) then
    vim.notify("Invalid buffer: " .. tostring(target), vim.log.levels.ERROR)
    return false
  end
  return buffers.delete(buf, { force = force })
end

api.nvim_create_user_command("Bdelete", function(opts)
  if opts.args ~= "" then
    delete_by_target(opts.args, opts.bang)
  else
    delete_current(opts.bang)
  end
end, {
  bang = true,
  nargs = "?",
  complete = "buffer",
  desc = "Delete buffer without closing windows",
})

api.nvim_create_user_command("Bwipeout", function(opts)
  wipeout_current(opts.bang)
end, {
  bang = true,
  desc = "Wipeout buffer without closing windows",
})
