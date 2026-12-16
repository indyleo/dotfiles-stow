-- illuminate.lua
-- Highlight other uses of the word under the cursor, in the spirit of
-- RRethy/vim-illuminate. Providers, in order: LSP documentHighlight (precise),
-- treesitter identifiers (name-based), then plain word matching for buffers
-- with no parser. Keymaps live in lua/keymaps.lua.
if vim.g.loaded_illuminate_plugin then
  return
end
vim.g.loaded_illuminate_plugin = true

local api, fn = vim.api, vim.fn

-- ========================
-- Configuration
-- ========================
local config = {
  enabled = true,
  delay = 100, -- ms the cursor must rest before highlighting
  min_count = 2, -- need at least this many references (the word itself counts)
  under_cursor = true, -- also highlight the reference the cursor is on
  max_file_lines = 20000,
  priority = 120,
  denylist_filetypes = {
    aerial = true,
    dashboard = true,
    fzf = true,
    help = true,
    lf = true,
    noice = true,
    notify = true,
    qf = true,
  },
}

-- ========================
-- State
-- ========================
local ns = api.nvim_create_namespace "illuminate"
local state = { refs = nil, buf = nil, req = 0, paused = false }
local buffer_off = {} -- [buf] = true

-- ========================
-- Highlights
-- ========================
local fallback_palette = { bg2 = "#322d46", bg3 = "#46435a" }

local function apply_highlights()
  local palette = _G.__colorscheme_palette or fallback_palette
  local bg = palette.bg2 or fallback_palette.bg2
  api.nvim_set_hl(0, "IlluminatedWordText", { bg = bg })
  api.nvim_set_hl(0, "IlluminatedWordRead", { bg = bg })
  api.nvim_set_hl(0, "IlluminatedWordWrite", { bg = bg, underline = true })
end

local kind_groups = { "IlluminatedWordText", "IlluminatedWordRead", "IlluminatedWordWrite" }

-- ========================
-- References
-- ========================
-- ref = { start_row, start_col, end_row, end_col, kind }   (0-based, end exclusive)

local function contains(ref, row, col)
  if row < ref[1] or row > ref[3] then
    return false
  end
  if row == ref[1] and col < ref[2] then
    return false
  end
  if row == ref[3] and col >= ref[4] then
    return false
  end
  return true
end

local function index_at(refs, row, col)
  for i, ref in ipairs(refs) do
    if contains(ref, row, col) then
      return i
    end
  end
end

local function sort_refs(refs)
  table.sort(refs, function(a, b)
    if a[1] ~= b[1] then
      return a[1] < b[1]
    end
    return a[2] < b[2]
  end)
  return refs
end

local function clear()
  if state.buf and api.nvim_buf_is_valid(state.buf) then
    api.nvim_buf_clear_namespace(state.buf, ns, 0, -1)
  end
  state.refs, state.buf = nil, nil
end

local function show(buf, refs, row, col)
  clear()
  sort_refs(refs)
  state.refs, state.buf = refs, buf

  local under = index_at(refs, row, col)
  for i, ref in ipairs(refs) do
    if config.under_cursor or i ~= under then
      api.nvim_buf_set_extmark(buf, ns, ref[1], ref[2], {
        end_row = ref[3],
        end_col = ref[4],
        hl_group = kind_groups[ref[5] or 1] or kind_groups[1],
        priority = config.priority,
        strict = false,
      })
    end
  end
end

-- ========================
-- Providers
-- ========================
-- LSP: authoritative when a server supports it. Returns false if unavailable.
local function lsp_provider(buf, win, done)
  local clients = vim.lsp.get_clients { bufnr = buf, method = "textDocument/documentHighlight" }
  if #clients == 0 then
    return false
  end

  local pending, refs = #clients, {}
  for _, client in ipairs(clients) do
    local params = vim.lsp.util.make_position_params(win, client.offset_encoding)
    client:request("textDocument/documentHighlight", params, function(_, result)
      for _, hl in ipairs(result or {}) do
        local function byte_col(line, character)
          local text = api.nvim_buf_get_lines(buf, line, line + 1, false)[1] or ""
          local ok, col = pcall(vim.str_byteindex, text, client.offset_encoding or "utf-16", character, false)
          return ok and col or character
        end
        local range = hl.range
        refs[#refs + 1] = {
          range.start.line,
          byte_col(range.start.line, range.start.character),
          range["end"].line,
          byte_col(range["end"].line, range["end"].character),
          hl.kind or 1,
        }
      end
      pending = pending - 1
      if pending == 0 then
        done(refs)
      end
    end, buf)
  end
  return true
end

-- Treesitter: every identifier of the same node type and name. No scope
-- analysis, so shadowed names are highlighted together. Nil without a parser.
local ts_queries = {}
local function treesitter_provider(buf, row, col)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
  if not ok or not parser then
    return nil
  end
  parser:parse()

  local node_ok, node = pcall(vim.treesitter.get_node, { bufnr = buf, pos = { row, col }, ignore_injections = false })
  if not node_ok or not node then
    return {}
  end
  local node_type = node:type()
  if not (node_type:find "identifier$" or node_type == "name" or node_type == "variable_name") then
    return {}
  end

  local text = vim.treesitter.get_node_text(node, buf)
  local lang = parser:language_for_range({ row, col, row, col }):lang()
  local key = lang .. ":" .. node_type
  if ts_queries[key] == nil then
    local parsed, query = pcall(vim.treesitter.query.parse, lang, "(" .. node_type .. ") @id")
    ts_queries[key] = parsed and query or false
  end
  if not ts_queries[key] then
    return {}
  end

  local refs = {}
  for _, capture in ts_queries[key]:iter_captures(node:tree():root(), buf) do
    local sr, sc, er, ec = capture:range()
    -- Compare lengths before fetching text: most identifiers differ.
    if sr == er and ec - sc == #text and vim.treesitter.get_node_text(capture, buf) == text then
      refs[#refs + 1] = { sr, sc, er, ec, 1 }
    end
  end
  return refs
end

-- Plain whole-word matching, for buffers without a parser.
local function regex_provider(buf, row, col)
  local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  local word = fn.matchstrpos(line, [[\k*\%]] .. (col + 1) .. [[c\k\+]])[1]
  if word == "" then
    return {}
  end

  local refs = {}
  local pattern = [[\C\V\<]] .. fn.escape(word, [[\]]) .. [[\>]]
  for _, hit in ipairs(fn.matchbufline(buf, pattern, 1, "$")) do
    refs[#refs + 1] = { hit.lnum - 1, hit.byteidx, hit.lnum - 1, hit.byteidx + #hit.text, 1 }
  end
  return refs
end

local function fetch(buf, win, row, col, id, done)
  local function finish(refs)
    if id == state.req then
      done(refs)
    end
  end

  if lsp_provider(buf, win, finish) then
    return
  end
  finish(treesitter_provider(buf, row, col) or regex_provider(buf, row, col))
end

-- ========================
-- Updating
-- ========================
local function active(buf, win)
  return config.enabled
    and not state.paused
    and not buffer_off[buf]
    and api.nvim_win_is_valid(win)
    and api.nvim_win_get_config(win).relative == ""
    and vim.bo[buf].buftype == ""
    and not config.denylist_filetypes[vim.bo[buf].filetype]
    and api.nvim_buf_line_count(buf) <= config.max_file_lines
    and api.nvim_get_mode().mode:sub(1, 1) == "n"
end

local function cursor_of(win)
  local pos = api.nvim_win_get_cursor(win)
  return pos[1] - 1, pos[2]
end

local pending = 0
local function schedule(buf, win)
  pending = pending + 1
  local generation = pending

  vim.defer_fn(function()
    if generation ~= pending or api.nvim_get_current_buf() ~= buf or api.nvim_get_current_win() ~= win then
      return
    end
    if not active(buf, win) then
      return
    end

    local row, col = cursor_of(win)
    local tick = api.nvim_buf_get_changedtick(buf)
    state.req = state.req + 1

    fetch(buf, win, row, col, state.req, function(refs)
      -- Drop the answer if the buffer changed or the cursor left the word.
      if not api.nvim_buf_is_valid(buf) or api.nvim_buf_get_changedtick(buf) ~= tick or not active(buf, win) then
        return
      end
      local now_row, now_col = cursor_of(win)
      if #refs >= config.min_count and index_at(refs, now_row, now_col) then
        show(buf, refs, now_row, now_col)
      else
        clear()
      end
    end)
  end, config.delay)
end

local function on_move()
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  if not active(buf, win) then
    if state.refs then
      clear()
    end
    return
  end

  -- Still on a highlighted word: nothing to redo.
  local row, col = cursor_of(win)
  if state.refs and state.buf == buf and index_at(state.refs, row, col) then
    return
  end

  clear()
  schedule(buf, win)
end

-- ========================
-- Moving between references
-- ========================
-- Runs callback with the current word's references, fetching them if needed.
local function with_refs(callback)
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local row, col = cursor_of(win)

  if state.refs and state.buf == buf and index_at(state.refs, row, col) then
    return callback(state.refs, buf, win)
  end
  if not active(buf, win) then
    return
  end

  state.req = state.req + 1
  fetch(buf, win, row, col, state.req, function(refs)
    if #refs >= config.min_count and index_at(refs, row, col) then
      show(buf, refs, row, col)
      callback(state.refs, buf, win)
    end
  end)
end

local function go(count, reverse)
  with_refs(function(refs, _, win)
    local row, col = cursor_of(win)
    local current = index_at(refs, row, col)
    local target = (current - 1 + (reverse and -count or count)) % #refs + 1
    local ref = refs[target]

    vim.cmd "normal! m'" -- so <C-o> returns
    api.nvim_win_set_cursor(win, { ref[1] + 1, ref[2] })
    vim.cmd "normal! zv"
  end)
end

-- Select the reference under the cursor (for use as a text object).
local function select_reference()
  with_refs(function(refs, _, win)
    local row, col = cursor_of(win)
    local ref = refs[index_at(refs, row, col)]
    if api.nvim_get_mode().mode:find "[vV\22]" then
      vim.cmd "normal! \27"
    end
    api.nvim_win_set_cursor(win, { ref[1] + 1, ref[2] })
    vim.cmd "normal! v"
    api.nvim_win_set_cursor(win, { ref[3] + 1, math.max(ref[4] - 1, 0) })
  end)
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

local function refresh()
  clear()
  on_move()
end

command("IlluminateToggle", function()
  config.enabled = not config.enabled
  refresh()
  vim.notify("Illuminate " .. (config.enabled and "enabled" or "disabled"), vim.log.levels.INFO)
end, "Toggle reference highlighting")

command("IlluminatePause", function()
  state.paused = true
  clear()
end, "Pause reference highlighting")

command("IlluminateResume", function()
  state.paused = false
  refresh()
end, "Resume reference highlighting")

command("IlluminateToggleBuf", function()
  local buf = api.nvim_get_current_buf()
  buffer_off[buf] = not buffer_off[buf] or nil
  refresh()
  vim.notify("Illuminate " .. (buffer_off[buf] and "off" or "on") .. " for this buffer", vim.log.levels.INFO)
end, "Toggle reference highlighting for this buffer")

command("IlluminateNext", function(o)
  go(math.max(1, tonumber(o.args) or 1), false)
end, "Jump to the next reference", { nargs = "?" })

command("IlluminatePrev", function(o)
  go(math.max(1, tonumber(o.args) or 1), true)
end, "Jump to the previous reference", { nargs = "?" })

command("IlluminateSelect", select_reference, "Select the reference under the cursor")

-- ========================
-- Autocommands
-- ========================
local group = api.nvim_create_augroup("IlluminateCustom", { clear = true })

api.nvim_create_autocmd("CursorMoved", { group = group, callback = on_move })

-- Edits make the references stale; look again once things settle.
api.nvim_create_autocmd({ "TextChanged", "BufEnter", "WinEnter" }, {
  group = group,
  callback = function()
    clear()
    on_move()
  end,
})

api.nvim_create_autocmd("ModeChanged", {
  group = group,
  callback = function()
    if api.nvim_get_mode().mode:sub(1, 1) == "n" then
      on_move()
    else
      clear()
    end
  end,
})

api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, { group = group, callback = clear })

api.nvim_create_autocmd("BufDelete", {
  group = group,
  callback = function(ev)
    buffer_off[ev.buf] = nil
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
