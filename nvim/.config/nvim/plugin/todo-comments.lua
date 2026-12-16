-- todo-comments.lua
-- Highlight and search TODO-style comments, in the spirit of
-- folke/todo-comments.nvim. Keywords are only highlighted inside comments
-- (found with treesitter). Keymaps live in lua/keymaps.lua.
if vim.g.loaded_todo_comments_plugin then
  return
end
vim.g.loaded_todo_comments_plugin = true

local api, fn = vim.api, vim.fn

-- ========================
-- Configuration
-- ========================
local config = {
  enabled = true,
  priority = 150, -- above the comment highlight itself
  max_file_lines = 100000,
  -- color: a key of the theme palette. qf: quickfix type for search results.
  keywords = {
    FIX = { color = "red", qf = "E", alt = { "FIXME", "BUG", "FIXIT", "ISSUE" } },
    TODO = { color = "blue", qf = "I" },
    HACK = { color = "yellow", qf = "W" },
    WARN = { color = "yellow", qf = "W", alt = { "WARNING", "XXX" } },
    PERF = { color = "purple", qf = "N", alt = { "OPTIM", "PERFORMANCE", "OPTIMIZE" } },
    NOTE = { color = "green", qf = "N", alt = { "INFO" } },
    TEST = { color = "aqua", qf = "N", alt = { "TESTING", "PASSED", "FAILED" } },
  },
}

-- Stable order so highlight groups and search output don't shuffle.
local names = { "FIX", "TODO", "HACK", "WARN", "PERF", "NOTE", "TEST" }

local lookup = {} -- any spelling (FIXME, XXX, ...) -> canonical name
for _, name in ipairs(names) do
  lookup[name] = name
  for _, alt in ipairs(config.keywords[name].alt or {}) do
    lookup[alt] = name
  end
end

-- ========================
-- Highlights
-- ========================
local ns = api.nvim_create_namespace "todo_comments"

local fallback_palette = {
  bg0 = "#0a0612",
  red = "#ff9f1c",
  blue = "#4deeea",
  yellow = "#f5bc69",
  purple = "#d94f90",
  green = "#52eb9e",
  aqua = "#50ecc4",
}

local function apply_highlights()
  local palette = _G.__colorscheme_palette or fallback_palette
  local function color(key)
    return palette[key] or fallback_palette[key]
  end
  for _, name in ipairs(names) do
    local c = color(config.keywords[name].color)
    -- Keyword as a solid label; the rest of the comment line in the same hue.
    api.nvim_set_hl(0, "TodoBg" .. name, { fg = color "bg0", bg = c, bold = true })
    api.nvim_set_hl(0, "TodoFg" .. name, { fg = c })
  end
end

-- ========================
-- Matching text
-- ========================
-- Find `KEYWORD:` or `KEYWORD(user):` in a piece of comment text.
-- Returns a list of { label_start, label_end, text_end, name } (0-based, end exclusive).
local function find_keywords(text)
  local found = {}
  for start, word, stop in text:gmatch "()(%u[%u%d]*)()" do
    local name = lookup[word]
    local before = start > 1 and text:sub(start - 1, start - 1) or ""
    if name and not before:match "[%w_]" then
      local rest = text:sub(stop)
      local user = rest:match "^%b()"
      local after = user and rest:sub(#user + 1) or rest
      if after:sub(1, 1) == ":" then
        local label_end = stop + (user and #user or 0) + 1 -- include the colon
        found[#found + 1] = { start - 1, label_end - 1, #text, name }
        break -- one keyword per comment line
      end
    end
  end
  return found
end

-- ========================
-- Finding comments
-- ========================
local missing = {} -- [buf] = filetype with no parser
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

-- rows[row] = list of { start_col, end_col } comment regions, for rows in [top, bot].
local function collect_comments(parser, buf, top, bot)
  local rows = {}
  local function add(row, from, to)
    rows[row] = rows[row] or {}
    table.insert(rows[row], { from, to })
  end

  local function visit(node)
    local start_row, start_col, end_row, end_col = node:range()
    if end_row < top or start_row > bot then
      return
    end
    if node:type():find "comment" then
      for row = math.max(start_row, top), math.min(end_row, bot) do
        local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
        add(row, row == start_row and start_col or 0, row == end_row and end_col or #line)
      end
      return
    end
    for child in node:iter_children() do
      if child:named() then
        visit(child)
      end
    end
  end

  parser:for_each_tree(function(tree, language_tree)
    if language_tree:lang() ~= "comment" then
      visit(tree:root())
    end
  end)
  return rows
end

-- No parser: treat whole lines that start with the comment leader as comments.
local function collect_by_commentstring(buf, top, bot)
  local leader = vim.bo[buf].commentstring:match "^(.-)%s*%%s"
  local rows = {}
  if not leader or leader == "" then
    return rows
  end
  for row, line in ipairs(api.nvim_buf_get_lines(buf, top, bot + 1, false)) do
    local from = line:find(vim.pesc(leader), 1)
    if from and line:sub(1, from - 1):match "^%s*$" then
      rows[top + row - 1] = { { from - 1, #line } }
    end
  end
  return rows
end

local function comments(buf, top, bot)
  local parser = get_parser(buf)
  if parser then
    local ok, rows = pcall(function()
      parser:parse { top, bot + 1 }
      return collect_comments(parser, buf, top, bot)
    end)
    if ok then
      return rows
    end
  end
  return collect_by_commentstring(buf, top, bot)
end

-- ========================
-- Drawing
-- ========================
local current = {}

local function enabled_for(buf)
  return config.enabled and vim.bo[buf].buftype == "" and api.nvim_buf_line_count(buf) <= config.max_file_lines
end

api.nvim_set_decoration_provider(ns, {
  on_win = function(_, _, buf, top, bot)
    current = {}
    if not enabled_for(buf) then
      return false
    end
    local ok, rows = pcall(comments, buf, top, bot)
    if not ok then
      return false
    end
    current = rows
    return true
  end,

  on_line = function(_, _, buf, row)
    local regions = current[row]
    if not regions then
      return
    end
    local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""

    for _, region in ipairs(regions) do
      local text = line:sub(region[1] + 1, region[2])
      for _, hit in ipairs(find_keywords(text)) do
        local name = hit[4]
        local label_start, label_end = region[1] + hit[1], region[1] + hit[2]
        local mark = { priority = config.priority, ephemeral = true, strict = false }

        api.nvim_buf_set_extmark(buf, ns, row, label_start, vim.tbl_extend("force", mark, { end_col = label_end, hl_group = "TodoBg" .. name }))
        if label_end < region[2] then
          api.nvim_buf_set_extmark(buf, ns, row, label_end, vim.tbl_extend("force", mark, { end_col = region[2], hl_group = "TodoFg" .. name }))
        end
      end
    end
  end,
})

-- ========================
-- Moving between todos
-- ========================
-- Every todo in a buffer: { row, col, name } sorted by position.
local function buffer_todos(buf, only)
  local last = api.nvim_buf_line_count(buf) - 1
  local rows = comments(buf, 0, last)
  local found = {}

  for row, regions in pairs(rows) do
    local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    for _, region in ipairs(regions) do
      for _, hit in ipairs(find_keywords(line:sub(region[1] + 1, region[2]))) do
        if not only or only[hit[4]] then
          found[#found + 1] = { row, region[1] + hit[1], hit[4] }
        end
      end
    end
  end

  table.sort(found, function(a, b)
    if a[1] ~= b[1] then
      return a[1] < b[1]
    end
    return a[2] < b[2]
  end)
  return found
end

-- Turn "fix todo" or "FIX,TODO" into a set of canonical names, or nil for all.
local function keyword_set(args)
  local set, any = {}, false
  for word in (args or ""):gmatch "[%w_]+" do
    local name = lookup[word:upper()]
    if name then
      set[name], any = true, true
    else
      vim.notify("Unknown todo keyword: " .. word, vim.log.levels.WARN)
    end
  end
  return any and set or nil
end

local function go(count, reverse, args)
  local buf = api.nvim_get_current_buf()
  local todos = buffer_todos(buf, keyword_set(args))
  local pos = api.nvim_win_get_cursor(0)
  local row, col = pos[1] - 1, pos[2]

  local target
  local seen = 0
  if reverse then
    for i = #todos, 1, -1 do
      local t = todos[i]
      if t[1] < row or (t[1] == row and t[2] < col) then
        seen = seen + 1
        target = t
        if seen == count then
          break
        end
      end
    end
  else
    for _, t in ipairs(todos) do
      if t[1] > row or (t[1] == row and t[2] > col) then
        seen = seen + 1
        target = t
        if seen == count then
          break
        end
      end
    end
  end

  if not target then
    vim.notify("No more todo comments", vim.log.levels.INFO)
    return
  end
  vim.cmd "normal! m'"
  api.nvim_win_set_cursor(0, { target[1] + 1, target[2] })
  vim.cmd "normal! zv"
end

-- ========================
-- Searching the project
-- ========================
-- An extended regex that both ripgrep and grep understand.
local function search_pattern(set)
  local words = {}
  for _, name in ipairs(names) do
    if not set or set[name] then
      words[#words + 1] = name
      vim.list_extend(words, config.keywords[name].alt or {})
    end
  end
  return [[\b(]] .. table.concat(words, "|") .. [[)(\([^)]*\))?:]]
end

-- Pick the fastest searcher available. Each prints file:line:col:text.
local function searcher(pattern)
  if fn.executable "rg" == 1 then
    return { "rg", "--vimgrep", "--no-heading", "--color=never", "-e", pattern }
  elseif fn.executable "git" == 1 and fn.system({ "git", "rev-parse", "--is-inside-work-tree" }):match "true" then
    return { "git", "grep", "-nIE", "--column", "--untracked", "--exclude-standard", "-e", pattern }
  end
  return { "grep", "-rnIE", "--exclude-dir=.git", "--exclude-dir=node_modules", "-e", pattern, "." }
end

local function parse_results(output)
  local items = {}
  for line in output:gmatch "[^\n]+" do
    local file, lnum, col, text = line:match "^(.-):(%d+):(%d+):(.*)$"
    if not file then
      file, lnum, text = line:match "^(.-):(%d+):(.*)$" -- grep has no column
    end
    if file then
      local hit = find_keywords(text)[1]
      local name = hit and hit[4]
      items[#items + 1] = {
        filename = file:gsub("^%./", ""),
        lnum = tonumber(lnum),
        col = tonumber(col) or (hit and hit[1] + 1) or 1,
        text = vim.trim(text),
        type = name and config.keywords[name].qf or "I",
      }
    end
  end
  return items
end

local function search(args, to_loclist)
  local pattern = search_pattern(keyword_set(args))
  local cmd = searcher(pattern)
  vim.system(cmd, { text = true, cwd = fn.getcwd() }, function(result)
    vim.schedule(function()
      local items = parse_results(result.stdout or "")
      if #items == 0 then
        vim.notify("No todo comments found", vim.log.levels.INFO)
        return
      end
      if to_loclist then
        fn.setloclist(0, {}, " ", { title = "Todo", items = items })
        vim.cmd "lopen"
      else
        fn.setqflist({}, " ", { title = "Todo", items = items })
        vim.cmd "copen"
      end
    end)
  end)
end

local function fzf(args)
  local ok, fzf_lua = pcall(require, "fzf-lua")
  if not ok then
    return search(args, false)
  end
  fzf_lua.grep { search = search_pattern(keyword_set(args)), no_esc = true, prompt = "Todo> " }
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

local function complete()
  return names
end

command("TodoNext", function(o)
  go(math.max(1, o.count > 0 and o.count or 1), false, o.args)
end, "Jump to the next todo comment", { nargs = "*", count = true, complete = complete })

command("TodoPrev", function(o)
  go(math.max(1, o.count > 0 and o.count or 1), true, o.args)
end, "Jump to the previous todo comment", { nargs = "*", count = true, complete = complete })

command("TodoQuickFix", function(o)
  search(o.args, false)
end, "List project todo comments in the quickfix list", { nargs = "*", complete = complete })

command("TodoLocList", function(o)
  search(o.args, true)
end, "List project todo comments in the location list", { nargs = "*", complete = complete })

command("TodoFzf", function(o)
  fzf(o.args)
end, "Search project todo comments with fzf-lua", { nargs = "*", complete = complete })

command("TodoToggle", function()
  config.enabled = not config.enabled
  vim.cmd.redraw { bang = true }
  vim.notify("Todo comment highlighting " .. (config.enabled and "enabled" or "disabled"), vim.log.levels.INFO)
end, "Toggle todo comment highlighting")

-- ========================
-- Autocommands
-- ========================
local group = api.nvim_create_augroup("TodoCommentsCustom", { clear = true })

api.nvim_create_autocmd("FileType", {
  group = group,
  callback = function(ev)
    missing[ev.buf] = nil
  end,
})

api.nvim_create_autocmd("BufDelete", {
  group = group,
  callback = function(ev)
    missing[ev.buf] = nil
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
