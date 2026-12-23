-- autopairs.lua
-- Insert-mode pairing for brackets, quotes and a few multi-character pairs, following windwp/nvim-autopairs:
-- skip over closers, delete pairs with <BS>, expand pairs with <CR>, treesitter-aware, optional fast wrap.
-- The keys are mapped in lua/keymaps.lua (expr maps calling require("autopairs").key / .cr / .bs).
if vim.g.loaded_autopairs_plugin then
  return
end
vim.g.loaded_autopairs_plugin = true

local api, fn = vim.api, vim.fn

-- ========================
-- Configuration
-- ========================
local config = {
  enabled = true,
  disable_filetype = { "TelescopePrompt", "spectre_panel", "snacks_picker_input", "fzf", "Trouble", "aerial", "neominimap" },
  disable_in_macro = true, -- while recording or executing a macro
  disable_in_replace_mode = true,
  ignored_next_char = "[%w%%'%[\"%.`%$]", -- no pair when the next character matches (Lua pattern)
  enable_moveright = true, -- typing a closer over an identical closer moves past it
  enable_check_bracket_line = true, -- no extra closer when the line already has unmatched ones
  enable_bracket_in_quote = true, -- "|" + ( still pairs
  break_undo = true, -- a pair is its own undo step
  check_ts = true,
  -- No pair when the node under the cursor has one of these types. `false` turns the check off for a filetype.
  ts_config = {
    lua = { "string", "string_content" },
    javascript = { "template_string" },
    typescript = { "template_string" },
    javascriptreact = { "template_string" },
    typescriptreact = { "template_string" },
    java = false,
  },
  fast_wrap = {
    chars = { "{", "[", "(", '"', "'" },
    pattern = "[%'%\"%>%]%)%}%,%`]",
    end_key = "$",
    before_key = "h",
    after_key = "l",
    cursor_pos_before = true, -- the capital before/after key leaves the cursor before the new closer
    keys = "qwertyuiopzxcvbnmasdfghjkl",
  },
}

local BRACKETS = { ["("] = ")", ["["] = "]", ["{"] = "}" }
local CLOSERS = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
local QUOTES = { ['"'] = true, ["'"] = true, ["`"] = true }
local DISABLED_BUFTYPES = { prompt = true, terminal = true, quickfix = true }

local function set_of(list)
  return vim.iter(list):fold({}, function(acc, v)
    acc[v] = true
    return acc
  end)
end

-- Multi-character pairs; the pair is added when its last character is typed.
local MULTI = {
  { open = "<!--", close = "-->", fts = set_of { "html", "markdown" } },
  {
    open = "```",
    close = "```",
    fts = set_of { "markdown", "vimwiki", "rmarkdown", "rmd", "pandoc", "quarto", "typst", "gitcommit" },
    repeated = true,
  },
  { open = '"""', close = '"""', fts = set_of { "python", "elixir", "julia", "kotlin", "scala", "sbt", "toml" }, repeated = true },
  { open = "'''", close = "'''", fts = set_of { "python", "toml" }, repeated = true },
}

local FENCE_FTS = MULTI[2].fts
local TAG_FTS = set_of {
  "html",
  "htmlangular",
  "htmldjango",
  "heex",
  "eruby",
  "php",
  "blade",
  "typescript",
  "typescriptreact",
  "javascript",
  "javascriptreact",
  "svelte",
  "vue",
  "xml",
  "rescript",
  "astro",
}

local KEY = { left = "<C-g>U<Left>", right = "<C-g>U<Right>", undo = "<C-g>u" }

-- ========================
-- State
-- ========================
local M = {}
package.loaded["autopairs"] = M

local ns = api.nvim_create_namespace "autopairs_fastwrap"
local group = api.nvim_create_augroup("AutopairsCustom", { clear = true })

-- ========================
-- Highlights
-- ========================
local fallback_palette = { bg0 = "#0a0612", yellow = "#f5bc69", gray = "#7e8293" }

local function apply_highlights()
  local palette = _G.__colorscheme_palette or fallback_palette
  api.nvim_set_hl(0, "AutopairsFastWrap", { fg = palette.bg0 or fallback_palette.bg0, bg = palette.yellow or fallback_palette.yellow, bold = true })
end

-- ========================
-- Context
-- ========================
local function esc(keys)
  return api.nvim_replace_termcodes(keys, true, false, true)
end

local function context()
  local line = api.nvim_get_current_line()
  local col = api.nvim_win_get_cursor(0)[2]
  local before, after = line:sub(1, col), line:sub(col + 1)
  return {
    line = line,
    col = col, -- bytes before the cursor
    before = before,
    after = after,
    prev = before:match "[%z\1-\127\194-\244][\128-\191]*$" or "",
    next = after:match "^[%z\1-\127\194-\244][\128-\191]*" or "",
  }
end

local function active()
  if not config.enabled or vim.b.autopairs_disable then
    return false
  end
  local bo = vim.bo
  if vim.tbl_contains(config.disable_filetype, bo.filetype) or DISABLED_BUFTYPES[bo.buftype] or not bo.modifiable then
    return false
  end
  if config.disable_in_macro and (fn.reg_recording() ~= "" or fn.reg_executing() ~= "") then
    return false
  end
  return not (config.disable_in_replace_mode and api.nvim_get_mode().mode:sub(1, 1) == "R")
end

-- ========================
-- Conditions
-- ========================
local function is_word(char)
  return char ~= "" and (char:match "%w" ~= nil or char:byte() > 127)
end

-- Is `pos` bytes into `line` inside a quote (of type `quote_type`, when given)? Apostrophes after a word don't count.
local function in_quotes(line, pos, quote_type)
  local enclosing
  local python = vim.bo.filetype == "python"
  for i = 1, math.min(#line, pos) do
    local char, prev = line:sub(i, i), line:sub(i - 1, i - 1)
    if enclosing and char == enclosing and prev ~= "\\" then
      enclosing = nil
    elseif not enclosing and QUOTES[char] and not (char == "'" and prev:match "%w" and (not python or prev:match "[^frbuFRBU]")) then
      enclosing = char
    end
  end
  return enclosing ~= nil and (not quote_type or enclosing == quote_type)
end

local function count_char(line, char)
  return select(2, line:gsub(vim.pesc(char), ""))
end

-- Closers and openers are balanced around the cursor ("((  |))" moves, "((  |)" doesn't).
local function balanced_around(line, open, close, pos)
  local balance = 0
  for i = 1, #line do
    local char = line:sub(i, i)
    if char == open then
      balance = balance + 1
    elseif balance > 0 and char == close then
      balance = balance - 1
      if pos <= i and balance == 0 then
        break
      end
    end
  end
  return balance == 0
end

local function ts_blocked()
  if not config.check_ts then
    return false
  end
  local nodes = config.ts_config[vim.bo.filetype]
  if not nodes then
    return false
  end
  local ok, node = pcall(function()
    local parser = vim.treesitter.get_parser(0, nil, { error = false })
    if not parser then
      return nil
    end
    parser:parse()
    return vim.treesitter.get_node { ignore_injections = false }
  end)
  return ok and node ~= nil and vim.tbl_contains(nodes, node:type())
end

-- The next character blocks a pair when it matches ignored_next_char; non-ASCII letters count as word characters.
local function blocks_pair(next_char)
  if next_char == "" then
    return false
  end
  return next_char:match(config.ignored_next_char) ~= nil or (next_char:byte() > 127 and ("a"):match(config.ignored_next_char) ~= nil)
end

local function can_pair_bracket(char, close, ctx)
  if config.enable_bracket_in_quote and QUOTES[ctx.next] and in_quotes(ctx.line, ctx.col, ctx.next) then
    return true
  end
  if blocks_pair(ctx.next) then
    return false
  end
  if config.enable_check_bracket_line and (ctx.next == close or ctx.next == char) and count_char(ctx.line, char) ~= count_char(ctx.line, close) then
    return false
  end
  return not ts_blocked()
end

local function can_pair_quote(char, ctx)
  local ft = vim.bo.filetype
  if in_quotes(ctx.line, ctx.col) then
    return false
  end
  if blocks_pair(ctx.next) then
    return false
  end
  if char == "'" then
    if ft == "nix" then
      return false
    elseif ft == "rust" then
      if is_word(ctx.prev) or ctx.prev:match "[<&]" or ctx.next == ">" then -- lifetimes and generics
        return false
      end
    elseif ft == "python" and ctx.prev:match "[frbuFRBU]" then
      return true -- f'...' prefixed literal
    elseif is_word(ctx.prev) then
      return false -- don't
    end
  elseif char == '"' and ft == "vim" and ctx.before:match "^%s*$" then
    return false -- a comment, not a string
  end
  return not ts_blocked()
end

-- ========================
-- Keys
-- ========================
local function multi_rules()
  local ft = vim.bo.filetype
  return vim.tbl_filter(function(rule)
    return rule.fts[ft]
  end, MULTI)
end

local function pair_keys(open, close)
  local keys = open .. close .. KEY.left:rep(vim.fn.strchars(close))
  if config.break_undo then
    keys = KEY.undo .. keys .. KEY.undo
  end
  return esc(keys)
end

local function multi_pair(char, ctx)
  for _, rule in ipairs(multi_rules()) do
    local head = rule.open:sub(1, -2)
    if rule.open:sub(-1) == char and ctx.before:sub(-#head) == head then
      if not rule.repeated or (ctx.next ~= char and ctx.before:sub(-#head - 1, -#head - 1) ~= char) then
        return pair_keys(char, rule.close)
      end
    end
  end
end

--- The keys to feed for `char` typed in insert mode (used by the expr mappings in lua/keymaps.lua).
---@param char string
---@return string
function M.key(char)
  if not active() then
    return char
  end
  local ok, keys = pcall(function()
    local ctx = context()
    local multi = multi_pair(char, ctx)
    if multi then
      return multi
    end
    if CLOSERS[char] then
      if config.enable_moveright and ctx.next == char then
        if not config.enable_check_bracket_line or balanced_around(ctx.line, CLOSERS[char], char, ctx.col + 1) then
          return esc(KEY.right)
        end
      end
    elseif QUOTES[char] then
      if config.enable_moveright and ctx.next == char and (ctx.after == char or in_quotes(ctx.line, ctx.col, char)) then
        return esc(KEY.right)
      end
      if can_pair_quote(char, ctx) then
        return pair_keys(char, char)
      end
    elseif BRACKETS[char] and can_pair_bracket(char, BRACKETS[char], ctx) then
      return pair_keys(char, BRACKETS[char])
    end
    return char
  end)
  return ok and keys or char
end

-- Does <CR> between these two characters open the pair onto three lines?
local function expands_on_cr(ctx)
  local ft = vim.bo.filetype
  if BRACKETS[ctx.prev] == ctx.next and ctx.next ~= "" then
    return true
  end
  if FENCE_FTS[ft] and ctx.before:find "```.*$" and ctx.after:sub(1, 3) == "```" then
    return true
  end
  return TAG_FTS[ft] and ctx.before:match ">[%w%s]*$" ~= nil and ctx.after:match "^%s*</" ~= nil
end

--- <CR>: expands "{|}" (and fences, tags) onto three lines, else a plain <CR>.
---@return string
function M.cr()
  if not active() then
    return esc "<CR>"
  end
  if fn.pumvisible() == 1 then
    return esc(fn.complete_info({ "selected" }).selected ~= -1 and "<C-y>" or "<C-e><CR>")
  end
  local ok, expand = pcall(function()
    return expands_on_cr(context())
  end)
  if ok and expand then
    return esc(KEY.undo .. "<CR><Cmd>normal! ==<CR><Up><End><CR>")
  end
  return esc "<CR>"
end

--- <BS>: deletes both halves when the cursor sits inside an empty pair.
---@return string
function M.bs()
  if not active() then
    return esc "<BS>"
  end
  local ok, keys = pcall(function()
    local ctx = context()
    for _, rule in ipairs(multi_rules()) do
      if ctx.before:sub(-#rule.open) == rule.open and ctx.after:sub(1, #rule.close) == rule.close then
        return esc("<C-g>U" .. ("<BS>"):rep(vim.fn.strchars(rule.open)) .. ("<Del>"):rep(vim.fn.strchars(rule.close)))
      end
    end
    if ctx.prev ~= "" and ((BRACKETS[ctx.prev] and BRACKETS[ctx.prev] == ctx.next) or (QUOTES[ctx.prev] and ctx.prev == ctx.next)) then
      return esc "<C-g>U<BS><Del>"
    end
  end)
  return ok and keys or esc "<BS>"
end

-- ========================
-- Fast wrap
-- ========================
local function show_labels(row, line, labels)
  api.nvim_buf_clear_namespace(0, ns, 0, -1)
  local blank = line:gsub("[^ \t]", " ")
  local chunks, used = {}, 0
  for _, label in ipairs(labels) do
    chunks[#chunks + 1] = { blank:sub(used + 1, label.pos - 1), "Normal" }
    chunks[#chunks + 1] = { label.key, "AutopairsFastWrap" }
    used = label.pos
  end
  api.nvim_buf_set_extmark(0, ns, row, 0, { virt_lines = { chunks }, hl_mode = "blend" })
  vim.cmd.redraw()
end

local function read_key()
  local ok, key = pcall(fn.getcharstr)
  return ok and key ~= "\27" and key or nil
end

--- Move the closer next to the cursor to a spot further along the line, chosen with hint keys.
function M.fast_wrap()
  if not active() then
    return
  end
  local fw = config.fast_wrap
  local ctx = context()
  local close = BRACKETS[ctx.prev] or (QUOTES[ctx.prev] and ctx.prev)
  if not close or not vim.tbl_contains(fw.chars, ctx.prev) then
    return
  end
  local row = api.nvim_win_get_cursor(0)[1] - 1
  local line = ctx.line
  local has_closer = ctx.next == close

  local candidates = {}
  for i = ctx.col + (has_closer and 2 or 1), #line do
    local char = line:sub(i, i)
    if #candidates < #fw.keys and (char:match(fw.pattern) or (char == " " and line:sub(i - 1, i):match "%w")) then
      candidates[#candidates + 1] = { pos = i, key = fw.keys:sub(#candidates + 1, #candidates + 1) }
    end
  end
  candidates[#candidates + 1] = { pos = #line + 1, key = fw.end_key, finish = true }

  local function place(after_byte, move)
    local text = line
    if has_closer then
      text = text:sub(1, ctx.col) .. text:sub(ctx.col + 2)
      after_byte = after_byte - 1
    end
    api.nvim_set_current_line(text:sub(1, after_byte) .. close .. text:sub(after_byte + 1))
    api.nvim_win_set_cursor(0, { row + 1, move and (fw.cursor_pos_before and after_byte or after_byte + 1) or ctx.col })
  end

  show_labels(row, line, candidates)
  local first = read_key()
  api.nvim_buf_clear_namespace(0, ns, 0, -1)
  if not first then
    return
  end
  for _, target in ipairs(candidates) do
    if first:lower() == target.key then
      if target.finish then
        return place(#line, false)
      end
      show_labels(row, line, { { pos = target.pos - 1, key = fw.before_key }, { pos = target.pos + 1, key = fw.after_key } })
      local second = read_key()
      api.nvim_buf_clear_namespace(0, ns, 0, -1)
      if second and (second:lower() == fw.before_key or second:lower() == fw.after_key) then
        local before = second:lower() == fw.before_key
        return place(before and target.pos - 1 or target.pos, second ~= second:lower())
      end
      return
    end
  end
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

local function set_enabled(value, buffer_only)
  if buffer_only then
    vim.b.autopairs_disable = not value or nil
  else
    config.enabled = value
  end
  vim.notify(("autopairs: %s%s"):format(value and "enabled" or "disabled", buffer_only and " (this buffer)" or ""))
end

command("AutopairsEnable", function(o)
  set_enabled(true, o.bang)
end, "Enable autopairs (! = only this buffer)", { bang = true })

command("AutopairsDisable", function(o)
  set_enabled(false, o.bang)
end, "Disable autopairs (! = only this buffer)", { bang = true })

command("AutopairsToggle", function(o)
  local on = o.bang and vim.b.autopairs_disable or not config.enabled
  set_enabled(on and true or false, o.bang)
end, "Toggle autopairs (! = only this buffer)", { bang = true })

command("AutopairsFastWrap", M.fast_wrap, "Move the closer next to the cursor with hint keys")

-- ========================
-- Autocommands
-- ========================
-- theme.lua sorts after this file, so wait for it before reading the palette.
api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, {
  group = group,
  callback = function()
    vim.schedule(apply_highlights)
  end,
})

apply_highlights()
M.config = config
