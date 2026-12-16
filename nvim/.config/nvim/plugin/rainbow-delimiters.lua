-- rainbow-delimiters.lua
-- Color nested brackets by depth, in the spirit of HiPhish/rainbow-delimiters.nvim.
-- Works on any language with a treesitter parser: brackets are found as
-- anonymous "(" "[" "{" tokens, so no per-language queries are needed.
-- Keymaps live in lua/keymaps.lua.
if vim.g.loaded_rainbow_delimiters_plugin then
  return
end
vim.g.loaded_rainbow_delimiters_plugin = true

local api = vim.api

-- ========================
-- Configuration
-- ========================
local config = {
  enabled = true,
  -- Palette keys, outermost first. Colors repeat after the last one.
  colors = { "yellow", "purple", "blue", "orange", "green", "aqua" },
  priority = 130, -- above treesitter's @punctuation.bracket
  max_file_lines = 100000,
  -- Languages whose brackets are prose or pattern syntax rather than code.
  excluded_langs = {
    comment = true,
    doxygen = true,
    jsdoc = true,
    luadoc = true,
    luap = true,
    markdown_inline = true,
    printf = true,
    regex = true,
    vimdoc = true,
  },
}

local opens = { ["("] = true, ["["] = true, ["{"] = true }
local closes = { [")"] = true, ["]"] = true, ["}"] = true }

-- "<" and ">" are only brackets for generics / templates, never comparisons.
local function is_angle_parent(node)
  local t = node:type()
  return t:find "type_arg" ~= nil or t:find "type_param" ~= nil or t:find "template" ~= nil or t:find "generic" ~= nil
end

-- ========================
-- Highlights
-- ========================
local ns = api.nvim_create_namespace "rainbow_delimiters"

local fallback_palette = {
  yellow = "#f5bc69",
  purple = "#d94f90",
  blue = "#4deeea",
  orange = "#ff9f1c",
  green = "#52eb9e",
  aqua = "#50ecc4",
}

local groups = {}
for i = 1, #config.colors do
  groups[i] = "RainbowDelimiter" .. i
end

local function apply_highlights()
  local palette = _G.__colorscheme_palette or fallback_palette
  for i, key in ipairs(config.colors) do
    api.nvim_set_hl(0, groups[i], { fg = palette[key] or fallback_palette[key] })
  end
end

-- ========================
-- Finding delimiters
-- ========================
-- Treesitter's own highlighter already parsed the buffer, so reuse its parser.
local missing = {} -- [buf] = filetype that has no parser
local function get_parser(buf)
  local highlighter = vim.treesitter.highlighter.active[buf]
  if highlighter then
    return highlighter.tree
  end

  local ft = vim.bo[buf].filetype
  if missing[buf] == ft then
    return nil
  end
  local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
  if not ok or not parser then
    missing[buf] = ft
    return nil
  end
  return parser
end

local function add(marks, row, col, end_col, depth)
  local line = marks[row]
  if not line then
    line = {}
    marks[row] = line
  end
  line[#line + 1] = { col, end_col, depth % #config.colors + 1 }
end

-- Children are visited in order, so depth rises after an opening bracket
-- and falls at its closing one; nested nodes inherit the depth they sit at.
local function visit(node, level, top, bot, marks)
  local depth = level
  local angle -- computed lazily, only if a "<" or ">" shows up

  for child in node:iter_children() do
    if child:named() then
      local start_row, _, end_row = child:range()
      if start_row > bot then
        return
      end
      if end_row >= top and child:child_count() > 0 then
        visit(child, depth, top, bot, marks)
      end
    else
      local t = child:type()
      local is_open, is_close = opens[t], closes[t]
      if not (is_open or is_close) and (t == "<" or t == ">") then
        if angle == nil then
          angle = is_angle_parent(node)
        end
        is_open, is_close = angle and t == "<", angle and t == ">"
      end

      if is_open or is_close then
        local row, col, _, end_col = child:range()
        if row > bot then
          return
        end
        if is_close then
          depth = math.max(level, depth - 1)
        end
        if row >= top then
          add(marks, row, col, end_col, depth)
        end
        if is_open then
          depth = depth + 1
        end
      end
    end
  end
end

local function collect(parser, top, bot)
  local marks = {}
  parser:for_each_tree(function(tree, language_tree)
    if not config.excluded_langs[language_tree:lang()] then
      visit(tree:root(), 0, top, bot, marks)
    end
  end)
  return marks
end

-- ========================
-- Drawing
-- ========================
local buffer_disabled = {} -- [buf] = true
local current_marks = {}

local function enabled_for(buf)
  return config.enabled and not buffer_disabled[buf] and vim.bo[buf].buftype == "" and api.nvim_buf_line_count(buf) <= config.max_file_lines
end

-- Marks are ephemeral: recomputed per redraw and never stored in the buffer.
api.nvim_set_decoration_provider(ns, {
  on_win = function(_, _, buf, top, bot)
    current_marks = {}
    if not enabled_for(buf) then
      return false
    end
    local parser = get_parser(buf)
    if not parser then
      return false
    end

    local ok, marks = pcall(function()
      parser:parse { top, bot + 1 }
      return collect(parser, top, bot)
    end)
    if not ok then
      return false
    end
    current_marks = marks
    return true
  end,

  on_line = function(_, _, buf, row)
    for _, mark in ipairs(current_marks[row] or {}) do
      api.nvim_buf_set_extmark(buf, ns, row, mark[1], {
        end_col = mark[2],
        hl_group = groups[mark[3]],
        priority = config.priority,
        ephemeral = true,
        strict = false,
      })
    end
  end,
})

local function redraw()
  vim.cmd.redraw { bang = true }
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc)
  api.nvim_create_user_command(name, callback, { desc = desc })
end

command("RainbowEnable", function()
  config.enabled = true
  redraw()
end, "Enable rainbow delimiters")

command("RainbowDisable", function()
  config.enabled = false
  redraw()
end, "Disable rainbow delimiters")

command("RainbowToggle", function()
  config.enabled = not config.enabled
  redraw()
  vim.notify("Rainbow delimiters " .. (config.enabled and "enabled" or "disabled"), vim.log.levels.INFO)
end, "Toggle rainbow delimiters")

command("RainbowToggleBuffer", function()
  local buf = api.nvim_get_current_buf()
  buffer_disabled[buf] = not buffer_disabled[buf] or nil
  redraw()
  vim.notify("Rainbow delimiters " .. (buffer_disabled[buf] and "off" or "on") .. " for this buffer", vim.log.levels.INFO)
end, "Toggle rainbow delimiters for this buffer")

-- ========================
-- Autocommands
-- ========================
local group = api.nvim_create_augroup("RainbowDelimitersCustom", { clear = true })

-- Remember which filetypes have no parser, but retry when the filetype changes.
api.nvim_create_autocmd("FileType", {
  group = group,
  callback = function(ev)
    missing[ev.buf] = nil
  end,
})

api.nvim_create_autocmd("BufDelete", {
  group = group,
  callback = function(ev)
    missing[ev.buf], buffer_disabled[ev.buf] = nil, nil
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
