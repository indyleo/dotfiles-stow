-- treesitter-context.lua
-- Sticky scope headers in the spirit of nvim-treesitter/nvim-treesitter-context.
-- The enclosing functions, classes, loops, etc. that have scrolled off screen
-- stay pinned to the top of the window. Keymaps live in lua/keymaps.lua.
if vim.g.loaded_ts_context_plugin then
  return
end
vim.g.loaded_ts_context_plugin = true

local api, fn = vim.api, vim.fn

-- ========================
-- Configuration
-- ========================
local config = {
  enabled = true,
  max_lines = 5, -- outermost scopes are dropped first
  multiline_threshold = 3, -- lines of a long signature to keep
  min_window_height = 8,
  max_file_lines = 20000,
  separator = "─", -- "" to disable (also hides the filetype icon)
  zindex = 20, -- below your floating terminals and popups
}

-- Treesitter node types that count as a scope.
local scopes = {}
for name in
  ([[
  function_declaration function_definition function_item method_declaration
  method_definition func_literal arrow_function lambda_expression closure_expression
  macro_definition function_def
  class_definition class_declaration class_specifier struct_specifier union_specifier
  enum_specifier struct_item enum_item impl_item trait_item mod_item
  namespace_definition interface_declaration type_declaration
  if_statement if_expression if_condition elseif_statement elif_clause else_clause
  else_statement for_statement for_in_statement for_range_loop for_expression
  foreach_loop while_statement while_expression loop_expression repeat_statement
  do_statement switch_statement expression_switch_statement type_switch_statement
  select_statement case_statement case_clause switch_case expression_case
  communication_case case_item match_statement match_expression match_arm
  try_statement except_clause catch_clause finally_clause with_statement
  table_constructor pair block_mapping_pair table table_array_element
  element jsx_element rule_set media_statement section
]]):gmatch "%S+"
do
  scopes[name] = true
end

-- ========================
-- State
-- ========================
local ns = api.nvim_create_namespace "ts_context"
local float = { win = -1, buf = -1 }
local target = -1 -- window the float is attached to
local gutter = { rows = {}, width = 0, picking = false }

-- ========================
-- Highlights
-- ========================
local fallback_palette = {
  bg3 = "#46435a",
  fg4 = "#7e8293",
  fg1 = "#e2f1f8",
  yellow = "#f5bc69",
  purple = "#d94f90",
}

local function palette()
  return _G.__colorscheme_palette or fallback_palette
end

local function apply_highlights()
  local c = palette()
  local groups = {
    -- No background, to match the theme's transparent mode.
    TreesitterContext = { fg = c.fg1 },
    TreesitterContextLineNumber = { fg = c.fg4 },
    TreesitterContextSeparator = { fg = c.bg3 },
    TreesitterContextPick = { fg = c.purple, bold = true },
  }
  for name, hl in pairs(groups) do
    api.nvim_set_hl(0, name, hl)
  end
end

local function icon_chunk(buf)
  local ok, devicons = pcall(require, "nvim-web-devicons")
  if not ok then
    return nil
  end

  local name = fn.fnamemodify(api.nvim_buf_get_name(buf), ":t")
  local icon, color = devicons.get_icon_color(name, fn.fnamemodify(name, ":e"))
  if not icon then
    icon, color = devicons.get_icon_color_by_filetype(vim.bo[buf].filetype, { default = true })
  end
  api.nvim_set_hl(0, "TreesitterContextIcon", { fg = color })
  return { " " .. icon .. " ", "TreesitterContextIcon" }
end

-- ========================
-- Finding scopes
-- ========================
local function get_parser(buf)
  if vim.bo[buf].buftype ~= "" or api.nvim_buf_line_count(buf) > config.max_file_lines then
    return nil
  end
  local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
  return ok and parser or nil
end

-- Scopes around the cursor, outermost first, one per starting line.
local function scopes_at_cursor(win, parser)
  local buf = api.nvim_win_get_buf(win)
  local row = api.nvim_win_get_cursor(win)[1] - 1
  local col = (api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""):find "%S"
  col = col and col - 1 or 0

  local found, seen = {}, {}
  local range = { row, col, row, col }

  -- Walk from the innermost language (e.g. a markdown code block) outwards.
  local tree = parser:language_for_range(range)
  while tree do
    local node = tree:named_node_for_range(range, { ignore_injections = true })
    while node do
      local start_row, _, end_row, end_col = node:range()
      if end_col == 0 then
        end_row = end_row - 1
      end
      -- parent() is nil for the root, which is never a scope of its own.
      if node:parent() and scopes[node:type()] and end_row > start_row and not seen[start_row] then
        seen[start_row] = true
        found[#found + 1] = { node = node, first = start_row, last = end_row }
      end
      node = node:parent()
    end
    tree = tree:parent()
  end

  table.sort(found, function(a, b)
    return a.first < b.first
  end)
  return found
end

-- Last line of a signature: the line before the body, within the threshold.
local function header_end(scope)
  local body = scope.node:field("body")[1] or scope.node:field("consequence")[1]
  local last = scope.first
  if body then
    local body_row = body:range()
    last = math.max(scope.first, body_row - 1)
  end
  return math.min(last, scope.first + config.multiline_threshold - 1, scope.last)
end

-- Buffer row shown `offset` screen lines below the top, skipping closed folds.
local function row_at(top, offset)
  local lnum = top
  for _ = 1, offset do
    local fold_end = fn.foldclosedend(lnum)
    lnum = (fold_end > 0 and fold_end or lnum) + 1
  end
  return lnum - 1
end

-- Buffer rows (0-based) to pin in `win`.
local function context_rows(win, parser)
  return api.nvim_win_call(win, function()
    local top = fn.line "w0"
    -- Never cover the cursor line (one extra row for the separator).
    local limit = math.min(config.max_lines, fn.winline() - 2)
    local rows = {}
    if limit <= 0 then
      return rows
    end

    parser:parse { top - 1, fn.line "." }

    for _, scope in ipairs(scopes_at_cursor(win, parser)) do
      local edge = row_at(top, math.min(#rows, limit))
      if scope.first < edge and scope.last >= edge then
        for row = scope.first, header_end(scope) do
          rows[#rows + 1] = row
        end
      end
    end

    while #rows > limit do
      table.remove(rows, 1)
    end
    return rows
  end)
end

-- ========================
-- Rendering
-- ========================
-- Replay the source buffer's treesitter captures onto the copied lines.
local function highlight(buf, parser, rows)
  parser:for_each_tree(function(tstree, ltree)
    local lang = ltree:lang()
    local query = vim.treesitter.query.get(lang, "highlights")
    if not query then
      return
    end

    for i, row in ipairs(rows) do
      for id, node, metadata in query:iter_captures(tstree:root(), buf, row, row + 1) do
        local name = query.captures[id]
        local start_row, start_col, end_row, end_col = node:range()
        local skip = name:sub(1, 1) == "_" or name == "spell" or name == "nospell" or name == "conceal"
        if not skip and start_row <= row and end_row >= row then
          pcall(api.nvim_buf_set_extmark, float.buf, ns, i - 1, start_row == row and start_col or 0, {
            end_col = end_row == row and end_col or #api.nvim_buf_get_lines(float.buf, i - 1, i, false)[1],
            hl_group = "@" .. name .. "." .. lang,
            priority = tonumber(metadata.priority) or 100,
          })
        end
      end
    end
  end)
end

-- Line number column of the float, mirroring the source window's options.
function _G.ts_context_gutter()
  local i = vim.v.lnum
  local row = gutter.rows[i]
  if not row or vim.v.virtnum ~= 0 or not api.nvim_win_is_valid(target) then
    return string.rep(" ", gutter.width)
  end

  local label, group = "", "TreesitterContextLineNumber"
  if gutter.picking then
    label, group = tostring(i), "TreesitterContextPick"
  elseif vim.wo[target].relativenumber then
    label = tostring(math.abs(api.nvim_win_get_cursor(target)[1] - row - 1))
  elseif vim.wo[target].number then
    label = tostring(row + 1)
  end

  return "%#" .. group .. "#" .. string.rep(" ", gutter.width - #label - 1) .. label .. " "
end

local function close()
  if api.nvim_win_is_valid(float.win) then
    pcall(api.nvim_win_close, float.win, true)
  end
  float.win, gutter.rows, target = -1, {}, -1
end

local function open(win, rows, parser)
  local buf = api.nvim_win_get_buf(win)

  if not api.nvim_buf_is_valid(float.buf) then
    float.buf = api.nvim_create_buf(false, true)
    vim.bo[float.buf].bufhidden = "hide"
  end

  local lines = {}
  for i, row in ipairs(rows) do
    lines[i] = api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
  end
  vim.bo[float.buf].tabstop = vim.bo[buf].tabstop
  api.nvim_buf_set_lines(float.buf, 0, -1, false, lines)
  api.nvim_buf_clear_namespace(float.buf, ns, 0, -1)
  highlight(buf, parser, rows)

  local info = fn.getwininfo(win)[1]
  local win_config = {
    relative = "win",
    win = win,
    row = 0,
    col = 0,
    width = api.nvim_win_get_width(win),
    height = #rows,
    focusable = false,
    zindex = config.zindex,
    -- Explicit, because 'winborder' is "rounded" in options.lua.
    border = "none",
  }
  if config.separator ~= "" then
    local line = { config.separator, "TreesitterContextSeparator" }
    win_config.border = { "", "", "", "", "", line, "", "" }
    local icon = icon_chunk(buf)
    if icon then
      win_config.footer = { icon }
      win_config.footer_pos = "right"
    end
  end

  -- A float can't follow its window to another tabpage.
  if api.nvim_win_is_valid(float.win) and api.nvim_win_get_tabpage(float.win) ~= api.nvim_win_get_tabpage(win) then
    close()
  end

  target, gutter.rows, gutter.width = win, rows, info.textoff

  if api.nvim_win_is_valid(float.win) then
    api.nvim_win_set_config(float.win, win_config)
  else
    win_config.style = "minimal"
    win_config.noautocmd = true
    float.win = api.nvim_open_win(float.buf, false, win_config)
    vim.wo[float.win].winhighlight = "NormalFloat:TreesitterContext,FloatBorder:TreesitterContextSeparator"
    vim.wo[float.win].wrap = false
    vim.wo[float.win].foldenable = false
  end

  -- Setting this every time also forces the gutter to redraw.
  vim.wo[float.win].number = info.textoff > 0
  vim.wo[float.win].numberwidth = math.min(20, math.max(1, info.textoff))
  vim.wo[float.win].statuscolumn = info.textoff > 0 and "%{%v:lua.ts_context_gutter()%}" or ""

  -- Follow horizontal scrolling.
  local leftcol = api.nvim_win_call(win, function()
    return fn.winsaveview().leftcol
  end)
  api.nvim_win_call(float.win, function()
    fn.winrestview { topline = 1, lnum = 1, col = leftcol, leftcol = leftcol }
  end)
end

local function update()
  local win = api.nvim_get_current_win()
  -- Leave things alone while a popup or terminal float has focus.
  if api.nvim_win_get_config(win).relative ~= "" then
    if target ~= -1 and not api.nvim_win_is_valid(target) then
      close()
    end
    return
  end

  -- The outline sidebar isn't a file; keep the source window's context as is.
  if vim.bo[api.nvim_win_get_buf(win)].filetype == "aerial" then
    return
  end

  local parser = config.enabled and api.nvim_win_get_height(win) >= config.min_window_height and get_parser(api.nvim_win_get_buf(win))
  if not parser then
    return close()
  end

  local rows = context_rows(win, parser)
  if #rows == 0 then
    return close()
  end
  open(win, rows, parser)
end

local pending = false
local function schedule_update()
  if pending then
    return
  end
  pending = true
  vim.schedule(function()
    pending = false
    local ok, err = pcall(update)
    if not ok then
      close()
      vim.notify_once("treesitter-context: " .. tostring(err), vim.log.levels.WARN)
    end
  end)
end

-- ========================
-- Actions
-- ========================
local function jump(row)
  vim.cmd "normal! m'" -- so <C-o> jumps back
  api.nvim_win_set_cursor(0, { row + 1, 0 })
  vim.cmd "normal! ^"
end

-- Jump to the start of the count-th enclosing scope, visible or not.
local function go_up(count)
  local parser = get_parser(0)
  if not parser then
    return
  end
  local row = api.nvim_win_get_cursor(0)[1] - 1
  parser:parse { fn.line "w0" - 1, row + 1 }

  local above = vim.tbl_filter(function(scope)
    return scope.first < row
  end, scopes_at_cursor(api.nvim_get_current_win(), parser))

  if #above > 0 then
    jump(above[math.max(1, #above - count + 1)].first)
  end
end

-- Number the pinned lines and jump to the one typed.
local function pick()
  update()
  if #gutter.rows == 0 or gutter.width == 0 then
    vim.notify("No context to pick from", vim.log.levels.INFO)
    return
  end

  local function redraw()
    vim.wo[float.win].statuscolumn = "%{%v:lua.ts_context_gutter()%}"
    vim.cmd.redraw()
  end

  gutter.picking = true
  redraw()
  local ok, char = pcall(fn.getcharstr)
  gutter.picking = false

  local row = ok and gutter.rows[tonumber(char)]
  if row then
    jump(row)
  end
  redraw()
  schedule_update()
end

local function set_enabled(value)
  config.enabled = value
  schedule_update()
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

command("TSContextEnable", function()
  set_enabled(true)
end, "Enable sticky context")

command("TSContextDisable", function()
  set_enabled(false)
end, "Disable sticky context")

command("TSContextToggle", function()
  set_enabled(not config.enabled)
  vim.notify("Context " .. (config.enabled and "enabled" or "disabled"), vim.log.levels.INFO)
end, "Toggle sticky context")

command("TSContextGoUp", function(o)
  go_up(math.max(1, tonumber(o.args) or 1))
end, "Jump to an enclosing scope", { nargs = "?" })

command("TSContextPick", pick, "Jump to a pinned context line")

-- ========================
-- Autocommands
-- ========================
local group = api.nvim_create_augroup("TSContextCustom", { clear = true })

api.nvim_create_autocmd(
  { "BufEnter", "WinEnter", "CursorMoved", "CursorMovedI", "TextChanged", "TextChangedI", "WinScrolled", "WinResized", "WinClosed", "TabEnter", "FileType" },
  { group = group, callback = schedule_update }
)

-- theme.lua may not have run yet, and reapplies itself on ColorScheme.
api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, {
  group = group,
  callback = function()
    vim.schedule(function()
      apply_highlights()
      schedule_update()
    end)
  end,
})

apply_highlights()
schedule_update()
