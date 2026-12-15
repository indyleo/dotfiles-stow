-- jump.lua
-- ── Highlights (Celeste palette, synced with theme.lua) ─────────────────────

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
  neutral_blue = "#40c0bf", -- neutral_blue
  gray = "#7e8293", -- gray
}

local function palette()
  return _G.__colorscheme_palette or fallback_palette
end

local function apply_highlights()
  local c = palette()

  vim.api.nvim_set_hl(0, "FlashJumpLabel", {
    fg = c.bg0,
    bg = c.yellow,
    bold = true,
    ctermfg = 0,
    ctermbg = 11,
  })
  vim.api.nvim_set_hl(0, "FlashJumpMatch", {
    fg = c.fg0,
    bg = c.neutral_blue,
    bold = false,
    ctermfg = 15,
    ctermbg = 4,
  })
  vim.api.nvim_set_hl(0, "FlashJumpBackdrop", {
    fg = c.bg3,
    ctermfg = 241,
  })
  vim.api.nvim_set_hl(0, "FlashJumpCurrent", {
    fg = c.bg0,
    bg = c.orange,
    bold = true,
    ctermfg = 0,
    ctermbg = 208,
  })
end

apply_highlights()

-- If theme.lua hasn't run yet, re-apply once the palette becomes available.
if not _G.__colorscheme_palette then
  vim.api.nvim_create_autocmd("VimEnter", {
    once = true,
    callback = function()
      vim.schedule(apply_highlights)
    end,
  })
end

-- Re-apply when the colorscheme changes. theme.lua republishes
-- _G.__colorscheme_palette from its own ColorScheme handler; scheduling defers
-- us until after it runs, regardless of sourcing order.
local hl_group = vim.api.nvim_create_augroup("JumpFlashHighlights", { clear = true })
vim.api.nvim_create_autocmd("ColorScheme", {
  group = hl_group,
  pattern = "*",
  callback = function()
    vim.schedule(apply_highlights)
  end,
})

-- ── Config ───────────────────────────────────────────────────────────────────

local ns = vim.api.nvim_create_namespace "flash_jump"

-- Candidate label characters, in priority order.
local LABEL_CHARS = "sfnjklhodweimbuyvrgtaqpcxz"

-- ── Helpers ──────────────────────────────────────────────────────────────────

local function clear(bufnr)
  vim.api.nvim_buf_clear_namespace(bufnr or 0, ns, 0, -1)
end

local function collect_matches(pattern, word_start)
  local bufnr = vim.api.nvim_get_current_buf()
  local top = vim.fn.line "w0" - 1
  local bot = vim.fn.line "w$" - 1
  local lines = vim.api.nvim_buf_get_lines(bufnr, top, bot + 1, false)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_ln = cursor[1] - 1
  local cur_col = cursor[2]

  local search_pat = word_start and ("\\<" .. vim.fn.escape(pattern, "\\")) or vim.fn.escape(pattern, "\\")
  local regex = vim.regex(search_pat)

  local matches = {}
  for rel, line in ipairs(lines) do
    local lnum = top + rel - 1
    local col = 0
    while true do
      local s, e = regex:match_str(line:sub(col + 1))
      if not s then
        break
      end
      local abs_col = col + s
      if not (lnum == cur_ln and abs_col == cur_col) then
        local after_col = abs_col + (e - s)
        local after_char = line:sub(after_col + 1, after_col + 1):lower()
        matches[#matches + 1] = {
          lnum = lnum,
          col = abs_col,
          match_len = e - s,
          after_char = after_char,
        }
      end
      col = col + s + math.max(e - s, 1)
      if col >= #line then
        break
      end
    end
  end

  table.sort(matches, function(a, b)
    local da = math.abs(a.lnum - cur_ln) * 1000 + math.abs(a.col - cur_col)
    local db = math.abs(b.lnum - cur_ln) * 1000 + math.abs(b.col - cur_col)
    return da < db
  end)

  return matches
end

local function assign_labels(matches)
  local unsafe = {}
  for _, m in ipairs(matches) do
    if m.after_char ~= "" then
      unsafe[m.after_char] = true
    end
  end

  local pool = {}
  for i = 1, #LABEL_CHARS do
    local c = LABEL_CHARS:sub(i, i)
    if not unsafe[c] then
      pool[#pool + 1] = c
    end
  end
  if #pool == 0 then
    for i = 1, #LABEL_CHARS do
      pool[#pool + 1] = LABEL_CHARS:sub(i, i)
    end
  end

  local labeled = {}
  local label_map = {}
  for i, m in ipairs(matches) do
    local label = pool[i]
    if not label then
      break
    end
    labeled[#labeled + 1] = { match = m, label = label }
    label_map[label] = m
  end

  return labeled, label_map
end

local function apply_marks(bufnr, labeled)
  clear(bufnr)
  local top = vim.fn.line "w0" - 1
  local bot = vim.fn.line "w$"
  local lines = vim.api.nvim_buf_get_lines(bufnr, top, bot, false)

  for rel, line in ipairs(lines) do
    local lnum = top + rel - 1
    if #line > 0 then
      vim.api.nvim_buf_set_extmark(bufnr, ns, lnum, 0, {
        end_col = #line,
        hl_group = "FlashJumpBackdrop",
        priority = 100,
        hl_mode = "combine",
      })
    end
  end

  for i, entry in ipairs(labeled) do
    local m = entry.match
    local label = entry.label

    vim.api.nvim_buf_set_extmark(bufnr, ns, m.lnum, m.col, {
      end_col = m.col + m.match_len,
      hl_group = i == 1 and "FlashJumpCurrent" or "FlashJumpMatch",
      priority = 200,
    })

    vim.api.nvim_buf_set_extmark(bufnr, ns, m.lnum, m.col, {
      virt_text = { { label, "FlashJumpLabel" } },
      virt_text_pos = "overlay",
      priority = 300,
    })
  end
end

local function do_jump(opts)
  opts = opts or {}
  local word_start = opts.word_start or false
  local bufnr = vim.api.nvim_get_current_buf()
  local pattern = ""
  local label_map = {}

  local function redraw_prompt()
    vim.api.nvim_echo({
      { "Jump: ", "FlashJumpLabel" },
      { pattern, "Normal" },
    }, false, {})
  end

  local function finish()
    clear(bufnr)
    vim.api.nvim_echo({ { "" } }, false, {})
  end

  local function jump_to(m)
    finish()
    vim.cmd "normal! m'"
    vim.api.nvim_win_set_cursor(0, { m.lnum + 1, m.col })
  end

  local function refresh()
    local matches = collect_matches(pattern, word_start)
    local labeled, lmap = assign_labels(matches)
    label_map = lmap
    apply_marks(bufnr, labeled)
    redraw_prompt()
    vim.cmd "redraw"
    return matches
  end

  redraw_prompt()

  while true do
    local ok, char = pcall(vim.fn.getcharstr)
    if not ok or char == "\27" then
      finish()
      return
    end

    if char == "\r" then
      if pattern ~= "" then
        local matches = collect_matches(pattern, word_start)
        if #matches > 0 then
          jump_to(matches[1])
        else
          finish()
        end
      else
        finish()
      end
      return
    end

    if char == "\8" or char == "\127" or char == vim.api.nvim_replace_termcodes("<BS>", true, false, true) then
      if #pattern > 0 then
        pattern = pattern:sub(1, -2)
      end
      if #pattern == 0 then
        clear(bufnr)
        label_map = {}
        redraw_prompt()
      else
        refresh()
      end
    elseif char == vim.api.nvim_replace_termcodes("<Del>", true, false, true) then
      pattern = ""
      label_map = {}
      clear(bufnr)
      redraw_prompt()
    else
      local target = label_map[char:lower()]
      if target then
        jump_to(target)
        return
      end

      pattern = pattern .. char
      local matches = refresh()

      if #matches == 1 then
        jump_to(matches[1])
        return
      end
    end
  end
end

vim.api.nvim_create_user_command("Jump", function()
  do_jump { word_start = false }
end, { desc = "Flash Jump" })

vim.api.nvim_create_user_command("JumpWord", function()
  do_jump { word_start = true }
end, { desc = "Flash Jump (word starts only)" })
