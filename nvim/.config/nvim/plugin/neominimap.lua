-- neominimap.lua
-- A braille-dot minimap docked on the right edge of each window, in the spirit
-- of Isrothy/neominimap.nvim: syntax-coloured, with marks for diagnostics, git
-- hunks, search matches, buffer marks and merge conflicts, a viewport band, and
-- a focus mode where moving in the minimap moves the source cursor.
-- Keymaps live in lua/keymaps.lua (the focus-mode ones in a FileType autocmd).
if vim.g.loaded_neominimap_plugin then
  return
end
vim.g.loaded_neominimap_plugin = true

local api, fn, uv = vim.api, vim.fn, vim.uv
local bor = require("bit").bor

-- ========================
-- Configuration
-- ========================
local config = {
  auto_enable = false, -- show minimaps at startup (otherwise :NeominimapToggle)
  minimap_width = 20, -- braille cells; every cell is 2 dots wide
  x_multiplier = 4, -- source columns per dot column
  y_multiplier = 1, -- source lines per dot row (4 dot rows per cell row)
  max_lines = 20000, -- bigger buffers get no minimap
  min_win_width = 60, -- narrower windows get no minimap
  delay_ms = 200, -- debounce for text changes
  view_delay_ms = 30, -- debounce for cursor / scroll
  zindex = 10, -- below the treesitter-context, terminals and popups
  treesitter = true,
  diagnostics = true,
  git = true, -- needs gitsigns.nvim (get_hunks)
  search = true,
  marks = true,
  conflicts = true, -- needs plugin/git-conflict.lua
  exclude_filetypes = { "help", "aerial", "Trouble", "qf", "dashboard", "netrw", "yazi", "fzf" },
  signs = { diagnostic = "\u{25cf}", git = "\u{258e}", search = "\u{25aa}", conflict = "!" },
}

local SIGN_COLUMNS = 2 -- cells reserved for the sign column

-- ========================
-- State
-- ========================
local M = { config = config }
package.loaded["neominimap"] = M

local ns = api.nvim_create_namespace "neominimap"
local sign_ns = api.nvim_create_namespace "neominimap_signs"
local view_ns = api.nvim_create_namespace "neominimap_view"
local group = api.nvim_create_augroup("NeominimapCustom", { clear = true })

local enabled = config.auto_enable
local minimaps = {} -- [source win] = { src, win, buf, focused }
local mm_by_buf = {} -- [minimap buf] = minimap record
local data = {} -- [source buf] = { tick, width, rows, nrows, hl, nlines }
local jobs = {} -- [source buf] = generation counter of the running build
local timers = {} -- [key] = uv timer
local syncing = false

-- ========================
-- Highlights
-- ========================
local fallback_palette = {
  bg2 = "#322d46",
  bg3 = "#46435a",
  fg3 = "#a6aebb",
  gray = "#7e8293",
  red = "#ff9f1c",
  yellow = "#f5bc69",
  blue = "#4deeea",
  aqua = "#50ecc4",
  orange = "#ff9f1c",
  purple = "#d94f90",
  green = "#52eb9e",
}

local function apply_highlights()
  local palette = _G.__colorscheme_palette or fallback_palette
  local function color(key)
    return palette[key] or fallback_palette[key]
  end
  local function hl(name, def)
    def.default = true
    api.nvim_set_hl(0, name, def)
  end
  hl("NeominimapNormal", {})
  hl("NeominimapDot", { fg = color "gray" })
  hl("NeominimapViewport", { bg = color "bg2" })
  hl("NeominimapCursorLine", { bg = color "bg3" })
  hl("NeominimapError", { fg = color "red" })
  hl("NeominimapWarn", { fg = color "yellow" })
  hl("NeominimapInfo", { fg = color "blue" })
  hl("NeominimapHint", { fg = color "aqua" })
  hl("NeominimapGitAdd", { fg = color "green" })
  hl("NeominimapGitChange", { fg = color "orange" })
  hl("NeominimapGitDelete", { fg = color "red" })
  hl("NeominimapSearch", { fg = color "yellow" })
  hl("NeominimapMark", { fg = color "purple" })
  hl("NeominimapConflict", { fg = color "purple", bold = true })
end

-- ========================
-- Helpers
-- ========================
local function valid_win(win)
  return win ~= nil and api.nvim_win_is_valid(win)
end

local function notify(msg, level)
  vim.notify("neominimap: " .. msg, level or vim.log.levels.INFO)
end

local function debounce(key, ms, callback)
  local timer = timers[key]
  if not timer then
    timer = uv.new_timer()
    timers[key] = timer
  end
  timer:stop()
  timer:start(ms, 0, vim.schedule_wrap(callback))
end

local braille = {} -- bits -> character
for bits = 0, 255 do
  braille[bits] = fn.nr2char(0x2800 + bits)
end
local EMPTY_CELL_BYTES = #braille[0]

-- Braille dot bits: [dot row 0..3][dot column 0..1]
local DOT_BITS = { { 0x01, 0x08 }, { 0x02, 0x10 }, { 0x04, 0x20 }, { 0x40, 0x80 } }

local function width_cells()
  return config.minimap_width
end

local function lines_per_row()
  return 4 * config.y_multiplier
end

-- ========================
-- Eligibility
-- ========================
local function disabled_flag(win, buf)
  return vim.w[win].neominimap_disabled == true or vim.b[buf].neominimap_disabled == true or vim.t.neominimap_disabled == true
end

local function eligible(win)
  if not valid_win(win) or api.nvim_win_get_config(win).relative ~= "" then
    return false
  end
  local buf = api.nvim_win_get_buf(win)
  if vim.bo[buf].buftype ~= "" or vim.tbl_contains(config.exclude_filetypes, vim.bo[buf].filetype) then
    return false
  end
  if disabled_flag(win, buf) or api.nvim_buf_line_count(buf) > config.max_lines then
    return false
  end
  return api.nvim_win_get_width(win) >= config.min_win_width
end

-- ========================
-- Building the dot grid (sliced, never blocks)
-- ========================
-- spans[row] = list of { start_byte, end_byte, group } from the tree-sitter highlights query.
local function collect_spans(buf, from, to, spans)
  local highlighter = vim.treesitter.highlighter.active[buf]
  local parser = highlighter and highlighter.tree
  if not parser then
    return
  end
  pcall(function()
    parser:parse { from, to }
    parser:for_each_tree(function(tree, ltree)
      local lang = ltree:lang()
      local query = vim.treesitter.query.get(lang, "highlights")
      if not query then
        return
      end
      for id, node in query:iter_captures(tree:root(), buf, from, to) do
        local name = query.captures[id]
        if name and name:sub(1, 1) ~= "_" and name ~= "spell" and name ~= "nospell" then
          local sr, sc, er, ec = node:range()
          local group_name = "@" .. name .. "." .. lang
          for row = math.max(sr, from), math.min(er, to - 1) do
            local list = spans[row]
            if not list then
              list = {}
              spans[row] = list
            end
            list[#list + 1] = { row == sr and sc or 0, row == er and ec or math.huge, group_name }
          end
        end
      end
    end)
  end)
end

local function span_group(list, byte)
  if not list then
    return nil
  end
  for i = #list, 1, -1 do -- later captures win, like the highlighter
    local s = list[i]
    if byte >= s[1] and byte < s[2] then
      return s[3]
    end
  end
end

-- Runs in slices; `done(result)` is called once, unless a newer build started.
local function build(buf, done)
  jobs[buf] = (jobs[buf] or 0) + 1
  local my = jobs[buf]
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local tick = api.nvim_buf_get_changedtick(buf)
  local n = #lines
  local per_row = lines_per_row()
  local nrows = math.max(1, math.ceil(n / per_row))
  local xm, ym, cells = config.x_multiplier, config.y_multiplier, width_cells()
  local dots_wide = cells * 2
  local ts = vim.bo[buf].tabstop
  local use_ts = config.treesitter and vim.treesitter.highlighter.active[buf] ~= nil

  local grid = {} -- grid[mrow][cx] = bits
  local first = {} -- first[mrow][cx] = { line index, byte } of the first set dot (for colour)
  local rows_hl = {}
  local spans = {}
  local SLICE = 1500
  local pos = 1

  local function step()
    if jobs[buf] ~= my or not api.nvim_buf_is_valid(buf) then
      return
    end
    local stop = math.min(n, pos + SLICE - 1)
    if use_ts then
      spans = {}
      collect_spans(buf, pos - 1, stop, spans)
    end
    for i = pos, stop do
      local line = lines[i]
      if line ~= "" then
        local dot_row = math.floor((i - 1) / ym)
        local mrow = math.floor(dot_row / 4)
        local sub = dot_row % 4 + 1
        local g = grid[mrow]
        if not g then
          g = {}
          grid[mrow] = g
          first[mrow] = {}
        end
        local col, k, len = 0, 1, #line
        while k <= len do
          local c = line:byte(k)
          if c == 32 then
            col, k = col + 1, k + 1
          elseif c == 9 then
            col, k = col + ts - col % ts, k + 1
          else
            local x = math.floor(col / xm)
            if x >= dots_wide then
              break
            end
            local cx = math.floor(x / 2)
            g[cx] = bor(g[cx] or 0, DOT_BITS[sub][x % 2 + 1])
            if use_ts and not first[mrow][cx] then
              first[mrow][cx] = span_group(spans[i - 1], k - 1) or false
            end
            col = col + 1
            k = k + (c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4)
          end
        end
      end
    end
    pos = stop + 1
    if pos <= n then
      return vim.defer_fn(step, 1)
    end
    local out = {}
    for mrow = 0, nrows - 1 do
      local g = grid[mrow] or {}
      local parts = {}
      for cx = 0, cells - 1 do
        parts[cx + 1] = braille[g[cx] or 0]
      end
      out[mrow + 1] = table.concat(parts)
      if grid[mrow] then
        local row_hl = {}
        for cx, group_name in pairs(first[mrow]) do
          if group_name then
            row_hl[cx] = group_name
          end
        end
        if next(row_hl) then
          rows_hl[mrow] = row_hl
        end
      end
    end
    done { tick = tick, width = cells, rows = out, nrows = nrows, hl = rows_hl, nlines = n }
  end
  step()
end

-- ========================
-- Marks (signs)
-- ========================
local function sign_for_line(list, mrow, text, hl, priority)
  local cur = list[mrow]
  if not cur or cur.priority < priority then
    list[mrow] = { text = text, hl = hl, priority = priority }
  end
end

local function collect_signs(buf)
  local signs = {}
  local per_row = lines_per_row()
  local function row_of(lnum)
    return math.floor((lnum - 1) / per_row)
  end
  if config.diagnostics then
    local hls = { "NeominimapError", "NeominimapWarn", "NeominimapInfo", "NeominimapHint" }
    for _, d in ipairs(vim.diagnostic.get(buf)) do
      sign_for_line(signs, row_of(d.lnum + 1), config.signs.diagnostic, hls[d.severity] or hls[4], 100 - d.severity * 5)
    end
  end
  if config.conflicts then
    local gc = package.loaded["git-conflict"]
    for _, c in ipairs(gc and gc.conflicts(buf) or {}) do
      for lnum = c.start + 1, c.finish + 1 do
        sign_for_line(signs, row_of(lnum), config.signs.conflict, "NeominimapConflict", 70)
      end
    end
  end
  if config.search and vim.v.hlsearch == 1 then
    local pattern = fn.getreg "/"
    if pattern ~= "" then
      local ok, found = pcall(fn.matchbufline, buf, pattern, 1, "$", { submatches = false })
      for i, m in ipairs(ok and found or {}) do
        if i > 5000 then
          break
        end
        sign_for_line(signs, row_of(m.lnum), config.signs.search, "NeominimapSearch", 60)
      end
    end
  end
  if config.marks then
    for _, m in ipairs(fn.getmarklist(buf)) do
      local name = m.mark:sub(2, 2)
      if name:match "%l" then
        sign_for_line(signs, row_of(m.pos[2]), name, "NeominimapMark", 55)
      end
    end
  end
  if config.git then
    local gs = package.loaded.gitsigns
    local ok, hunks = pcall(function()
      return gs and gs.get_hunks and gs.get_hunks(buf)
    end)
    for _, h in ipairs(ok and hunks or {}) do
      local first_line = math.max(h.added.start, 1)
      local last_line = h.type == "delete" and first_line or h.added.start + math.max(h.added.count, 1) - 1
      local hl = h.type == "add" and "NeominimapGitAdd" or h.type == "delete" and "NeominimapGitDelete" or "NeominimapGitChange"
      for lnum = first_line, last_line do
        sign_for_line(signs, row_of(lnum), config.signs.git, hl, 50)
      end
    end
  end
  return signs
end

local function paint_signs(mm)
  api.nvim_buf_clear_namespace(mm.buf, sign_ns, 0, -1)
  local source_buf = api.nvim_win_get_buf(mm.src)
  local d = data[source_buf]
  if not d then
    return
  end
  for mrow, sign in pairs(collect_signs(source_buf)) do
    if mrow < d.nrows then
      pcall(api.nvim_buf_set_extmark, mm.buf, sign_ns, mrow, 0, {
        sign_text = sign.text,
        sign_hl_group = sign.hl,
        priority = sign.priority,
      })
    end
  end
end

-- ========================
-- Window layout, viewport, scrolling
-- ========================
local function geometry(src)
  local total = config.minimap_width + SIGN_COLUMNS
  return {
    relative = "win",
    win = src,
    anchor = "NE",
    row = 0,
    col = api.nvim_win_get_width(src),
    width = total,
    height = api.nvim_win_get_height(src),
    zindex = config.zindex,
    border = "none",
    style = "minimal",
  }
end

local function paint_view(mm)
  if not valid_win(mm.src) or not valid_win(mm.win) then
    return
  end
  local source_buf = api.nvim_win_get_buf(mm.src)
  local d = data[source_buf]
  api.nvim_buf_clear_namespace(mm.buf, view_ns, 0, -1)
  if not d then
    return
  end
  local per_row = lines_per_row()
  local info = fn.getwininfo(mm.src)[1]
  local top_row = math.floor((info.topline - 1) / per_row)
  local bot_row = math.min(d.nrows - 1, math.floor((info.botline - 1) / per_row))
  for row = top_row, bot_row do
    pcall(api.nvim_buf_set_extmark, mm.buf, view_ns, row, 0, { line_hl_group = "NeominimapViewport", priority = 10 })
  end
  local cursor = api.nvim_win_get_cursor(mm.src)[1]
  local cursor_row = math.min(d.nrows - 1, math.floor((cursor - 1) / per_row))
  pcall(api.nvim_buf_set_extmark, mm.buf, view_ns, cursor_row, 0, { line_hl_group = "NeominimapCursorLine", priority = 20 })

  -- Scroll the minimap so the part around the cursor is on screen, proportionally.
  local height = api.nvim_win_get_height(mm.win)
  if d.nrows > height and not mm.focused then
    local max_top = d.nrows - height
    local ratio = (cursor - 1) / math.max(1, d.nlines - 1)
    local top = math.floor(max_top * ratio + 0.5) + 1
    pcall(api.nvim_win_call, mm.win, function()
      fn.winrestview { topline = top, lnum = cursor_row + 1 }
    end)
  elseif not mm.focused then
    pcall(api.nvim_win_set_cursor, mm.win, { cursor_row + 1, 0 })
  end
end

local function paint(mm)
  if not valid_win(mm.src) or not valid_win(mm.win) then
    return
  end
  local source_buf = api.nvim_win_get_buf(mm.src)
  local d = data[source_buf]
  if d and mm.tick ~= d.tick then
    vim.bo[mm.buf].modifiable = true
    api.nvim_buf_set_lines(mm.buf, 0, -1, false, d.rows)
    vim.bo[mm.buf].modifiable = false
    mm.tick = d.tick
  end
  paint_signs(mm)
  paint_view(mm)
end

local function close_minimap(src)
  local mm = minimaps[src]
  if not mm then
    return
  end
  minimaps[src] = nil
  mm_by_buf[mm.buf] = nil
  if valid_win(mm.win) then
    pcall(api.nvim_win_close, mm.win, true)
  end
  if api.nvim_buf_is_valid(mm.buf) then
    pcall(api.nvim_buf_delete, mm.buf, { force = true })
  end
end

local function open_minimap(src)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile, vim.bo[buf].buflisted = "nofile", "wipe", false, false
  vim.bo[buf].modifiable = false
  local win = api.nvim_open_win(buf, false, vim.tbl_extend("force", geometry(src), { focusable = false }))
  local wo = vim.wo[win]
  wo.number, wo.relativenumber, wo.foldcolumn, wo.wrap, wo.list, wo.spell = false, false, "0", false, false, false
  wo.signcolumn, wo.cursorline, wo.winfixbuf, wo.statuscolumn = "yes:1", false, true, ""
  wo.scrolloff, wo.sidescrolloff = 0, 0
  wo.winhighlight = "Normal:NeominimapNormal,NormalFloat:NeominimapNormal,EndOfBuffer:NeominimapNormal,SignColumn:NeominimapNormal"
  vim.bo[buf].filetype = "neominimap"
  local mm = { src = src, win = win, buf = buf }
  minimaps[src] = mm
  mm_by_buf[buf] = mm
  return mm
end

local refresh_buffer -- forward declaration

-- Make the set of minimaps match the windows that should have one.
local function sync_windows()
  if syncing then
    return
  end
  syncing = true
  local wanted = {}
  if enabled then
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      if eligible(win) then
        wanted[win] = true
      end
    end
  end
  for src, mm in pairs(minimaps) do
    local on_this_tab = valid_win(src) and api.nvim_win_get_tabpage(src) == api.nvim_get_current_tabpage()
    if not wanted[src] and (on_this_tab or not valid_win(src)) then
      close_minimap(src)
    elseif not valid_win(mm.win) then
      close_minimap(src)
    end
  end
  for src in pairs(wanted) do
    local mm = minimaps[src] or open_minimap(src)
    pcall(api.nvim_win_set_config, mm.win, vim.tbl_extend("force", geometry(src), { focusable = mm.focused or false }))
    local source_buf = api.nvim_win_get_buf(src)
    local d = data[source_buf]
    if d and d.tick == api.nvim_buf_get_changedtick(source_buf) then
      paint(mm)
    else
      refresh_buffer(source_buf)
    end
  end
  syncing = false
end

-- Rebuild the dots of `buf`, then repaint every minimap that shows it.
refresh_buffer = function(buf)
  if not api.nvim_buf_is_valid(buf) then
    return
  end
  build(buf, function(result)
    data[buf] = result
    for _, mm in pairs(minimaps) do
      if valid_win(mm.src) and api.nvim_win_get_buf(mm.src) == buf then
        pcall(paint, mm)
      end
    end
  end)
end

-- ========================
-- Per-redraw colouring (ephemeral extmarks, visible rows only)
-- ========================
api.nvim_set_decoration_provider(ns, {
  on_win = function(_, _, buf)
    return mm_by_buf[buf] ~= nil
  end,
  on_line = function(_, win, buf, row)
    local mm = mm_by_buf[buf]
    local d = mm and valid_win(mm.src) and data[api.nvim_win_get_buf(mm.src)]
    if not d then
      return
    end
    pcall(api.nvim_buf_set_extmark, buf, ns, row, 0, { end_col = d.width * EMPTY_CELL_BYTES, hl_group = "NeominimapDot", ephemeral = true, priority = 100 })
    local row_hl = d.hl[row]
    if row_hl then
      for cx, group_name in pairs(row_hl) do
        pcall(api.nvim_buf_set_extmark, buf, ns, row, cx * EMPTY_CELL_BYTES, {
          end_col = (cx + 1) * EMPTY_CELL_BYTES,
          hl_group = group_name,
          ephemeral = true,
          priority = 110,
        })
      end
    end
  end,
})

-- ========================
-- Public API
-- ========================
function M.is_enabled()
  return enabled
end

function M.refresh()
  data = {}
  sync_windows()
end

function M.set_enabled(value)
  enabled = value
  sync_windows()
end

-- scope: "global" | "win" | "buf" | "tab"
local function set_scope(scope, value)
  if scope == "global" then
    return M.set_enabled(value)
  end
  local flag = value == false or nil -- true disables; nil clears the variable
  if scope == "win" then
    vim.w.neominimap_disabled = flag
  elseif scope == "buf" then
    vim.b.neominimap_disabled = flag
  elseif scope == "tab" then
    vim.t.neominimap_disabled = flag
  end
  if value and not enabled then
    enabled = true
  end
  sync_windows()
end

local function scope_enabled(scope)
  if scope == "global" then
    return enabled
  end
  local holder = ({ win = vim.w, buf = vim.b, tab = vim.t })[scope]
  return holder.neominimap_disabled ~= true
end

function M.set(scope, value)
  if value == nil then
    value = not scope_enabled(scope)
  end
  set_scope(scope, value)
end

function M.focus()
  local win = api.nvim_get_current_win()
  local mm = minimaps[win]
  if not mm then
    if not (enabled and eligible(win)) then
      return notify "no minimap for this window"
    end
    sync_windows()
    mm = minimaps[win]
    if not mm then
      return
    end
  end
  mm.focused = true
  api.nvim_win_set_config(mm.win, { focusable = true })
  api.nvim_set_current_win(mm.win)
  local per_row = lines_per_row()
  local row = math.floor((api.nvim_win_get_cursor(mm.src)[1] - 1) / per_row) + 1
  pcall(api.nvim_win_set_cursor, mm.win, { math.min(row, api.nvim_buf_line_count(mm.buf)), 0 })
end

function M.unfocus(keep_in_minimap)
  local cur = api.nvim_get_current_win()
  for src, mm in pairs(minimaps) do
    if mm.focused and (cur == mm.win or cur == src) then
      mm.focused = false
      if valid_win(mm.win) then
        pcall(api.nvim_win_set_config, mm.win, { focusable = false })
      end
      if not keep_in_minimap and valid_win(src) and cur == mm.win then
        api.nvim_set_current_win(src)
      end
      paint_view(mm)
    end
  end
end

function M.toggle_focus()
  if mm_by_buf[api.nvim_get_current_buf()] then
    M.unfocus()
  else
    M.focus()
  end
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

local subcommands = {
  on = function()
    M.set("global", true)
  end,
  off = function()
    M.set("global", false)
  end,
  toggle = function()
    M.set("global", not enabled)
  end,
  refresh = function()
    M.refresh()
  end,
  winOn = function()
    M.set("win", true)
  end,
  winOff = function()
    M.set("win", false)
  end,
  winToggle = function()
    M.set "win"
  end,
  bufOn = function()
    M.set("buf", true)
  end,
  bufOff = function()
    M.set("buf", false)
  end,
  bufToggle = function()
    M.set "buf"
  end,
  tabOn = function()
    M.set("tab", true)
  end,
  tabOff = function()
    M.set("tab", false)
  end,
  tabToggle = function()
    M.set "tab"
  end,
  focus = function()
    M.focus()
  end,
  unfocus = function()
    M.unfocus()
  end,
  toggleFocus = function()
    M.toggle_focus()
  end,
}
local subcommand_names = vim.tbl_keys(subcommands)
table.sort(subcommand_names)

command(
  "Neominimap",
  function(o)
    local run = subcommands[o.args]
    if not run then
      return notify("unknown subcommand: " .. o.args, vim.log.levels.ERROR)
    end
    run()
  end,
  "Neominimap: on|off|toggle|refresh|win*|buf*|tab*|focus|unfocus|toggleFocus",
  {
    nargs = 1,
    complete = function(arglead)
      return vim.tbl_filter(function(name)
        return vim.startswith(name, arglead)
      end, subcommand_names)
    end,
  }
)

command("NeominimapToggle", subcommands.toggle, "Toggle minimaps in every window")
command("NeominimapRefresh", subcommands.refresh, "Rebuild every minimap")
command("NeominimapFocus", subcommands.toggleFocus, "Move into the minimap (and back out)")

-- ========================
-- Autocommands
-- ========================
api.nvim_create_autocmd({ "WinNew", "WinClosed", "WinEnter", "BufWinEnter", "TabEnter", "WinResized", "VimResized", "OptionSet" }, {
  group = group,
  callback = function(ev)
    if ev.event == "OptionSet" and ev.match ~= "tabstop" and ev.match ~= "filetype" then
      return
    end
    if ev.event == "WinClosed" then
      local closing = tonumber(ev.match)
      if closing and minimaps[closing] then
        close_minimap(closing)
      end
    end
    debounce("sync", 20, sync_windows)
  end,
})

api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
  group = group,
  callback = function(ev)
    if enabled and not mm_by_buf[ev.buf] then
      debounce("text" .. ev.buf, config.delay_ms, function()
        if api.nvim_buf_is_valid(ev.buf) then
          refresh_buffer(ev.buf)
        end
      end)
    end
  end,
})

api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "WinScrolled" }, {
  group = group,
  callback = function(ev)
    if not enabled then
      return
    end
    local win = api.nvim_get_current_win()
    local mm = mm_by_buf[ev.buf]
    if mm and mm.focused and mm.win == win then
      -- Focus mode: the minimap cursor drives the source cursor.
      local d = data[api.nvim_win_get_buf(mm.src)]
      if d and valid_win(mm.src) then
        local row = api.nvim_win_get_cursor(mm.win)[1] - 1
        local lnum = math.min(d.nlines, row * lines_per_row() + 1)
        pcall(api.nvim_win_set_cursor, mm.src, { lnum, 0 })
        pcall(api.nvim_win_call, mm.src, function()
          vim.cmd "normal! zz"
        end)
        paint_view(mm)
      end
      return
    end
    for _, m in pairs(minimaps) do
      if m.src == win or ev.event == "WinScrolled" then
        debounce("view" .. m.src, config.view_delay_ms, function()
          if minimaps[m.src] == m then
            paint_view(m)
          end
        end)
      end
    end
  end,
})

api.nvim_create_autocmd({ "DiagnosticChanged", "CmdlineLeave" }, {
  group = group,
  callback = function()
    if not enabled then
      return
    end
    debounce("signs", 100, function()
      for _, mm in pairs(minimaps) do
        if valid_win(mm.win) then
          paint_signs(mm)
        end
      end
    end)
  end,
})

api.nvim_create_autocmd("User", {
  group = group,
  pattern = { "GitSignsUpdate", "GitConflictDetected", "GitConflictResolved" },
  callback = function()
    if enabled then
      debounce("signs", 100, function()
        for _, mm in pairs(minimaps) do
          if valid_win(mm.win) then
            paint_signs(mm)
          end
        end
      end)
    end
  end,
})

api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
  group = group,
  callback = function(ev)
    data[ev.buf], jobs[ev.buf] = nil, nil
    local timer = timers["text" .. ev.buf]
    if timer then
      timer:stop()
      timer:close()
      timers["text" .. ev.buf] = nil
    end
  end,
})

api.nvim_create_autocmd("WinLeave", {
  group = group,
  callback = function()
    local mm = mm_by_buf[api.nvim_get_current_buf()]
    if mm and mm.focused then
      M.unfocus(true)
    end
  end,
})

-- theme.lua sorts after this file, so wait for it before reading the palette.
api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, {
  group = group,
  callback = function(ev)
    vim.schedule(apply_highlights)
    if ev.event == "VimEnter" and enabled then
      vim.schedule(sync_windows)
    end
  end,
})

apply_highlights()
