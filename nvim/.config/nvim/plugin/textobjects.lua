-- textobjects.lua
-- Treesitter text objects, motions and swaps, in the spirit of
-- nvim-treesitter/nvim-treesitter-textobjects. Objects are found by node type,
-- so any language with a parser works. Keymaps live in lua/keymaps.lua.
--
-- Objects: function, class, parameter, conditional, loop, comment
--   :TextObjSelect {object} {inner|outer} [count]
--   :TextObjGoto   {object} {start|end} {next|prev} [count]
--   :TextObjSwap   {next|prev}
if vim.g.loaded_textobjects_plugin then
  return
end
vim.g.loaded_textobjects_plugin = true

local api, fn = vim.api, vim.fn

-- ========================
-- Object definitions
-- ========================
local function set(words)
  local out = {}
  for word in words:gmatch "%S+" do
    out[word] = true
  end
  return out
end

local groups = {
  ["function"] = {
    types = set [[
      function_declaration function_definition function_item function_signature_item
      method_declaration method_definition arrow_function function_expression function
      func_literal lambda lambda_expression closure_expression
    ]],
  },
  class = {
    types = set [[
      class_declaration class_definition class_specifier struct_item struct_specifier
      union_specifier enum_item enum_specifier enum_declaration impl_item trait_item
      interface_declaration
    ]],
    -- C-like specifiers are also used as plain type names; only bodies count.
    needs_body = set "struct_specifier union_specifier enum_specifier class_specifier",
  },
  conditional = {
    types = set [[
      if_statement if_expression elseif_statement elif_clause switch_statement
      switch_expression match_expression match_statement
    ]],
  },
  loop = {
    types = set [[
      for_statement while_statement for_in_statement for_expression while_expression
      loop_expression repeat_statement do_statement for_range_loop foreach_loop
      enhanced_for_statement
    ]],
  },
  comment = {
    types = set "comment line_comment block_comment",
    no_body = true,
  },
  parameter = { special = true },
}

-- Nodes whose named children are the "parameters" (arguments, elements, ...).
local containers = set [[
  parameters parameter_list formal_parameters arguments argument_list table_constructor
  array list initializer_list tuple array_expression
]]

local separators = { [","] = true, [";"] = true }

-- ========================
-- Helpers
-- ========================
local function line_of(buf, row)
  return api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
end

-- A node's range with an exclusive end, trimming a trailing newline.
local function span(buf, node)
  local sr, sc, er, ec = node:range()
  if ec == 0 and er > sr then
    er = er - 1
    ec = #line_of(buf, er)
  end
  return sr, sc, er, ec
end

local function blank_before(buf, row, col)
  return line_of(buf, row):sub(1, col):match "^%s*$" ~= nil
end

local function blank_after(buf, row, col)
  return line_of(buf, row):sub(col + 1):match "^%s*$" ~= nil
end

local function is_comment(node)
  return node:type():find "comment" ~= nil
end

-- Named, non-comment children: the actual parameters of a container.
local function parameters_of(container)
  local out = {}
  for child in container:iter_children() do
    if child:named() and not is_comment(child) then
      out[#out + 1] = child
    end
  end
  return out
end

-- ========================
-- Building ranges
-- ========================
-- range = { sr, sc, er, ec (exclusive), linewise }

local function whole_lines(buf, sr, er)
  return { sr, 0, er, #line_of(buf, er), true }
end

local function outer_range(buf, node)
  local sr, sc, er, ec = span(buf, node)
  if blank_before(buf, sr, sc) and blank_after(buf, er, ec) then
    return whole_lines(buf, sr, er)
  end
  return { sr, sc, er, ec, false }
end

local function body_of(node)
  for _, name in ipairs { "body", "consequence", "block" } do
    local body = node:field(name)[1]
    if body then
      return body
    end
  end
end

-- What's between the braces (or the indented body), without the delimiters.
local function inner_range(buf, node, group)
  if group.no_body then
    return outer_range(buf, node)
  end
  local body = body_of(node)
  if not body then
    return nil
  end

  local count = body:child_count()
  local first, last = body:child(0), count > 1 and body:child(count - 1)
  if first and last and first:type() == "{" and last:type() == "}" then
    local _, _, open_er, open_ec = first:range()
    local close_sr, close_sc = last:range()
    if close_sr > open_er and blank_after(buf, open_er, open_ec) and blank_before(buf, close_sr, close_sc) then
      if close_sr - 1 < open_er + 1 then
        return nil -- empty body
      end
      return whole_lines(buf, open_er + 1, close_sr - 1)
    end
    return { open_er, open_ec, close_sr, close_sc, false }
  end

  -- Lua, Python, ...: the body block itself.
  local sr, sc, er, ec = span(buf, body)
  if blank_before(buf, sr, sc) and blank_after(buf, er, ec) then
    return whole_lines(buf, sr, er)
  end
  return { sr, sc, er, ec, false }
end

-- A parameter plus its separator, so deleting it leaves a valid list.
local function parameter_outer(buf, node)
  local sr, sc, er, ec = span(buf, node)
  local container = node:parent()

  local index
  for i = 0, container:child_count() - 1 do
    if container:child(i):id() == node:id() then
      index = i
      break
    end
  end

  local next_child = index and container:child(index + 1)
  local prev_child = index and index > 0 and container:child(index - 1)
  if next_child and separators[next_child:type()] then
    local _, _, _, sep_ec = span(buf, next_child)
    ec = sep_ec
    local line = line_of(buf, er)
    while line:sub(ec + 1, ec + 1):match "[ \t]" do
      ec = ec + 1
    end
  elseif prev_child and separators[prev_child:type()] then
    local psr, psc = span(buf, prev_child)
    sr, sc = psr, psc
  end
  return { sr, sc, er, ec, false }
end

-- ========================
-- Finding candidates
-- ========================
local function node_at(buf, row, col)
  -- get_node doesn't re-parse, so a just-edited buffer could give a stale tree.
  local parsed, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
  if parsed and parser then
    parser:parse()
  end

  local ok, node = pcall(vim.treesitter.get_node, { bufnr = buf, pos = { row, col }, ignore_injections = false })
  return ok and node or nil
end

local function nearest_parameter(container, row, col)
  local params = parameters_of(container)
  for _, param in ipairs(params) do
    local _, _, er, ec = param:range()
    if er > row or (er == row and ec >= col) then
      return param
    end
  end
  return params[#params]
end

-- Matching nodes around the cursor, innermost first.
local function candidates(buf, node, group, row, col)
  local list = {}
  while node do
    local parent = node:parent()
    if group.special then
      if node:named() and parent and containers[parent:type()] and not is_comment(node) then
        list[#list + 1] = node
      elseif containers[node:type()] and #list == 0 then
        -- On a bracket or whitespace inside the list: use the closest item.
        local param = nearest_parameter(node, row, col)
        if param then
          list[#list + 1] = param
        end
      end
    elseif group.types[node:type()] and not (group.needs_body and group.needs_body[node:type()] and not node:field("body")[1]) then
      list[#list + 1] = node
    end
    node = parent
  end
  return list
end

local function build(buf, node, group, inner)
  if group.special then
    if inner then
      local sr, sc, er, ec = span(buf, node)
      return { sr, sc, er, ec, false }
    end
    return parameter_outer(buf, node)
  end
  if inner then
    return inner_range(buf, node, group)
  end
  return outer_range(buf, node)
end

-- ========================
-- Selecting
-- ========================
local function before_or_equal(r1, c1, r2, c2)
  return r1 < r2 or (r1 == r2 and c1 <= c2)
end

-- Current visual selection as inclusive (start, end) positions, if it spans more than a char.
local function visual_bounds()
  if not api.nvim_get_mode().mode:find "[vV\22]" then
    return nil
  end
  local a, b = fn.getpos "v", fn.getpos "."
  local ar, ac, br, bc = a[2] - 1, a[3] - 1, b[2] - 1, b[3] - 1
  if not before_or_equal(ar, ac, br, bc) then
    ar, ac, br, bc = br, bc, ar, ac
  end

  -- A linewise selection covers whole lines, whatever column the cursor is on.
  if api.nvim_get_mode().mode == "V" then
    local buf = api.nvim_get_current_buf()
    return { ar, 0, br, math.max(#line_of(buf, br) - 1, 0) }
  end

  if ar == br and ac == bc then
    return nil
  end
  return { ar, ac, br, bc }
end

local function apply_selection(range)
  if api.nvim_get_mode().mode:find "[vV\22]" then
    vim.cmd "normal! \27"
  end
  api.nvim_win_set_cursor(0, { range[1] + 1, range[2] })
  vim.cmd(range[5] and "normal! V" or "normal! v")

  local end_col = math.max(range[4] - 1, 0)
  api.nvim_win_set_cursor(0, { range[3] + 1, range[5] and 0 or end_col })
end

local function select_object(group_name, inner, count)
  local group = groups[group_name]
  if not group then
    return
  end

  local buf = api.nvim_get_current_buf()
  local pos = api.nvim_win_get_cursor(0)
  local row, col = pos[1] - 1, pos[2]

  local selection = visual_bounds()
  local from_row, from_col = row, col
  if selection then
    from_row, from_col = selection[1], selection[2]
  end

  local node = node_at(buf, from_row, from_col)
  if not node then
    return
  end

  local seen = 0
  for _, candidate in ipairs(candidates(buf, node, group, from_row, from_col)) do
    local range = build(buf, candidate, group, inner)
    if range then
      if selection then
        -- Growing a selection: only take objects that strictly contain it.
        local er, ec = range[3], math.max(range[4] - 1, 0)
        local contains = before_or_equal(range[1], range[2], selection[1], selection[2]) and before_or_equal(selection[3], selection[4], er, ec)
        local same = range[1] == selection[1] and range[2] == selection[2] and er == selection[3] and ec == selection[4]
        if contains and not same then
          return apply_selection(range)
        end
      else
        seen = seen + 1
        if seen >= count then
          return apply_selection(range)
        end
      end
    end
  end
end

-- ========================
-- Moving
-- ========================
local position_cache = {} -- [buf] = { tick, [key] = positions }

-- Sorted start (or end) positions of every object of a group in the buffer.
local function positions(buf, group_name, at_end)
  local tick = api.nvim_buf_get_changedtick(buf)
  local cache = position_cache[buf]
  if not cache or cache.tick ~= tick then
    cache = { tick = tick }
    position_cache[buf] = cache
  end

  local key = group_name .. (at_end and ":end" or ":start")
  if cache[key] then
    return cache[key]
  end

  local group = groups[group_name]
  local found = {}
  local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
  if ok and parser then
    parser:parse()

    local function visit(node)
      local parent = node:parent()
      local match
      if group.special then
        match = node:named() and parent and containers[parent:type()] and not is_comment(node)
      else
        match = group.types[node:type()] and not (group.needs_body and group.needs_body[node:type()] and not node:field("body")[1])
      end
      if match then
        local sr, sc, er, ec = span(buf, node)
        if at_end then
          found[#found + 1] = { er, math.max(ec - 1, 0) }
        else
          found[#found + 1] = { sr, sc }
        end
      end
      for child in node:iter_children() do
        if child:named() then
          visit(child)
        end
      end
    end

    parser:for_each_tree(function(tree)
      visit(tree:root())
    end)
  end

  table.sort(found, function(a, b)
    if a[1] ~= b[1] then
      return a[1] < b[1]
    end
    return a[2] < b[2]
  end)
  cache[key] = found
  return found
end

local function goto_object(group_name, at_end, forward, count)
  if not groups[group_name] then
    return
  end
  local buf = api.nvim_get_current_buf()
  local pos = api.nvim_win_get_cursor(0)
  local row, col = pos[1] - 1, pos[2]
  local list = positions(buf, group_name, at_end)

  local target, seen = nil, 0
  if forward then
    for _, p in ipairs(list) do
      if p[1] > row or (p[1] == row and p[2] > col) then
        seen = seen + 1
        target = p
        if seen == count then
          break
        end
      end
    end
  else
    for i = #list, 1, -1 do
      local p = list[i]
      if p[1] < row or (p[1] == row and p[2] < col) then
        seen = seen + 1
        target = p
        if seen == count then
          break
        end
      end
    end
  end

  if target then
    vim.cmd "normal! m'" -- so <C-o> returns
    api.nvim_win_set_cursor(0, { target[1] + 1, target[2] })
  end
end

-- ========================
-- Swapping
-- ========================
local function node_text(buf, node)
  return vim.treesitter.get_node_text(node, buf)
end

local function swap_parameter(step)
  local buf = api.nvim_get_current_buf()
  local pos = api.nvim_win_get_cursor(0)
  local row, col = pos[1] - 1, pos[2]

  local node = node_at(buf, row, col)
  local current = node and candidates(buf, node, groups.parameter, row, col)[1]
  if not current then
    return
  end

  local siblings = parameters_of(current:parent())
  local index
  for i, sibling in ipairs(siblings) do
    if sibling:id() == current:id() then
      index = i
    end
  end
  local other = index and siblings[index + step]
  if not other then
    return
  end

  -- Edit the later node first so the earlier one's position stays valid.
  local first, second = current, other
  if step < 0 then
    first, second = other, current
  end
  local fsr, fsc, fer, fec = span(buf, first)
  local ssr, ssc, ser, sec = span(buf, second)
  local text_first, text_second = node_text(buf, first), node_text(buf, second)

  api.nvim_buf_set_text(buf, ssr, ssc, ser, sec, vim.split(text_first, "\n", { plain = true }))
  api.nvim_buf_set_text(buf, fsr, fsc, fer, fec, vim.split(text_second, "\n", { plain = true }))

  -- Follow the parameter you were on to its new place. Replacing the first
  -- node with the second's text shifts everything after it.
  local new_row, new_col = fsr, fsc
  if step > 0 then
    local lines = vim.split(text_second, "\n", { plain = true })
    new_row = ssr + (#lines - (fer - fsr + 1))
    if fer == ssr then
      new_col = #lines == 1 and (fsc + #text_second + (ssc - fec)) or (#lines[#lines] + (ssc - fec))
    else
      new_col = ssc
    end
  end
  api.nvim_win_set_cursor(0, { new_row + 1, new_col })
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

local object_names = { "function", "class", "parameter", "conditional", "loop", "comment" }

command(
  "TextObjSelect",
  function(o)
    local object, kind, count = o.fargs[1], o.fargs[2], tonumber(o.fargs[3]) or 1
    select_object(object, kind == "inner", math.max(1, count))
  end,
  "Select a treesitter text object",
  {
    nargs = "+",
    complete = function(_, line)
      local words = vim.split(line, "%s+")
      return #words <= 2 and object_names or { "inner", "outer" }
    end,
  }
)

command("TextObjGoto", function(o)
  local object, edge, direction, count = o.fargs[1], o.fargs[2], o.fargs[3], tonumber(o.fargs[4]) or 1
  goto_object(object, edge == "end", direction == "next", math.max(1, count))
end, "Jump to the start/end of the next/previous text object", { nargs = "+" })

command(
  "TextObjSwap",
  function(o)
    swap_parameter(o.args == "prev" and -1 or 1)
  end,
  "Swap the parameter under the cursor with its neighbour",
  {
    nargs = 1,
    complete = function()
      return { "next", "prev" }
    end,
  }
)

-- ========================
-- Autocommands
-- ========================
api.nvim_create_autocmd("BufDelete", {
  group = api.nvim_create_augroup("TextObjectsCustom", { clear = true }),
  callback = function(ev)
    position_cache[ev.buf] = nil
  end,
})
