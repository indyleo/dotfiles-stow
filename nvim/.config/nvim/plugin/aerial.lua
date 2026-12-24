-- aerial.lua
-- Code outline sidebar in the spirit of stevearc/aerial.nvim.
-- Symbols come from LSP (textDocument/documentSymbol) with a treesitter
-- fallback. Icons come from nvim-web-devicons and the theme's palette.
-- Keymaps live in lua/keymaps.lua.
if vim.g.loaded_aerial_plugin then
  return
end
vim.g.loaded_aerial_plugin = true

local api, fn = vim.api, vim.fn

-- ========================
-- Configuration
-- ========================
local config = {
  side = "right", -- "left" or "right"
  width = 34,
  close_on_select = false,
  autojump = true, -- scroll the source to each symbol as you move through the outline
  highlight_source = true, -- mark the hovered symbol's range in the source
  flash_ms = 250, -- flash after jumping
  debounce_ms = 250,
  max_file_lines = 20000,
  pick_letters = "asdfjklghqwertyuiopzxcvbnmASDFJKLGHQWERTYUIOPZXCVBNM",
  -- Kinds shown by default; toggle the rest with `f` in the outline.
  filter_kind = {
    "Class",
    "Constructor",
    "Enum",
    "Function",
    "Interface",
    "Method",
    "Module",
    "Namespace",
    "Package",
    "Struct",
    "Heading",
  },
}

local kind_filter = {}
for _, kind in ipairs(config.filter_kind) do
  kind_filter[kind] = true
end
local show_all = false

local lsp_kinds = {
  "File",
  "Module",
  "Namespace",
  "Package",
  "Class",
  "Method",
  "Property",
  "Field",
  "Constructor",
  "Enum",
  "Interface",
  "Function",
  "Variable",
  "Constant",
  "String",
  "Number",
  "Boolean",
  "Array",
  "Object",
  "Key",
  "Null",
  "EnumMember",
  "Struct",
  "Event",
  "Operator",
  "TypeParameter",
}

local kind_icons = {
  File = "",
  Module = "",
  Namespace = "",
  Package = "",
  Class = "",
  Method = "",
  Property = "",
  Field = "",
  Constructor = "",
  Enum = "",
  Interface = "",
  Function = "",
  Variable = "",
  Constant = "",
  String = "",
  Number = "",
  Boolean = "",
  Array = "",
  Object = "",
  Key = "",
  Null = "",
  EnumMember = "",
  Struct = "",
  Event = "",
  Operator = "",
  TypeParameter = "",
  Heading = "#",
}

-- Palette key used to color each kind's icon.
local kind_colors = {
  Function = "blue",
  Method = "blue",
  Constructor = "blue",
  Class = "purple",
  Interface = "purple",
  Struct = "purple",
  Enum = "purple",
  Module = "purple",
  Namespace = "purple",
  Package = "purple",
  Variable = "aqua",
  Constant = "orange",
  Field = "yellow",
  Property = "yellow",
  EnumMember = "yellow",
  Key = "yellow",
  String = "green",
  Heading = "aqua",
}

-- ========================
-- State
-- ========================
local ns = api.nvim_create_namespace "aerial"
local ns_current = api.nvim_create_namespace "aerial_current"
local ns_source = api.nvim_create_namespace "aerial_source"
local caches = {} -- [buf] = { symbols, backend, collapsed, req }
local statusline_used = false -- set once something asks for the statusline path
local states = {} -- [tabpage] = { win, buf, src_win, src_buf, lines }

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
  fg4 = "#7e8293",
  red = "#ff9f1c",
  green = "#52eb9e",
  yellow = "#f5bc69",
  blue = "#4deeea",
  purple = "#d94f90",
  aqua = "#50ecc4",
  orange = "#ff9f1c",
}

local function palette()
  return _G.__colorscheme_palette or fallback_palette
end

local function apply_highlights()
  local c = palette()
  -- Palette entries may be missing in a custom palette, so fall back per key.
  local function color(key)
    return c[key] or fallback_palette[key]
  end

  local groups = {
    AerialGuide = { fg = color "bg3" },
    AerialArrow = { fg = color "fg4" },
    AerialTitle = { fg = color "fg3", bold = true },
    AerialDetail = { fg = color "fg4" },
    AerialLine = { bg = color "bg2" },
    AerialCurrent = { fg = color "yellow", bg = color "bg1", bold = true },
    AerialRange = { bg = color "bg2" },
    AerialPick = { fg = color "purple", bold = true },
    AerialMore = { fg = color "yellow", bold = true },
    AerialCommented = { fg = color "fg4", italic = true, strikethrough = true },
  }
  for kind in pairs(kind_icons) do
    groups["AerialIcon" .. kind] = { fg = color(kind_colors[kind] or "fg3") }
  end
  for name, hl in pairs(groups) do
    api.nvim_set_hl(0, name, hl)
  end
end

local function file_icon(buf)
  local ok, devicons = pcall(require, "nvim-web-devicons")
  if not ok then
    return nil
  end

  local name = fn.fnamemodify(api.nvim_buf_get_name(buf), ":t")
  local icon, color = devicons.get_icon_color(name, fn.fnamemodify(name, ":e"))
  if not icon then
    icon, color = devicons.get_icon_color_by_filetype(vim.bo[buf].filetype, { default = true })
  end
  api.nvim_set_hl(0, "AerialFileIcon", { fg = color })
  return icon
end

-- ========================
-- Symbol model
-- ========================
-- item = { name, kind, lnum, end_lnum, row, col, children, key }
--   lnum/end_lnum: the symbol's full range (0-based rows)
--   row/col:       where the cursor lands when jumping (the name)

local function new_item(name, kind, parent, range_start, range_end, row, col)
  name = (name or ""):gsub("\n.*", "")
  local item = {
    name = name,
    kind = kind,
    lnum = range_start,
    end_lnum = range_end,
    row = row or range_start,
    col = col or 0,
    children = {},
    parent = parent,
  }
  item.key = (parent and parent.key .. "/" or "") .. kind .. ":" .. name
  return item
end

-- ---- treesitter backend ----
local ts_kind = {
  function_declaration = "Function",
  function_definition = "Function",
  function_item = "Function",
  function_signature_item = "Function",
  method_declaration = "Method",
  method_definition = "Method",
  arrow_function = "Function",
  function_expression = "Function",
  ["function"] = "Function",
  class_declaration = "Class",
  class_definition = "Class",
  class_specifier = "Class",
  struct_item = "Struct",
  struct_specifier = "Struct",
  union_specifier = "Struct",
  enum_item = "Enum",
  enum_specifier = "Enum",
  enum_declaration = "Enum",
  interface_declaration = "Interface",
  trait_item = "Interface",
  impl_item = "Class",
  mod_item = "Module",
  internal_module = "Module",
  namespace_definition = "Namespace",
  type_spec = "Class",
  section = "Heading",
}

-- Types that are only symbols when they have a body (not forward declarations).
local needs_body = {
  struct_specifier = true,
  union_specifier = true,
  enum_specifier = true,
  class_specifier = true,
}

local container_kinds = { Class = true, Struct = true, Interface = true }

-- `source`: parse this string (in the buffer's language) instead of the buffer.
local function ts_symbols(buf, source)
  local ok, parser
  if source then
    local lang = vim.treesitter.language.get_lang(vim.bo[buf].filetype) or vim.bo[buf].filetype
    ok, parser = pcall(vim.treesitter.get_string_parser, source, lang)
  else
    ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
  end
  if not ok or not parser then
    return nil
  end
  local trees = parser:parse()
  local root = trees and trees[1] and trees[1]:root()
  if not root then
    return nil
  end

  local function text(node)
    return vim.treesitter.get_node_text(node, source or buf)
  end

  local function field(node, name)
    return node:field(name)[1]
  end

  -- C-style: the name hides inside nested declarators.
  local function declarator_name(node)
    local d = field(node, "declarator")
    while d do
      local t = d:type()
      if t == "identifier" or t == "field_identifier" or t == "qualified_identifier" or t == "destructor_name" or t == "operator_name" then
        return d
      end
      d = field(d, "declarator")
    end
  end

  -- `local f = function() end`, `foo = () => {}`, `{ key = function() end }`
  local function assigned_name(node)
    local parent = node:parent()
    if not parent then
      return nil
    end
    local pt = parent:type()
    if pt == "variable_declarator" or pt == "public_field_definition" or pt == "field_definition" or pt == "field" then
      return field(parent, "name")
    elseif pt == "pair" then
      return field(parent, "key")
    elseif pt == "assignment_expression" then
      return field(parent, "left")
    elseif pt == "expression_list" then
      local grand = parent:parent()
      if grand and grand:type() == "variable_declaration" then
        grand = grand:named_child(0)
      end
      if grand and grand:type() == "assignment_statement" then
        return grand:named_child(0)
      end
    end
  end

  local out = {}

  -- Returns kind, name node (or text), for a node that is a symbol.
  local function classify(node, parent)
    local t = node:type()
    local kind = ts_kind[t]
    if not kind then
      return nil
    end
    if needs_body[t] and not field(node, "body") then
      return nil
    end

    if t == "impl_item" then
      local ty, trait = field(node, "type"), field(node, "trait")
      return kind, "impl " .. (trait and text(trait) .. " for " or "") .. (ty and text(ty) or "?"), ty
    elseif t == "type_spec" then
      local def = field(node, "type")
      local def_type = def and def:type()
      if def_type == "struct_type" then
        kind = "Struct"
      elseif def_type == "interface_type" then
        kind = "Interface"
      end
    elseif t == "section" then
      local heading = node:named_child(0)
      if not heading or not heading:type():find "heading" then
        return nil
      end
      local content = field(heading, "heading_content") or heading
      return kind, vim.trim((text(content):gsub("^#+%s*", ""))), heading
    end

    local name_node = field(node, "name") or declarator_name(node)
    if not name_node and kind == "Function" then
      name_node = assigned_name(node)
    end
    if not name_node then
      return nil
    end

    local name = text(name_node)
    if kind == "Function" then
      if name:find ":" then
        kind = "Method" -- lua: function M:method()
      elseif parent and container_kinds[parent.kind] then
        kind = "Method"
      end
    end
    return kind, name, name_node
  end

  local function walk(node, parent)
    local kind, name, name_node = classify(node, parent)
    local item
    if kind and name and name ~= "" then
      local start_row = node:range()
      local _, _, end_row, end_col = node:range()
      if end_col == 0 and end_row > start_row then
        end_row = end_row - 1
      end
      local row, col = name_node:range()
      item = new_item(name, kind, parent, start_row, end_row, row, col)
      item.broken = node:has_error()
      table.insert(parent and parent.children or out, item)
    end
    for child in node:iter_children() do
      if child:named() then
        walk(child, item or parent)
      end
    end
  end

  walk(root, nil)
  return out
end

-- ---- LSP backend ----
local function lsp_symbols(result, buf)
  local uri = vim.uri_from_bufnr(buf)
  local function pos(p)
    return p.line, p.character
  end

  -- Hierarchical DocumentSymbol[]
  if result[1] and result[1].range then
    local function convert(list, parent)
      local items = {}
      for _, sym in ipairs(list) do
        local kind = lsp_kinds[sym.kind] or "Variable"
        local sel = sym.selectionRange or sym.range
        local row, col = pos(sel.start)
        local item = new_item(sym.name, kind, parent, sym.range.start.line, sym.range["end"].line, row, col)
        item.children = convert(sym.children or {}, item)
        items[#items + 1] = item
      end
      table.sort(items, function(a, b)
        return a.lnum < b.lnum
      end)
      return items
    end
    return convert(result, nil)
  end

  -- Flat SymbolInformation[]: rebuild the tree from range containment.
  local flat = {}
  for _, sym in ipairs(result) do
    if sym.location and sym.location.uri == uri then
      flat[#flat + 1] = sym
    end
  end
  table.sort(flat, function(a, b)
    local ra, rb = a.location.range, b.location.range
    if ra.start.line ~= rb.start.line then
      return ra.start.line < rb.start.line
    end
    return ra["end"].line > rb["end"].line
  end)

  local roots, stack = {}, {}
  for _, sym in ipairs(flat) do
    local range = sym.location.range
    while #stack > 0 and stack[#stack].end_lnum < range.start.line do
      stack[#stack] = nil
    end
    local parent = stack[#stack]
    local row, col = pos(range.start)
    local item = new_item(sym.name, lsp_kinds[sym.kind] or "Variable", parent, range.start.line, range["end"].line, row, col)
    table.insert(parent and parent.children or roots, item)
    stack[#stack + 1] = item
  end
  return roots
end

local function lsp_clients(buf)
  return vim.lsp.get_clients { bufnr = buf, method = "textDocument/documentSymbol" }
end

-- ---- commented-out symbols ----
-- Commented code is read back by stripping the comment markers and parsing what
-- is left, so it shows up however it was commented and survives reopening.
local MAX_COMMENT_LINES = 500

-- Contiguous runs of commented text: { row = first content row, lines = {...} }
local function comment_runs(buf)
  local comment = package.loaded["comment"]
  if not (comment and comment.markers) then
    return {}
  end
  local prefix, suffix, block = comment.markers(buf)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local runs, current = {}, nil
  local i = 1
  while i <= #lines do
    local indent, rest = lines[i]:match "^(%s*)(.*)$"
    local closing
    if block and vim.trim(rest) == block.prefix then
      for j = i + 1, math.min(#lines, i + MAX_COMMENT_LINES) do
        if vim.trim(lines[j]) == block.suffix then
          closing = j
          break
        end
      end
    end
    if closing then
      runs[#runs + 1] = { row = i, lines = vim.list_slice(lines, i + 1, closing - 1) }
      current, i = nil, closing
    elseif prefix ~= "" and suffix == "" and vim.startswith(rest, prefix) then
      if not current or #current.lines >= MAX_COMMENT_LINES then
        current = { row = i - 1, lines = {} }
        runs[#runs + 1] = current
      end
      current.lines[#current.lines + 1] = indent .. rest:sub(#prefix + 1):gsub("^ ", "")
    else
      current = nil
    end
    i = i + 1
  end
  return runs
end

local function mark_commented(item, offset, parent)
  item.commented, item.parent = true, parent
  item.lnum, item.end_lnum, item.row = item.lnum + offset, item.end_lnum + offset, item.row + offset
  item.key = (parent and parent.key .. "/" or "") .. item.kind .. ":" .. item.name
  for _, child in ipairs(item.children) do
    mark_commented(child, offset, item)
  end
end

local function commented_symbols(buf)
  local found = {}
  local js = vim.bo[buf].filetype:match "^javascript" or vim.bo[buf].filetype:match "^typescript"
  for _, run in ipairs(comment_runs(buf)) do
    local covered = 0
    for i, first in ipairs(run.lines) do
      if i > covered and first:match "[%w_#]" then
        -- dedent so an indented (e.g. python method) definition parses alone
        local indent = #first:match "^%s*"
        local chunk = {}
        for j = i, #run.lines do
          local line = run.lines[j]
          if line:match "%S" and #line:match "^%s*" < indent then
            break
          end
          chunk[#chunk + 1] = line:sub(indent + 1)
        end
        local source = table.concat(chunk, "\n")
        local item, skip = (ts_symbols(buf, source) or {})[1], 0
        if js and not (item and item.lnum == 0 and not item.broken) then
          -- class methods only parse inside a class
          local class = (ts_symbols(buf, "class _ {\n" .. source .. "\n}") or {})[1]
          item, skip = class and class.children[1], 1
        end
        if item and item.lnum == skip and not item.broken then
          mark_commented(item, run.row + i - 1 - skip)
          item.col = item.col + indent
          found[#found + 1] = item
          covered = item.end_lnum - run.row + 1
        end
      end
    end
  end
  return found
end

local function drop_commented(items)
  for i = #items, 1, -1 do
    if items[i].commented then
      table.remove(items, i)
    else
      drop_commented(items[i].children)
    end
  end
end

-- Slot each commented symbol under the live symbol that contains it.
local function add_commented(buf, symbols)
  drop_commented(symbols)
  for _, item in ipairs(commented_symbols(buf)) do
    local list, parent = symbols, nil
    local i = 1
    while i <= #list do
      local other = list[i]
      if not other.commented and other.lnum < item.lnum and item.end_lnum <= other.end_lnum then
        list, parent, i = other.children, other, 1
      else
        i = i + 1
      end
    end
    item.parent = parent
    item.key = (parent and parent.key .. "/" or "") .. item.kind .. ":" .. item.name
    local at = #list + 1
    for n, other in ipairs(list) do
      if other.lnum > item.lnum then
        at = n
        break
      end
    end
    table.insert(list, at, item)
  end
  return symbols
end

-- ---- cache ----
local function supported(buf)
  return api.nvim_buf_is_valid(buf)
    and vim.bo[buf].buftype == ""
    and vim.bo[buf].filetype ~= ""
    and vim.bo[buf].filetype ~= "aerial"
    and api.nvim_buf_line_count(buf) <= config.max_file_lines
end

local render_buffer -- defined below

local function refresh(buf)
  if not supported(buf) then
    return
  end

  local cache = caches[buf] or { collapsed = {}, req = 0 }
  caches[buf] = cache
  local has_lsp = #lsp_clients(buf) > 0

  -- Treesitter is instant, so use it until (or instead of) the language server.
  if not has_lsp or not cache.symbols then
    cache.symbols = ts_symbols(buf) or {}
    cache.backend = "treesitter"
  end

  add_commented(buf, cache.symbols) -- LSP results may predate this edit
  cache.tick = api.nvim_buf_get_changedtick(buf)

  if has_lsp then
    cache.req = cache.req + 1
    local id = cache.req
    vim.lsp.buf_request_all(buf, "textDocument/documentSymbol", { textDocument = vim.lsp.util.make_text_document_params(buf) }, function(results)
      if caches[buf] ~= cache or cache.req ~= id or not api.nvim_buf_is_valid(buf) then
        return
      end
      for _, response in pairs(results) do
        local symbols = response.result and #response.result > 0 and lsp_symbols(response.result, buf)
        if symbols and #symbols > 0 then
          cache.symbols = add_commented(buf, symbols)
          cache.backend = "lsp"
          render_buffer(buf)
          return
        end
      end
      -- nothing live left (all commented out): don't keep the old entries
      cache.symbols = add_commented(buf, ts_symbols(buf) or {})
      cache.backend = "treesitter"
      render_buffer(buf)
    end)
  end

  render_buffer(buf)
end

local function get_cache(buf)
  if not caches[buf] then
    refresh(buf)
  end
  return caches[buf]
end

-- ========================
-- Display tree
-- ========================
local function passes(item)
  return show_all or kind_filter[item.kind] or false
end

local function has_visible(items)
  for _, item in ipairs(items) do
    if passes(item) or has_visible(item.children) then
      return true
    end
  end
  return false
end

-- Hidden kinds are skipped and their children promoted one level up.
local function build(items, collapsed, ignore_collapse)
  local out = {}
  for _, item in ipairs(items) do
    if passes(item) then
      local node = { item = item, kids = {} }
      node.expandable = has_visible(item.children)
      if node.expandable and (ignore_collapse or not collapsed[item.key]) then
        node.kids = build(item.children, collapsed, ignore_collapse)
      end
      out[#out + 1] = node
    else
      vim.list_extend(out, build(item.children, collapsed, ignore_collapse))
    end
  end
  return out
end

local function flatten(nodes, out)
  out = out or {}
  for _, node in ipairs(nodes) do
    out[#out + 1] = node.item
    flatten(node.kids, out)
  end
  return out
end

-- ========================
-- Rendering
-- ========================
local function valid_win(win)
  return win ~= nil and api.nvim_win_is_valid(win)
end

local function current_state()
  local tab = api.nvim_get_current_tabpage()
  local st = states[tab]
  if st and not valid_win(st.win) then
    states[tab] = nil
    return nil
  end
  return st
end

local function emit(nodes, guides, depth, rows)
  for i, node in ipairs(nodes) do
    local last = i == #nodes
    local item = node.item
    local guide = table.concat(guides)
    local branch = depth > 0 and (last and "└╴" or "├╴") or ""
    local arrow = node.expandable and (#node.kids > 0 and "▾ " or "▸ ") or "  "
    local icon = kind_icons[item.kind] or kind_icons.Variable

    rows[#rows + 1] = { node = node, item = item, guide = guide .. branch, arrow = arrow, icon = icon }

    local next_guides = guides
    if depth > 0 then
      next_guides = vim.list_extend(vim.list_slice(guides), { last and "  " or "│ " })
    end
    emit(node.kids, next_guides, depth + 1, rows)
  end
end

local function winbar(st, cache)
  local name = st.src_buf and fn.fnamemodify(api.nvim_buf_get_name(st.src_buf), ":t") or ""
  name = name == "" and "[No Name]" or name
  local icon = st.src_buf and file_icon(st.src_buf)
  local left = "%#AerialTitle# " .. (icon and ("%#AerialFileIcon#" .. icon .. " %#AerialTitle#") or "") .. name:gsub("%%", "%%%%")

  local right = ""
  if cache then
    right = "%#AerialDetail#" .. (cache.backend == "lsp" and "lsp" or "ts") .. " "
    if show_all then
      right = "%#AerialMore#all %" .. right
    end
    if not config.autojump then
      right = "%#AerialMore#manual " .. right
    end
  end
  return left .. "%=" .. right .. " "
end

local function set_cursor_row(st, row)
  row = math.max(1, math.min(row, math.max(1, #st.rows)))
  api.nvim_win_set_cursor(st.win, { row, 0 })
end

local function item_row(st, item)
  for i, r in ipairs(st.rows) do
    if r.item.key == item.key then
      return i
    end
  end
end

local function highlight_current(st)
  api.nvim_buf_clear_namespace(st.buf, ns_current, 0, -1)
  if not valid_win(st.src_win) or not st.src_buf or api.nvim_win_get_buf(st.src_win) ~= st.src_buf then
    return
  end

  local row = api.nvim_win_get_cursor(st.src_win)[1] - 1
  local best
  for i, r in ipairs(st.rows) do
    if r.item.lnum <= row and row <= r.item.end_lnum then
      best = i
    end
  end
  st.current = best
  if not best then
    return
  end

  api.nvim_buf_set_extmark(st.buf, ns_current, best - 1, 0, { line_hl_group = "AerialCurrent", priority = 10 })

  -- Follow along unless the user is driving the outline.
  if api.nvim_get_current_win() ~= st.win then
    set_cursor_row(st, best)
    local info = fn.getwininfo(st.win)[1]
    if best < info.topline or best > info.botline then
      api.nvim_win_call(st.win, function()
        vim.cmd "normal! zz"
      end)
    end
  end
end

local function render(st)
  if not valid_win(st.win) or not api.nvim_buf_is_valid(st.buf) then
    return
  end

  local cache = st.src_buf and caches[st.src_buf]
  local rows = {}
  if cache and cache.symbols then
    emit(build(cache.symbols, cache.collapsed, false), {}, 0, rows)
  end

  -- Keep the cursor on the same symbol when the user is in the outline.
  local focused = api.nvim_get_current_win() == st.win
  local keep = focused and st.rows and st.rows[api.nvim_win_get_cursor(st.win)[1]]
  st.rows = rows

  local lines = {}
  for i, r in ipairs(rows) do
    lines[i] = " " .. r.guide .. r.arrow .. r.icon .. " " .. r.item.name .. (r.item.commented and "  (commented)" or "")
  end
  if #lines == 0 then
    lines = { " No symbols" }
  end

  vim.bo[st.buf].modifiable = true
  api.nvim_buf_set_lines(st.buf, 0, -1, false, lines)
  vim.bo[st.buf].modifiable = false

  api.nvim_buf_clear_namespace(st.buf, ns, 0, -1)
  if #rows == 0 then
    api.nvim_buf_set_extmark(st.buf, ns, 0, 0, { end_row = 0, end_col = #lines[1], hl_group = "AerialDetail" })
  end
  for i, r in ipairs(rows) do
    local guide_end = 1 + #r.guide
    local arrow_end = guide_end + #r.arrow
    local icon_end = arrow_end + #r.icon
    local function mark(from, to, group)
      api.nvim_buf_set_extmark(st.buf, ns, i - 1, from, { end_col = to, hl_group = group, priority = 5 })
    end
    mark(1, guide_end, "AerialGuide")
    mark(guide_end, arrow_end, "AerialArrow")
    if r.item.commented then
      mark(arrow_end, #lines[i], "AerialCommented")
    else
      mark(arrow_end, icon_end, "AerialIcon" .. r.item.kind)
    end
  end

  vim.wo[st.win].winbar = winbar(st, cache)

  if keep then
    set_cursor_row(st, item_row(st, keep.item) or api.nvim_win_get_cursor(st.win)[1])
  end
  highlight_current(st)
end

render_buffer = function(buf)
  for _, st in pairs(states) do
    if st.src_buf == buf then
      render(st)
    end
  end

  -- Symbols arrive asynchronously (LSP), so tell the statusline.
  if statusline_used then
    vim.cmd.redrawstatus()
  end
end

-- ========================
-- Window management
-- ========================
local function normal_wins(tab)
  return vim.tbl_filter(function(win)
    return api.nvim_win_get_config(win).relative == "" and vim.bo[api.nvim_win_get_buf(win)].filetype ~= "aerial"
  end, api.nvim_tabpage_list_wins(tab or 0))
end

-- The window the outline describes and jumps into.
local function source_window(st)
  if valid_win(st.src_win) then
    return st.src_win
  end
  for _, win in ipairs(normal_wins()) do
    if supported(api.nvim_win_get_buf(win)) then
      return win
    end
  end
  return normal_wins()[1]
end

local function set_source(st, win)
  local buf = api.nvim_win_get_buf(win)
  if not supported(buf) then
    return false
  end
  st.src_win, st.src_buf = win, buf
  if not caches[buf] then
    refresh(buf)
  end
  return true
end

local keymaps -- defined below

local function create_buffer()
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "aerial"
  vim.bo[buf].modifiable = false
  keymaps(buf)
  return buf
end

local function open(focus)
  local tab = api.nvim_get_current_tabpage()
  local st = states[tab]
  if st and valid_win(st.win) then
    if focus then
      api.nvim_set_current_win(st.win)
    end
    return st
  end

  local origin = api.nvim_get_current_win()
  st = { rows = {} }
  st.buf = create_buffer()

  vim.cmd("noautocmd " .. (config.side == "left" and "topleft" or "botright") .. " vertical " .. config.width .. "split")
  st.win = api.nvim_get_current_win()
  api.nvim_win_set_buf(st.win, st.buf)

  local wo = vim.wo[st.win]
  wo.number, wo.relativenumber, wo.signcolumn, wo.foldcolumn = false, false, "no", "0"
  wo.foldenable, wo.foldmethod, wo.wrap, wo.list, wo.spell = false, "manual", false, false, false
  wo.cursorline, wo.winfixwidth, wo.winfixbuf = true, true, true
  wo.scrolloff, wo.sidescrolloff, wo.colorcolumn, wo.statuscolumn = 0, 0, "", ""
  wo.winhighlight = "CursorLine:AerialLine"

  -- Describe the window we came from, or the first usable one.
  if not (origin ~= st.win and valid_win(origin) and set_source(st, origin)) then
    for _, win in ipairs(normal_wins()) do
      if set_source(st, win) then
        break
      end
    end
  end

  -- Registered last: events fired while building must not see a half-made state.
  states[tab] = st
  render(st)
  if not focus and valid_win(origin) then
    api.nvim_set_current_win(origin)
  end
  return st
end

local function close()
  local st = current_state()
  if st then
    pcall(api.nvim_win_close, st.win, true)
    states[api.nvim_get_current_tabpage()] = nil
  end
end

local function toggle(focus)
  if current_state() then
    close()
  else
    open(focus)
  end
end

-- Outline <-> source.
local function focus()
  local st = current_state()
  if not st then
    open(true)
  elseif api.nvim_get_current_win() == st.win then
    local win = source_window(st)
    if win then
      api.nvim_set_current_win(win)
    end
  else
    api.nvim_set_current_win(st.win)
  end
end

-- :q on the last real window shouldn't leave the outline stranded.
local function close_stranded()
  for _, tab in ipairs(api.nvim_list_tabpages()) do
    local st = states[tab]
    if st and valid_win(st.win) then
      local others = vim.tbl_filter(function(win)
        return win ~= st.win and api.nvim_win_get_config(win).relative == ""
      end, api.nvim_tabpage_list_wins(tab))
      if #others == 0 then
        api.nvim_set_current_tabpage(tab)
        pcall(vim.cmd, #api.nvim_list_tabpages() > 1 and "tabclose" or "quit")
        return
      end
    end
  end
end

-- ========================
-- Jumping
-- ========================
local function flash(buf, item)
  if config.flash_ms > 0 then
    vim.hl.range(buf, ns_source, "AerialRange", { item.lnum, 0 }, { item.end_lnum, 0 }, { linewise = true, timeout = config.flash_ms })
  end
end

local function target_position(buf, item)
  local line = api.nvim_buf_get_lines(buf, item.row, item.row + 1, false)[1] or ""
  return { item.row + 1, math.max(0, math.min(item.col, #line)) }
end

local function jump(st, item, how)
  local win = source_window(st)
  if not win then
    return
  end
  api.nvim_set_current_win(win)
  if how == "vsplit" then
    vim.cmd "vsplit"
  elseif how == "split" then
    vim.cmd "split"
  end
  if st.src_buf and api.nvim_win_get_buf(0) ~= st.src_buf then
    api.nvim_win_set_buf(0, st.src_buf)
  end

  vim.cmd "normal! m'" -- so <C-o> returns
  api.nvim_win_set_cursor(0, target_position(0, item))
  vim.cmd "normal! zz"
  flash(api.nvim_get_current_buf(), item)

  if config.close_on_select and valid_win(st.win) then
    pcall(api.nvim_win_close, st.win, true)
    states[api.nvim_get_current_tabpage()] = nil
  end
end

-- Move the source cursor without leaving the outline.
local function preview(st, item, quiet)
  local win = source_window(st)
  if not win or api.nvim_win_get_buf(win) ~= st.src_buf then
    return
  end
  api.nvim_win_set_cursor(win, target_position(st.src_buf, item))
  api.nvim_win_call(win, function()
    vim.cmd "normal! zz"
  end)
  if not quiet then
    flash(st.src_buf, item)
  end
end

local function row_item(st)
  local r = st.rows[api.nvim_win_get_cursor(st.win)[1]]
  return r and r.item
end

-- ========================
-- Folding the tree
-- ========================
local function set_collapsed(st, item, value)
  local cache = caches[st.src_buf]
  if not cache then
    return
  end
  cache.collapsed[item.key] = value or nil
  render(st)
end

local function expandable(st)
  local r = st.rows[api.nvim_win_get_cursor(st.win)[1]]
  return r and r.node.expandable and r
end

local function collapse_all(st, value)
  local cache = caches[st.src_buf]
  if not cache then
    return
  end
  cache.collapsed = {}
  if value then
    for _, item in ipairs(flatten(build(cache.symbols, {}, true))) do
      if has_visible(item.children) then
        cache.collapsed[item.key] = true
      end
    end
  end
  render(st)
end

-- ========================
-- Navigating from the source buffer
-- ========================
local function symbols_flat(buf)
  local cache = get_cache(buf)
  return cache and cache.symbols and flatten(build(cache.symbols, {}, true)) or {}
end

local function step(direction, count)
  local buf = api.nvim_get_current_buf()
  if not supported(buf) then
    return
  end
  local row = api.nvim_win_get_cursor(0)[1] - 1
  local items = vim.tbl_filter(function(item)
    return not item.commented
  end, symbols_flat(buf))
  table.sort(items, function(a, b)
    return a.row < b.row
  end)

  local target
  if direction > 0 then
    local seen = 0
    for _, item in ipairs(items) do
      if item.row > row then
        seen = seen + 1
        target = item
        if seen == count then
          break
        end
      end
    end
  else
    local seen = 0
    for i = #items, 1, -1 do
      if items[i].row < row then
        seen = seen + 1
        target = items[i]
        if seen == count then
          break
        end
      end
    end
  end

  if target then
    vim.cmd "normal! m'"
    api.nvim_win_set_cursor(0, target_position(buf, target))
    vim.cmd "normal! zz"
  end
end

-- ========================
-- Pick by letter
-- ========================
local function pick()
  local tab = api.nvim_get_current_tabpage()
  local was_open = states[tab] and valid_win(states[tab].win)
  local st = open(false)
  if not st or #st.rows == 0 then
    vim.notify("No symbols", vim.log.levels.INFO)
    return
  end

  local info = fn.getwininfo(st.win)[1]
  local labels, i = {}, 1
  for row = info.topline, math.min(info.botline, #st.rows) do
    local letter = config.pick_letters:sub(i, i)
    if letter == "" then
      break
    end
    labels[letter] = row
    api.nvim_buf_set_extmark(st.buf, ns, row - 1, 0, { virt_text = { { letter, "AerialPick" } }, virt_text_pos = "overlay", priority = 200 })
    i = i + 1
  end
  vim.cmd.redraw()

  local ok, char = pcall(fn.getcharstr)
  render(st) -- clears the labels

  local row = ok and labels[char]
  if row and st.rows[row] then
    jump(st, st.rows[row].item)
    if not was_open and valid_win(st.win) then
      pcall(api.nvim_win_close, st.win, true)
      states[tab] = nil
    end
  elseif not was_open and valid_win(st.win) then
    pcall(api.nvim_win_close, st.win, true)
    states[tab] = nil
  end
end

-- ========================
-- Outline keymaps
-- ========================
local function help()
  local lines = {
    " Aerial ",
    "",
    " <CR>        jump to symbol",
    " <C-v>/<C-s> jump in vsplit / split",
    " p           preview in source",
    " o / za      toggle node",
    " l / zo      open node (or go to child)",
    " h / zc      close node (or go to parent)",
    " zR / zM     open / close all",
    " f           show all kinds / filtered",
    " a           toggle autojump (on by default)",
    " r           refresh",
    "",
    " Act on the symbol, in its source window:",
    " c           comment / uncomment its scope",
    " v / V       select its name / its scope",
    " y / Y       yank its scope / its name",
    " dd          delete its scope (u undoes)",
    " R           rename it (LSP)",
    " zA/zO/zC/zD toggle/open/close/delete its fold",
    "",
    " <Esc>       back to source window",
    " q           close outline",
    "",
  }
  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, api.nvim_strwidth(line))
  end

  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  local win = api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width + 1,
    height = #lines,
    row = math.floor((vim.o.lines - #lines) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    zindex = 60,
  })
  vim.wo[win].winhighlight = "NormalFloat:Normal"
  api.nvim_buf_set_extmark(buf, ns, 0, 0, { end_col = #lines[1], hl_group = "AerialTitle" })
  local function dismiss()
    if api.nvim_win_is_valid(win) then
      api.nvim_win_close(win, true)
    end
  end
  for _, key in ipairs { "q", "<Esc>", "?", "<CR>" } do
    vim.keymap.set("n", key, dismiss, { buffer = buf, nowait = true })
  end
  api.nvim_create_autocmd("BufLeave", { buffer = buf, once = true, callback = dismiss })
end

keymaps = function(buf)
  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = buf, silent = true, nowait = true, desc = "Aerial: " .. desc })
  end
  local function with_item(callback)
    return function()
      local st = current_state()
      local item = st and row_item(st)
      if item then
        callback(st, item)
      end
    end
  end

  map("<CR>", with_item(jump), "jump")
  map(
    "<C-v>",
    with_item(function(st, item)
      jump(st, item, "vsplit")
    end),
    "jump in vsplit"
  )
  map(
    "<C-s>",
    with_item(function(st, item)
      jump(st, item, "split")
    end),
    "jump in split"
  )
  map("p", with_item(preview), "preview")

  local function toggle_node()
    local st = current_state()
    local r = st and expandable(st)
    if r then
      set_collapsed(st, r.item, not caches[st.src_buf].collapsed[r.item.key])
    end
  end
  map("o", toggle_node, "toggle node")
  map("za", toggle_node, "toggle node")

  local function open_node()
    local st = current_state()
    local r = st and expandable(st)
    if r and caches[st.src_buf].collapsed[r.item.key] then
      set_collapsed(st, r.item, false)
    elseif r then
      vim.cmd "normal! j" -- first child
    end
  end
  map("l", open_node, "open node / first child")
  map(
    "zo",
    with_item(function(st, item)
      set_collapsed(st, item, false)
    end),
    "open node"
  )

  local function close_node()
    local st = current_state()
    local r = st and st.rows[api.nvim_win_get_cursor(st.win)[1]]
    if not r then
      return
    end
    if r.node.expandable and not caches[st.src_buf].collapsed[r.item.key] then
      set_collapsed(st, r.item, true)
      return
    end
    -- Already closed: go to the parent.
    local parent = r.item.parent
    while parent and not item_row(st, parent) do
      parent = parent.parent
    end
    if parent then
      set_cursor_row(st, item_row(st, parent))
    end
  end
  map("h", close_node, "close node / go to parent")
  map("zc", close_node, "close node / go to parent")

  map("zR", function()
    local st = current_state()
    if st then
      collapse_all(st, false)
    end
  end, "open all")
  map("zM", function()
    local st = current_state()
    if st then
      collapse_all(st, true)
    end
  end, "close all")

  map("f", function()
    show_all = not show_all
    local st = current_state()
    if st then
      render(st)
    end
  end, "toggle all kinds")
  map("a", function()
    config.autojump = not config.autojump
    local st = current_state()
    if st then
      render(st)
    end
  end, "toggle autojump")
  map("r", function()
    local st = current_state()
    if st and st.src_buf then
      refresh(st.src_buf)
    end
  end, "refresh")

  map("<Esc>", focus, "back to source")
  map("q", close, "close")
  map("?", help, "help")
end

-- ========================
-- Statusline API
-- ========================
-- _G.aerial_statusline() returns the symbol path at the cursor of the current
-- window, outermost first: { { name = "Foo", kind = "Class", icon = "..." }, ... }
-- It never blocks: until symbols exist it returns an empty list and asks for
-- them, and the statusline is redrawn once they arrive.

-- The chain of shown symbols that contain `row`.
local function path_at(items, row, out)
  for _, item in ipairs(items) do
    if item.lnum <= row and row <= item.end_lnum then
      if passes(item) then
        out[#out + 1] = item
      end
      return path_at(item.children, row, out)
    end
  end
  return out
end

local path_memo = {} -- [buf] = { symbols, row, all, path }

function _G.aerial_statusline()
  statusline_used = true

  local win = api.nvim_get_current_win()
  local buf = api.nvim_win_get_buf(win)
  if api.nvim_win_get_config(win).relative ~= "" or not supported(buf) then
    return {}
  end

  local cache = caches[buf]
  if not cache then
    vim.schedule(function()
      if api.nvim_buf_is_valid(buf) and not caches[buf] then
        refresh(buf)
      end
    end)
    return {}
  end

  -- Redrawn on every cursor move, so reuse the answer while nothing changed.
  local row = api.nvim_win_get_cursor(win)[1] - 1
  local memo = path_memo[buf]
  if memo and memo.symbols == cache.symbols and memo.row == row and memo.all == show_all then
    return memo.path
  end

  local path = {}
  for _, item in ipairs(path_at(cache.symbols or {}, row, {})) do
    if not item.commented then
      path[#path + 1] = { name = item.name, kind = item.kind, icon = kind_icons[item.kind] }
    end
  end
  path_memo[buf] = { symbols = cache.symbols, row = row, all = show_all, path = path }
  return path
end

-- ========================
-- Symbol & scope actions
-- ========================
-- Each acts on one symbol and edits its *source* buffer/window, never the
-- outline's own (the outline keeps `foldenable = false`). From the outline the
-- symbol is the one under its cursor; from anywhere else it is the innermost
-- shown symbol around the cursor, so the same commands work with the outline
-- closed. Keys are set in lua/keymaps.lua.

local function say(message, level)
  vim.notify("Aerial: " .. message, level or vim.log.levels.INFO)
end

-- Ranges move after an edit: re-read now (treesitter) and again shortly after,
-- once a language server has seen the change.
local function refresh_soon(buf)
  refresh(buf)
  vim.defer_fn(function()
    if api.nvim_buf_is_valid(buf) and caches[buf] then
      refresh(buf)
    end
  end, 350)
end

-- The state and symbol an action applies to (the symbol may be nil).
local function resolve_target()
  local st = current_state()
  local win = api.nvim_get_current_win()

  if st and win == st.win then
    return st, row_item(st)
  end

  if api.nvim_win_get_config(win).relative ~= "" then
    return nil
  end
  local buf = api.nvim_win_get_buf(win)
  if not supported(buf) then
    return nil
  end

  local cache = get_cache(buf)
  if cache and cache.tick ~= api.nvim_buf_get_changedtick(buf) then
    refresh(buf)
  end
  local row = api.nvim_win_get_cursor(win)[1] - 1
  local chain = path_at(cache and cache.symbols or {}, row, {})
  return { src_win = win, src_buf = buf, win = st and st.win }, chain[#chain]
end

-- Checks everything an action relies on before running it:
--   ctx = { st, win, buf, item, first, last }   first/last: 0-based, inclusive,
-- already clamped to the buffer. opts.window = true also needs a window showing
-- the source buffer (folds, selection, rename).
local function with_source_item(callback, opts)
  opts = opts or {}

  local st, item = resolve_target()
  if not st or not st.src_buf or not api.nvim_buf_is_valid(st.src_buf) then
    return say("no source buffer", vim.log.levels.WARN)
  end
  if not item then
    return say "no symbol here"
  end

  local buf = st.src_buf
  local count = api.nvim_buf_line_count(buf)
  if item.lnum < 0 or item.lnum >= count or item.row < 0 or item.row >= count then
    refresh_soon(buf)
    return say("the outline was out of date; refreshed, try again", vim.log.levels.WARN)
  end

  local win = st.src_win
  if opts.window then
    if not (valid_win(win) and api.nvim_win_get_buf(win) == buf) then
      win = nil
      for _, candidate in ipairs(api.nvim_tabpage_list_wins(0)) do
        if api.nvim_win_get_buf(candidate) == buf and api.nvim_win_get_config(candidate).relative == "" then
          win = candidate
          break
        end
      end
    end
    if not win then
      return say("the source buffer isn't visible", vim.log.levels.WARN)
    end
  end

  local last = math.max(math.min(item.end_lnum, count - 1), item.lnum)
  callback { st = st, win = win, buf = buf, item = item, first = item.lnum, last = last }
end

-- ---- folds ----
-- Reuse the fold a symbol already has (folds.lua builds them from treesitter),
-- and only make one when the window's 'foldmethod' allows it.
local function fold_symbol(ctx, action)
  local first, last = ctx.first + 1, ctx.last + 1 -- 1-based, inclusive

  api.nvim_win_call(ctx.win, function()
    local view = fn.winsaveview()

    -- foldlevel() reads 0 everywhere while 'foldenable' is off.
    if not vim.wo.foldenable then
      vim.wo.foldenable = true
    end

    local function level(lnum)
      return lnum < 1 and 0 or fn.foldlevel(lnum)
    end

    -- A fold starting on the symbol's first line, then one starting inside it,
    -- then any fold covering its first line.
    local target, kind
    if level(first) > level(first - 1) then
      target, kind = first, "start"
    else
      for lnum = first + 1, last do
        if level(lnum) > level(lnum - 1) then
          target, kind = lnum, "start"
          break
        end
      end
      if not target and level(first) > 0 then
        target, kind = first, "cover"
      end
    end

    local method = vim.wo.foldmethod

    if first == last and kind ~= "start" then
      say "single-line symbol: no fold of its own"
    elseif action == "open" then
      if target then
        -- ! opens nested folds too, and any closed fold hiding the symbol
        vim.cmd(("silent! %d,%dfoldopen!"):format(first, last))
      else
        say "no fold to open here"
      end
    elseif action == "delete" then
      if not target then
        say "no fold to delete here"
      elseif kind == "cover" then
        say("only an enclosing fold covers this symbol; not deleting it", vim.log.levels.WARN)
      else
        api.nvim_win_set_cursor(0, { target, 0 })
        local ok, err = pcall(vim.cmd, "normal! zD")
        if not ok then
          -- E351 under 'expr'/'syntax' folds, which can only be closed
          say((tostring(err):match "E%d+:[^\n]*" or tostring(err)) .. " (close it instead)", vim.log.levels.WARN)
        end
      end
    else -- toggle / close
      if not target then
        if first == last then
          say "single-line symbol: nothing to fold"
        elseif method ~= "manual" and method ~= "marker" then
          say(("no fold covers this symbol and 'foldmethod' is %s, which can't create one"):format(method))
        else
          local ok, err = pcall(vim.cmd, ("%d,%dfold"):format(first, last))
          if not ok then
            say(tostring(err), vim.log.levels.WARN)
          end
        end
      elseif action == "toggle" then
        api.nvim_win_set_cursor(0, { target, 0 })
        if fn.exists ":ToggleFold" == 2 then
          vim.cmd "ToggleFold" -- folds.lua
        else
          vim.cmd(("silent! %d,%d%s"):format(target, target, fn.foldclosed(target) == -1 and "foldclose" or "foldopen"))
        end
      else
        vim.cmd(("silent! %d,%dfoldclose"):format(target, target))
      end
    end

    fn.winrestview(view)
  end)
end

-- ---- comments ----
-- comment.lua owns the commenting rules; this only hands it a range.
local function toggle_range(buf, first, last)
  local comment = package.loaded["comment"]
  if not (comment and comment.toggle_range) then
    say("comment.lua isn't loaded", vim.log.levels.WARN)
    return false
  end
  if not vim.bo[buf].modifiable then
    say("buffer is not modifiable", vim.log.levels.WARN)
    return false
  end
  return comment.toggle_range(first, last, buf)
end

-- Uncomment a symbol read back from a comment. Line comments are stripped from
-- exactly its lines; a block comment is unwrapped whole by comment.lua.
local function uncomment(ctx)
  local prefix = package.loaded["comment"].markers(ctx.buf)
  local lines = api.nvim_buf_get_lines(ctx.buf, ctx.first, ctx.last + 1, false)
  local line_commented = prefix ~= "" and vim.startswith(vim.trim(lines[1]), prefix)
  if not line_commented then
    toggle_range(ctx.buf, ctx.first, ctx.first)
  elseif vim.bo[ctx.buf].modifiable then
    for i, line in ipairs(lines) do
      local indent, rest = line:match "^(%s*)(.*)$"
      if vim.startswith(rest, prefix) then
        lines[i] = indent .. rest:sub(#prefix + 1):gsub("^ ", "")
      end
    end
    api.nvim_buf_set_lines(ctx.buf, ctx.first, ctx.last + 1, false, lines)
  else
    say("buffer is not modifiable", vim.log.levels.WARN)
  end
  refresh_soon(ctx.buf)
end

local function comment_command()
  with_source_item(function(ctx)
    if ctx.item.commented then
      return uncomment(ctx)
    end
    local ok, changed = toggle_range(ctx.buf, ctx.first, ctx.last)
    if ok and changed then
      refresh_soon(ctx.buf)
    end
  end)
end

-- ---- selecting, yanking, deleting, renaming ----
local function select_symbol(ctx, what)
  local item = ctx.item
  api.nvim_set_current_win(ctx.win)

  if what == "name" then
    local line = api.nvim_buf_get_lines(ctx.buf, item.row, item.row + 1, false)[1] or ""
    local col = math.max(0, math.min(item.col, #line - 1))
    local rest = line:sub(col + 1)
    -- The outline's name usually is the source text; otherwise take the word.
    local length = rest:sub(1, #item.name) == item.name and #item.name or #(rest:match "^[%w_]+" or "")
    length = math.max(length, 1)

    api.nvim_win_set_cursor(ctx.win, { item.row + 1, col })
    vim.cmd "normal! v"
    api.nvim_win_set_cursor(ctx.win, { item.row + 1, math.min(col + length - 1, math.max(#line - 1, 0)) })
  else
    api.nvim_win_set_cursor(ctx.win, { ctx.first + 1, 0 })
    vim.cmd "normal! V"
    api.nvim_win_set_cursor(ctx.win, { ctx.last + 1, 0 })
  end
end

local function yank_symbol(ctx, what)
  local text, regtype, summary
  if what == "name" then
    text, regtype, summary = ctx.item.name, "v", ("'%s'"):format(ctx.item.name)
  else
    text = api.nvim_buf_get_lines(ctx.buf, ctx.first, ctx.last + 1, false)
    regtype, summary = "V", ("%d line(s) of '%s'"):format(#text, ctx.item.name)
  end

  -- Like a real yank: unnamed and "0, plus the system clipboard if there is one.
  fn.setreg('"', text, regtype)
  fn.setreg("0", text, regtype)
  if fn.has "clipboard" == 1 then
    pcall(fn.setreg, "+", text, regtype)
  end

  flash(ctx.buf, ctx.item)
  say("yanked " .. summary)
end

local function delete_scope(ctx)
  if not vim.bo[ctx.buf].modifiable then
    return say("buffer is not modifiable", vim.log.levels.WARN)
  end

  -- One set_lines call is one undo step, and the lines stay pasteable.
  local lines = api.nvim_buf_get_lines(ctx.buf, ctx.first, ctx.last + 1, false)
  fn.setreg('"', lines, "V")
  api.nvim_buf_set_lines(ctx.buf, ctx.first, ctx.last + 1, false, {})

  refresh_soon(ctx.buf)
  say(("deleted %d line(s) of '%s' (u in the source undoes it)"):format(#lines, ctx.item.name))
end

local function rename_symbol(ctx)
  if ctx.item.commented then
    return say "uncomment it before renaming"
  end
  if #vim.lsp.get_clients { bufnr = ctx.buf, method = "textDocument/rename" } == 0 then
    return say("no language server here supports rename", vim.log.levels.WARN)
  end

  api.nvim_set_current_win(ctx.win)
  api.nvim_win_set_cursor(ctx.win, target_position(ctx.buf, ctx.item))
  vim.lsp.buf.rename()
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

command("AerialOpen", function(o)
  open(not o.bang)
end, "Open the outline (! keeps focus)", { bang = true })

command("AerialClose", close, "Close the outline")

command("AerialToggle", function(o)
  toggle(not o.bang)
end, "Toggle the outline (! keeps focus)", { bang = true })

command("AerialFocus", focus, "Move between outline and source")

command("AerialNext", function(o)
  step(1, math.max(1, tonumber(o.args) or 1))
end, "Jump to the next symbol", { nargs = "?" })

command("AerialPrev", function(o)
  step(-1, math.max(1, tonumber(o.args) or 1))
end, "Jump to the previous symbol", { nargs = "?" })

command("AerialGo", pick, "Pick a symbol by letter")

command("AerialTreeOpenAll", function()
  local st = current_state()
  if st then
    collapse_all(st, false)
  end
end, "Expand every node")

command("AerialTreeCloseAll", function()
  local st = current_state()
  if st then
    collapse_all(st, true)
  end
end, "Collapse every node")

command("AerialToggleKinds", function()
  show_all = not show_all
  local st = current_state()
  if st then
    render(st)
  end
end, "Show all symbol kinds or only the filtered ones")

-- Actions on the symbol under the outline cursor, or around the source cursor.
local fold_actions = { "toggle", "open", "close", "delete" }
local targets = { "scope", "name" }

local function choice(o, allowed, usage)
  if vim.tbl_contains(allowed, o.args) then
    return o.args
  end
  say("usage: " .. usage, vim.log.levels.WARN)
end

command(
  "AerialFold",
  function(o)
    local action = choice(o, fold_actions, ":AerialFold toggle|open|close|delete")
    if action then
      with_source_item(function(ctx)
        fold_symbol(ctx, action)
      end, { window = true })
    end
  end,
  "Toggle/open/close/delete the symbol's fold in the source window",
  {
    nargs = 1,
    complete = function()
      return fold_actions
    end,
  }
)

command("AerialComment", comment_command, "Toggle comments on the symbol's scope (via comment.lua)")

command(
  "AerialSelect",
  function(o)
    local target = choice(o, targets, ":AerialSelect scope|name")
    if target then
      with_source_item(function(ctx)
        select_symbol(ctx, target)
      end, { window = true })
    end
  end,
  "Select the symbol's scope (linewise) or name in the source window",
  {
    nargs = 1,
    complete = function()
      return targets
    end,
  }
)

command(
  "AerialYank",
  function(o)
    local target = choice(o, targets, ":AerialYank scope|name")
    if target then
      with_source_item(function(ctx)
        yank_symbol(ctx, target)
      end)
    end
  end,
  "Yank the symbol's scope lines or name",
  {
    nargs = 1,
    complete = function()
      return targets
    end,
  }
)

command("AerialDelete", function()
  with_source_item(delete_scope)
end, "Delete the symbol's scope lines (one undo step)")

command("AerialRename", function()
  with_source_item(rename_symbol, { window = true })
end, "Rename the symbol with the language server")

command("AerialInfo", function()
  local buf = api.nvim_get_current_buf()
  local cache = caches[buf]
  local names = vim.tbl_map(function(client)
    return client.name
  end, lsp_clients(buf))
  vim.notify(
    ("Aerial\nbackend: %s\nsymbols: %d\nlsp: %s"):format(
      cache and cache.backend or "none",
      cache and #flatten(build(cache.symbols or {}, {}, true)) or 0,
      #names > 0 and table.concat(names, ", ") or "none"
    ),
    vim.log.levels.INFO
  )
end, "Show outline backend info")

-- ========================
-- Autocommands
-- ========================
local group = api.nvim_create_augroup("AerialCustom", { clear = true })

-- Follow whichever file window you were last in.
local function track()
  local st = current_state()
  if not st then
    return
  end
  local win = api.nvim_get_current_win()
  if win == st.win or api.nvim_win_get_config(win).relative ~= "" then
    return
  end
  if set_source(st, win) then
    render(st)
  end
end

api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
  group = group,
  callback = function()
    track()
    vim.schedule(close_stranded)
  end,
})

api.nvim_create_autocmd("WinClosed", {
  group = group,
  callback = function()
    vim.schedule(close_stranded)
  end,
})

local sync_pending = false
api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
  group = group,
  callback = function()
    local st = current_state()
    if not st then
      return
    end
    local win = api.nvim_get_current_win()

    if win == st.src_win then
      if not sync_pending then
        sync_pending = true
        vim.schedule(function()
          sync_pending = false
          local current = current_state()
          if current and api.nvim_buf_is_valid(current.buf) then
            highlight_current(current)
          end
        end)
      end
    elseif win == st.win then
      local item = row_item(st)
      api.nvim_buf_clear_namespace(st.src_buf or 0, ns_source, 0, -1)
      if item and st.src_buf and api.nvim_buf_is_valid(st.src_buf) then
        if config.autojump then
          preview(st, item, true) -- no flash: the range highlight below marks it
        end
        if config.highlight_source then
          api.nvim_buf_set_extmark(st.src_buf, ns_source, item.lnum, 0, {
            end_row = item.end_lnum + 1,
            end_col = 0,
            hl_eol = true,
            hl_group = "AerialRange",
            priority = 5,
            strict = false,
          })
        end
      end
    end
  end,
})

api.nvim_create_autocmd("WinLeave", {
  group = group,
  callback = function()
    local st = current_state()
    if st and api.nvim_get_current_win() == st.win and st.src_buf and api.nvim_buf_is_valid(st.src_buf) then
      api.nvim_buf_clear_namespace(st.src_buf, ns_source, 0, -1)
    end
  end,
})

-- Re-read symbols shortly after edits settle.
local debounce = {} -- [buf]: one buffer's events must not cancel another's
local function debounced_refresh(buf, delay)
  local id = (debounce[buf] or 0) + 1
  debounce[buf] = id
  vim.defer_fn(function()
    if id == debounce[buf] and api.nvim_buf_is_valid(buf) then
      refresh(buf)
    end
  end, delay or config.debounce_ms)
end

-- Does anything currently show symbols for this buffer?
local function wants_symbols(buf)
  local st = current_state()
  return (st and st.src_buf == buf) or (statusline_used and buf == api.nvim_get_current_buf())
end

api.nvim_create_autocmd({ "TextChanged", "InsertLeave", "BufWritePost", "FileType" }, {
  group = group,
  callback = function(ev)
    if wants_symbols(ev.buf) then
      debounced_refresh(ev.buf)
    end
  end,
})

api.nvim_create_autocmd("LspAttach", {
  group = group,
  callback = function(ev)
    if wants_symbols(ev.buf) then
      debounced_refresh(ev.buf, 400)
    end
  end,
})

api.nvim_create_autocmd("BufDelete", {
  group = group,
  callback = function(ev)
    caches[ev.buf], path_memo[ev.buf] = nil, nil
  end,
})

-- theme.lua sorts after this file, so wait for it before reading the palette.
api.nvim_create_autocmd({ "VimEnter", "ColorScheme" }, {
  group = group,
  callback = function()
    vim.schedule(function()
      apply_highlights()
      local st = current_state()
      if st then
        render(st)
      end
    end)
  end,
})

apply_highlights()
