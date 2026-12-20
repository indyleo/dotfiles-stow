-- tile.lua
if vim.g.loaded_tile_plugin then
  return
end

vim.g.loaded_tile_plugin = true

local api = vim.api

------------------------------------------------------------
-- Public config
------------------------------------------------------------

local M = {}

M.config = {
  master_percent = 55,
  max_stack = 12,
  min_stack_height = 2,
}

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", {
    master_percent = 55,
    max_stack = 12,
    min_stack_height = 2,
  }, opts or {})
end

------------------------------------------------------------
-- State
------------------------------------------------------------

local tile_state = {}

local function valid_win(win)
  return win ~= nil and api.nvim_win_is_valid(win)
end

local function get_state(tab)
  if not tile_state[tab] then
    tile_state[tab] = {
      master = nil,
      stack = {},
    }
  end

  return tile_state[tab]
end

local function clean_state(tab)
  local state = get_state(tab)

  if state.master and not valid_win(state.master) then
    state.master = nil
  end

  local stack = {}

  for _, win in ipairs(state.stack) do
    if valid_win(win) then
      stack[#stack + 1] = win
    end
  end

  state.stack = stack

  return state
end

------------------------------------------------------------
-- Find stack windows by their actual position
------------------------------------------------------------

local function sort_stack(state)
  local stack = {}

  for _, win in ipairs(state.stack) do
    if valid_win(win) then
      stack[#stack + 1] = win
    end
  end

  table.sort(stack, function(a, b)
    local ap = api.nvim_win_get_position(a)
    local bp = api.nvim_win_get_position(b)

    if ap[1] ~= bp[1] then
      return ap[1] < bp[1]
    end

    return ap[2] < bp[2]
  end)

  state.stack = stack

  return stack
end

local function bottom_stack(state)
  local stack = sort_stack(state)

  return stack[#stack]
end

------------------------------------------------------------
-- Set master width
------------------------------------------------------------

local function set_master_width(state)
  if not valid_win(state.master) then
    return
  end

  if #state.stack == 0 then
    return
  end

  local stack_win = state.stack[1]

  if not valid_win(stack_win) then
    return
  end

  ----------------------------------------------------------
  -- The master and stack are siblings.
  --
  -- Their widths give us the actual usable width.
  ----------------------------------------------------------

  local master_width = api.nvim_win_get_width(state.master)
  local stack_width = api.nvim_win_get_width(stack_win)

  local total = master_width + stack_width + 1

  if total <= 0 then
    return
  end

  local desired = math.floor(total * M.config.master_percent / 100)

  ----------------------------------------------------------
  -- Keep enough room for the stack.
  ----------------------------------------------------------

  local max_master = total - 21

  desired = math.max(20, desired)
  desired = math.min(desired, max_master)

  pcall(api.nvim_win_set_width, state.master, desired)
end

------------------------------------------------------------
-- Equalize only the stack
------------------------------------------------------------

local function equalize_stack(state)
  local stack = sort_stack(state)

  local count = #stack

  if count == 0 then
    return
  end

  if count == 1 then
    set_master_width(state)
    return
  end

  local first = stack[1]

  local total_height = api.nvim_win_get_height(first)

  if total_height <= 0 then
    return
  end

  ----------------------------------------------------------
  -- Find the usable height from all panes.
  ----------------------------------------------------------

  local sum = 0

  for _, win in ipairs(stack) do
    if valid_win(win) then
      sum = sum + api.nvim_win_get_height(win)
    end
  end

  if sum <= 0 then
    return
  end

  local base = math.floor(sum / count)
  local extra = sum % count

  if base < M.config.min_stack_height then
    return
  end

  for i = 1, count - 1 do
    local height = base

    if i <= extra then
      height = height + 1
    end

    pcall(api.nvim_win_set_height, stack[i], math.max(M.config.min_stack_height, height))
  end

  set_master_width(state)
end

------------------------------------------------------------
-- Create the first master/stack layout
------------------------------------------------------------

local function create_first_tile()
  local tab = api.nvim_get_current_tabpage()
  local state = get_state(tab)

  ----------------------------------------------------------
  -- The current window IS the master.
  ----------------------------------------------------------

  local master = api.nvim_get_current_win()

  if not valid_win(master) then
    return
  end

  state.master = master
  state.stack = {}

  ----------------------------------------------------------
  -- Save the current buffer.
  ----------------------------------------------------------

  local buf = api.nvim_win_get_buf(master)

  api.nvim_set_current_win(master)

  vim.cmd "rightbelow vsplit"

  local stack_win = api.nvim_get_current_win()

  ----------------------------------------------------------
  -- Explicitly give the stack the SAME BUFFER.
  ----------------------------------------------------------

  api.nvim_win_set_buf(stack_win, buf)

  ----------------------------------------------------------
  -- Register it.
  ----------------------------------------------------------

  state.stack = {
    stack_win,
  }

  ----------------------------------------------------------
  -- Master should be wider.
  ----------------------------------------------------------

  set_master_width(state)

  ----------------------------------------------------------
  -- Leave focus on master.
  ----------------------------------------------------------

  api.nvim_set_current_win(master)
end

------------------------------------------------------------
-- Create another stack pane
------------------------------------------------------------

local function create_stack_tile()
  local tab = api.nvim_get_current_tabpage()
  local state = get_state(tab)

  local stack = sort_stack(state)

  if #stack == 0 then
    create_first_tile()
    return
  end

  if #stack >= M.config.max_stack then
    vim.notify("Tile: maximum stack size reached (" .. M.config.max_stack .. ")", vim.log.levels.WARN)
    return
  end

  ----------------------------------------------------------
  -- The bottom-most stack pane is our anchor.
  ----------------------------------------------------------

  local anchor = stack[#stack]

  if not valid_win(anchor) then
    return
  end

  local buf = api.nvim_win_get_buf(anchor)

  api.nvim_set_current_win(anchor)

  vim.cmd "belowright split"

  local new_win = api.nvim_get_current_win()

  ----------------------------------------------------------
  -- Explicitly copy the buffer.
  ----------------------------------------------------------

  api.nvim_win_set_buf(new_win, buf)

  ----------------------------------------------------------
  -- Register.
  ----------------------------------------------------------

  state.stack[#state.stack + 1] = new_win

  ----------------------------------------------------------
  -- Restore geometry.
  ----------------------------------------------------------

  equalize_stack(state)

  ----------------------------------------------------------
  -- Focus the new pane.
  ----------------------------------------------------------

  api.nvim_set_current_win(new_win)
end

------------------------------------------------------------
-- TileSpawn
------------------------------------------------------------

local function spawn_tile()
  local tab = api.nvim_get_current_tabpage()
  local state = clean_state(tab)

  ----------------------------------------------------------
  -- First-ever TileSpawn.
  ----------------------------------------------------------

  if not valid_win(state.master) then
    create_first_tile()
    return
  end

  ----------------------------------------------------------
  -- Master exists but no stack.
  ----------------------------------------------------------

  if #state.stack == 0 then
    create_first_tile()
    return
  end

  ----------------------------------------------------------
  -- Add another stack pane.
  ----------------------------------------------------------

  create_stack_tile()
end

------------------------------------------------------------
-- Swap master / stack
--
-- Neovim does not expose a native "swap two windows" primitive.
-- This swaps the buffers and views between the master window and
-- the focused stack window. Window IDs and tile state are
-- unchanged, so state.master / state.stack remain valid; the
-- layout geometry stays exactly as it was.
------------------------------------------------------------

local function swap_master_stack()
  local tab = api.nvim_get_current_tabpage()
  local state = clean_state(tab)

  if not valid_win(state.master) then
    return
  end

  local stack = sort_stack(state)

  if #stack == 0 then
    return
  end

  local current = api.nvim_get_current_win()
  local target = nil

  ----------------------------------------------------------
  -- Master -> stack 1.
  ----------------------------------------------------------

  if current == state.master then
    target = stack[1]
  else
    --------------------------------------------------------
    -- Stack pane -> that same stack pane.
    --------------------------------------------------------

    for _, win in ipairs(stack) do
      if win == current then
        target = win
        break
      end
    end
  end

  if not valid_win(target) then
    return
  end

  ----------------------------------------------------------
  -- Save buffers.
  ----------------------------------------------------------

  local master_buf = api.nvim_win_get_buf(state.master)
  local target_buf = api.nvim_win_get_buf(target)

  ----------------------------------------------------------
  -- Save views.
  ----------------------------------------------------------

  local master_view
  local target_view

  api.nvim_win_call(state.master, function()
    master_view = vim.fn.winsaveview()
  end)

  api.nvim_win_call(target, function()
    target_view = vim.fn.winsaveview()
  end)

  ----------------------------------------------------------
  -- Swap buffers.
  ----------------------------------------------------------

  api.nvim_win_set_buf(state.master, target_buf)
  api.nvim_win_set_buf(target, master_buf)

  ----------------------------------------------------------
  -- Restore views.
  ----------------------------------------------------------

  if target_view then
    api.nvim_win_call(state.master, function()
      vim.fn.winrestview(target_view)
    end)
  end

  if master_view then
    api.nvim_win_call(target, function()
      vim.fn.winrestview(master_view)
    end)
  end

  ----------------------------------------------------------
  -- Keep focus on the swapped stack pane.
  ----------------------------------------------------------

  api.nvim_set_current_win(target)
end

------------------------------------------------------------
-- TileFocus
------------------------------------------------------------

local function focus_tile()
  local tab = api.nvim_get_current_tabpage()
  local state = clean_state(tab)

  if not valid_win(state.master) then
    return
  end

  local current = api.nvim_get_current_win()

  ----------------------------------------------------------
  -- Master -> first stack.
  ----------------------------------------------------------

  if current == state.master then
    local stack = sort_stack(state)

    if valid_win(stack[1]) then
      api.nvim_set_current_win(stack[1])
    end

    return
  end

  ----------------------------------------------------------
  -- Anything else -> master.
  ----------------------------------------------------------

  api.nvim_set_current_win(state.master)
end

------------------------------------------------------------
-- Equalize command
------------------------------------------------------------

local function equalize_tile()
  local tab = api.nvim_get_current_tabpage()
  local state = clean_state(tab)

  equalize_stack(state)
end

------------------------------------------------------------
-- Automatic cleanup
------------------------------------------------------------

local function rebalance_all()
  for tab, state in pairs(tile_state) do
    if not api.nvim_tabpage_is_valid(tab) then
      tile_state[tab] = nil
      goto continue
    end

    --------------------------------------------------------
    -- Live non-floating windows in this tab.
    --------------------------------------------------------

    local live = {}

    for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
      if valid_win(win) and api.nvim_win_get_config(win).relative == "" then
        live[win] = true
      end
    end

    --------------------------------------------------------
    -- Master closed: promote the first surviving stack
    -- window; otherwise drop the tab state.
    --------------------------------------------------------

    if state.master and not live[state.master] then
      local promoted = nil

      for _, win in ipairs(sort_stack(state)) do
        if live[win] then
          promoted = win
          break
        end
      end

      if promoted then
        state.master = promoted
      else
        tile_state[tab] = nil
        goto continue
      end
    end

    --------------------------------------------------------
    -- Remove closed stack windows. Never keep master in stack.
    --------------------------------------------------------

    local stack = {}

    for _, win in ipairs(state.stack) do
      if live[win] and win ~= state.master then
        stack[#stack + 1] = win
      end
    end

    state.stack = stack

    --------------------------------------------------------
    -- Rebalance. With zero stack panes, master just keeps the
    -- full area; nothing to equalize.
    --------------------------------------------------------

    if valid_win(state.master) and #state.stack > 0 then
      equalize_stack(state)
    end

    ::continue::
  end
end

------------------------------------------------------------
-- Autocommands
------------------------------------------------------------

local augroup = api.nvim_create_augroup("TileAutoRebalance", { clear = true })

api.nvim_create_autocmd("WinClosed", {
  group = augroup,

  callback = function()
    vim.schedule(function()
      rebalance_all()
    end)
  end,
})

api.nvim_create_autocmd("VimResized", {
  group = augroup,

  callback = function()
    vim.schedule(function()
      rebalance_all()
    end)
  end,
})

------------------------------------------------------------
-- Window picker
--
-- Like nvim-window-picker: every candidate window gets a lettered
-- label, press a letter to choose it. Letters run left to right,
-- then top to bottom, so the master window is always first.
------------------------------------------------------------

local PICK_CHARS = "asdfjklghqwertyuiopzxcvbnm"

local PICK_IGNORE_FILETYPES = {
  notify = true,
  noice = true,
  fzf = true,
  ["fzf-lua"] = true,
  TelescopePrompt = true,
}

local function apply_pick_highlights()
  local c = _G.__colorscheme_palette or {}
  local dark = c.bg0 or "#0a0612"
  local yellow = c.yellow or "#f5bc69"
  local purple = c.purple or "#d94f90"

  api.nvim_set_hl(0, "TilePickLabel", { fg = dark, bg = yellow, bold = true })
  api.nvim_set_hl(0, "TilePickBorder", { fg = yellow })
  api.nvim_set_hl(0, "TilePickMasterLabel", { fg = dark, bg = purple, bold = true })
  api.nvim_set_hl(0, "TilePickMasterBorder", { fg = purple })
end

----------------------------------------------------------
-- Windows that can be picked, in label order.
----------------------------------------------------------

local function pick_candidates(filter, exclude)
  local wins = {}

  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    local buf = api.nvim_win_get_buf(win)

    local floating = api.nvim_win_get_config(win).relative ~= ""
    local ignored = PICK_IGNORE_FILETYPES[vim.bo[buf].filetype]

    if win ~= exclude and not floating and not ignored and (not filter or filter(win)) then
      wins[#wins + 1] = win
    end
  end

  table.sort(wins, function(a, b)
    local ap = api.nvim_win_get_position(a)
    local bp = api.nvim_win_get_position(b)

    if ap[2] ~= bp[2] then
      return ap[2] < bp[2]
    end

    return ap[1] < bp[1]
  end)

  return wins
end

----------------------------------------------------------
-- A small centered label floating over a window.
----------------------------------------------------------

local function open_label(win, char, is_master)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  api.nvim_buf_set_lines(buf, 0, -1, false, { "  " .. char:upper() .. "  " })

  local width = api.nvim_win_get_width(win)
  local height = api.nvim_win_get_height(win)

  -- Tiny windows get a borderless label so it still fits.
  local bordered = height >= 5 and width >= 9
  local box_width = bordered and 7 or 5
  local box_height = bordered and 3 or 1

  local label = api.nvim_open_win(buf, false, {
    relative = "win",
    win = win,
    row = math.max(0, math.floor((height - box_height) / 2)),
    col = math.max(0, math.floor((width - box_width) / 2)),
    width = 5,
    height = 1,
    style = "minimal",
    border = bordered and "rounded" or "none",
    focusable = false,
    zindex = 250,
    noautocmd = true,
  })

  local fill = is_master and "TilePickMasterLabel" or "TilePickLabel"
  local border = is_master and "TilePickMasterBorder" or "TilePickBorder"
  vim.wo[label].winhighlight = "NormalFloat:" .. fill .. ",FloatBorder:" .. border

  return label
end

----------------------------------------------------------
-- Ask for a window. Returns nil if cancelled.
--
-- opts.filter       function(win) -> boolean
-- opts.autoselect   false to always ask, even with one choice
-- opts.include_current  allow the current window
----------------------------------------------------------

local function pick_window(opts)
  opts = opts or {}

  local current = api.nvim_get_current_win()
  local exclude = (not opts.include_current) and current or nil
  local candidates = pick_candidates(opts.filter, exclude)

  if #candidates == 0 then
    vim.notify("Tile: no other windows to pick", vim.log.levels.INFO)
    return nil
  end

  if #candidates == 1 and opts.autoselect ~= false then
    return candidates[1]
  end

  local state = get_state(api.nvim_get_current_tabpage())

  local labels = {}
  local by_char = {}

  for i, win in ipairs(candidates) do
    local char = PICK_CHARS:sub(i, i)

    if char == "" then
      break
    end

    by_char[char] = win
    labels[#labels + 1] = open_label(win, char, win == state.master)
  end

  vim.cmd.redraw()

  local ok, key = pcall(vim.fn.getcharstr)

  for _, label in ipairs(labels) do
    pcall(api.nvim_win_close, label, true)
  end

  if not ok then
    return nil
  end

  return by_char[key:lower()]
end

----------------------------------------------------------
-- Only normal file windows can trade buffers.
----------------------------------------------------------

local function can_swap(win)
  return not vim.wo[win].winfixbuf and vim.bo[api.nvim_win_get_buf(win)].buftype == ""
end

----------------------------------------------------------
-- Swap the buffers (and views) of two windows.
-- The window layout, and so the tile state, is untouched.
----------------------------------------------------------

local function swap_windows(a, b)
  local buf_a = api.nvim_win_get_buf(a)
  local buf_b = api.nvim_win_get_buf(b)

  local view_a
  local view_b

  api.nvim_win_call(a, function()
    view_a = vim.fn.winsaveview()
  end)
  api.nvim_win_call(b, function()
    view_b = vim.fn.winsaveview()
  end)

  api.nvim_win_set_buf(a, buf_b)
  api.nvim_win_set_buf(b, buf_a)

  api.nvim_win_call(a, function()
    vim.fn.winrestview(view_b)
  end)
  api.nvim_win_call(b, function()
    vim.fn.winrestview(view_a)
  end)
end

------------------------------------------------------------
-- TilePick: jump to a window
------------------------------------------------------------

local function pick_focus()
  local win = pick_window()

  if valid_win(win) then
    api.nvim_set_current_win(win)
  end
end

------------------------------------------------------------
-- TilePickSwap: trade buffers with a window
------------------------------------------------------------

local function pick_swap()
  local current = api.nvim_get_current_win()

  if not can_swap(current) then
    vim.notify("Tile: this window can't swap buffers", vim.log.levels.WARN)
    return
  end

  local target = pick_window { filter = can_swap }

  if not valid_win(target) then
    return
  end

  swap_windows(current, target)

  ----------------------------------------------------------
  -- Follow the buffer you were editing.
  ----------------------------------------------------------

  api.nvim_set_current_win(target)
end

------------------------------------------------------------
-- TilePickMaster: make a window the master
------------------------------------------------------------

local function pick_master()
  local tab = api.nvim_get_current_tabpage()
  local state = clean_state(tab)

  if not valid_win(state.master) then
    vim.notify("Tile: no master window yet (use TileSpawn)", vim.log.levels.INFO)
    return
  end

  local target = pick_window { filter = can_swap, include_current = true }

  if not valid_win(target) or target == state.master then
    return
  end

  if not can_swap(state.master) then
    return
  end

  swap_windows(state.master, target)

  ----------------------------------------------------------
  -- Focus follows the picked buffer into the master.
  ----------------------------------------------------------

  api.nvim_set_current_win(state.master)
end

------------------------------------------------------------
-- TilePickClose: close a window
------------------------------------------------------------

local function pick_close()
  local target = pick_window { autoselect = false }

  if valid_win(target) then
    pcall(api.nvim_win_close, target, false)
  end
end

------------------------------------------------------------
-- Commands
------------------------------------------------------------

api.nvim_create_user_command("TileSpawn", spawn_tile, {
  desc = "Master/stack: spawn next tile",
})

api.nvim_create_user_command("TileSwapMaster", swap_master_stack, {
  desc = "Master/stack: swap focused window with master",
})

api.nvim_create_user_command("TileFocus", focus_tile, {
  desc = "Master/stack: focus master/stack",
})

api.nvim_create_user_command("TileEqualize", equalize_tile, {
  desc = "Master/stack: equalize stack heights",
})

api.nvim_create_user_command("TilePick", pick_focus, {
  desc = "Window picker: jump to a window by letter",
})

api.nvim_create_user_command("TilePickSwap", pick_swap, {
  desc = "Window picker: swap buffers with a window",
})

api.nvim_create_user_command("TilePickMaster", pick_master, {
  desc = "Window picker: swap a window into the master",
})

api.nvim_create_user_command("TilePickClose", pick_close, {
  desc = "Window picker: close a window by letter",
})

------------------------------------------------------------
-- Picker highlights
--
-- theme.lua loads after this file, so wait for it before
-- reading the palette, and reapply on colorscheme changes.
------------------------------------------------------------

api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, {
  group = api.nvim_create_augroup("TilePickHighlights", { clear = true }),
  callback = function()
    vim.schedule(apply_pick_highlights)
  end,
})

apply_pick_highlights()

_G.Tile = M

return M
