-- trouble.lua
-- A pretty list for diagnostics, quickfix, location list and LSP results, in
-- the spirit of folke/trouble.nvim (v3): one command, many modes, a grouped
-- tree window, a source preview, cursor following and item navigation.
-- Keymaps live in lua/keymaps.lua (the window-local ones in a FileType autocmd).
if vim.g.loaded_trouble_plugin then
  return
end
vim.g.loaded_trouble_plugin = true

local api, fn, uv = vim.api, vim.fn, vim.uv

-- ========================
-- Configuration
-- ========================
local config = {
  focus = false, -- enter the window after opening
  follow = true, -- keep the list cursor on the item under the source cursor
  auto_preview = true, -- preview the item under the list cursor
  auto_refresh = true,
  auto_close = false, -- close when a refresh finds nothing
  open_no_results = false, -- open an empty list instead of just saying so
  multiline = true, -- show every line of a diagnostic message
  indent_guides = true,
  preview_delay = 100,
  refresh_delay = 80,
  follow_delay = 80,
  max_items = 5000,
  replace_qf = false, -- turn :copen / :lopen into the matching Trouble view
  win = { type = "split", position = "bottom", size = { height = 12, width = 50 }, zindex = 30 },
  preview = { zindex = 40, height = 14, width = 90 },
  icons = {
    error = "\u{ea87}",
    warn = "\u{ea6c}",
    info = "\u{ea74}",
    hint = "\u{ea61}",
    fold_open = "\u{25be}",
    fold_closed = "\u{25b8}",
    last = "\u{2514}\u{2574}",
    middle = "\u{251c}\u{2574}",
    vertical = "\u{2502} ",
    blank = "  ",
    file = "\u{eae9}",
    kinds = {
      File = "\u{eb60}",
      Module = "\u{ea8b}",
      Namespace = "\u{ea8b}",
      Package = "\u{ea8b}",
      Class = "\u{eb5b}",
      Method = "\u{ea8c}",
      Property = "\u{eb65}",
      Field = "\u{eb5f}",
      Constructor = "\u{ea8c}",
      Enum = "\u{ea95}",
      Interface = "\u{eb61}",
      Function = "\u{ea8c}",
      Variable = "\u{ea88}",
      Constant = "\u{eb5d}",
      String = "\u{eb8d}",
      Number = "\u{ea90}",
      Boolean = "\u{ea8f}",
      Array = "\u{ea8a}",
      Object = "\u{ea8b}",
      Key = "\u{ea93}",
      Null = "\u{ea8f}",
      EnumMember = "\u{eb5e}",
      Struct = "\u{ea91}",
      Event = "\u{ea86}",
      Operator = "\u{eb64}",
      TypeParameter = "\u{ea92}",
    },
  },
}

-- Every mode is a source plus presentation defaults; `:Trouble {mode} k=v ...`
-- overrides any of these (dotted keys reach into tables: win.position=right).
local modes = {
  diagnostics = { source = "diagnostics", title = "Diagnostics", groups = { "filename" }, follow = true },
  diagnostics_buffer = { source = "diagnostics", title = "Buffer Diagnostics", groups = { "filename" }, filter = { buf = 0 }, follow = true },
  qflist = { source = "qflist", title = "Quickfix", groups = { "filename" }, follow = false },
  loclist = { source = "loclist", title = "Location List", groups = { "filename" }, follow = false },
  lsp_references = { source = "lsp", specs = { "references" }, title = "References", groups = { "filename" }, auto_jump = true },
  lsp_definitions = { source = "lsp", specs = { "definitions" }, title = "Definitions", groups = { "filename" }, auto_jump = true },
  lsp_declarations = { source = "lsp", specs = { "declarations" }, title = "Declarations", groups = { "filename" }, auto_jump = true },
  lsp_type_definitions = { source = "lsp", specs = { "type_definitions" }, title = "Type Definitions", groups = { "filename" }, auto_jump = true },
  lsp_implementations = { source = "lsp", specs = { "implementations" }, title = "Implementations", groups = { "filename" }, auto_jump = true },
  lsp_incoming_calls = { source = "lsp", specs = { "incoming_calls" }, title = "Incoming Calls", groups = {} },
  lsp_outgoing_calls = { source = "lsp", specs = { "outgoing_calls" }, title = "Outgoing Calls", groups = {} },
  lsp_document_symbols = {
    source = "lsp",
    specs = { "document_symbols" },
    title = "Symbols",
    groups = {},
    follow = true,
    auto_preview = false,
    win = { position = "right" },
  },
  lsp = {
    source = "lsp",
    specs = { "definitions", "references", "implementations", "type_definitions", "declarations", "incoming_calls", "outgoing_calls" },
    title = "LSP",
    groups = { "section", "filename" },
    win = { position = "right" },
  },
}
local mode_order = {
  "diagnostics",
  "diagnostics_buffer",
  "qflist",
  "loclist",
  "lsp",
  "lsp_references",
  "lsp_definitions",
  "lsp_declarations",
  "lsp_type_definitions",
  "lsp_implementations",
  "lsp_incoming_calls",
  "lsp_outgoing_calls",
  "lsp_document_symbols",
}

-- ========================
-- State
-- ========================
local M = { config = config, modes = modes }
package.loaded["trouble"] = M

local ns = api.nvim_create_namespace "trouble"
local preview_ns = api.nvim_create_namespace "trouble_preview"
local group = api.nvim_create_augroup("TroubleCustom", { clear = true })

local views = {} -- [tab] = { [key] = view }
local last_view = {} -- [tab] = view most recently opened or focused
local main_win = {} -- [tab] = last normal window the user was in
local severity_cycle = { false, 1, 2, 3, 4 } -- cumulative: errors, +warnings, +info, +hints (4 = all)

-- ========================
-- Highlights
-- ========================
local fallback_palette = {
  bg0 = "#0a0612",
  bg1 = "#1a122e",
  bg2 = "#322d46",
  bg3 = "#46435a",
  fg1 = "#e2f1f8",
  fg3 = "#a6aebb",
  gray = "#7e8293",
  red = "#ff9f1c",
  yellow = "#f5bc69",
  blue = "#4deeea",
  aqua = "#50ecc4",
  orange = "#ff9f1c",
  purple = "#d94f90",
  green = "#52eb9e",
}

local function apply_highlights()
  local palette = _G.__colorscheme_palette or fallback_palette
  local function color(key)
    return palette[key] or fallback_palette[key]
  end
  -- `default` keeps whatever theme.lua already defines for the same group.
  local function hl(name, def)
    def.default = true
    api.nvim_set_hl(0, name, def)
  end
  hl("TroubleNormal", {})
  hl("TroubleNormalNC", {})
  hl("TroubleText", { fg = color "fg1" })
  hl("TroubleCount", { fg = color "yellow" })
  hl("TroubleFile", { fg = color "blue" })
  hl("TroubleIndent", { fg = color "bg2" })
  hl("TroubleFoldIcon", { fg = color "orange" })
  hl("TroubleLocation", { fg = color "gray" })
  hl("TroublePos", { fg = color "gray" })
  hl("TroubleBasename", { fg = color "blue", bold = true })
  hl("TroubleDirectory", { fg = color "gray" })
  hl("TroubleSource", { fg = color "gray", italic = true })
  hl("TroubleCode", { fg = color "gray" })
  hl("TroubleSection", { fg = color "purple", bold = true })
  hl("TroubleKind", { fg = color "aqua" })
  hl("TroubleIconError", { fg = color "red" })
  hl("TroubleIconWarning", { fg = color "yellow" })
  hl("TroubleIconInformation", { fg = color "blue" })
  hl("TroubleIconHint", { fg = color "aqua" })
  hl("TroubleTitle", { fg = color "yellow", bold = true })
  hl("TroubleTitleNC", { fg = color "gray" })
  hl("TroubleCursorLine", { bg = color "bg2" })
  hl("TroubleBorder", { fg = color "blue" })
  hl("TroublePreview", { bg = color "bg3" })
  hl("TroublePreviewLine", { bg = color "bg1" })
end

-- ========================
-- Small helpers
-- ========================
local function valid_win(win)
  return win ~= nil and api.nvim_win_is_valid(win)
end

local function notify(msg, level)
  vim.notify("trouble: " .. msg, level or vim.log.levels.INFO)
end

local function tab_views(tab)
  tab = tab or api.nvim_get_current_tabpage()
  views[tab] = views[tab] or {}
  return views[tab]
end

local function view_of_win(win)
  for _, tab_set in pairs(views) do
    for _, v in pairs(tab_set) do
      if v.win == win then
        return v
      end
    end
  end
end

local function is_main_candidate(win)
  if not valid_win(win) or api.nvim_win_get_config(win).relative ~= "" then
    return false
  end
  local buf = api.nvim_win_get_buf(win)
  return vim.bo[buf].buftype == "" and not vim.wo[win].winfixbuf and not view_of_win(win)
end

local function find_main(view)
  if is_main_candidate(view.main) then
    return view.main
  end
  local remembered = main_win[view.tab]
  if is_main_candidate(remembered) then
    return remembered
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(view.tab)) do
    if is_main_candidate(win) then
      return win
    end
  end
end

local function dotted_set(tbl, dotted, value)
  local parts = vim.split(dotted, ".", { plain = true })
  for i = 1, #parts - 1 do
    if type(tbl[parts[i]]) ~= "table" then
      tbl[parts[i]] = {}
    end
    tbl = tbl[parts[i]]
  end
  tbl[parts[#parts]] = value
end

local severity_names = { error = 1, warn = 2, warning = 2, info = 3, information = 3, hint = 4 }

local function parse_value(s)
  if s == "true" then
    return true
  elseif s == "false" then
    return false
  end
  local n = tonumber(s)
  if n then
    return n
  end
  local sev = s:match "^vim%.diagnostic%.severity%.(%u+)$"
  if sev then
    return vim.diagnostic.severity[sev]
  end
  return (s:gsub("^[\"'](.*)[\"']$", "%1"))
end

-- ========================
-- Items
-- ========================
-- An item is { filename, row (1-based), col (0-based), end_row, end_col, text,
-- severity?, source?, code?, kind?, section?, children? }.
local function sev_key(severity)
  return ({ "Error", "Warning", "Information", "Hint" })[severity]
end

local function qf_item(q)
  local filename = q.bufnr and q.bufnr > 0 and api.nvim_buf_get_name(q.bufnr) or q.filename or ""
  local severity = ({ E = 1, W = 2, I = 3, N = 4 })[(q.type or ""):upper()]
  return {
    filename = filename,
    row = math.max(q.lnum or 1, 1),
    col = math.max((q.col or 1) - 1, 0),
    end_row = q.end_lnum and q.end_lnum > 0 and q.end_lnum or nil,
    end_col = q.end_col and q.end_col > 0 and q.end_col - 1 or nil,
    text = vim.trim((q.text or ""):gsub("\n.*", "")),
    severity = severity,
  }
end

local sources = {}

function sources.diagnostics(view, cb)
  local items = {}
  for _, d in ipairs(vim.diagnostic.get(nil)) do
    if api.nvim_buf_is_valid(d.bufnr) then
      items[#items + 1] = {
        filename = api.nvim_buf_get_name(d.bufnr),
        buf = d.bufnr,
        row = d.lnum + 1,
        col = d.col,
        end_row = (d.end_lnum or d.lnum) + 1,
        end_col = d.end_col or d.col,
        text = d.message,
        severity = d.severity,
        source = d.source,
        code = d.code ~= nil and tostring(d.code) or nil,
      }
    end
  end
  cb(items)
end

function sources.qflist(_, cb)
  local items = {}
  for _, q in ipairs(fn.getqflist()) do
    if q.valid == 1 or (q.bufnr or 0) > 0 then
      items[#items + 1] = qf_item(q)
    end
  end
  cb(items)
end

function sources.loclist(view, cb)
  local items = {}
  local win = find_main(view) or 0
  for _, q in ipairs(fn.getloclist(win)) do
    if q.valid == 1 or (q.bufnr or 0) > 0 then
      items[#items + 1] = qf_item(q)
    end
  end
  cb(items)
end

local function location_items(locations, encoding, extra)
  local items = {}
  for _, l in ipairs(vim.lsp.util.locations_to_items(locations, encoding)) do
    local item = qf_item(l)
    item.filename = l.filename
    item.row, item.col = l.lnum, l.col - 1
    item.end_row, item.end_col = l.end_lnum, l.end_col and l.end_col - 1
    item.text = vim.trim(l.text or "")
    for k, v in pairs(extra or {}) do
      item[k] = v
    end
    items[#items + 1] = item
  end
  return items
end

local function symbol_kind(kind)
  return vim.lsp.protocol.SymbolKind[kind] or "Object"
end

local function symbol_items(symbols, filename, depth)
  local items = {}
  for _, s in ipairs(symbols or {}) do
    local range = s.selectionRange or (s.location and s.location.range) or s.range
    local item = {
      filename = s.location and vim.uri_to_fname(s.location.uri) or filename,
      row = range.start.line + 1,
      col = range.start.character,
      end_row = range["end"].line + 1,
      end_col = range["end"].character,
      text = s.name,
      kind = symbol_kind(s.kind),
      detail = s.detail,
    }
    if s.children and #s.children > 0 then
      item.children = symbol_items(s.children, filename, (depth or 0) + 1)
    end
    items[#items + 1] = item
  end
  return items
end

local lsp_specs = {
  references = { section = "References", method = "textDocument/references", position = true, locations = true },
  definitions = { section = "Definitions", method = "textDocument/definition", position = true, locations = true },
  declarations = { section = "Declarations", method = "textDocument/declaration", position = true, locations = true },
  type_definitions = { section = "Type Definitions", method = "textDocument/typeDefinition", position = true, locations = true },
  implementations = { section = "Implementations", method = "textDocument/implementation", position = true, locations = true },
  incoming_calls = { section = "Incoming Calls", method = "callHierarchy/incomingCalls", calls = "from" },
  outgoing_calls = { section = "Outgoing Calls", method = "callHierarchy/outgoingCalls", calls = "to" },
  document_symbols = { section = "Symbols", method = "textDocument/documentSymbol", symbols = true },
}

-- Run one LSP spec against the buffer the view was opened from.
local function run_spec(view, name, cb)
  local spec = lsp_specs[name]
  local origin = view.origin
  if not api.nvim_buf_is_valid(origin.buf) or #vim.lsp.get_clients { bufnr = origin.buf } == 0 then
    return cb {}
  end
  local function encoding_of(client_id)
    local client = vim.lsp.get_client_by_id(client_id)
    return client and client.offset_encoding or "utf-16"
  end
  local function collect(results, convert)
    local items = {}
    for client_id, res in pairs(results or {}) do
      if res.result then
        vim.list_extend(items, convert(res.result, encoding_of(client_id)))
      end
    end
    for _, item in ipairs(items) do
      item.section = spec.section
    end
    return items
  end
  local function position_params(client)
    local p = vim.lsp.util.make_position_params(origin.win, client.offset_encoding)
    if spec.method == "textDocument/references" then
      p.context = { includeDeclaration = true }
    end
    return p
  end

  if spec.symbols then
    local params = { textDocument = vim.lsp.util.make_text_document_params(origin.buf) }
    return vim.lsp.buf_request_all(origin.buf, spec.method, params, function(results)
      cb(collect(results, function(result)
        return symbol_items(result, api.nvim_buf_get_name(origin.buf))
      end))
    end)
  elseif spec.calls then
    return vim.lsp.buf_request_all(origin.buf, "textDocument/prepareCallHierarchy", position_params, function(prepared)
      local roots = {}
      for client_id, res in pairs(prepared or {}) do
        for _, item in ipairs(res.result or {}) do
          roots[#roots + 1] = { client_id = client_id, item = item }
        end
      end
      if #roots == 0 then
        return cb {}
      end
      local pending, items = #roots, {}
      for _, root in ipairs(roots) do
        local client = vim.lsp.get_client_by_id(root.client_id)
        if not client then
          pending = pending - 1
        else
          client:request(spec.method, { item = root.item }, function(_, result)
            for _, call in ipairs(result or {}) do
              local target = call[spec.calls]
              local range = target.selectionRange
              items[#items + 1] = {
                filename = vim.uri_to_fname(target.uri),
                row = range.start.line + 1,
                col = range.start.character,
                end_row = range["end"].line + 1,
                end_col = range["end"].character,
                text = target.name,
                kind = symbol_kind(target.kind),
                detail = target.detail,
                section = spec.section,
              }
            end
            pending = pending - 1
            if pending == 0 then
              cb(items)
            end
          end, origin.buf)
        end
      end
      if pending == 0 then
        cb(items)
      end
    end)
  end
  vim.lsp.buf_request_all(origin.buf, spec.method, position_params, function(results)
    cb(collect(results, function(result, encoding)
      return location_items(vim.islist(result) and result or { result }, encoding)
    end))
  end)
end

function sources.lsp(view, cb)
  local specs = view.mode.specs
  local pending, all = #specs, {}
  local per_spec = {}
  for i, name in ipairs(specs) do
    run_spec(view, name, function(items)
      per_spec[i] = items
      pending = pending - 1
      if pending == 0 then
        for _, list in ipairs(per_spec) do
          vim.list_extend(all, list)
        end
        cb(all)
      end
    end)
  end
end

-- ========================
-- Filtering and tree building
-- ========================
local function passes_filter(view, item)
  local filter = view.mode.filter or {}
  if filter.buf ~= nil then
    local buf = filter.buf == 0 and view.origin.buf or filter.buf
    if not (item.buf == buf or (item.filename ~= "" and item.filename == api.nvim_buf_get_name(buf))) then
      return false
    end
  end
  if filter.severity and filter.severity ~= false and item.severity and item.severity > filter.severity then
    return false
  end
  return true
end

local function item_less(a, b)
  if a.row ~= b.row then
    return a.row < b.row
  end
  if a.col ~= b.col then
    return a.col < b.col
  end
  return (a.text or "") < (b.text or "")
end

local function item_key(item)
  return table.concat({ item.filename or "", item.row, item.col, item.text or "" }, "\0")
end

-- node = { id, kind = "group"|"item", title?, item?, children, depth }
local function group_nodes(items, groups, level, parent_id)
  local depth_key = groups[level]
  if not depth_key then
    local nodes = {}
    for _, item in ipairs(items) do
      nodes[#nodes + 1] = { kind = "item", item = item, id = parent_id .. "\1" .. item_key(item) }
    end
    return nodes
  end
  local buckets, order = {}, {}
  for _, item in ipairs(items) do
    local key = item[depth_key] or ""
    if not buckets[key] then
      buckets[key] = {}
      order[#order + 1] = key
    end
    table.insert(buckets[key], item)
  end
  local worst = function(list)
    local w = 99
    for _, item in ipairs(list) do
      w = math.min(w, item.severity or 99)
    end
    return w
  end
  if depth_key == "filename" then
    table.sort(order, function(a, b)
      local wa, wb = worst(buckets[a]), worst(buckets[b])
      if wa ~= wb then
        return wa < wb
      end
      return a < b
    end)
  end
  local nodes = {}
  for _, key in ipairs(order) do
    local list = buckets[key]
    table.sort(list, item_less)
    local id = parent_id .. "\2" .. depth_key .. key
    nodes[#nodes + 1] = {
      kind = "group",
      id = id,
      by = depth_key,
      title = key,
      count = #list,
      children = group_nodes(list, groups, level + 1, id),
    }
  end
  return nodes
end

local function item_nodes(items, parent_id)
  local nodes = {}
  for _, item in ipairs(items) do
    local node = { kind = "item", item = item, id = parent_id .. "\1" .. item_key(item) }
    if item.children then
      node.children = item_nodes(item.children, node.id)
    end
    nodes[#nodes + 1] = node
  end
  return nodes
end

local function flatten_items(items, out)
  for _, item in ipairs(items) do
    out[#out + 1] = item
    if item.children then
      flatten_items(item.children, out)
    end
  end
  return out
end

-- ========================
-- Rendering
-- ========================
local function devicon(name)
  local ok, devicons = pcall(require, "nvim-web-devicons")
  if not ok or name == "" then
    return config.icons.file, "TroubleFile"
  end
  local icon, hl = devicons.get_icon(fn.fnamemodify(name, ":t"), fn.fnamemodify(name, ":e"), { default = true })
  return icon or config.icons.file, hl or "TroubleFile"
end

local function new_line()
  local line = { text = "", marks = {} }
  function line:add(text, hl)
    if text == "" then
      return
    end
    if hl then
      table.insert(self.marks, { #self.text, #self.text + #text, hl })
    end
    self.text = self.text .. text
  end
  return line
end

local function severity_icon(severity)
  local key = ({ "error", "warn", "info", "hint" })[severity]
  return key and config.icons[key] or " ", "TroubleIcon" .. (sev_key(severity) or "Hint")
end

-- guides[i] = true when ancestor level i still has siblings below it
local function indent(guides, is_last, depth)
  if depth == 0 then
    return ""
  end
  local parts = {}
  for i = 1, depth - 1 do
    parts[#parts + 1] = guides[i] and config.icons.vertical or config.icons.blank
  end
  if config.indent_guides then
    parts[#parts + 1] = is_last and config.icons.last or config.icons.middle
  else
    parts[#parts + 1] = config.icons.blank
  end
  return table.concat(parts)
end

local function render(view)
  local buf = view.buf
  if not buf or not api.nvim_buf_is_valid(buf) then
    return
  end
  local lines, rows, item_rows = {}, {}, {}

  local function emit(line, meta)
    lines[#lines + 1] = line
    rows[#lines] = meta
    return #lines
  end

  local function walk(nodes, depth, guides)
    for i, node in ipairs(nodes) do
      local is_last = i == #nodes
      if node.kind == "group" then
        local line = new_line()
        line:add(indent(guides, is_last, depth), "TroubleIndent")
        line:add(view.folded[node.id] and config.icons.fold_closed or config.icons.fold_open, "TroubleFoldIcon")
        line:add " "
        if node.by == "filename" then
          local name = node.title == "" and "[No file]" or node.title
          local icon, icon_hl = devicon(node.title)
          line:add(icon, icon_hl)
          line:add " "
          line:add(fn.fnamemodify(name, ":t"), "TroubleBasename")
          local dir = fn.fnamemodify(name, ":~:.:h")
          if node.title ~= "" and dir ~= "." then
            line:add(" " .. dir, "TroubleDirectory")
          end
        else
          line:add(node.title, "TroubleSection")
        end
        line:add(" " .. node.count, "TroubleCount")
        emit(line, { node = node })
        if not view.folded[node.id] then
          local child_guides = vim.list_extend({}, guides)
          child_guides[depth + 1] = not is_last
          walk(node.children, depth + 1, child_guides)
        end
      else
        local item = node.item
        local line = new_line()
        line:add(indent(guides, is_last, depth), "TroubleIndent")
        if node.children and #node.children > 0 then
          line:add(view.folded[node.id] and config.icons.fold_closed or config.icons.fold_open, "TroubleFoldIcon")
          line:add " "
        end
        local msg_lines = vim.split(item.text or "", "\n", { plain = true })
        if item.kind then
          line:add((config.icons.kinds[item.kind] or " ") .. " ", "TroubleKind")
        elseif item.severity then
          local icon, hl = severity_icon(item.severity)
          line:add(icon .. " ", hl)
        end
        line:add(msg_lines[1], "TroubleText")
        if item.detail and item.detail ~= "" then
          line:add(" " .. item.detail, "TroubleSource")
        end
        if item.source then
          line:add(" " .. item.source, "TroubleSource")
        end
        if item.code then
          line:add(" " .. item.code, "TroubleCode")
        end
        line:add((" [%d, %d]"):format(item.row, item.col + 1), "TroublePos")
        local row = emit(line, { node = node, item = item })
        item_rows[item] = row
        if config.multiline and #msg_lines > 1 then
          local cont = {}
          for lvl = 1, depth - 1 do
            cont[#cont + 1] = guides[lvl] and config.icons.vertical or config.icons.blank
          end
          if depth > 0 then
            cont[#cont + 1] = (not is_last and config.indent_guides) and config.icons.vertical or config.icons.blank
          end
          for j = 2, #msg_lines do
            local extra = new_line()
            extra:add(table.concat(cont), "TroubleIndent")
            extra:add("  " .. msg_lines[j], "TroubleText")
            emit(extra, { node = node, item = item, continuation = true })
          end
        end
        if node.children and not view.folded[node.id] then
          local child_guides = vim.list_extend({}, guides)
          child_guides[depth + 1] = not is_last
          walk(node.children, depth + 1, child_guides)
        end
      end
    end
  end
  walk(view.tree, 0, {})

  local text = {}
  for i, line in ipairs(lines) do
    text[i] = line.text
  end
  if #text == 0 then
    text[1] = ""
  end
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, text)
  vim.bo[buf].modifiable = false
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, line in ipairs(lines) do
    for _, m in ipairs(line.marks) do
      pcall(api.nvim_buf_set_extmark, buf, ns, i - 1, m[1], { end_col = m[2], hl_group = m[3], priority = 100 })
    end
  end
  view.rows, view.item_rows = rows, item_rows
end

local function title_of(view)
  local count = #view.flat
  local filter = view.mode.filter or {}
  local extra = {}
  if filter.buf ~= nil then
    table.insert(extra, "buffer")
  end
  if filter.severity then
    table.insert(extra, ({ "errors", "warnings+", "info+", "hints+" })[filter.severity])
  end
  local suffix = #extra > 0 and (" \u{b7} " .. table.concat(extra, ", ")) or ""
  return view.mode.title .. suffix, count
end

local function update_title(view)
  if not valid_win(view.win) then
    return
  end
  local title, count = title_of(view)
  if view.mode.win.type == "float" then
    api.nvim_win_set_config(view.win, { title = (" %s (%d) "):format(title, count), title_pos = "center" })
  else
    vim.wo[view.win].winbar = ("%%#TroubleTitle# %s %%#TroubleCount#%d"):format(title:gsub("%%", "%%%%"), count)
  end
end

-- ========================
-- Items -> tree (after every load)
-- ========================
local function rebuild(view, items)
  local kept = {}
  for _, item in ipairs(items) do
    if passes_filter(view, item) then
      kept[#kept + 1] = item
    end
    if #kept >= config.max_items then
      break
    end
  end
  view.items = kept
  if #view.mode.groups == 0 then
    table.sort(kept, item_less)
    view.tree = item_nodes(kept, "")
  else
    view.tree = group_nodes(kept, view.mode.groups, 1, "")
  end
  view.flat = flatten_items(kept, {})
  -- display order, not source order
  local ordered = {}
  local function collect(nodes)
    for _, node in ipairs(nodes) do
      if node.kind == "item" then
        ordered[#ordered + 1] = node.item
      end
      if node.children then
        collect(node.children)
      end
    end
  end
  collect(view.tree)
  view.flat = ordered
end

-- ========================
-- Preview
-- ========================
local function close_preview(view)
  if view.preview_timer then
    view.preview_timer:stop()
  end
  if view.preview_win and valid_win(view.preview_win) then
    pcall(api.nvim_win_close, view.preview_win, true)
  end
  view.preview_win = nil
end

local function file_lines(item)
  local buf = item.buf or (item.filename ~= "" and fn.bufnr(item.filename) or -1)
  if buf and buf > 0 and api.nvim_buf_is_loaded(buf) then
    return api.nvim_buf_get_lines(buf, 0, -1, false), buf
  end
  if item.filename == "" or fn.filereadable(item.filename) ~= 1 then
    return nil
  end
  local ok, lines = pcall(fn.readfile, item.filename, "", 20000)
  return ok and lines or nil
end

local function show_preview(view, item)
  if not item or not item.filename or item.filename == "" or not valid_win(view.win) then
    return close_preview(view)
  end
  local lines = file_lines(item)
  if not lines then
    return close_preview(view)
  end
  local pbuf
  if view.preview_win and valid_win(view.preview_win) then
    pbuf = api.nvim_win_get_buf(view.preview_win)
  else
    pbuf = api.nvim_create_buf(false, true)
    vim.bo[pbuf].bufhidden = "wipe"
  end
  vim.bo[pbuf].modifiable = true
  api.nvim_buf_set_lines(pbuf, 0, -1, false, lines)
  vim.bo[pbuf].modifiable = false
  local ft = vim.filetype.match { filename = item.filename }
  if ft then
    vim.bo[pbuf].filetype = ""
    local lang = vim.treesitter.language.get_lang(ft)
    if not (lang and pcall(vim.treesitter.start, pbuf, lang)) then
      vim.bo[pbuf].syntax = ft
    end
  end

  local cols, rows_total = vim.o.columns, vim.o.lines
  local width = math.min(config.preview.width, cols - 4)
  local height = math.min(config.preview.height, rows_total - 6)
  local pos = api.nvim_win_get_position(view.win)
  local win_w, win_h = api.nvim_win_get_width(view.win), api.nvim_win_get_height(view.win)
  local row, col
  local position = view.mode.win.position
  if view.mode.win.type == "float" or position == "bottom" then
    row = math.max(0, pos[1] - height - 2)
    col = math.max(0, math.floor((cols - width) / 2))
  elseif position == "top" then
    row = pos[1] + win_h + 1
    col = math.max(0, math.floor((cols - width) / 2))
  elseif position == "right" then
    row, col = pos[1], math.max(0, pos[2] - width - 2)
  else
    row, col = pos[1], math.min(cols - width - 2, pos[2] + win_w + 1)
  end
  row = math.max(0, math.min(row, rows_total - height - 3))
  local cfg = {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = height,
    border = "rounded",
    focusable = false,
    style = "minimal",
    zindex = config.preview.zindex,
    title = " " .. fn.fnamemodify(item.filename, ":t") .. " ",
    title_pos = "center",
  }
  if view.preview_win and valid_win(view.preview_win) then
    api.nvim_win_set_config(view.preview_win, cfg)
  else
    view.preview_win = api.nvim_open_win(pbuf, false, cfg)
  end
  local pw = view.preview_win
  vim.wo[pw].winhighlight = "Normal:TroubleNormal,NormalFloat:TroubleNormal,FloatBorder:TroubleBorder,FloatTitle:TroubleTitle,CursorLine:TroublePreviewLine"
  vim.wo[pw].cursorline, vim.wo[pw].number, vim.wo[pw].wrap = true, true, false
  local row1 = math.min(item.row, #lines)
  pcall(api.nvim_win_set_cursor, pw, { math.max(row1, 1), item.col })
  pcall(api.nvim_win_call, pw, function()
    vim.cmd "normal! zz"
  end)
  api.nvim_buf_clear_namespace(pbuf, preview_ns, 0, -1)
  local end_row = math.min((item.end_row or item.row), #lines)
  pcall(api.nvim_buf_set_extmark, pbuf, preview_ns, row1 - 1, item.col, {
    end_row = end_row - 1,
    end_col = item.end_col or item.col,
    hl_group = "TroublePreview",
    priority = 200,
  })
end

local function item_at_cursor(view)
  if not valid_win(view.win) then
    return nil
  end
  local row = api.nvim_win_get_cursor(view.win)[1]
  local meta = view.rows and view.rows[row]
  return meta and meta.item, meta and meta.node, row
end

local function schedule_preview(view)
  if not (view.auto_preview and view.preview_enabled ~= false) then
    return
  end
  view.preview_timer = view.preview_timer or uv.new_timer()
  view.preview_timer:stop()
  view.preview_timer:start(
    config.preview_delay,
    0,
    vim.schedule_wrap(function()
      if valid_win(view.win) and api.nvim_get_current_win() == view.win then
        local item = item_at_cursor(view)
        if item then
          pcall(show_preview, view, item)
        else
          close_preview(view)
        end
      end
    end)
  )
end

-- ========================
-- Window
-- ========================
local function window_options(win)
  local wo = vim.wo[win]
  wo.number, wo.relativenumber, wo.signcolumn, wo.foldcolumn = false, false, "no", "0"
  wo.foldenable, wo.wrap, wo.list, wo.spell = false, false, false, false
  wo.cursorline, wo.winfixbuf, wo.statuscolumn = true, true, ""
  wo.scrolloff, wo.sidescrolloff = 0, 0
  wo.winhighlight = "Normal:TroubleNormal,NormalNC:TroubleNormalNC,CursorLine:TroubleCursorLine,WinBar:TroubleTitle,WinBarNC:TroubleTitleNC,"
    .. "FloatBorder:TroubleBorder,FloatTitle:TroubleTitle"
end

local function open_window(view)
  local w = view.mode.win
  local buf = view.buf
  if w.type == "float" then
    local width = math.min(math.floor(vim.o.columns * 0.6), 120)
    local height = math.min(math.floor(vim.o.lines * 0.5), 25)
    view.win = api.nvim_open_win(buf, view.focus, {
      relative = "editor",
      width = width,
      height = height,
      row = math.floor((vim.o.lines - height) / 2) - 1,
      col = math.floor((vim.o.columns - width) / 2),
      border = "rounded",
      zindex = w.zindex,
      style = "minimal",
      title = " " .. view.mode.title .. " ",
      title_pos = "center",
    })
  else
    local origin = api.nvim_get_current_win()
    local size = type(w.size) == "table" and w.size or { height = w.size, width = w.size }
    local vertical = w.position == "left" or w.position == "right"
    local cmd = ({ bottom = "botright", top = "topleft", left = "topleft vertical", right = "botright vertical" })[w.position] or "botright"
    vim.cmd(("noautocmd %s %dsplit"):format(cmd, vertical and (size.width or 50) or (size.height or 12)))
    view.win = api.nvim_get_current_win()
    api.nvim_win_set_buf(view.win, buf)
    vim.wo[view.win].winfixwidth = vertical
    vim.wo[view.win].winfixheight = not vertical
    if not view.focus and valid_win(origin) then
      api.nvim_set_current_win(origin)
    end
  end
  window_options(view.win)
end

local function close_view(view)
  if view.closed then
    return
  end
  view.closed = true
  close_preview(view)
  for _, t in ipairs { view.preview_timer, view.refresh_timer } do
    if t then
      t:stop()
      t:close()
    end
  end
  local set = views[view.tab]
  if set and set[view.key] == view then
    set[view.key] = nil
  end
  if last_view[view.tab] == view then
    last_view[view.tab] = nil
  end
  if view.augroup then
    pcall(api.nvim_del_augroup_by_id, view.augroup)
  end
  if valid_win(view.win) then
    pcall(api.nvim_win_close, view.win, true)
  end
  if view.buf and api.nvim_buf_is_valid(view.buf) then
    pcall(api.nvim_buf_delete, view.buf, { force = true })
  end
end

-- ========================
-- Loading
-- ========================
local function cursor_key(view)
  local _, node = item_at_cursor(view)
  return node and node.id
end

local function restore_cursor(view, key, first_time)
  if not valid_win(view.win) then
    return
  end
  local target
  if key then
    for lnum, meta in ipairs(view.rows) do
      if meta.node and meta.node.id == key and not meta.continuation then
        target = lnum
        break
      end
    end
  end
  if not target and first_time then
    for lnum, meta in ipairs(view.rows) do
      if meta.item then
        target = lnum
        break
      end
    end
  end
  if target then
    pcall(api.nvim_win_set_cursor, view.win, { target, 0 })
  end
end

function M._load(view, first_time, done)
  local source = sources[view.mode.source]
  local my = (view.gen or 0) + 1
  view.gen = my
  source(view, function(items)
    vim.schedule(function()
      if view.closed or view.gen ~= my then
        return
      end
      local key = valid_win(view.win) and cursor_key(view)
      rebuild(view, items or {})
      if done then
        done(view)
      end
      if view.closed then
        return
      end
      render(view)
      update_title(view)
      restore_cursor(view, key, first_time)
      if #view.flat == 0 and config.auto_close and not first_time then
        close_view(view)
      end
    end)
  end)
end

local function refresh(view)
  if view.closed then
    return
  end
  if view.mode.source == "qflist" then
    view.changedtick = fn.getqflist({ changedtick = 1 }).changedtick
  end
  M._load(view, false)
end

local function schedule_refresh(view)
  view.refresh_timer = view.refresh_timer or uv.new_timer()
  view.refresh_timer:stop()
  view.refresh_timer:start(
    config.refresh_delay,
    0,
    vim.schedule_wrap(function()
      if not view.closed then
        pcall(refresh, view)
      end
    end)
  )
end

-- ========================
-- Jumping
-- ========================
local function jump_to(view, item, how)
  if not item or not item.filename then
    return
  end
  local win = find_main(view)
  if not win then
    vim.cmd "aboveleft split"
    win = api.nvim_get_current_win()
  end
  api.nvim_set_current_win(win)
  if how == "split" then
    vim.cmd "split"
  elseif how == "vsplit" then
    vim.cmd "vsplit"
  elseif how == "tab" then
    vim.cmd "tab split"
  end
  vim.cmd "normal! m'"
  local current = api.nvim_buf_get_name(api.nvim_get_current_buf())
  if item.filename ~= "" and item.filename ~= current then
    local ok, err = pcall(vim.cmd.edit, fn.fnameescape(item.filename))
    if not ok then
      return notify(tostring(err), vim.log.levels.ERROR)
    end
  end
  local last = api.nvim_buf_line_count(0)
  pcall(api.nvim_win_set_cursor, 0, { math.min(item.row, last), item.col })
  vim.cmd "normal! zv"
  view.main = api.nvim_get_current_win()
end

local function item_row(view, item)
  return view.item_rows and view.item_rows[item]
end

local function sync_list_cursor(view, item)
  local row = item_row(view, item)
  if row and valid_win(view.win) then
    view.following = true
    pcall(api.nvim_win_set_cursor, view.win, { row, 0 })
    view.following = false
  end
end

local function index_of_cursor(view)
  local item, node, row = item_at_cursor(view)
  if item then
    for i, candidate in ipairs(view.flat) do
      if candidate == item then
        return i
      end
    end
  end
  -- on a group line: the item that follows it
  if node and row then
    for lnum = row + 1, #view.rows do
      local meta = view.rows[lnum]
      if meta.item then
        for i, candidate in ipairs(view.flat) do
          if candidate == meta.item then
            return i - 0.5
          end
        end
      end
    end
  end
  return 0
end

-- ========================
-- Views
-- ========================
local function resolve_mode(name, overrides)
  local base = modes[name]
  if not base then
    return nil
  end
  local mode = vim.deepcopy(base)
  mode.win = vim.tbl_deep_extend("force", vim.deepcopy(config.win), mode.win or {})
  for k, v in pairs(overrides or {}) do
    if type(v) == "table" and type(mode[k]) == "table" then
      mode[k] = vim.tbl_deep_extend("force", mode[k], v)
    else
      mode[k] = v
    end
  end
  for _, flag in ipairs { "focus", "follow", "auto_preview" } do
    if mode[flag] == nil then
      mode[flag] = config[flag]
    end
  end
  return mode
end

local function view_key(name, overrides)
  local filter = overrides and overrides.filter
  local win = overrides and overrides.win
  return name .. (filter and vim.inspect(filter) or "") .. (win and win.type == "float" and "float" or "")
end

local function attach_autocmds(view)
  view.augroup = api.nvim_create_augroup("TroubleView" .. view.buf, { clear = true })
  api.nvim_create_autocmd("CursorMoved", {
    group = view.augroup,
    buffer = view.buf,
    callback = function()
      if not view.following then
        schedule_preview(view)
      end
    end,
  })
  api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, {
    group = view.augroup,
    buffer = view.buf,
    callback = function()
      close_preview(view)
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = view.augroup,
    pattern = tostring(view.win),
    callback = function()
      vim.schedule(function()
        close_view(view)
      end)
    end,
  })
  api.nvim_create_autocmd("BufWipeout", {
    group = view.augroup,
    buffer = view.buf,
    callback = function()
      vim.schedule(function()
        close_view(view)
      end)
    end,
  })
end

local function create_buffer(view)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile, vim.bo[buf].buflisted = "nofile", "wipe", false, false
  api.nvim_buf_set_name(buf, ("trouble://%s/%d"):format(view.name, buf))
  vim.bo[buf].modifiable = false
  view.buf = buf
  return buf
end

--- Open (or reuse) the view for `name`.
---@param name string
---@param overrides table|nil  mode overrides, e.g. { focus = true, win = { position = "right" } }
function M.open(name, overrides)
  local mode = resolve_mode(name, overrides)
  if not mode then
    return notify("unknown mode: " .. tostring(name), vim.log.levels.ERROR)
  end
  local tab = api.nvim_get_current_tabpage()
  local set = tab_views(tab)
  local key = view_key(name, overrides)
  local existing = set[key]
  if existing and valid_win(existing.win) then
    existing.mode = mode
    if mode.focus then
      api.nvim_set_current_win(existing.win)
    end
    refresh(existing)
    last_view[tab] = existing
    return existing
  end
  local cur = api.nvim_get_current_win()
  local view = {
    name = name,
    key = key,
    mode = mode,
    tab = tab,
    folded = {},
    items = {},
    flat = {},
    tree = {},
    rows = {},
    item_rows = {},
    focus = mode.focus,
    follow = mode.follow,
    auto_preview = mode.auto_preview,
    auto_refresh = config.auto_refresh,
    main = is_main_candidate(cur) and cur or find_main { tab = tab },
    origin = { win = cur, buf = api.nvim_get_current_buf() },
  }
  if not is_main_candidate(cur) then
    local owner = view_of_win(cur)
    if owner then
      view.origin = owner.origin
    end
  end
  if mode.filter and mode.filter.buf == 0 then
    mode.filter.buf = view.origin.buf
  end

  local first = true
  M._load(view, true, function(v)
    if not first then
      return
    end
    first = false
    if #v.flat == 0 and not config.open_no_results then
      v.closed = true
      return notify("no results for " .. mode.title)
    end
    if #v.flat == 1 and mode.auto_jump then
      v.closed = true
      return jump_to(v, v.flat[1])
    end
    -- close another Trouble split that occupies the same edge
    if mode.win.type ~= "float" then
      for k, other in pairs(set) do
        if other ~= v and other.mode.win.type ~= "float" and other.mode.win.position == mode.win.position then
          close_view(other)
          set[k] = nil
        end
      end
    end
    set[key] = v
    last_view[tab] = v
    create_buffer(v)
    open_window(v)
    vim.bo[v.buf].filetype = "Trouble"
    attach_autocmds(v)
  end)
  return view
end

function M.close(name)
  local tab = api.nvim_get_current_tabpage()
  for key, view in pairs(tab_views(tab)) do
    if not name or view.name == name then
      close_view(view)
      tab_views(tab)[key] = nil
    end
  end
end

function M.toggle(name, overrides)
  local set = tab_views()
  local existing = set[view_key(name, overrides)]
  if existing and valid_win(existing.win) then
    return close_view(existing)
  end
  return M.open(name, overrides)
end

function M.focus(name)
  local view = name and tab_views()[view_key(name)] or last_view[api.nvim_get_current_tabpage()]
  if view and valid_win(view.win) then
    api.nvim_set_current_win(view.win)
  else
    notify "no open list to focus"
  end
end

function M.refresh(name)
  for _, view in pairs(tab_views()) do
    if not name or view.name == name then
      refresh(view)
    end
  end
end

function M.is_open(name)
  for _, view in pairs(tab_views()) do
    if (not name or view.name == name) and valid_win(view.win) then
      return true
    end
  end
  return false
end

function M.count(name)
  for _, view in pairs(tab_views()) do
    if view.name == name or not name then
      return #view.flat
    end
  end
  return 0
end

-- ========================
-- Navigation
-- ========================
local function active_view()
  local view = last_view[api.nvim_get_current_tabpage()]
  if view and valid_win(view.win) and #view.flat > 0 then
    return view
  end
end

local function fallback_qf(count, backwards, edge)
  local cmd
  if edge then
    cmd = backwards and "cfirst" or "clast"
  else
    cmd = (backwards and "cprevious" or "cnext")
  end
  local ok, err = pcall(vim.cmd, (edge and "" or tostring(count)) .. cmd)
  if not ok then
    notify((tostring(err):gsub("^.-E%d+: ", "")))
  end
end

--- Step through the active list; falls back to the quickfix list when none is open.
function M.step(count, backwards, edge)
  local view = active_view()
  if not view then
    return fallback_qf(count, backwards, edge)
  end
  local n = #view.flat
  local target
  if edge then
    target = backwards and 1 or n
  else
    local idx = index_of_cursor(view)
    if backwards then
      target = math.ceil(idx) - (idx % 1 == 0 and count or count - 1)
    else
      target = math.floor(idx) + count
    end
    target = math.max(1, math.min(n, target))
  end
  local item = view.flat[target]
  jump_to(view, item)
  sync_list_cursor(view, item)
end

-- ========================
-- Window actions (all reachable through :TroubleAction)
-- ========================
local actions = {}

function actions.jump(view)
  local item, node = item_at_cursor(view)
  if item then
    return jump_to(view, item)
  end
  if node then
    view.folded[node.id] = not view.folded[node.id] or nil
    render(view)
  end
end

function actions.jump_close(view)
  local item = item_at_cursor(view)
  if item then
    close_view(view)
    jump_to(view, item)
  end
end

for _, how in ipairs { "split", "vsplit", "tab" } do
  actions["jump_" .. how] = function(view)
    local item = item_at_cursor(view)
    if item then
      jump_to(view, item, how)
    end
  end
end

function actions.close(view)
  close_view(view)
end

function actions.cancel(view)
  if view.preview_win then
    close_preview(view)
  end
end

function actions.refresh(view)
  refresh(view)
end

function actions.toggle_refresh(view)
  view.auto_refresh = not view.auto_refresh
  notify("auto refresh " .. (view.auto_refresh and "on" or "off"))
end

function actions.preview(view)
  if view.preview_win then
    return close_preview(view)
  end
  local item = item_at_cursor(view)
  if item then
    show_preview(view, item)
  end
end

function actions.toggle_preview(view)
  view.auto_preview = not view.auto_preview
  if not view.auto_preview then
    close_preview(view)
  else
    schedule_preview(view)
  end
  notify("auto preview " .. (view.auto_preview and "on" or "off"))
end

local function move_in_list(view, count, backwards)
  local rows = {}
  for lnum, meta in ipairs(view.rows) do
    if meta.item and not meta.continuation then
      rows[#rows + 1] = lnum
    end
  end
  if #rows == 0 then
    return
  end
  local cur = api.nvim_win_get_cursor(view.win)[1]
  local target
  if backwards then
    for i = #rows, 1, -1 do
      if rows[i] < cur then
        target = rows[i]
        count = count - 1
        if count == 0 then
          break
        end
      end
    end
  else
    for i = 1, #rows do
      if rows[i] > cur then
        target = rows[i]
        count = count - 1
        if count == 0 then
          break
        end
      end
    end
  end
  if target then
    api.nvim_win_set_cursor(view.win, { target, 0 })
  end
end

function actions.next(view, count)
  move_in_list(view, count or 1, false)
end

function actions.prev(view, count)
  move_in_list(view, count or 1, true)
end

local function set_fold(view, mode)
  local _, node = item_at_cursor(view)
  if not node then
    return
  end
  -- on a plain item, act on its parent group
  if not node.children or #node.children == 0 then
    local row = api.nvim_win_get_cursor(view.win)[1]
    for lnum = row, 1, -1 do
      local m = view.rows[lnum]
      if m and m.node and m.node.children and #m.node.children > 0 and m.node ~= node then
        node = m.node
        break
      end
    end
  end
  if mode == "toggle" then
    view.folded[node.id] = not view.folded[node.id] or nil
  elseif mode == "open" then
    view.folded[node.id] = nil
  else
    view.folded[node.id] = true
  end
  render(view)
  restore_cursor(view, node.id)
end

function actions.fold_toggle(view)
  set_fold(view, "toggle")
end
function actions.fold_open(view)
  set_fold(view, "open")
end
function actions.fold_close(view)
  set_fold(view, "close")
end

local function set_all_folds(view, folded)
  local function visit(nodes)
    for _, node in ipairs(nodes) do
      if node.children and #node.children > 0 then
        view.folded[node.id] = folded or nil
        visit(node.children)
      end
    end
  end
  visit(view.tree)
  render(view)
  if valid_win(view.win) then
    pcall(api.nvim_win_set_cursor, view.win, { 1, 0 })
  end
end

function actions.fold_open_all(view)
  set_all_folds(view, false)
end
function actions.fold_close_all(view)
  set_all_folds(view, true)
end

function actions.severity(view)
  local filter = view.mode.filter or {}
  local current = filter.severity or false
  local idx = 1
  for i, v in ipairs(severity_cycle) do
    if v == current then
      idx = i
    end
  end
  local nextv = severity_cycle[idx % #severity_cycle + 1]
  view.mode.filter = vim.tbl_extend("force", filter, { severity = nextv or nil })
  refresh(view)
end

function actions.filter_buffer(view)
  local filter = view.mode.filter or {}
  view.mode.filter = vim.tbl_extend("force", filter, { buf = filter.buf == nil and view.origin.buf or nil })
  refresh(view)
end

function actions.inspect(view)
  local item = item_at_cursor(view)
  if not item then
    return
  end
  local parts = { item.text }
  for _, key in ipairs { "source", "code", "kind", "detail" } do
    if item[key] then
      table.insert(parts, ("%s: %s"):format(key, item[key]))
    end
  end
  table.insert(parts, ("%s:%d:%d"):format(fn.fnamemodify(item.filename or "", ":~:."), item.row, item.col + 1))
  notify(table.concat(parts, "\n"))
end

function actions.help()
  local lines = {}
  for _, m in ipairs(api.nvim_buf_get_keymap(api.nvim_get_current_buf(), "n")) do
    if m.desc then
      lines[#lines + 1] = ("%-8s %s"):format(m.lhs, m.desc)
    end
  end
  table.sort(lines)
  notify(table.concat(lines, "\n"))
end

function M.action(name, count)
  local view = view_of_win(api.nvim_get_current_win())
  if not view then
    return notify "not in a Trouble window"
  end
  local act = actions[name]
  if not act then
    return notify("unknown action: " .. tostring(name), vim.log.levels.ERROR)
  end
  act(view, count)
end

-- ========================
-- Following the source cursor
-- ========================
local follow_timer
local function follow_cursor()
  local win = api.nvim_get_current_win()
  if not is_main_candidate(win) then
    return
  end
  local name = api.nvim_buf_get_name(api.nvim_win_get_buf(win))
  local cur = api.nvim_win_get_cursor(win)
  local row, col = cur[1], cur[2]
  for _, view in pairs(tab_views()) do
    if view.follow and valid_win(view.win) and win ~= view.win then
      local exact, same_row
      for _, item in ipairs(view.flat) do
        if item.filename == name and item_row(view, item) then
          local er, ec = item.end_row or item.row, item.end_col or item.col
          local inside = (row > item.row or (row == item.row and col >= item.col)) and (row < er or (row == er and col <= ec))
          if inside then
            exact = exact or item
          elseif item.row == row then
            same_row = same_row or item
          end
        end
      end
      local target = exact or same_row
      if target then
        sync_list_cursor(view, target)
      end
    end
  end
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

local view_actions = { "open", "close", "toggle", "focus", "refresh" }

-- "diagnostics toggle focus=true win.position=right severity=error" -> name, action, overrides
local function parse_args(args)
  local name, action, overrides = nil, nil, {}
  for _, token in ipairs(args) do
    local k, v = token:match "^([%w_%.]+)=(.*)$"
    if k then
      if k == "severity" then
        local sev = severity_names[v:lower()] or tonumber(v)
        dotted_set(overrides, "filter.severity", sev)
      else
        dotted_set(overrides, k, parse_value(v))
      end
    elseif modes[token] then
      name = token
    elseif vim.tbl_contains(view_actions, token) then
      action = token
    else
      return nil, nil, nil, token
    end
  end
  return name, action, overrides
end

local function dispatch(name, action, overrides)
  action = action or "toggle"
  if action == "close" then
    return M.close(name)
  elseif action == "refresh" then
    return M.refresh(name)
  elseif action == "focus" then
    return M.focus(name)
  elseif not name then
    return notify "which mode? e.g. :Trouble diagnostics toggle"
  elseif action == "open" then
    return M.open(name, overrides)
  end
  return M.toggle(name, overrides)
end

command(
  "Trouble",
  function(o)
    local name, action, overrides, bad = parse_args(o.fargs)
    if bad then
      return notify("unknown argument: " .. bad, vim.log.levels.ERROR)
    end
    dispatch(name, action, overrides)
  end,
  "Trouble: :Trouble {mode} [open|close|toggle|focus|refresh] [key=value ...]",
  {
    nargs = "*",
    complete = function(arglead)
      local out = {}
      if arglead:find "=" then
        return out
      end
      for _, list in ipairs {
        mode_order,
        view_actions,
        { "focus=", "follow=", "auto_preview=", "severity=", "filter.buf=", "win.position=", "win.size=", "win.type=" },
      } do
        for _, item in ipairs(list) do
          if vim.startswith(item, arglead) then
            out[#out + 1] = item
          end
        end
      end
      return out
    end,
  }
)

command(
  "TroubleToggle",
  function(o)
    local name, _, overrides = parse_args(o.fargs)
    M.toggle(name or "diagnostics", overrides)
  end,
  "Toggle a Trouble list (default: diagnostics)",
  {
    nargs = "*",
    complete = function()
      return mode_order
    end,
  }
)

command(
  "TroubleClose",
  function(o)
    M.close(o.args ~= "" and o.args or nil)
  end,
  "Close Trouble lists in this tab (optionally one mode)",
  {
    nargs = "?",
    complete = function()
      return mode_order
    end,
  }
)

command(
  "TroubleFocus",
  function(o)
    M.focus(o.args ~= "" and o.args or nil)
  end,
  "Move into the open Trouble list",
  {
    nargs = "?",
    complete = function()
      return mode_order
    end,
  }
)

command("TroubleRefresh", function()
  M.refresh()
end, "Refresh the open Trouble lists")

local function count_of(o)
  return math.max(1, tonumber(o.args) or (o.count > 0 and o.count or 1))
end

command("TroubleNext", function(o)
  M.step(count_of(o), false)
end, "Next item of the open list (falls back to :cnext)", { nargs = "?", count = true })
command("TroublePrev", function(o)
  M.step(count_of(o), true)
end, "Previous item of the open list (falls back to :cprevious)", { nargs = "?", count = true })
command("TroubleFirst", function()
  M.step(1, true, true)
end, "First item of the open list (falls back to :cfirst)")
command("TroubleLast", function()
  M.step(1, false, true)
end, "Last item of the open list (falls back to :clast)")

local action_names = vim.tbl_keys(actions)
table.sort(action_names)
command(
  "TroubleAction",
  function(o)
    M.action(o.fargs[1], tonumber(o.fargs[2]) or (o.count > 0 and o.count or nil))
  end,
  "Run an action inside a Trouble window",
  {
    nargs = "+",
    count = true,
    complete = function()
      return action_names
    end,
  }
)

-- ========================
-- Autocommands
-- ========================
api.nvim_create_autocmd("DiagnosticChanged", {
  group = group,
  callback = function()
    for _, set in pairs(views) do
      for _, view in pairs(set) do
        if view.mode.source == "diagnostics" and view.auto_refresh and valid_win(view.win) then
          schedule_refresh(view)
        end
      end
    end
  end,
})

-- The quickfix / location lists have no change event: poll their changedtick.
api.nvim_create_autocmd({ "QuickFixCmdPost", "BufEnter", "WinEnter", "FocusGained", "CursorHold" }, {
  group = group,
  callback = function()
    for _, view in pairs(tab_views()) do
      if view.auto_refresh and valid_win(view.win) then
        if view.mode.source == "qflist" then
          local tick = fn.getqflist({ changedtick = 1 }).changedtick
          if tick ~= view.changedtick then
            schedule_refresh(view)
          end
        elseif view.mode.source == "loclist" then
          schedule_refresh(view)
        end
      end
    end
  end,
})

api.nvim_create_autocmd({ "CursorMoved", "CursorHold" }, {
  group = group,
  callback = function()
    local any = false
    for _, view in pairs(tab_views()) do
      any = any or (view.follow and valid_win(view.win))
    end
    if not any then
      return
    end
    follow_timer = follow_timer or uv.new_timer()
    follow_timer:stop()
    follow_timer:start(
      config.follow_delay,
      0,
      vim.schedule_wrap(function()
        pcall(follow_cursor)
      end)
    )
  end,
})

api.nvim_create_autocmd("WinEnter", {
  group = group,
  callback = function()
    local win = api.nvim_get_current_win()
    if is_main_candidate(win) then
      main_win[api.nvim_get_current_tabpage()] = win
    end
    local view = view_of_win(win)
    if view then
      last_view[view.tab] = view
    end
  end,
})

api.nvim_create_autocmd("TabClosed", {
  group = group,
  callback = function()
    local live = {}
    for _, tab in ipairs(api.nvim_list_tabpages()) do
      live[tab] = true
    end
    for tab, set in pairs(views) do
      if not live[tab] then
        for _, view in pairs(set) do
          close_view(view)
        end
        views[tab], last_view[tab], main_win[tab] = nil, nil, nil
      end
    end
  end,
})

api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = "qf",
  callback = function(ev)
    if not config.replace_qf then
      return
    end
    local win = fn.bufwinid(ev.buf)
    if win < 0 then
      return
    end
    local info = fn.getwininfo(win)[1]
    local mode = info.loclist == 1 and "loclist" or "qflist"
    vim.schedule(function()
      if valid_win(win) then
        pcall(api.nvim_win_close, win, true)
      end
      M.open(mode, { focus = true })
    end)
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
