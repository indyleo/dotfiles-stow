-- neoscroll.lua
-- Smooth scrolling for <C-d> <C-u> <C-f> <C-b> <C-e> <C-y> zt zz zb, in the spirit of
-- karb94/neoscroll.nvim. Driven by :NeoScroll from lua/keymaps.lua; falls back to the
-- native commands while recording or executing a macro and in the command-line window.
if vim.g.loaded_neoscroll_plugin then
  return
end
vim.g.loaded_neoscroll_plugin = true

local api, fn, uv = vim.api, vim.fn, vim.uv or vim.loop

-- ========================
-- Configuration
-- ========================
local config = {
  enabled = true,
  easing = "linear", -- linear quadratic cubic quartic quintic circular sine
  duration_multiplier = 1.0, -- scales every duration below
  hide_cursor = true, -- blend the cursor away while the window moves
  stop_eof = true, -- <C-d> <C-f> stop when the last line is visible (the cursor still goes on)
  cursor_scrolls_alone = true, -- the cursor keeps moving once the window cannot scroll further
  frame_ms = 10,
  max_queue = 2, -- while a key is held, never queue more than this many requests ahead
  durations = { ctrl_d = 250, ctrl_u = 250, ctrl_f = 450, ctrl_b = 450, line = 100, z = 250 },
}

-- ========================
-- State
-- ========================
local M = {}
package.loaded["neoscroll"] = M

local group = api.nvim_create_augroup("NeoScrollCustom", { clear = true })
local timer = uv.new_timer()
local anim = nil -- { win, dir, total, done, t0, duration, ease, move_cursor, stop_eof, cursor_alone }
local saved_guicursor = nil

local KEYS = { ctrl_d = "\4", ctrl_u = "\21", ctrl_f = "\6", ctrl_b = "\2", line_down = "\5", line_up = "\25", zt = "zt", zz = "zz", zb = "zb" }
local ACTIONS = vim.tbl_keys(KEYS)
table.sort(ACTIONS)

-- ========================
-- Highlights
-- ========================
local function apply_highlights()
  api.nvim_set_hl(0, "NeoScrollHiddenCursor", { reverse = true, blend = 100 })
end

-- ========================
-- Easing
-- ========================
-- Position as a function of time: both run from 0 to 1.
local function ease_in_out(power)
  return function(x)
    if x < 0.5 then
      return 2 ^ (power - 1) * x ^ power
    end
    return 1 - (-2 * x + 2) ^ power / 2
  end
end

local easings = {
  linear = function(x)
    return x
  end,
  quadratic = ease_in_out(2),
  cubic = ease_in_out(3),
  quartic = ease_in_out(4),
  quintic = ease_in_out(5),
  circular = function(x)
    if x < 0.5 then
      return (1 - math.sqrt(1 - (2 * x) ^ 2)) / 2
    end
    return (math.sqrt(1 - (-2 * x + 2) ^ 2) + 1) / 2
  end,
  sine = function(x)
    return -(math.cos(math.pi * x) - 1) / 2
  end,
}

-- ========================
-- Cursor
-- ========================
local function hide_cursor()
  if config.hide_cursor and not saved_guicursor then
    saved_guicursor = vim.o.guicursor
    vim.o.guicursor = "a:NeoScrollHiddenCursor"
  end
end

local function show_cursor()
  if saved_guicursor then
    vim.o.guicursor = saved_guicursor
    saved_guicursor = nil
  end
end

-- ========================
-- Stepping
-- ========================
local function can_scroll(down, stop_eof)
  if down then
    return not stop_eof or fn.line "w$" < fn.line "$"
  end
  local view = fn.winsaveview()
  return view.topline > 1 or (view.skipcol or 0) > 0
end

-- Move the window (and the cursor with it) by one screen line. Returns false when nothing moved.
local function step(a)
  local down = a.dir > 0
  local wrap = vim.wo.wrap
  local before = { fn.line ".", fn.line "w0", fn.winsaveview().skipcol or 0 }
  local scrolls = can_scroll(down, a.stop_eof)
  if scrolls then
    vim.cmd("normal! " .. (down and "\5" or "\25"))
  end
  if a.move_cursor and (scrolls or a.cursor_alone) then
    local now = fn.line "."
    -- <C-e> / <C-y> drag the cursor along when it hits the scrolloff margin; only top up the difference.
    local dragged = scrolls and ((down and now > before[1]) or (not down and now < before[1]))
    if not dragged then
      vim.cmd("normal! " .. (wrap and "g" or "") .. (down and "j" or "k"))
    end
  end
  return before[1] ~= fn.line "." or before[2] ~= fn.line "w0" or before[3] ~= (fn.winsaveview().skipcol or 0)
end

local function stop()
  timer:stop()
  anim = nil
  show_cursor()
end

local function editable_mode()
  return api.nvim_get_mode().mode:match "^[nvV\22]$" ~= nil
end

local function frame()
  local a = anim
  if not a then
    return
  end
  if api.nvim_get_current_win() ~= a.win or not editable_mode() then
    return stop()
  end
  local progress = math.min(1, (uv.hrtime() - a.t0) / 1e6 / a.duration)
  local target = progress >= 1 and a.total or math.floor(a.total * a.ease(progress) + 0.5)
  local stuck = false
  local ok = pcall(function()
    while a.done < target do
      if not step(a) then
        stuck = true
        break
      end
      a.done = a.done + 1
    end
  end)
  if not ok or stuck or a.done >= a.total then
    stop()
  end
end

-- ========================
-- Scrolling
-- ========================
--- Scroll the current window by `lines` screen lines (negative = up) over `opts.duration` ms.
---@param lines integer
---@param opts { duration: integer?, easing: string?, move_cursor: boolean?, stop_eof: boolean?, queue_unit: integer? }?
function M.scroll(lines, opts)
  opts = opts or {}
  lines = math.floor(lines)
  if lines == 0 then
    return
  end
  local dir = lines > 0 and 1 or -1
  local duration = math.max(1, (opts.duration or config.durations.line) * config.duration_multiplier)
  local move_cursor = opts.move_cursor ~= false
  local stop_eof = opts.stop_eof
  if stop_eof == nil then
    stop_eof = config.stop_eof
  end
  local win = api.nvim_get_current_win()

  if anim then
    if anim.win ~= win or anim.dir ~= dir then
      return stop() -- scrolling the other way cancels what is left
    end
    -- Same direction (a held key): queue more, at the speed of one request, bounded.
    local left = math.min(anim.total - anim.done + math.abs(lines), (opts.queue_unit or math.abs(lines)) * config.max_queue)
    anim.total, anim.done, anim.t0 = left, 0, uv.hrtime()
    anim.duration = duration * left / math.abs(lines)
    anim.ease = easings.linear
    return
  end

  local a = {
    win = win,
    dir = dir,
    total = math.abs(lines),
    done = 0,
    t0 = uv.hrtime(),
    duration = duration,
    ease = easings[opts.easing or config.easing] or easings.linear,
    move_cursor = move_cursor,
    stop_eof = stop_eof,
    cursor_alone = config.cursor_scrolls_alone,
  }
  if a.total == 1 then -- nothing to animate
    pcall(step, a)
    return
  end
  anim = a
  hide_cursor()
  timer:start(0, config.frame_ms, vim.schedule_wrap(frame))
end

local function half_page()
  local lines = vim.wo.scroll
  return lines > 0 and lines or math.max(1, math.floor(api.nvim_win_get_height(0) / 2))
end

local function z_scroll(kind, count)
  local height = api.nvim_win_get_height(0)
  if count > 0 then
    pcall(api.nvim_win_set_cursor, 0, { math.min(count, fn.line "$"), api.nvim_win_get_cursor(0)[2] })
  end
  local so = vim.wo.scrolloff >= 0 and vim.wo.scrolloff or vim.o.scrolloff
  so = math.min(so, math.floor((height - 1) / 2))
  local wanted = ({ zt = so, zz = math.floor((height - 1) / 2), zb = height - 1 - so })[kind]
  local delta = (fn.winline() - 1) - wanted
  if delta == 0 then
    return
  end
  local duration = math.max(40, config.durations.z * math.min(1, math.abs(delta) / math.max(1, height / 2)))
  M.scroll(delta, { duration = duration, move_cursor = false, stop_eof = false })
end

local function native(action, count)
  vim.cmd("normal! " .. (count > 0 and count or "") .. KEYS[action])
end

--- Run one of the scroll actions as if its key had been typed with `count`.
---@param action string
---@param count integer?
function M.run(action, count)
  count = count or 0
  if not KEYS[action] then
    return vim.notify("neoscroll: unknown action " .. tostring(action), vim.log.levels.ERROR)
  end
  if not config.enabled or fn.reg_executing() ~= "" or fn.reg_recording() ~= "" or fn.getcmdwintype() ~= "" then
    return native(action, count)
  end
  local height = api.nvim_win_get_height(0)
  local durations = config.durations
  if action == "ctrl_d" or action == "ctrl_u" then
    if count > 0 then
      vim.wo.scroll = count -- like Vim, a count sets 'scroll'
    end
    local lines = half_page()
    local factor = lines / math.max(1, math.floor(height / 2))
    local base = durations[action] * math.min(factor, 2)
    M.scroll(action == "ctrl_d" and lines or -lines, { duration = base, queue_unit = lines })
  elseif action == "ctrl_f" or action == "ctrl_b" then
    local pages = math.max(1, count)
    local page = math.max(1, height - 2)
    M.scroll((action == "ctrl_f" and 1 or -1) * pages * page, { duration = durations[action] * math.min(pages, 2), queue_unit = page })
  elseif action == "line_down" or action == "line_up" then
    local lines = math.max(1, count)
    M.scroll(action == "line_down" and lines or -lines, { duration = durations.line, move_cursor = false, stop_eof = false })
  else
    z_scroll(action, count)
  end
end

function M.cancel()
  stop()
end

function M.set_enabled(value)
  config.enabled = value
  if not value then
    stop()
  end
end

M.config = config

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

command(
  "NeoScroll",
  function(o)
    local action, count = o.fargs[1], tonumber(o.fargs[2]) or 0
    pcall(M.run, action, count)
  end,
  "Smooth-scroll: NeoScroll {ctrl_d|ctrl_u|ctrl_f|ctrl_b|line_down|line_up|zt|zz|zb} [count]",
  {
    nargs = "+",
    complete = function(lead, line)
      if #vim.split(line, "%s+") > 2 then
        return {}
      end
      return vim.tbl_filter(function(name)
        return name:sub(1, #lead) == lead
      end, ACTIONS)
    end,
  }
)

command("NeoScrollToggle", function()
  M.set_enabled(not config.enabled)
  vim.notify("neoscroll: " .. (config.enabled and "enabled" or "disabled"))
end, "Toggle smooth scrolling")

command("NeoScrollCancel", stop, "Stop the running scroll animation")

-- ========================
-- Autocommands
-- ========================
api.nvim_create_autocmd("WinClosed", {
  group = group,
  callback = function(ev)
    if anim and tostring(anim.win) == ev.match then
      stop()
    end
  end,
})

api.nvim_create_autocmd({ "VimLeavePre", "FocusLost" }, {
  group = group,
  callback = stop,
})

-- theme.lua sorts after this file, so apply again once it has run.
api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, {
  group = group,
  callback = function()
    vim.schedule(apply_highlights)
  end,
})

apply_highlights()
