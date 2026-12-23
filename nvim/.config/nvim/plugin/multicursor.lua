-- multicursor.lua
if vim.g.loaded_multicursor_plugin then
  return
end
vim.g.loaded_multicursor_plugin = true

local api, fn = vim.api, vim.fn
local M = {}

local ns = api.nvim_create_namespace "multicursor_plugin"
local group = api.nvim_create_augroup("MultiCursor", { clear = true })
local SENTINEL = "\226\144\128" -- U+2400, locates where an insert command lands

-- Secondary cursors are extmarks; the real cursor is the primary one.
-- follow = false: motions move only the primary (placing cursors by hand)
-- follow = true:  motions move every cursor
local S = nil -- { buf, marks = { [id] = { want, reg } }, follow, busy, saved_maps, completion }

local function set_highlight()
  api.nvim_set_hl(0, "MultiCursor", { reverse = true, default = true })
end
set_highlight()

-- ── Positions and marks (0-indexed row, byte col) ────────────────────────────

local function line_at(row)
  return api.nvim_buf_get_lines(S.buf, row, row + 1, false)[1] or ""
end

local function char_len(line, col) -- bytes in the character starting at col
  return col < #line and (vim.str_utf_end(line, col + 1) + 1) or 0
end

local function prev_char(line, col) -- start of the character before col
  return col > 0 and (col - 1 + vim.str_utf_start(line, col)) or 0
end

local function clamp(row, col)
  row = math.max(0, math.min(row, api.nvim_buf_line_count(S.buf) - 1))
  return row, math.max(0, math.min(col, #line_at(row)))
end

local function primary()
  local c = api.nvim_win_get_cursor(0)
  return c[1] - 1, c[2]
end

local function get_pos(id)
  local m = api.nvim_buf_get_extmark_by_id(S.buf, ns, id, {})
  return clamp(m[1], m[2])
end

local function put_mark(row, col, id)
  row, col = clamp(row, col)
  local line = line_at(row)
  local opts = { id = id, priority = 200 }
  if col < #line then
    opts.end_col = col + char_len(line, col)
    opts.hl_group = "MultiCursor"
  else
    opts.virt_text = { { " ", "MultiCursor" } }
    opts.virt_text_pos = "overlay"
  end
  return api.nvim_buf_set_extmark(S.buf, ns, row, col, opts)
end

local function find_mark(row, col)
  for id in pairs(S.marks) do
    local r, c = get_pos(id)
    if r == row and c == col then
      return id
    end
  end
end

local function remove_mark(id)
  api.nvim_buf_del_extmark(S.buf, ns, id)
  S.marks[id] = nil
end

-- Re-render marks and merge cursors that landed on the same position
local function refresh()
  if not S then
    return
  end
  local seen = {}
  for id in pairs(S.marks) do
    local r, c = get_pos(id)
    local key = r .. ":" .. c
    if seen[key] then
      remove_mark(id)
    else
      seen[key] = true
      put_mark(r, c, id)
    end
  end
  vim.cmd.redrawstatus()
end

function M.count()
  if not S or S.buf ~= api.nvim_get_current_buf() then
    return 0
  end
  local row, col = primary()
  return vim.tbl_count(S.marks) + (find_mark(row, col) and 0 or 1)
end

-- ── Run a function once at every cursor ──────────────────────────────────────

-- callback(cursor_data) is called with the real cursor placed at each position,
-- bottom to top. It may move the cursor; the final spot is stored.
local function for_each_cursor(callback)
  S.busy = true
  local row, col = primary()
  local own = find_mark(row, col)
  local head = own or put_mark(row, col)
  S.marks[head] = S.marks[head] or {}
  S.marks[head].want = fn.getcurpos()[5]

  local list = {}
  for id in pairs(S.marks) do
    local r, c = get_pos(id)
    list[#list + 1] = { id = id, row = r, col = c }
  end
  table.sort(list, function(a, b)
    return a.row > b.row or (a.row == b.row and a.col > b.col)
  end)

  local ok, err = pcall(function()
    for _, item in ipairs(list) do
      local data = S.marks[item.id]
      local r, c = get_pos(item.id)
      fn.cursor { r + 1, c + 1, 0, data.want or (fn.virtcol { r + 1, c + 1 }) }
      callback(data)
      data.want = fn.getcurpos()[5]
      local nr, nc = primary()
      put_mark(nr, nc, item.id)
    end
  end)

  local hr, hc = get_pos(head)
  fn.cursor { hr + 1, hc + 1, 0, S.marks[head].want }
  S.primary_data = S.marks[head]
  remove_mark(head) -- the real cursor represents this one
  S.busy = false
  refresh()
  if not ok then
    vim.notify("MultiCursor: " .. tostring(err), vim.log.levels.ERROR)
  end
end

-- ── Normal mode ──────────────────────────────────────────────────────────────

local function normal(keys)
  vim.cmd { cmd = "normal", bang = true, args = { keys }, mods = { silent = true, emsg_silent = true } }
end

local function count_prefix()
  return vim.v.count > 0 and tostring(vim.v.count) or ""
end

local function motion(keys)
  local count = count_prefix()
  if keys == "f" or keys == "F" or keys == "t" or keys == "T" then
    local char = fn.getcharstr()
    if char == "\27" then
      return
    end
    keys = keys .. char
  end
  if S.follow then
    for_each_cursor(function()
      normal(count .. keys)
    end)
  else
    pcall(normal, count .. keys)
    vim.cmd.redrawstatus()
  end
end

-- Read the motion or text object following an operator
local function read_target(op)
  local keys = ""
  local char = fn.getcharstr()
  while char:match "%d" and not (char == "0" and keys == "") do
    keys, char = keys .. char, fn.getcharstr()
  end
  if char == "\27" then
    return nil
  end
  keys = keys .. char
  if char ~= op and char:match "^[iafFtTg'`]$" then
    local extra = fn.getcharstr()
    if extra == "\27" then
      return nil
    end
    keys = keys .. extra
  end
  return keys
end

local function start_insert()
  local row, col = primary()
  vim.cmd.startinsert { bang = col >= #line_at(row) }
end

-- Run a command that ends in insert mode (i, a, o, c{motion}, ...) everywhere.
-- Typing a sentinel and removing it gives Vim's exact native insert position.
local function enter_insert(command, reg)
  S.follow = true
  for_each_cursor(function(data)
    normal(command .. SENTINEL)
    local row, col = primary()
    local line = line_at(row)
    -- :normal leaves the cursor on the sentinel
    if line:sub(col + 1, col + #SENTINEL) == SENTINEL then
      api.nvim_buf_set_text(S.buf, row, col, row, col + #SENTINEL, {})
      -- A normal-mode cursor can't sit past EOL, so allow it temporarily
      vim.wo.virtualedit = "onemore"
      api.nvim_win_set_cursor(0, { row + 1, col })
    end
    if reg then
      data.reg = fn.getreginfo(reg)
    end
  end)
  S.join_undo = true
  start_insert()
end

local function operator(op)
  local count, reg = count_prefix(), vim.v.register
  local target = read_target(op)
  if not target then
    return
  end
  local command = '"' .. reg .. count .. op .. target
  if op == "c" then
    return enter_insert(command, reg)
  end
  S.follow = true
  for_each_cursor(function(data)
    normal(command)
    data.reg = fn.getreginfo(reg)
  end)
  S.last_reg = S.primary_data.reg
  fn.setreg(reg, S.last_reg)
end

local function edit(keys)
  local count, reg = count_prefix(), vim.v.register
  S.follow = true
  for_each_cursor(function(data)
    normal('"' .. reg .. count .. keys)
    data.reg = fn.getreginfo(reg)
  end)
  S.last_reg = S.primary_data.reg
  fn.setreg(reg, S.last_reg)
end

-- Each cursor pastes what it deleted/yanked, unless the register changed since
local function paste(keys)
  local count, reg = count_prefix(), vim.v.register
  local current = fn.getreginfo(reg)
  local own = S.last_reg and vim.deep_equal(current.regcontents, S.last_reg.regcontents)
  S.follow = true
  for_each_cursor(function(data)
    fn.setreg(reg, own and data.reg or current)
    normal('"' .. reg .. count .. keys)
  end)
  fn.setreg(reg, current)
end

local function replace_char()
  local count, char = count_prefix(), fn.getcharstr()
  if char == "\27" then
    return
  end
  S.follow = true
  for_each_cursor(function()
    normal(count .. "r" .. char)
  end)
end

-- ── Insert mode ──────────────────────────────────────────────────────────────

-- Apply an editing function at every cursor. edit_fn(row, col, line) returns
-- the new (row, col) for that cursor.
local function insert_each(edit_fn)
  -- One insert session (including the c/o/a that began it) is one undo step
  if S.join_undo then
    pcall(vim.cmd.undojoin)
  end
  local tick = api.nvim_buf_get_changedtick(S.buf)
  for_each_cursor(function()
    local row, col = primary()
    local nr, nc = edit_fn(row, col, line_at(row))
    api.nvim_win_set_cursor(0, { nr + 1, nc })
  end)
  S.join_undo = S.join_undo or api.nvim_buf_get_changedtick(S.buf) ~= tick
end

local function set_text(r1, c1, r2, c2, lines)
  api.nvim_buf_set_text(S.buf, r1, c1, r2, c2, lines)
end

local function insert_text(text)
  local lines = vim.split(text, "\n", { plain = true })
  insert_each(function(row, col)
    set_text(row, col, row, col, lines)
    return row + #lines - 1, (#lines == 1 and col or 0) + #lines[#lines]
  end)
end

local function delete_back(start_of)
  insert_each(function(row, col, line)
    if col == 0 then
      if row == 0 then
        return row, col
      end
      local len = #line_at(row - 1)
      set_text(row - 1, len, row, 0, { "" })
      return row - 1, len
    end
    local from = start_of(line:sub(1, col))
    set_text(row, from, row, col, { "" })
    return row, from
  end)
end

local insert_keys = {
  ["<BS>"] = function()
    delete_back(function(before)
      local sw = fn.shiftwidth()
      if vim.bo.expandtab and before:match "^ +$" then
        return math.floor((#before - 1) / sw) * sw
      end
      return prev_char(before, #before)
    end)
  end,
  ["<C-w>"] = function()
    delete_back(function(before)
      local head = before:gsub("%s+$", "")
      local word = fn.matchstr(head, [[\(\k\+\|\%(\k\@!\S\)\+\)$]])
      return #head - #word
    end)
  end,
  ["<C-u>"] = function()
    delete_back(function(before)
      local indent = before:match "^%s*"
      return #indent < #before and #indent or 0
    end)
  end,
  ["<Del>"] = function()
    insert_each(function(row, col, line)
      if col < #line then
        set_text(row, col, row, col + char_len(line, col), { "" })
      elseif row < api.nvim_buf_line_count(S.buf) - 1 then
        set_text(row, col, row + 1, 0, { "" })
      end
      return row, col
    end)
  end,
  ["<CR>"] = function()
    insert_each(function(row, col, line)
      local indent = vim.bo.autoindent and line:sub(1, col):match "^%s*" or ""
      set_text(row, col, row, col, { "", indent })
      return row + 1, #indent
    end)
  end,
  ["<Tab>"] = function()
    insert_each(function(row, col, line)
      local text = "\t"
      if vim.bo.expandtab then
        local width = vim.bo.softtabstop > 0 and vim.bo.softtabstop or fn.shiftwidth()
        text = string.rep(" ", width - fn.strdisplaywidth(line:sub(1, col)) % width)
      end
      set_text(row, col, row, col, { text })
      return row, col + #text
    end)
  end,
  ["<Left>"] = function()
    insert_each(function(row, col, line)
      return row, prev_char(line, col)
    end)
  end,
  ["<Right>"] = function()
    insert_each(function(row, col, line)
      return row, col + char_len(line, col)
    end)
  end,
  ["<Home>"] = function()
    insert_each(function(row)
      return row, 0
    end)
  end,
  ["<End>"] = function()
    insert_each(function(row, _, line)
      return row, #line
    end)
  end,
  ["<C-r>"] = function()
    local reg = fn.getcharstr()
    if reg ~= "\27" then
      insert_text(fn.getreg(reg))
    end
  end,
}
insert_keys["<C-h>"] = insert_keys["<BS>"]

-- ── Session: temporary buffer-local mappings ─────────────────────────────────

local function build_maps()
  local maps = { n = {}, i = {} }
  local n, i = maps.n, maps.i

  for _, key in ipairs { "h", "j", "k", "l", "w", "b", "e", "W", "B", "E", "0", "^", "$", "f", "F", "t", "T", ";", ",", "G", "gg", "ge", "%", "{", "}" } do
    n[key] = function()
      motion(key)
    end
  end
  for _, key in ipairs { "d", "c", "y" } do
    n[key] = function()
      operator(key)
    end
  end
  -- <M-a> / <M-x> mirror this config's increment / decrement bindings
  local edits = { x = "x", X = "X", D = "D", J = "J", ["~"] = "~", ["<C-a>"] = "\1", ["<C-x>"] = "\24", ["<M-a>"] = "\1", ["<M-x>"] = "\24" }
  for lhs, keys in pairs(edits) do
    n[lhs] = function()
      edit(keys)
    end
  end
  for _, key in ipairs { "i", "a", "I", "A", "o", "O" } do
    n[key] = function()
      enter_insert(count_prefix() .. key)
    end
  end
  for lhs, command in pairs { s = "cl", S = "cc", C = "C" } do
    n[lhs] = function()
      local reg = vim.v.register
      enter_insert('"' .. reg .. count_prefix() .. command, reg)
    end
  end
  n.p = function()
    paste "p"
  end
  n.P = function()
    paste "P"
  end
  n.r = replace_char
  n["<Esc>"] = function()
    M.clear()
  end

  for lhs, handler in pairs(insert_keys) do
    i[lhs] = handler
  end
  -- Printable ASCII. No <nowait>, so longer mappings such as "jk" still work.
  for byte = 32, 126 do
    local char = string.char(byte)
    local lhs = char == " " and "<Space>" or char == "<" and "<lt>" or char == "|" and "<Bar>" or char == "\\" and "<Bslash>" or char
    i[lhs] = function()
      insert_text(char)
    end
  end

  return maps
end

local function install_maps()
  for mode, maps in pairs(build_maps()) do
    for lhs, handler in pairs(maps) do
      local old = fn.maparg(lhs, mode, false, true)
      table.insert(S.saved_maps, { mode = mode, lhs = lhs, old = old.buffer == 1 and old or nil })
      vim.keymap.set(mode, lhs, handler, { buffer = S.buf, silent = true, desc = "MultiCursor" })
    end
  end
end

local function restore_maps(session)
  api.nvim_buf_call(session.buf, function()
    for _, map in ipairs(session.saved_maps) do
      pcall(vim.keymap.del, map.mode, map.lhs, { buffer = session.buf })
      if map.old then
        fn.mapset(map.old)
      end
    end
  end)
end

function M.clear()
  local session = S
  if not session then
    return
  end
  S = nil
  api.nvim_clear_autocmds { group = group }
  if api.nvim_buf_is_valid(session.buf) then
    api.nvim_buf_clear_namespace(session.buf, ns, 0, -1)
    restore_maps(session)
    vim.b[session.buf].completion = session.completion
  end
  vim.wo.virtualedit = session.virtualedit
  vim.cmd.redrawstatus()
end

local function create_autocmds()
  api.nvim_create_autocmd({ "BufLeave", "BufWipeout", "WinLeave" }, {
    group = group,
    buffer = S.buf,
    callback = M.clear,
  })

  api.nvim_create_autocmd("ModeChanged", {
    group = group,
    callback = function()
      if not S or S.busy then
        return
      end
      local old, new = vim.v.event.old_mode, vim.v.event.new_mode
      if new:match "^[vV\22sS\19t]" then
        M.clear()
      elseif old:match "^i" and new == "n" then
        -- Vim moves the primary left when leaving insert; match it
        for id in pairs(S.marks) do
          local r, c = get_pos(id)
          put_mark(r, prev_char(line_at(r), c), id)
        end
        vim.wo.virtualedit = S.virtualedit
        S.join_undo = false
        refresh()
      end
    end,
  })

  -- Non-ASCII characters aren't mapped above
  api.nvim_create_autocmd("InsertCharPre", {
    group = group,
    buffer = S.buf,
    callback = function()
      local char = vim.v.char
      if S and not S.busy and char:byte() > 127 then
        vim.v.char = ""
        vim.schedule(function()
          if S then
            insert_text(char)
          end
        end)
      end
    end,
  })

  api.nvim_create_autocmd({ "TextChanged", "CursorMoved" }, {
    group = group,
    buffer = S.buf,
    callback = function()
      if S and not S.busy then
        refresh()
      end
    end,
  })

  api.nvim_create_autocmd("ColorScheme", { group = group, callback = set_highlight })
end

local function start()
  local buf = api.nvim_get_current_buf()
  if S and S.buf == buf then
    return true
  end
  M.clear()
  if not vim.bo[buf].modifiable or vim.bo[buf].buftype ~= "" then
    vim.notify("MultiCursor: buffer is not editable", vim.log.levels.WARN)
    return false
  end
  S = {
    buf = buf,
    marks = {},
    follow = false,
    saved_maps = {},
    completion = vim.b[buf].completion,
    virtualedit = vim.wo.virtualedit,
  }
  vim.b[buf].completion = false -- completion popups would desync the cursors
  install_maps()
  create_autocmds()
  return true
end

local function add_at(row, col)
  if not find_mark(row, col) then
    S.marks[put_mark(row, col)] = {}
  end
end

-- ── Public API ───────────────────────────────────────────────────────────────

function M.add()
  if not start() then
    return
  end
  S.follow = false
  add_at(primary())
  refresh()
end

function M.toggle()
  if S and S.buf == api.nvim_get_current_buf() then
    local id = find_mark(primary())
    if id then
      remove_mark(id)
      if next(S.marks) == nil then
        return M.clear()
      end
      return refresh()
    end
  end
  M.add()
end

function M.toggle_follow()
  if not S then
    return vim.notify("MultiCursor: no cursors", vim.log.levels.INFO)
  end
  S.follow = not S.follow
  vim.notify("MultiCursor: motions move " .. (S.follow and "all cursors" or "the primary only"))
end

-- Add above (-1) or below (1), extending from the outermost cursor
function M.add_vertical(direction)
  if not start() then
    return
  end
  local row, col = primary()
  local vcol = fn.virtcol "."
  add_at(row, col)
  local edge = row
  for id in pairs(S.marks) do
    local r = get_pos(id)
    edge = direction > 0 and math.max(edge, r) or math.min(edge, r)
  end
  local target = edge + direction
  if target >= 0 and target < api.nvim_buf_line_count(S.buf) then
    local byte = math.max(fn.virtcol2col(0, target + 1, vcol) - 1, 0)
    api.nvim_win_set_cursor(0, { target + 1, byte })
    add_at(primary())
  end
  S.follow = true
  refresh()
end

-- Whole-word pattern for the word under the cursor; also moves to its start
local function word_under_cursor()
  local word = fn.expand "<cword>"
  local row, col = primary()
  local line = api.nvim_get_current_line()
  local from = 0
  while word ~= "" do
    local s, e = line:find(word, from + 1, true)
    if not s then
      break
    end
    if e > col then
      api.nvim_win_set_cursor(0, { row + 1, s - 1 })
      local prefix = fn.match(word, [[^\k]]) == 0 and [[\<]] or ""
      local suffix = fn.match(word, [[\k$]]) >= 0 and [[\>]] or ""
      return [[\C\V]] .. prefix .. fn.escape(word, [[\]]) .. suffix
    end
    from = e
  end
  vim.notify("MultiCursor: no word under cursor", vim.log.levels.WARN)
end

function M.add_word()
  local pattern = word_under_cursor()
  if pattern and start() then
    S.pattern = pattern
    add_at(primary())
    refresh()
  end
end

local function next_match(skip)
  if not (S and S.pattern and S.buf == api.nvim_get_current_buf()) then
    local pattern = word_under_cursor()
    if not (pattern and start()) then
      return
    end
    S.pattern = pattern
  end
  local current = find_mark(primary())
  if skip and current then
    remove_mark(current)
  elseif not skip then
    add_at(primary())
  end
  if fn.search(S.pattern, "w") == 0 or find_mark(primary()) then
    vim.notify("MultiCursor: no more matches", vim.log.levels.INFO)
  else
    add_at(primary())
  end
  S.follow = true
  refresh()
end

function M.add_next()
  next_match(false)
end

function M.skip()
  next_match(true)
end

function M.add_all()
  local pattern = word_under_cursor()
  if not (pattern and start()) then
    return
  end
  S.pattern = pattern
  local view = fn.winsaveview()
  api.nvim_win_set_cursor(0, { 1, 0 })
  local flags = "cW"
  while fn.search(pattern, flags) > 0 do
    add_at(primary())
    flags = "W"
  end
  fn.winrestview(view)
  S.follow = true
  refresh()
end

-- ── Commands ─────────────────────────────────────────────────────────────────

local commands = {
  Add = { M.add, "Add a cursor here" },
  AddWord = { M.add_word, "Add a cursor at the start of the word" },
  AddNext = { M.add_next, "Add a cursor at the next occurrence" },
  Skip = { M.skip, "Skip this occurrence" },
  AddAll = { M.add_all, "Add cursors at all occurrences" },
  Toggle = { M.toggle, "Toggle a cursor here" },
  Follow = { M.toggle_follow, "Toggle whether motions move all cursors" },
  Clear = { M.clear, "Clear secondary cursors" },
  Down = {
    function()
      M.add_vertical(1)
    end,
    "Add a cursor below",
  },
  Up = {
    function()
      M.add_vertical(-1)
    end,
    "Add a cursor above",
  },
}

for name, command in pairs(commands) do
  api.nvim_create_user_command("MultiCursor" .. name, function()
    command[1]()
  end, { bar = true, desc = command[2] })
end

-- plugin/ files aren't on the require() path, so register the module by hand
package.loaded["multicursor"] = M

return M
