-- git-ecosystem.lua
-- Everything git in one file, with the shared palette and one set of commands:
--   * merge conflicts: detect, highlight and resolve markers, in the spirit of akinsho/git-conflict.nvim
--   * signs, hunks, staging, previews, diff views: lewis6991/gitsigns.nvim
--   * blame virtual text, popups, commit / file URLs: f-person/git-blame.nvim
--   * inline diff against the index: YouSame2/inlinediff-nvim
-- The conflict section works on the buffer text itself (no git calls except for the project-wide list); the
-- sections after it share one attached-buffer model. Keymaps live in lua/keymaps.lua.
if vim.g.loaded_git_ecosystem_plugin then
  return
end
vim.g.loaded_git_ecosystem_plugin = true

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

-- ===========================================================================
-- Git signs, hunks, blame and inline diff
-- Following lewis6991/gitsigns.nvim, f-person/git-blame.nvim and YouSame2/inlinediff-nvim, folded into this
-- file. One attached-buffer model feeds them all: the buffer is diffed against the index (or a chosen
-- revision) and everything below renders or acts on those hunks. Keymaps live in lua/keymaps.lua.
-- ===========================================================================

-- ========================
-- Git configuration
-- ========================
local git_config = {
  signs = { add = "┃", change = "┃", delete = "_", topdelete = "‾", changedelete = "~", untracked = "┆" },
  signs_staged_enable = true, -- dimmer signs for what is already in the index
  signcolumn = true,
  numhl = false,
  linehl = false,
  word_diff = false, -- highlight the changed characters of changed lines
  show_deleted = false, -- show removed lines as virtual lines
  attach_to_untracked = false,
  sign_priority = 6,
  update_debounce = 100,
  max_file_length = 40000, -- longer buffers are not attached
  watch_gitdir = true, -- follow external stage / commit / checkout
  ignored_filetypes = { "gitcommit", "gitrebase" },
  navigation = { wrap = true, foldopen = true, message = true },
  preview = { zindex = 40, max_height = 20, max_width = 100 },
  blame = {
    enabled = true, -- virtual text with the blame of the cursor line
    template = "  <author> • <date> • <summary>", -- <author> <committer> <date> <committer-date> <summary> <sha>
    date_format = "%r", -- %r is relative, anything else goes to os.date
    message_when_not_committed = "  Not Committed Yet",
    highlight = "GitSignsCurrentLineBlame",
    virtual_text_column = nil, -- start the text at this column instead of the end of the line
    ignored_filetypes = {},
    delay = 250,
    max_summary_length = 0, -- 0 = whole summary
    max_lines = 20000,
    window_width = 44, -- the :GitBlame column
    remote_name = "origin",
    remote_domains = {}, -- ["git.example.com"] = "github" | "gitlab" | "bitbucket" | "sourcehut" | "forgejo" | "azure"
    use_blame_commit_file_urls = false,
    clipboard_register = "+",
  },
}

local DIFF_OPTS = { result_type = "indices", algorithm = "myers", indent_heuristic = true, linematch = 60 }
local text_diff = (vim.text and vim.text.diff) or vim.diff

-- ========================
-- Git state
-- ========================
local gs = {} -- the gitsigns-like API, registered as package.loaded.gitsigns (plugin/neominimap.lua reads it)
package.loaded.gitsigns = gs
gs.config = git_config
local gb = {} -- git-blame-like API, package.loaded.gitblame
package.loaded.gitblame = gb
local idiff = { enabled = false } -- package.loaded.inlinediff
package.loaded.inlinediff = idiff

local git_buf = {} -- [buf] = attached buffer, see gs.attach
local git_attaching = {}
local git_watch = {} -- [gitdir] = { handle, timer, count }
local render_version = 0 -- bumped by every display toggle, so cached hunks are drawn again

local ns_signs = api.nvim_create_namespace "git_signs"
local ns_staged = api.nvim_create_namespace "git_signs_staged"
local ns_view = api.nvim_create_namespace "git_view" -- word diff, deleted lines, inline diff
local ns_preview = api.nvim_create_namespace "git_preview"
local ns_blame = api.nvim_create_namespace "git_blame"
local git_group = api.nvim_create_augroup("GitCustom", { clear = true })

local function gnotify(msg, level)
  vim.notify("git: " .. msg, level or vim.log.levels.INFO)
end

local function resolve(buf)
  return (buf == nil or buf == 0) and api.nvim_get_current_buf() or buf
end

-- ========================
-- Git highlights
-- ========================
-- theme.lua already defines GitSignsAdd / Change / Delete / Changedelete / Topdelete,
-- GitSignsCurrentLineBlame and the two preview groups; the rest is derived from the palette here.
local git_fallback = {
  bg0 = "#0a0612",
  bg1 = "#1a122e",
  red = "#ff9f1c",
  green = "#52eb9e",
  yellow = "#f5bc69",
  blue = "#4deeea",
  purple = "#d94f90",
  aqua = "#50ecc4",
  orange = "#ff9f1c",
  gray = "#7e8293",
  dark_red = "#472c14",
  dark_green = "#1c3f35",
  dark_aqua = "#1c403e",
}
local BLAME_COLORS = { "blue", "green", "yellow", "purple", "aqua", "orange" }

local function git_color(key)
  local palette = _G.__colorscheme_palette or {}
  return palette[key] or git_fallback[key] or fallback_palette[key]
end

local function apply_git_highlights()
  local bg0 = git_color "bg0"
  local function set(name, hl)
    api.nvim_set_hl(0, name, hl)
  end
  local function default(name, hl)
    api.nvim_set_hl(0, name, vim.tbl_extend("force", hl, { default = true }))
  end
  -- Signs: the theme's groups when present, derived ones otherwise; staged signs are the same colours, dimmed.
  local kinds = { Add = "green", Change = "orange", Delete = "red", Topdelete = "red", Changedelete = "orange" }
  for kind, key in pairs(kinds) do
    default("GitSigns" .. kind, { fg = git_color(key) })
    set("GitSignsStaged" .. kind, { fg = blend(git_color(key), bg0, 0.45) })
    default("GitSigns" .. kind .. "Nr", { link = "GitSigns" .. kind })
  end
  default("GitSignsUntracked", { link = "GitSignsAdd" })
  default("GitSignsUntrackedNr", { link = "GitSignsUntracked" })
  default("GitSignsAddLn", { link = "DiffAdd" })
  default("GitSignsChangeLn", { link = "DiffChange" })
  default("GitSignsChangedeleteLn", { link = "DiffChange" })
  default("GitSignsDeleteLn", { link = "DiffDelete" })
  default("GitSignsTopdeleteLn", { link = "DiffDelete" })
  default("GitSignsUntrackedLn", { link = "DiffAdd" })
  default("GitSignsCurrentLineBlame", { fg = git_color "gray", italic = true })
  default("GitSignsAddPreview", { fg = git_color "green", bg = git_color "bg1" })
  default("GitSignsDeletePreview", { fg = git_color "red", bg = git_color "bg1" })
  -- Inline diff (the four groups of inlinediff-nvim) and what shares them.
  set("InlineDiffAddContext", { bg = git_color "dark_green" })
  set("InlineDiffAddChange", { bg = blend(git_color "green", bg0, 0.4) })
  set("InlineDiffDeleteContext", { bg = git_color "dark_red" })
  set("InlineDiffDeleteChange", { bg = blend(git_color "red", bg0, 0.4) })
  set("GitSignsAddInline", { link = "InlineDiffAddChange" })
  set("GitSignsDeleteInline", { link = "InlineDiffDeleteChange" })
  set("GitSignsDeleteVirtLn", { link = "InlineDiffDeleteContext" })
  -- Blame window: one colour per commit.
  for i, key in ipairs(BLAME_COLORS) do
    set("GitBlameCommit" .. i, { fg = git_color(key) })
  end
  set("GitBlameUncommitted", { fg = git_color "gray", italic = true })
  set("GitBlameBar", { fg = git_color "gray" })
end

-- ========================
-- Git helpers
-- ========================
-- Run git in `root`, asynchronously; `cb` gets the vim.SystemCompleted table on the main loop.
local function git_run(root, args, opts, cb)
  local cmd = vim.list_extend({ "git", "--no-pager", "--no-optional-locks", "-c", "core.quotepath=off", "-C", root }, args)
  local ok, err = pcall(vim.system, cmd, { text = true, stdin = opts and opts.stdin }, vim.schedule_wrap(cb))
  if not ok then
    cb { code = 127, stdout = "", stderr = tostring(err) }
  end
end

local function text_lines(text)
  local lines = vim.split(text, "\n", { plain = true })
  if lines[#lines] == "" then
    lines[#lines] = nil
  end
  return lines
end

local function lines_text(lines)
  return #lines > 0 and (table.concat(lines, "\n") .. "\n") or ""
end

-- `~1` and `^` are shorthands for `HEAD~1` and `HEAD^`.
local function normalize_rev(rev)
  if rev and rev:find "^[~^]" then
    return "HEAD" .. rev
  elseif rev == "" then
    return nil
  end
  return rev
end

local function compute_hunks(base_text, base_lines, buf_text)
  local ok, indices = pcall(text_diff, base_text, buf_text, DIFF_OPTS)
  local hunks = {}
  for _, d in ipairs(ok and type(indices) == "table" and indices or {}) do
    local sa, ca, sb, cb = d[1], d[2], d[3], d[4]
    hunks[#hunks + 1] = {
      type = ca == 0 and "add" or (cb == 0 and "delete" or "change"),
      removed = { start = sa, count = ca, lines = ca > 0 and vim.list_slice(base_lines, sa, sa + ca - 1) or {} },
      added = { start = sb, count = cb },
      head = ("@@ -%d%s +%d%s @@"):format(sa, ca == 1 and "" or ("," .. ca), sb, cb == 1 and "" or ("," .. cb)),
    }
  end
  return hunks
end

-- The sign each line of a hunk gets: { lnum, kind }.
local function hunk_signs(h, untracked)
  local signs, a = {}, h.added
  if h.type == "delete" then
    signs[1] = { math.max(a.start, 1), a.start == 0 and "topdelete" or "delete" }
    return signs
  end
  for i = 0, a.count - 1 do
    local kind = h.type == "add" and "add" or "change"
    if h.type == "change" and i >= h.removed.count then
      kind = "add"
    elseif h.type == "change" and h.removed.count > a.count and i == a.count - 1 then
      kind = "changedelete"
    end
    signs[#signs + 1] = { a.start + i, untracked and "untracked" or kind }
  end
  return signs
end

local function hunk_range(h)
  local first = math.max(h.added.start, 1)
  return first, h.type == "delete" and first or (h.added.start + h.added.count - 1)
end

-- The hunk under `lnum`; the line after a deletion sign counts for the deletion too.
local function hunk_at(att, lnum)
  for _, h in ipairs(att.hunks or {}) do
    local first, last = hunk_range(h)
    if lnum >= first and lnum <= last then
      return h
    end
  end
  for _, h in ipairs(att.hunks or {}) do
    if h.type == "delete" and lnum == math.max(h.added.start, 1) + 1 then
      return h
    end
  end
end

local function kind_name(kind)
  return kind:sub(1, 1):upper() .. kind:sub(2)
end

-- ========================
-- Inline rendering (shared by the inline diff, word diff, deleted lines and the inline preview)
-- ========================
local MAX_CHAR_DIFF = 500 -- longer lines get the whole-line colour only
local PADDING = string.rep(" ", 400)

local function split_chars(s)
  local starts = vim.str_utf_pos(s)
  local chars = {}
  for i, from in ipairs(starts) do
    chars[i] = s:sub(from, (starts[i + 1] or (#s + 1)) - 1)
  end
  return chars
end

-- Which characters of `old` and `new` differ: two lists of { first, last } character indices, or nil.
local function char_changes(old, new)
  if old == "" or new == "" or #old > MAX_CHAR_DIFF or #new > MAX_CHAR_DIFF then
    return nil
  end
  local oc, nc = split_chars(old), split_chars(new)
  local ok, idx = pcall(text_diff, table.concat(oc, "\n"), table.concat(nc, "\n"), {
    result_type = "indices",
    algorithm = "minimal",
    ctxlen = 0,
    interhunkctxlen = 4,
    indent_heuristic = false,
    linematch = 0,
  })
  if not ok or type(idx) ~= "table" or #idx == 0 then
    return nil
  end
  local from_old, from_new, n_old, n_new = {}, {}, 0, 0
  for _, d in ipairs(idx) do
    if d[2] > 0 then
      from_old[#from_old + 1] = { d[1], d[1] + d[2] - 1 }
      n_old = n_old + d[2]
    end
    if d[4] > 0 then
      from_new[#from_new + 1] = { d[3], d[3] + d[4] - 1 }
      n_new = n_new + d[4]
    end
  end
  return { old = from_old, new = from_new, whole_old = n_old >= #oc, whole_new = n_new >= #nc, old_chars = oc, new_chars = nc }
end

-- Virtual-line chunks for a removed line, the changed characters in the stronger colour.
local function removed_chunks(text, ranges, chars)
  local tab = string.rep(" ", vim.bo.tabstop)
  local chunks = {}
  local function add(from, to, hl)
    if to >= from then
      chunks[#chunks + 1] = { table.concat(chars, "", from, to):gsub("\t", tab), hl }
    end
  end
  if not ranges or #ranges == 0 then
    chunks[1] = { text:gsub("\t", tab), "InlineDiffDeleteContext" }
  else
    local at = 1
    for _, r in ipairs(ranges) do
      add(at, r[1] - 1, "InlineDiffDeleteContext")
      add(r[1], r[2], "InlineDiffDeleteChange")
      at = r[2] + 1
    end
    add(at, #chars, "InlineDiffDeleteContext")
  end
  chunks[#chunks + 1] = { PADDING, "InlineDiffDeleteContext" }
  return chunks
end

--- Draw one hunk inline. opts: removed (virtual lines), added_bg (background on the new lines), chars (changed characters).
local function render_hunk(buf, ns, h, buf_lines, opts)
  local a, r = h.added, h.removed
  local row = math.max(a.start - 1, 0)
  local virt = {}
  for i = 1, r.count do
    local old, new = r.lines[i], (i <= a.count) and buf_lines[a.start + i - 1] or nil
    local change = opts.chars and new and char_changes(old, new) or nil
    if change and not change.whole_new then
      local byte = 0
      local starts = vim.str_utf_pos(new)
      for _, range in ipairs(change.new) do
        byte = starts[range[1]] - 1
        local stop = (starts[range[2] + 1] or (#new + 1)) - 1
        pcall(api.nvim_buf_set_extmark, buf, ns, a.start + i - 2, byte, { end_col = stop, hl_group = "GitSignsAddInline", priority = 120 })
      end
    end
    if opts.removed then
      local chars = change and change.old_chars or split_chars(old)
      virt[#virt + 1] = removed_chunks(old, change and not change.whole_old and change.old or nil, chars)
    end
  end
  if opts.added_bg then
    for i = 0, a.count - 1 do
      pcall(api.nvim_buf_set_extmark, buf, ns, a.start - 1 + i, 0, { line_hl_group = "InlineDiffAddContext", priority = 100 })
    end
  end
  if #virt > 0 then
    local above = a.count > 0 or a.start == 0
    pcall(api.nvim_buf_set_extmark, buf, ns, row, 0, { virt_lines = virt, virt_lines_above = above })
  end
end

-- ========================
-- Attach, load and update
-- ========================
local git_update, git_load

local function git_eligible(buf)
  if not (api.nvim_buf_is_valid(buf) and api.nvim_buf_is_loaded(buf)) then
    return false
  end
  local bo = vim.bo[buf]
  local name = api.nvim_buf_get_name(buf)
  return bo.buftype == ""
    and name ~= ""
    and not vim.tbl_contains(git_config.ignored_filetypes, bo.filetype)
    and api.nvim_buf_line_count(buf) <= git_config.max_file_length
    and uv.fs_stat(name) ~= nil
end

local function git_fire(buf)
  pcall(api.nvim_exec_autocmds, "User", { pattern = "GitSignsUpdate", data = { buffer = buf }, modeline = false })
end

local function git_unwatch(att)
  local w = git_watch[att.gitdir]
  if not w then
    return
  end
  w.count = w.count - 1
  if w.count <= 0 then
    git_watch[att.gitdir] = nil
    w.timer:stop()
    w.timer:close()
    w.handle:stop()
    w.handle:close()
  end
end

local function git_reload_repo(gitdir)
  for _, att in pairs(git_buf) do
    if att.gitdir == gitdir then
      git_load(att)
    end
  end
end

local function git_watch_dir(att)
  if not git_config.watch_gitdir then
    return
  end
  local w = git_watch[att.gitdir]
  if w then
    w.count = w.count + 1
    return
  end
  local handle, timer = uv.new_fs_event(), uv.new_timer()
  if not (handle and timer) then
    return
  end
  w = { handle = handle, timer = timer, count = 1 }
  local gitdir = att.gitdir
  local ok = pcall(handle.start, handle, gitdir, {}, function(err, name)
    if not err and (name == "index" or name == "HEAD" or name == "MERGE_HEAD") then
      timer:stop()
      timer:start(
        150,
        0,
        vim.schedule_wrap(function()
          git_reload_repo(gitdir)
        end)
      )
    end
  end)
  if ok then
    git_watch[gitdir] = w
  else
    timer:close()
    handle:close()
  end
end

-- Read the base text (index, or the chosen revision), HEAD (for staged signs) and the branch name.
function git_load(att, on_done)
  local pending, base, head, branch = 3, nil, nil, nil
  local function finished()
    pending = pending - 1
    if pending > 0 then
      return
    end
    if not api.nvim_buf_is_valid(att.buf) then
      return on_done and on_done(false)
    end
    if base then
      att.untracked = false
    elseif git_config.attach_to_untracked and not att.rev then
      att.untracked, base = true, ""
    else
      return on_done and on_done(false)
    end
    att.base_text, att.base_lines, att.base_eol = base, text_lines(base), base == "" or base:sub(-1) == "\n"
    att.head_text = head
    att.head_lines = head and text_lines(head) or nil
    att.head = branch
    att.version = (att.version or 0) + 1
    vim.b[att.buf].gitsigns_head = branch
    git_update(att)
    if on_done then
      on_done(true)
    end
  end
  git_run(att.root, { "branch", "--show-current" }, nil, function(res)
    branch = vim.trim(res.stdout or "")
    if branch ~= "" then
      return finished()
    end
    git_run(att.root, { "rev-parse", "--short", "HEAD" }, nil, function(r)
      branch = r.code == 0 and vim.trim(r.stdout) or ""
      finished()
    end)
  end)
  local function read(spec, fallback, cb)
    git_run(att.root, { "show", spec }, nil, function(res)
      if res.code == 0 then
        return cb(res.stdout)
      end
      if fallback then
        return read(fallback, nil, cb)
      end
      cb(nil)
    end)
  end
  if att.rev then
    read(att.rev .. ":" .. att.rel, nil, function(text)
      base = text
      finished()
    end)
  else
    read(":0:" .. att.rel, "HEAD:" .. att.rel, function(text)
      base = text
      finished()
    end)
  end
  if att.rev then
    finished()
  else
    read("HEAD:" .. att.rel, nil, function(text)
      head = text
      finished()
    end)
  end
end

local function git_clear(att)
  for _, ns in ipairs { ns_signs, ns_staged, ns_view } do
    pcall(api.nvim_buf_clear_namespace, att.buf, ns, 0, -1)
  end
end

local function status_counts(hunks)
  local added, changed, removed = 0, 0, 0
  for _, h in ipairs(hunks) do
    local ca, cb = h.removed.count, h.added.count
    if h.type == "add" then
      added = added + cb
    elseif h.type == "delete" then
      removed = removed + ca
    else
      changed = changed + math.min(ca, cb)
      added = added + math.max(0, cb - ca)
      removed = removed + math.max(0, ca - cb)
    end
  end
  return { added = added, changed = changed, removed = removed }
end

local function git_status(att)
  local dict = status_counts(att.hunks)
  dict.head, dict.root, dict.gitdir = att.head, att.root, att.gitdir
  vim.b[att.buf].gitsigns_status_dict = dict
  local parts = {}
  for _, p in ipairs { { "+", dict.added }, { "~", dict.changed }, { "-", dict.removed } } do
    if p[2] > 0 then
      parts[#parts + 1] = p[1] .. p[2]
    end
  end
  vim.b[att.buf].gitsigns_status = table.concat(parts, " ")
end

local function place_signs(att, ns, signs, prefix, taken)
  local cfg = git_config
  for _, sign in ipairs(signs) do
    local lnum, kind = sign[1], sign[2]
    if not (taken and taken[lnum]) then
      local name = kind_name(kind)
      local mark = {
        sign_text = cfg.signs[kind],
        sign_hl_group = prefix .. name,
        priority = cfg.sign_priority,
      }
      if not cfg.signcolumn then
        mark.sign_text, mark.sign_hl_group = nil, nil
      end
      if cfg.numhl then
        mark.number_hl_group = "GitSigns" .. name .. "Nr"
      end
      if cfg.linehl and prefix == "GitSigns" then
        mark.line_hl_group = "GitSigns" .. name .. "Ln"
      end
      pcall(api.nvim_buf_set_extmark, att.buf, ns, lnum - 1, 0, mark)
    end
  end
end

local function git_render(att, buf_lines, staged_hunks)
  git_clear(att)
  local taken = {}
  local untracked = att.untracked
  for _, h in ipairs(att.hunks) do
    local signs = hunk_signs(h, untracked)
    for _, sign in ipairs(signs) do
      taken[sign[1]] = true
    end
    place_signs(att, ns_signs, signs, "GitSigns")
  end
  if git_config.signs_staged_enable and staged_hunks then
    for _, h in ipairs(staged_hunks) do
      place_signs(att, ns_staged, hunk_signs(h), "GitSignsStaged", taken)
    end
  end
  if idiff.enabled then
    for _, h in ipairs(att.hunks) do
      render_hunk(att.buf, ns_view, h, buf_lines, { removed = true, added_bg = true, chars = true })
    end
  elseif git_config.word_diff or git_config.show_deleted then
    for _, h in ipairs(att.hunks) do
      render_hunk(att.buf, ns_view, h, buf_lines, { removed = git_config.show_deleted, chars = git_config.word_diff })
    end
  end
end

-- Diff the buffer against its base and redraw; cached by changedtick, base version and display toggles.
function git_update(att)
  local buf = att.buf
  if git_buf[buf] ~= att or not api.nvim_buf_is_valid(buf) or not att.base_text then
    return
  end
  local signature = table.concat({ api.nvim_buf_get_changedtick(buf), att.version or 0, render_version }, ":")
  if att.signature == signature then
    return
  end
  att.signature = signature
  local buf_lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local buf_text = lines_text(buf_lines)
  att.hunks = compute_hunks(att.base_text, att.base_lines, buf_text)
  local staged
  if att.head_text and git_config.signs_staged_enable and not att.rev then
    staged = compute_hunks(att.head_text, att.head_lines, buf_text)
  end
  git_render(att, buf_lines, staged)
  git_status(att)
  git_fire(buf)
end

local function git_schedule_update(att)
  if not att.timer then
    att.timer = uv.new_timer()
  end
  att.timer:stop()
  att.timer:start(
    git_config.update_debounce,
    0,
    vim.schedule_wrap(function()
      git_update(att)
    end)
  )
end

function gs.detach(buf)
  buf = resolve(buf)
  local att = git_buf[buf]
  if not att then
    return
  end
  git_buf[buf] = nil
  if att.timer then
    att.timer:stop()
    att.timer:close()
  end
  git_unwatch(att)
  if api.nvim_buf_is_valid(buf) then
    git_clear(att)
    api.nvim_buf_clear_namespace(buf, ns_blame, 0, -1)
    vim.b[buf].gitsigns_status_dict, vim.b[buf].gitsigns_status, vim.b[buf].gitsigns_head = nil, nil, nil
  end
  gb.forget(buf)
  git_fire(buf)
end

function gs.attach(buf)
  buf = resolve(buf)
  if git_buf[buf] or git_attaching[buf] or not git_eligible(buf) then
    return
  end
  local path = uv.fs_realpath(api.nvim_buf_get_name(buf))
  if not path then
    return
  end
  git_attaching[buf] = true
  git_run(vim.fs.dirname(path), { "rev-parse", "--show-toplevel", "--absolute-git-dir" }, nil, function(res)
    local root, gitdir = (res.stdout or ""):match "^(.-)\n(.-)\n"
    if res.code ~= 0 or not root or path:sub(1, #root + 1) ~= root .. "/" then
      git_attaching[buf] = nil
      return
    end
    local att = { buf = buf, root = root, gitdir = gitdir, rel = path:sub(#root + 2), rev = gs.global_rev, stage_stack = {} }
    git_load(att, function(ok)
      git_attaching[buf] = nil
      if not ok or git_buf[buf] then
        return
      end
      git_buf[buf] = att
      git_watch_dir(att)
      git_update(att)
      api.nvim_buf_attach(buf, false, {
        on_lines = function()
          if git_buf[buf] ~= att then
            return true
          end
          git_schedule_update(att)
        end,
        on_reload = function()
          if git_buf[buf] == att then
            git_schedule_update(att)
          end
        end,
        on_detach = function()
          if git_buf[buf] == att then
            vim.schedule(function()
              gs.detach(buf)
            end)
          end
        end,
      })
    end)
  end)
end

--- Re-read the index / base revision of every attached buffer (or of `buf` only).
function gs.refresh(buf)
  for b, att in pairs(git_buf) do
    if not buf or b == resolve(buf) then
      git_load(att)
    end
  end
end

--- Hunks of an attached buffer, in the shape plugin/neominimap.lua expects.
function gs.get_hunks(buf)
  local att = git_buf[resolve(buf)]
  if not att then
    return nil
  end
  return vim
    .iter(att.hunks or {})
    :map(function(h)
      return { type = h.type, head = h.head, added = h.added, removed = h.removed }
    end)
    :totable()
end

local function attached(buf)
  local att = git_buf[resolve(buf)]
  if not att or not att.hunks then
    gnotify("buffer is not tracked by git", vim.log.levels.WARN)
    return nil
  end
  return att
end

-- ========================
-- Hunk navigation
-- ========================
local function sorted_hunks(att)
  local list = vim.deepcopy(att.hunks)
  table.sort(list, function(a, b)
    return hunk_range(a) < hunk_range(b)
  end)
  return list
end

local function nav_hunk(forward, count)
  local att = attached(0)
  if not att then
    return
  end
  local hunks = sorted_hunks(att)
  if #hunks == 0 then
    return gnotify "no hunks"
  end
  local nav = git_config.navigation
  local lnum = api.nvim_win_get_cursor(0)[1]
  local index
  for i = forward and 1 or #hunks, forward and #hunks or 1, forward and 1 or -1 do
    local first = hunk_range(hunks[i])
    if (forward and first > lnum) or (not forward and first < lnum) then
      index = i
      break
    end
  end
  local step = forward and 1 or -1
  for n = 1, math.max(count, 1) do
    if index and n > 1 then
      index = index + step
    end
    if not index or index < 1 or index > #hunks then
      if not nav.wrap then
        if nav.message then
          gnotify "no more hunks"
        end
        return
      end
      index = forward and 1 or #hunks
    end
  end
  local target = hunk_range(hunks[index])
  vim.cmd "normal! m'"
  api.nvim_win_set_cursor(0, { math.min(target, api.nvim_buf_line_count(0)), 0 })
  vim.cmd "normal! ^"
  if nav.foldopen then
    vim.cmd "normal! zv"
  end
end

function gs.next_hunk(count)
  nav_hunk(true, count or 1)
end

function gs.prev_hunk(count)
  nav_hunk(false, count or 1)
end

-- ========================
-- Hunk selection and staging
-- ========================
-- The part of hunk `h` that lies in buffer lines top..bot (the whole hunk when the range covers it).
local function partial_hunk(h, top, bot)
  local a, r = h.added, h.removed
  if h.type == "delete" then
    local pos = math.max(a.start, 1)
    return (pos >= top and pos <= bot) and h or nil
  end
  local first, last = math.max(top, a.start), math.min(bot, a.start + a.count - 1)
  if first > last then
    return nil
  end
  if first == a.start and last == a.start + a.count - 1 then
    return h
  end
  local i0, i1 = first - a.start, last - a.start
  local r1 = i1 >= a.count - 1 and r.count - 1 or i1 -- the last added line also takes the leftover removed lines
  local rn = (i0 < r.count) and (math.min(r1, r.count - 1) - i0 + 1) or 0
  local rstart = r.start
  if r.count > 0 then
    rstart = rn > 0 and (r.start + i0) or (r.start + math.min(i0, r.count) - 1)
  end
  return {
    type = rn > 0 and "change" or "add",
    removed = { start = rstart, count = rn, lines = rn > 0 and vim.list_slice(r.lines, i0 + 1, i0 + rn) or {} },
    added = { start = first, count = last - first + 1 },
  }
end

local function hunks_in_range(att, top, bot)
  local out = {}
  for _, h in ipairs(att.hunks) do
    local part = partial_hunk(h, top, bot)
    if part then
      out[#out + 1] = part
    end
  end
  table.sort(out, function(x, y)
    return x.removed.start < y.removed.start
  end)
  return out
end

-- `range` is { top, bot } for a visual selection or a ranged command, nil for the hunk under the cursor.
local function target_hunks(att, range)
  if range then
    return hunks_in_range(att, math.min(range[1], range[2]), math.max(range[1], range[2]))
  end
  local lnum = api.nvim_win_get_cursor(0)[1]
  local h = hunk_at(att, lnum)
  return h and { h } or {}
end

local function build_patch(att, hunks, buf_lines)
  local rel = att.rel
  local suffix = rel:find " " and "\t" or ""
  local out = { ("diff --git a/%s b/%s"):format(rel, rel), ("--- a/%s%s"):format(rel, suffix), ("+++ b/%s%s"):format(rel, suffix) }
  local no_eol = "\\ No newline at end of file"
  local buf_eol = vim.bo[att.buf].eol or vim.bo[att.buf].fixeol
  local delta = 0
  for _, h in ipairs(hunks) do
    local r, a = h.removed, h.added
    local new_start = r.start + delta
    if r.count == 0 then
      new_start = new_start + 1
    elseif a.count == 0 then
      new_start = new_start - 1
    end
    out[#out + 1] = ("@@ -%d,%d +%d,%d @@"):format(r.start, r.count, new_start, a.count)
    for _, line in ipairs(r.lines) do
      out[#out + 1] = "-" .. line
    end
    if r.count > 0 and not att.base_eol and r.start + r.count - 1 >= #att.base_lines then
      out[#out + 1] = no_eol
    end
    for i = 0, a.count - 1 do
      out[#out + 1] = "+" .. (buf_lines[a.start + i] or "")
    end
    if a.count > 0 and not buf_eol and a.start + a.count - 1 >= #buf_lines then
      out[#out + 1] = no_eol
    end
    delta = delta + a.count - r.count
  end
  return table.concat(out, "\n") .. "\n"
end

local function apply_patch(att, patch, reverse, on_applied)
  local args = { "apply", "--cached", "--whitespace=nowarn", "--unidiff-zero" }
  if reverse then
    args[#args + 1] = "--reverse"
  end
  args[#args + 1] = "-"
  git_run(att.root, args, { stdin = patch }, function(res)
    if res.code ~= 0 then
      return gnotify("git apply failed: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
    end
    if on_applied then
      on_applied()
    end
    git_load(att)
  end)
end

function gs.stage_hunk(range)
  local att = attached(0)
  if not att then
    return
  end
  if att.untracked then
    return gnotify("untracked file: stage the whole buffer instead", vim.log.levels.WARN)
  end
  local hunks = target_hunks(att, range)
  if #hunks == 0 then
    return gnotify "no hunk to stage"
  end
  local patch = build_patch(att, hunks, api.nvim_buf_get_lines(att.buf, 0, -1, false))
  apply_patch(att, patch, false, function()
    att.stage_stack[#att.stage_stack + 1] = patch
  end)
end

function gs.undo_stage_hunk()
  local att = attached(0)
  if not att then
    return
  end
  local patch = table.remove(att.stage_stack)
  if not patch then
    return gnotify "nothing to unstage"
  end
  apply_patch(att, patch, true)
end

function gs.reset_hunk(range)
  local att = attached(0)
  if not att then
    return
  end
  local hunks = target_hunks(att, range)
  if #hunks == 0 then
    return gnotify "no hunk to reset"
  end
  for i = #hunks, 1, -1 do -- bottom up, so the line numbers above stay valid
    local a, r = hunks[i].added, hunks[i].removed
    local first = a.count > 0 and (a.start - 1) or a.start
    api.nvim_buf_set_lines(att.buf, first, first + a.count, false, r.lines)
  end
  local top = hunk_range(hunks[1])
  pcall(api.nvim_win_set_cursor, 0, { math.min(top, api.nvim_buf_line_count(att.buf)), 0 })
end

function gs.stage_buffer()
  local att = attached(0)
  if not att then
    return
  end
  local text = lines_text(api.nvim_buf_get_lines(att.buf, 0, -1, false))
  git_run(att.root, { "hash-object", "-w", "--path=" .. att.rel, "--stdin" }, { stdin = text }, function(res)
    local sha = vim.trim(res.stdout or "")
    if res.code ~= 0 or sha == "" then
      return gnotify("hash-object failed: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
    end
    git_run(att.root, { "ls-files", "-s", "--", att.rel }, nil, function(ls)
      local mode = (ls.stdout or ""):match "^(%d+)" or "100644"
      git_run(att.root, { "update-index", "--add", "--cacheinfo", ("%s,%s,%s"):format(mode, sha, att.rel) }, nil, function(up)
        if up.code ~= 0 then
          return gnotify("update-index failed: " .. vim.trim(up.stderr or ""), vim.log.levels.ERROR)
        end
        git_load(att)
      end)
    end)
  end)
end

function gs.reset_buffer()
  local att = attached(0)
  if att then
    api.nvim_buf_set_lines(att.buf, 0, -1, false, att.base_lines)
  end
end

function gs.reset_buffer_index()
  local att = attached(0)
  if not att then
    return
  end
  git_run(att.root, { "reset", "-q", "--", att.rel }, nil, function(res)
    if res.code ~= 0 then -- no HEAD yet: the file was only ever added
      return git_run(att.root, { "rm", "--cached", "-q", "--", att.rel }, nil, function()
        git_load(att)
      end)
    end
    git_load(att)
  end)
end

function gs.select_hunk()
  local att = attached(0)
  if not att then
    return
  end
  local h = hunk_at(att, api.nvim_win_get_cursor(0)[1])
  if not h then
    return
  end
  local first, last = hunk_range(h)
  vim.cmd(("normal! %dGV%dG"):format(first, last))
end

-- ========================
-- Popups
-- ========================
local popup = nil -- { win, buf }

local function close_popup()
  if popup and api.nvim_win_is_valid(popup.win) then
    pcall(api.nvim_win_close, popup.win, true)
  end
  popup = nil
end

--- A small floating window under the cursor. opts: filetype, title, highlights = { [line] = group }, relative.
local function open_popup(lines, opts)
  close_popup()
  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modifiable = false
  vim.b[buf].git_popup = true
  vim.bo[buf].filetype = opts.filetype or "gitpreview"
  local width = 20
  for _, line in ipairs(lines) do
    width = math.max(width, fn.strdisplaywidth(line))
  end
  local cfg = git_config.preview
  width = math.min(width, cfg.max_width, math.max(20, vim.o.columns - 6))
  local win = api.nvim_open_win(buf, false, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = width,
    height = math.min(#lines, cfg.max_height),
    style = "minimal",
    border = "rounded",
    zindex = cfg.zindex,
    title = opts.title,
    title_pos = opts.title and "left" or nil,
  })
  for lnum, group_name in pairs(opts.highlights or {}) do
    api.nvim_buf_set_extmark(buf, ns_preview, lnum - 1, 0, { line_hl_group = group_name, priority = 100 })
  end
  popup = { win = win, buf = buf }
  local origin = api.nvim_get_current_win()
  api.nvim_create_autocmd({ "CursorMoved", "InsertEnter" }, {
    group = git_group,
    buffer = api.nvim_get_current_buf(),
    callback = function()
      if api.nvim_get_current_win() == origin then
        close_popup()
        return true
      end
    end,
  })
  api.nvim_create_autocmd("WinLeave", {
    group = git_group,
    buffer = buf,
    once = true,
    callback = function()
      vim.schedule(close_popup)
    end,
  })
  return win
end

local function hunk_lines(h)
  local lines, highlights = { h.head }, { [1] = "Title" }
  for _, line in ipairs(h.removed.lines) do
    lines[#lines + 1] = "-" .. line
    highlights[#lines] = "GitSignsDeletePreview"
  end
  local buf_lines = api.nvim_buf_get_lines(0, h.added.start - 1, h.added.start - 1 + h.added.count, false)
  for _, line in ipairs(buf_lines) do
    lines[#lines + 1] = "+" .. line
    highlights[#lines] = "GitSignsAddPreview"
  end
  return lines, highlights
end

function gs.preview_hunk()
  if popup and api.nvim_win_is_valid(popup.win) then
    return api.nvim_set_current_win(popup.win)
  end
  local att = attached(0)
  if not att then
    return
  end
  local h = hunk_at(att, api.nvim_win_get_cursor(0)[1])
  if not h then
    return gnotify "no hunk under the cursor"
  end
  local lines, highlights = hunk_lines(h)
  open_popup(lines, { highlights = highlights })
end

local inline_preview = nil -- { buf, win }

local function clear_inline_preview()
  if inline_preview then
    pcall(api.nvim_buf_clear_namespace, inline_preview, ns_preview, 0, -1)
    inline_preview = nil
  end
end

function gs.preview_hunk_inline()
  local att = attached(0)
  if not att then
    return
  end
  local h = hunk_at(att, api.nvim_win_get_cursor(0)[1])
  if not h then
    return gnotify "no hunk under the cursor"
  end
  clear_inline_preview()
  render_hunk(att.buf, ns_preview, h, api.nvim_buf_get_lines(att.buf, 0, -1, false), { removed = true, chars = true })
  inline_preview = att.buf
  api.nvim_create_autocmd({ "CursorMoved", "InsertEnter", "BufLeave" }, {
    group = git_group,
    buffer = att.buf,
    once = true,
    callback = function()
      clear_inline_preview()
    end,
  })
end

-- ========================
-- Display toggles, base revision, diff views, quickfix
-- ========================
local function toggle_option(name, label)
  git_config[name] = not git_config[name]
  render_version = render_version + 1
  for _, att in pairs(git_buf) do
    git_update(att)
  end
  gnotify(("%s %s"):format(label, git_config[name] and "on" or "off"))
end

function gs.toggle_signs()
  toggle_option("signcolumn", "signs")
end

function gs.toggle_numhl()
  toggle_option("numhl", "number highlight")
end

function gs.toggle_linehl()
  toggle_option("linehl", "line highlight")
end

function gs.toggle_word_diff()
  toggle_option("word_diff", "word diff")
end

function gs.toggle_deleted()
  toggle_option("show_deleted", "deleted lines")
end

--- Diff against `rev` instead of the index (nil resets). With `global` it applies to every buffer, new ones included.
function gs.change_base(rev, global)
  rev = normalize_rev(rev)
  if global then
    gs.global_rev = rev
  end
  for _, att in pairs(git_buf) do
    if global or att.buf == api.nvim_get_current_buf() then
      att.rev = rev
      att.stage_stack = {}
      git_load(att)
    end
  end
  gnotify("base: " .. (rev or "index"))
end

local function scratch_for(att, rev, text)
  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_name(buf, ("git://%s:%s"):format(rev, att.rel))
  api.nvim_buf_set_lines(buf, 0, -1, false, text_lines(text))
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = vim.bo[att.buf].filetype
  return buf
end

local function read_revision(att, rev, cb)
  local spec = rev == "" and (":0:" .. att.rel) or (rev .. ":" .. att.rel)
  git_run(att.root, { "show", spec }, nil, function(res)
    if res.code ~= 0 then
      return gnotify(("cannot read %s at %s"):format(att.rel, rev ~= "" and rev or "the index"), vim.log.levels.ERROR)
    end
    cb(res.stdout)
  end)
end

--- Split the file open next to its index (or `rev`) version in diff mode; closing the old side ends diff mode.
function gs.diffthis(rev)
  local att = attached(0)
  if not att then
    return
  end
  rev = normalize_rev(rev) or att.rev or ""
  local source = api.nvim_get_current_win()
  read_revision(att, rev, function(text)
    if not api.nvim_win_is_valid(source) then
      return
    end
    local buf = scratch_for(att, rev ~= "" and rev or "index", text)
    local win = api.nvim_open_win(buf, false, { split = "left", win = source })
    for _, w in ipairs { win, source } do
      api.nvim_win_call(w, function()
        vim.cmd "diffthis"
      end)
    end
    api.nvim_create_autocmd("BufWipeout", {
      group = git_group,
      buffer = buf,
      once = true,
      callback = function()
        if api.nvim_win_is_valid(source) then
          api.nvim_win_call(source, function()
            vim.cmd "diffoff"
          end)
        end
      end,
    })
  end)
end

--- Open the file as it is at `rev` (default the index) in the current window, read-only.
function gs.show(rev)
  local att = attached(0)
  if not att then
    return
  end
  rev = normalize_rev(rev) or ""
  read_revision(att, rev, function(text)
    api.nvim_win_set_buf(0, scratch_for(att, rev ~= "" and rev or "index", text))
  end)
end

local function hunk_items(att, filename)
  local items = {}
  for _, h in ipairs(sorted_hunks(att)) do
    items[#items + 1] = {
      filename = filename,
      bufnr = att.buf,
      lnum = math.max(h.added.start, 1),
      text = ("%s  +%d -%d"):format(kind_name(h.type), h.added.count, h.removed.count),
    }
  end
  return items
end

-- `target`: "attached" (open buffers), "all" (the whole working tree, from `git diff`) or "buffer".
function gs.setqflist(target)
  target = target or "attached"
  local function show(items)
    fn.setqflist({}, " ", { title = "Git hunks", items = items })
    open_list()
  end
  if target == "attached" or target == "buffer" then
    local items = {}
    for _, att in pairs(git_buf) do
      if target == "attached" or att.buf == api.nvim_get_current_buf() then
        vim.list_extend(items, hunk_items(att, api.nvim_buf_get_name(att.buf)))
      end
    end
    return show(items)
  end
  local att = attached(0)
  if not att then
    return
  end
  git_run(att.root, { "diff", "--unified=0", "--no-color", "--no-ext-diff" }, nil, function(res)
    local items, file = {}, nil
    for line in (res.stdout or ""):gmatch "[^\n]+" do
      local name = line:match "^%+%+%+ b/(.+)$"
      if name then
        file = att.root .. "/" .. name
      end
      local old_n, new_start, new_n = line:match "^@@ %-%d+,?(%d*) %+(%d+),?(%d*) @@"
      if file and new_start then
        local added, removed = tonumber(new_n == "" and 1 or new_n), tonumber(old_n == "" and 1 or old_n)
        items[#items + 1] = { filename = file, lnum = math.max(tonumber(new_start), 1), text = ("+%d -%d"):format(added, removed) }
      end
    end
    show(items)
  end)
end

-- ========================
-- Inline diff
-- ========================
function idiff.set(enabled)
  idiff.enabled = enabled
  render_version = render_version + 1
  for _, att in pairs(git_buf) do
    git_update(att)
  end
end

function idiff.toggle()
  idiff.set(not idiff.enabled)
  gnotify("inline diff " .. (idiff.enabled and "on" or "off"))
end

function idiff.refresh()
  render_version = render_version + 1
  for _, att in pairs(git_buf) do
    git_load(att)
  end
end

-- ========================
-- Blame data
-- ========================
local blame_cache = {} -- [buf] = { tick, lines = { [lnum] = sha }, commits = { [sha] = {...} }, fetching, waiters }
local blame_timer = uv.new_timer()
local ZERO_SHA = string.rep("0", 40)

function gb.forget(buf)
  blame_cache[buf] = nil
  if api.nvim_buf_is_valid(buf) then
    api.nvim_buf_clear_namespace(buf, ns_blame, 0, -1)
  end
end

local function relative_date(ts)
  local diff = math.max(0, os.time() - ts)
  local function unit(n, name)
    return ("%d %s%s ago"):format(n, name, n == 1 and "" or "s")
  end
  if diff < 60 then
    return "just now"
  elseif diff < 3600 then
    return unit(math.floor(diff / 60), "minute")
  elseif diff < 86400 then
    return unit(math.floor(diff / 3600), "hour")
  elseif diff < 7 * 86400 then
    return unit(math.floor(diff / 86400), "day")
  elseif diff < 30 * 86400 then
    return unit(math.floor(diff / (7 * 86400)), "week")
  elseif diff < 365 * 86400 then
    return unit(math.floor(diff / (30 * 86400)), "month")
  end
  return unit(math.floor(diff / (365 * 86400)), "year")
end

local function format_date(ts)
  if not ts then
    return ""
  end
  local format = git_config.blame.date_format
  return format == "%r" and relative_date(ts) or os.date(format, ts)
end

-- Parse `git blame --porcelain`: one header per line (sha orig final [group size]), info lines on a sha's first
-- appearance, then the tab-indented text.
local function parse_blame(output)
  local commits, lines = {}, {}
  local sha, final
  for line in output:gmatch "[^\n]*" do
    if line:sub(1, 1) == "\t" then
      if sha then
        lines[final] = sha
      end
      sha = nil
    elseif not sha then
      local s, _, f = line:match "^(%x+) (%d+) (%d+)"
      if s and #s == 40 then
        sha, final = s, tonumber(f)
        commits[sha] = commits[sha] or { sha = sha }
      end
    else
      local key, value = line:match "^(%S+) ?(.*)$"
      if key then
        commits[sha][key] = value
      end
    end
  end
  return commits, lines
end

local function fetch_blame(buf, on_done)
  local att = git_buf[buf]
  if not att or att.untracked or api.nvim_buf_line_count(buf) > git_config.blame.max_lines then
    return on_done and on_done(nil)
  end
  local cache = blame_cache[buf] or { waiters = {} }
  blame_cache[buf] = cache
  local tick = api.nvim_buf_get_changedtick(buf)
  if cache.tick == tick and cache.lines then
    return on_done and on_done(cache)
  end
  if on_done then
    cache.waiters[#cache.waiters + 1] = on_done
  end
  if cache.fetching then
    return
  end
  cache.fetching = true
  local text = lines_text(api.nvim_buf_get_lines(buf, 0, -1, false))
  git_run(att.root, { "blame", "--porcelain", "--contents", "-", "--", att.rel }, { stdin = text }, function(res)
    cache.fetching = false
    if blame_cache[buf] ~= cache then
      return
    end
    cache.lines, cache.commits, cache.tick = nil, nil, nil
    if res.code == 0 then
      cache.commits, cache.lines = parse_blame(res.stdout or "")
      cache.tick = tick
    end
    if cache.lines and api.nvim_buf_is_valid(buf) and api.nvim_buf_get_changedtick(buf) ~= tick then
      cache.lines = nil -- stale already; fetch again for whoever is waiting
      return fetch_blame(buf)
    end
    local waiters = cache.waiters
    cache.waiters = {}
    for _, waiter in ipairs(waiters) do
      waiter(cache.lines and cache or nil)
    end
  end)
end

local function blame_commit(cache, lnum)
  local sha = cache and cache.lines and cache.lines[lnum]
  return sha and cache.commits[sha] or nil
end

local function blame_fields(commit)
  local author_time, committer_time = tonumber(commit["author-time"]), tonumber(commit["committer-time"])
  local summary = commit.summary or ""
  local max = git_config.blame.max_summary_length
  if max > 0 and #summary > max then
    summary = summary:sub(1, max - 3) .. "..."
  end
  return {
    author = commit.author or "",
    committer = commit.committer or "",
    date = format_date(author_time),
    ["committer-date"] = format_date(committer_time),
    summary = summary,
    sha = commit.sha:sub(1, 7),
  }
end

local function blame_text(commit)
  if commit.sha == ZERO_SHA then
    return git_config.blame.message_when_not_committed
  end
  local fields = blame_fields(commit)
  return (git_config.blame.template:gsub("<([%w%-]+)>", function(key)
    return fields[key] or ""
  end))
end

-- ========================
-- Blame virtual text
-- ========================
local function blame_ignored(buf)
  local ft = vim.bo[buf].filetype
  return vim.tbl_contains(git_config.blame.ignored_filetypes, ft) or vim.bo[buf].buftype ~= ""
end

local function show_blame_text(buf)
  api.nvim_buf_clear_namespace(buf, ns_blame, 0, -1)
  local cfg = git_config.blame
  if not cfg.enabled or api.nvim_get_current_buf() ~= buf or api.nvim_get_mode().mode:sub(1, 1) ~= "n" or blame_ignored(buf) then
    return
  end
  local cache = blame_cache[buf]
  if not (cache and cache.lines and cache.tick == api.nvim_buf_get_changedtick(buf)) then
    return
  end
  local lnum = api.nvim_win_get_cursor(0)[1]
  local commit = blame_commit(cache, lnum)
  if not commit then
    return
  end
  local mark = { virt_text = { { blame_text(commit), cfg.highlight } }, virt_text_pos = "eol", hl_mode = "combine" }
  local line = api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1] or ""
  if cfg.virtual_text_column and fn.strdisplaywidth(line) < cfg.virtual_text_column then
    mark.virt_text_pos, mark.virt_text_win_col = "overlay", cfg.virtual_text_column
  end
  pcall(api.nvim_buf_set_extmark, buf, ns_blame, lnum - 1, 0, mark)
end

local function schedule_blame_text()
  local buf = api.nvim_get_current_buf()
  api.nvim_buf_clear_namespace(buf, ns_blame, 0, -1)
  blame_timer:stop()
  if not git_config.blame.enabled or not git_buf[buf] or blame_ignored(buf) then
    return
  end
  blame_timer:start(
    git_config.blame.delay,
    0,
    vim.schedule_wrap(function()
      if api.nvim_get_current_buf() ~= buf or not git_buf[buf] then
        return
      end
      fetch_blame(buf, function()
        show_blame_text(buf)
      end)
    end)
  )
end

function gb.set_enabled(enabled)
  git_config.blame.enabled = enabled
  if enabled then
    schedule_blame_text()
  else
    blame_timer:stop()
    for buf in pairs(git_buf) do
      api.nvim_buf_clear_namespace(buf, ns_blame, 0, -1)
    end
  end
end

function gb.toggle()
  gb.set_enabled(not git_config.blame.enabled)
  gnotify("blame text " .. (git_config.blame.enabled and "on" or "off"))
end

--- The blame text of the cursor line, for a statusline ("" when there is none yet).
function gb.get_current_blame_text()
  local buf = api.nvim_get_current_buf()
  local cache = blame_cache[buf]
  local commit = cache and cache.lines and blame_commit(cache, api.nvim_win_get_cursor(0)[1])
  return commit and vim.trim(blame_text(commit)) or ""
end

function gb.is_blame_text_available()
  return gb.get_current_blame_text() ~= ""
end

_G.gitblame_text = gb.get_current_blame_text

-- ========================
-- Blame popup and window
-- ========================
local function commit_for_line(buf, lnum, cb)
  fetch_blame(buf, function(cache)
    local commit = blame_commit(cache, lnum)
    if not commit then
      return gnotify("no blame information for this line", vim.log.levels.WARN)
    end
    cb(commit, cache)
  end)
end

function gs.blame_line(full)
  local buf, lnum = api.nvim_get_current_buf(), api.nvim_win_get_cursor(0)[1]
  local att = git_buf[buf]
  if not att then
    return gnotify("buffer is not tracked by git", vim.log.levels.WARN)
  end
  commit_for_line(buf, lnum, function(commit)
    if commit.sha == ZERO_SHA then
      local lines = { "Not Committed Yet" }
      local h = full and hunk_at(att, lnum)
      if h then
        lines[#lines + 1] = ""
        vim.list_extend(lines, (hunk_lines(h)))
      end
      return open_popup(lines, { filetype = "gitpreview" })
    end
    local fields = blame_fields(commit)
    local lines = { ("%s  %s  %s"):format(fields.sha, fields.author, fields.date), "" }
    local function finish(message)
      vim.list_extend(lines, message)
      if full then
        local h = hunk_at(att, lnum)
        if h then
          lines[#lines + 1] = ""
          local hl = hunk_lines(h)
          vim.list_extend(lines, hl)
        end
      end
      if api.nvim_get_current_buf() == buf then
        open_popup(lines, { filetype = "gitpreview", title = " " .. fields.sha .. " " })
      end
    end
    if not full then
      return finish { fields.summary }
    end
    git_run(att.root, { "show", "-s", "--format=%B", commit.sha }, nil, function(res)
      finish(text_lines(vim.trim(res.stdout or "")))
    end)
  end)
end

local blame_win = nil -- { win, buf, source }

local function close_blame()
  if not blame_win then
    return
  end
  local state_ = blame_win
  blame_win = nil
  if api.nvim_win_is_valid(state_.win) then
    pcall(api.nvim_win_close, state_.win, true)
  end
  if api.nvim_win_is_valid(state_.source) then
    vim.wo[state_.source].scrollbind = false
    vim.wo[state_.source].cursorbind = false
  end
end

function gs.blame()
  if blame_win then
    return close_blame()
  end
  local buf, source = api.nvim_get_current_buf(), api.nvim_get_current_win()
  if not git_buf[buf] then
    return gnotify("buffer is not tracked by git", vim.log.levels.WARN)
  end
  fetch_blame(buf, function(cache)
    if not cache then
      return gnotify("cannot blame this buffer", vim.log.levels.WARN)
    end
    local lines, marks, previous = {}, {}, nil
    for lnum = 1, api.nvim_buf_line_count(buf) do
      local commit = blame_commit(cache, lnum)
      if commit and commit.sha == previous then
        lines[lnum] = "│"
        marks[lnum] = "GitBlameBar"
      elseif commit then
        local fields = blame_fields(commit)
        lines[lnum] = commit.sha == ZERO_SHA and "Not Committed Yet" or ("%s %-14s %s"):format(fields.sha, fn.strcharpart(fields.author, 0, 14), fields.date)
        local colour = commit.sha == ZERO_SHA and "GitBlameUncommitted" or ("GitBlameCommit" .. (tonumber(commit.sha:sub(1, 6), 16) % #BLAME_COLORS + 1))
        marks[lnum] = colour
      else
        lines[lnum], marks[lnum] = "", "GitBlameBar"
      end
      previous = commit and commit.sha or nil
    end
    local blame_buf = api.nvim_create_buf(false, true)
    api.nvim_buf_set_lines(blame_buf, 0, -1, false, lines)
    for lnum, hl in pairs(marks) do
      api.nvim_buf_set_extmark(blame_buf, ns_preview, lnum - 1, 0, { end_row = lnum - 1, end_col = #lines[lnum], hl_group = hl })
    end
    vim.bo[blame_buf].bufhidden = "wipe"
    vim.bo[blame_buf].modifiable = false
    vim.bo[blame_buf].filetype = "gitblame"
    vim.b[blame_buf].git_blame_source = buf
    vim.b[blame_buf].git_blame_shas = vim.tbl_map(function(lnum)
      return cache.lines[lnum] or ""
    end, vim.fn.range(1, #lines))
    local win = api.nvim_open_win(blame_buf, false, { split = "left", win = source, width = git_config.blame.window_width })
    for _, w in ipairs { win, source } do
      vim.wo[w].scrollbind, vim.wo[w].cursorbind = true, true
    end
    for _, option in ipairs { "number", "relativenumber", "wrap", "cursorline", "foldenable", "list" } do
      vim.wo[win][option] = option == "cursorline"
    end
    vim.wo[win].signcolumn, vim.wo[win].foldcolumn, vim.wo[win].winfixwidth = "no", "0", true
    blame_win = { win = win, buf = blame_buf, source = source }
    api.nvim_win_set_cursor(win, { api.nvim_win_get_cursor(source)[1], 0 })
    vim.cmd "syncbind"
    api.nvim_set_current_win(win)
    api.nvim_create_autocmd("WinClosed", {
      group = git_group,
      pattern = tostring(win),
      once = true,
      callback = function()
        vim.schedule(close_blame)
      end,
    })
  end)
end

--- The commit under the cursor in the :GitBlame window, shown in a popup.
function gs.show_commit(sha)
  if not sha then
    local shas = vim.b.git_blame_shas
    sha = shas and shas[api.nvim_win_get_cursor(0)[1]]
  end
  local att = git_buf[vim.b.git_blame_source or api.nvim_get_current_buf()]
  if not att or not sha or sha == "" or sha == ZERO_SHA then
    return gnotify "no commit here"
  end
  git_run(att.root, { "show", "--no-color", "--stat", "--format=fuller", sha }, nil, function(res)
    open_popup(text_lines(res.stdout or ""), { filetype = "git", title = " " .. sha:sub(1, 7) .. " " })
  end)
end

-- ========================
-- Blame URLs
-- ========================
local FORGES = {
  github = {
    commit = "%s/commit/%s",
    file = "%s/blob/%s/%s",
    lines = function(a, b)
      return "#L" .. a .. (b and ("-L" .. b) or "")
    end,
  },
  gitlab = {
    commit = "%s/-/commit/%s",
    file = "%s/-/blob/%s/%s",
    lines = function(a, b)
      return "#L" .. a .. (b and ("-" .. b) or "")
    end,
  },
  bitbucket = {
    commit = "%s/commits/%s",
    file = "%s/src/%s/%s",
    lines = function(a, b)
      return "#lines-" .. a .. (b and (":" .. b) or "")
    end,
  },
  sourcehut = {
    commit = "%s/commit/%s",
    file = "%s/tree/%s/item/%s",
    lines = function(a)
      return "#L" .. a
    end,
  },
  forgejo = {
    commit = "%s/commit/%s",
    file = "%s/src/commit/%s/%s",
    lines = function(a, b)
      return "#L" .. a .. (b and ("-L" .. b) or "")
    end,
  },
  azure = {
    commit = "%s/commit/%s",
    file = "%s?version=GC%s&path=/%s",
    lines = function(a, b)
      return ("&line=%d&lineEnd=%d&lineStartColumn=1&lineEndColumn=1"):format(a, (b or a) + 1)
    end,
  },
}

local function detect_forge(host)
  local custom = git_config.blame.remote_domains[host]
  if custom then
    return custom
  elseif host:find "gitlab" then
    return "gitlab"
  elseif host:find "bitbucket" then
    return "bitbucket"
  elseif host:find "sr%.ht$" then
    return "sourcehut"
  elseif host:find "codeberg" or host:find "forgejo" or host:find "gitea" then
    return "forgejo"
  elseif host:find "azure" then
    return "azure"
  end
  return "github"
end

-- "git@host:owner/repo.git", "ssh://git@host/owner/repo", "https://host/owner/repo.git" -> forge, base url
local function parse_remote(remote)
  remote = vim.trim(remote):gsub("%.git$", ""):gsub("/$", "")
  local host, path = remote:match "^[%w%-_%.]+@([^:/]+):(.+)$"
  for _, pattern in ipairs { "^ssh://[^/@]+@([^/:]+):?%d*/(.+)$", "^ssh://([^/:]+):?%d*/(.+)$", "^https?://[^/@]+@([^/]+)/(.+)$", "^https?://([^/]+)/(.+)$" } do
    if host then
      break
    end
    host, path = remote:match(pattern)
  end
  if not host then
    return nil
  end
  local forge = detect_forge(host)
  if forge == "azure" then
    host = "dev.azure.com"
    local org, project, repo = path:match "^v3/([^/]+)/([^/]+)/([^/]+)$"
    if org then
      path = ("%s/%s/_git/%s"):format(org, project, repo)
    end
  end
  return forge, ("https://%s/%s"):format(host, path)
end

local function url_escape(path)
  return (path:gsub("[^%w%-%._~/]", function(c)
    return ("%%%02X"):format(c:byte())
  end))
end

local function with_remote(att, cb)
  git_run(att.root, { "remote", "get-url", git_config.blame.remote_name }, nil, function(res)
    local forge, base = parse_remote(res.stdout or "")
    if res.code ~= 0 or not forge then
      return gnotify("no usable '" .. git_config.blame.remote_name .. "' remote", vim.log.levels.WARN)
    end
    cb(forge, base)
  end)
end

local function deliver(url, open)
  if open then
    vim.ui.open(url)
  else
    fn.setreg(git_config.blame.clipboard_register, url)
    gnotify("copied " .. url)
  end
end

--- Commit URL of the commit that last changed the cursor line.
function gb.commit_url(open)
  local buf, lnum = api.nvim_get_current_buf(), api.nvim_win_get_cursor(0)[1]
  local att = git_buf[buf]
  if not att then
    return gnotify("buffer is not tracked by git", vim.log.levels.WARN)
  end
  commit_for_line(buf, lnum, function(commit)
    if commit.sha == ZERO_SHA then
      return gnotify "not committed yet"
    end
    with_remote(att, function(forge, base)
      deliver(FORGES[forge].commit:format(base, commit.sha), open)
    end)
  end)
end

--- File URL at HEAD (or at the blame commit) with the line / range.
function gb.file_url(open, first, last)
  local buf, lnum = api.nvim_get_current_buf(), api.nvim_win_get_cursor(0)[1]
  local att = git_buf[buf]
  if not att then
    return gnotify("buffer is not tracked by git", vim.log.levels.WARN)
  end
  first = first or lnum
  if last == first then
    last = nil
  end
  local function build(ref)
    with_remote(att, function(forge, base)
      local spec = FORGES[forge]
      local file = url_escape(att.rel)
      local url = spec.file:format(base, ref, file) .. spec.lines(first, last)
      deliver(url, open)
    end)
  end
  if git_config.blame.use_blame_commit_file_urls then
    return commit_for_line(buf, lnum, function(commit)
      build(commit.sha)
    end)
  end
  git_run(att.root, { "rev-parse", "HEAD" }, nil, function(res)
    build(vim.trim(res.stdout or ""))
  end)
end

function gb.copy_sha()
  commit_for_line(api.nvim_get_current_buf(), api.nvim_win_get_cursor(0)[1], function(commit)
    fn.setreg(git_config.blame.clipboard_register, commit.sha)
    gnotify("copied " .. commit.sha)
  end)
end

-- ========================
-- Git user commands
-- ========================
local function range_of(o)
  return o.range > 0 and { o.line1, o.line2 } or nil
end

local function hunk_count(o)
  return math.max(1, o.count > 0 and o.count or 1)
end

local REVISION_COMPLETE = function(lead)
  local out = vim.fn.systemlist { "git", "for-each-ref", "--format=%(refname:short)", "refs/heads", "refs/tags", "refs/remotes" }
  return vim.tbl_filter(function(name)
    return name:sub(1, #lead) == lead
  end, vim.v.shell_error == 0 and out or {})
end

command("GitHunkNext", function(o)
  gs.next_hunk(hunk_count(o))
end, "Jump to the next git hunk", { count = true })
command("GitHunkPrev", function(o)
  gs.prev_hunk(hunk_count(o))
end, "Jump to the previous git hunk", { count = true })
command("GitHunkStage", function(o)
  gs.stage_hunk(range_of(o))
end, "Stage the hunk under the cursor (or the lines of the range)", { range = true })
command("GitHunkReset", function(o)
  gs.reset_hunk(range_of(o))
end, "Reset the hunk under the cursor (or the lines of the range)", { range = true })
command("GitHunkUndoStage", gs.undo_stage_hunk, "Unstage the hunk staged last")
command("GitHunkPreview", gs.preview_hunk, "Preview the hunk in a popup (again to enter it)")
command("GitHunkPreviewInline", gs.preview_hunk_inline, "Preview the hunk inline until the cursor moves")
command("GitHunkSelect", gs.select_hunk, "Select the hunk (text object)")
command("GitBufferStage", gs.stage_buffer, "Stage the whole buffer")
command("GitBufferReset", gs.reset_buffer, "Reset the buffer to the index")
command("GitBufferUnstage", gs.reset_buffer_index, "Unstage the file")
command("GitSignsToggle", gs.toggle_signs, "Toggle git signs")
command("GitNumhlToggle", gs.toggle_numhl, "Toggle number-column highlighting of hunks")
command("GitLinehlToggle", gs.toggle_linehl, "Toggle line highlighting of hunks")
command("GitWordDiffToggle", gs.toggle_word_diff, "Toggle highlighting of the changed characters")
command("GitDeletedToggle", gs.toggle_deleted, "Toggle showing deleted lines")
command("GitDiffThis", function(o)
  gs.diffthis(o.args)
end, "Diff the file against the index or a revision", { nargs = "?", complete = REVISION_COMPLETE })
command("GitShow", function(o)
  gs.show(o.args)
end, "Show the file at the index or a revision", { nargs = "?", complete = REVISION_COMPLETE })
command("GitChangeBase", function(o)
  gs.change_base(o.args, o.bang)
end, "Diff signs against a revision (none = the index; ! = every buffer)", { nargs = "?", bang = true, complete = REVISION_COMPLETE })
command(
  "GitHunksQf",
  function(o)
    gs.setqflist(o.args ~= "" and o.args or "attached")
  end,
  "List hunks in the quickfix list: attached | buffer | all",
  {
    nargs = "?",
    complete = function()
      return { "attached", "buffer", "all" }
    end,
  }
)
command("GitRefresh", function()
  gs.refresh()
end, "Re-read the index of every tracked buffer")
command("GitBlame", gs.blame, "Toggle the blame column next to the buffer")
command(
  "GitBlameLine",
  function(o)
    gs.blame_line(o.args == "full")
  end,
  "Popup with the blame of the cursor line (argument: full)",
  {
    nargs = "?",
    complete = function()
      return { "full" }
    end,
  }
)
command("GitBlameShowCommit", function()
  gs.show_commit()
end, "Show the commit under the cursor of the blame column")
command("GitBlameToggle", gb.toggle, "Toggle the blame virtual text")
command("GitBlameEnable", function()
  gb.set_enabled(true)
end, "Show the blame virtual text")
command("GitBlameDisable", function()
  gb.set_enabled(false)
end, "Hide the blame virtual text")
command("GitBlameCopySHA", gb.copy_sha, "Copy the SHA of the commit that last changed the line")
command("GitBlameOpenCommitURL", function()
  gb.commit_url(true)
end, "Open that commit on the remote")
command("GitBlameCopyCommitURL", function()
  gb.commit_url(false)
end, "Copy the URL of that commit")
command("GitBlameOpenFileURL", function(o)
  gb.file_url(true, o.range > 0 and o.line1 or nil, o.range > 0 and o.line2 or nil)
end, "Open the file (lines) on the remote", { range = true })
command("GitBlameCopyFileURL", function(o)
  gb.file_url(false, o.range > 0 and o.line1 or nil, o.range > 0 and o.line2 or nil)
end, "Copy the URL of the file (lines)", { range = true })
command(
  "InlineDiff",
  function(o)
    local action = o.args ~= "" and o.args or "toggle"
    if action == "toggle" then
      idiff.toggle()
    elseif action == "enable" or action == "disable" then
      idiff.set(action == "enable")
    elseif action == "refresh" then
      idiff.refresh()
    else
      gnotify("InlineDiff: unknown argument " .. action, vim.log.levels.ERROR)
    end
  end,
  "Inline diff against the index: toggle | enable | disable | refresh",
  {
    nargs = "?",
    complete = function()
      return { "toggle", "enable", "disable", "refresh" }
    end,
  }
)

-- :Gitsigns {action} [args], the upstream spelling, dispatching to the API above.
command(
  "Gitsigns",
  function(o)
    local name = o.fargs[1]
    local fnc = name and gs[name]
    if type(fnc) ~= "function" then
      return gnotify("Gitsigns: unknown action " .. tostring(name), vim.log.levels.ERROR)
    end
    fnc(unpack(o.fargs, 2))
  end,
  "Run a gitsigns action by name",
  {
    nargs = "+",
    complete = function(lead)
      return vim.tbl_filter(function(name)
        return type(gs[name]) == "function" and name:sub(1, #lead) == lead
      end, vim.tbl_keys(gs))
    end,
  }
)

-- ========================
-- Git autocommands
-- ========================
local function attach_soon(buf)
  vim.schedule(function()
    pcall(gs.attach, buf)
  end)
end

api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "BufFilePost" }, {
  group = git_group,
  callback = function(ev)
    attach_soon(ev.buf)
  end,
})

api.nvim_create_autocmd("BufWritePost", {
  group = git_group,
  callback = function(ev)
    local att = git_buf[ev.buf]
    if att then
      git_load(att)
    else
      attach_soon(ev.buf)
    end
  end,
})

api.nvim_create_autocmd({ "BufFilePre", "BufDelete", "BufWipeout" }, {
  group = git_group,
  callback = function(ev)
    pcall(gs.detach, ev.buf)
    git_attaching[ev.buf] = nil
  end,
})

api.nvim_create_autocmd("FocusGained", {
  group = git_group,
  callback = function()
    local att = git_buf[api.nvim_get_current_buf()]
    if att then
      git_load(att)
    end
  end,
})

api.nvim_create_autocmd({ "CursorMoved", "BufEnter", "WinEnter" }, {
  group = git_group,
  callback = schedule_blame_text,
})

api.nvim_create_autocmd({ "InsertEnter", "TextChanged", "BufLeave" }, {
  group = git_group,
  callback = function(ev)
    if ev.event == "TextChanged" then
      return schedule_blame_text()
    end
    blame_timer:stop()
    api.nvim_buf_clear_namespace(ev.buf, ns_blame, 0, -1)
  end,
})

api.nvim_create_autocmd("InsertLeave", {
  group = git_group,
  callback = schedule_blame_text,
})

-- theme.lua sorts after this file, so wait for it before reading the palette.
api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, {
  group = git_group,
  callback = function(ev)
    vim.schedule(apply_git_highlights)
    if ev.event == "VimEnter" then
      vim.schedule(function()
        for _, buf in ipairs(api.nvim_list_bufs()) do
          pcall(gs.attach, buf)
        end
      end)
    end
  end,
})

apply_git_highlights()
