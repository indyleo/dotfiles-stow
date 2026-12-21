-- math-render.lua
-- Inline LaTeX / Typst math as images: equations in markdown, tex and typst
-- buffers are compiled in the background (latex + dvipng, or typst) into
-- transparent PNGs in your theme's text colour and shown below the equation
-- through kitty-render.lua / sixel-render.lua. Display equations can hide
-- their source while the cursor is elsewhere.
-- Keymaps live in lua/keymaps.lua.
if vim.g.loaded_math_render_plugin then
  return
end
vim.g.loaded_math_render_plugin = true

local api, fn, uv = vim.api, vim.fn, vim.uv

-- ========================
-- Configuration
-- ========================
local config = {
  enabled = true,
  engines = { -- filetype -> math language
    markdown = "latex",
    quarto = "latex",
    rmd = "latex",
    mdx = "latex",
    tex = "latex",
    latex = "latex",
    plaintex = "latex",
    typst = "typst",
  },
  conceal = true, -- hide the source of display equations while the cursor is elsewhere
  render_in_insert = false,
  debounce_ms = 150,
  text_debounce_ms = 400,
  margin = 1.0, -- screens above and below the window that are rendered ahead
  font_pt = 12, -- the size one text line of the document maps to
  scale = 1.0,
  max_width_ratio = 0.9, -- of the window width
  max_span_rows = 80, -- an unterminated opener gives up after this many lines
  timeout_ms = 30000,
  cache_dir = vim.fn.stdpath "cache" .. "/math-render",
  latex_preamble = "\\usepackage{amsmath,amssymb,amsfonts}",
}

local DISPLAY_ENVS = {}
for _, name in ipairs { "equation", "align", "gather", "multline", "eqnarray", "flalign", "alignat", "displaymath", "math" } do
  DISPLAY_ENVS[name] = true
  DISPLAY_ENVS[name .. "*"] = true
end

-- ========================
-- State
-- ========================
local M = { config = config }
package.loaded["math-render"] = M

local ns = api.nvim_create_namespace "math_render"
local group = api.nvim_create_augroup("MathRenderCustom", { clear = true })

local scans = {} -- [buf] = { tick, spans, groups }
local placed = {} -- [win] = { [anchor row] = { handle, key, buf } }
local pending = {} -- [key] = { callbacks }
local failed = {} -- [key] = message
local tools = {} -- cached executable probes
local timers = {} -- [key] = uv timer
local warned = {}

-- ========================
-- Helpers
-- ========================
local function notify(msg, level)
  vim.notify("math-render: " .. msg, level or vim.log.levels.INFO)
end

local function notify_once(msg, level)
  if not warned[msg] then
    warned[msg] = true
    notify(msg, level)
  end
end

local function valid_win(win)
  return win ~= nil and api.nvim_win_is_valid(win)
end

local function debounce(key, ms, callback)
  local timer = timers[key]
  if not timer then
    timer = uv.new_timer()
    timers[key] = timer
  end
  timer:stop()
  timer:start(ms, 0, vim.schedule_wrap(callback))
end

local function has(bin)
  if tools[bin] == nil then
    tools[bin] = fn.executable(bin) == 1
  end
  return tools[bin]
end

local function provider()
  local kitty = _G.kitty_render or package.loaded["kitty-render"]
  if kitty and kitty.supports() then
    return kitty
  end
  local sixel = _G.sixel_render or package.loaded["sixel-render"]
  if sixel and sixel.supports() then
    return sixel
  end
end

local function cell_px(p)
  local ok, px = pcall(p.cell_px)
  if ok and type(px) == "table" and px[1] and px[2] then
    return px[1], px[2]
  end
  return 10, 20
end

local function png_size(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local head = f:read(24)
  f:close()
  if not head or #head < 24 or head:sub(2, 4) ~= "PNG" then
    return nil
  end
  local function be32(s)
    local a, b, c, d = s:byte(1, 4)
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  return be32(head:sub(17, 20)), be32(head:sub(21, 24))
end

-- ========================
-- Colours (from the theme palette)
-- ========================
local fallback_palette = { fg1 = "#e2f1f8" }

local function text_color()
  local palette = _G.__colorscheme_palette or fallback_palette
  local hex = (palette.fg1 or fallback_palette.fg1):gsub("^#", "")
  return hex:lower()
end

-- "rgb r g b" with components in 0..1, the form dvipng's -fg takes.
local function text_color_rgb()
  local hex = text_color()
  local parts = {}
  for i = 1, 5, 2 do
    parts[#parts + 1] = ("%.3f"):format(tonumber(hex:sub(i, i + 1), 16) / 255)
  end
  return "rgb " .. table.concat(parts, " ")
end

-- ========================
-- Scanning
-- ========================
-- Blank out inline code (and, for TeX, comments) so their `$` are never read as math.
local function mask(line, engine, ft)
  local masked = line:gsub("(`+)(.-)%1", function(ticks, body)
    return string.rep(" ", #ticks * 2 + #body)
  end)
  if engine == "typst" then
    local at = masked:find("//", 1, true)
    if at then
      masked = masked:sub(1, at - 1) .. string.rep(" ", #masked - at + 1)
    end
  elseif ft == "tex" or ft == "latex" or ft == "plaintex" then
    local i = 1
    while true do
      local at = masked:find("%%", i)
      if not at then
        break
      end
      if masked:sub(at - 1, at - 1) ~= "\\" then
        masked = masked:sub(1, at - 1) .. string.rep(" ", #masked - at + 1)
        break
      end
      i = at + 1
    end
  end
  return masked
end

local function text_between(lines, srow, scol, erow, ecol)
  if srow == erow then
    return lines[srow + 1]:sub(scol + 1, ecol)
  end
  local out = { lines[srow + 1]:sub(scol + 1) }
  for r = srow + 1, erow - 1 do
    out[#out + 1] = lines[r + 1]
  end
  out[#out + 1] = lines[erow + 1]:sub(1, ecol)
  return table.concat(out, "\n")
end

-- First occurrence of `closer` after (row, col), searching up to max_span_rows lines.
local function find_closer(masked, row, col, closer)
  for r = row, math.min(#masked - 1, row + config.max_span_rows) do
    local from = r == row and col or 1
    local s, e = masked[r + 1]:find(closer, from, true)
    while s and closer == "$" and masked[r + 1]:sub(s - 1, s - 1) == "\\" do
      s, e = masked[r + 1]:find(closer, e + 1, true)
    end
    if s then
      return r, e
    end
  end
end

local function scan_latex(lines, ft, masked_lines)
  local spans = {}
  local row = 0
  local in_fence
  while row < #lines do
    local raw = lines[row + 1]
    local fence = raw:match "^%s*(```+)" or raw:match "^%s*(~~~+)"
    if fence and ft ~= "tex" and ft ~= "latex" and ft ~= "plaintex" then
      in_fence = (not in_fence) and fence or nil
    end
    if not in_fence and not fence then
      local l = masked_lines[row + 1]
      local pos = 1
      while pos <= #l do
        local i = l:find("[%$\\]", pos)
        if not i then
          break
        end
        local opener, closer, kind, skip
        if l:sub(i, i) == "\\" then
          local n = l:sub(i + 1, i + 1)
          if n == "[" then
            opener, closer, kind = "\\[", "\\]", "display"
          elseif n == "(" then
            opener, closer, kind = "\\(", "\\)", "inline"
          elseif l:sub(i + 1, i + 6) == "begin{" then
            local name = l:match("^begin{([^}]+)}", i + 1)
            if name and DISPLAY_ENVS[name] then
              opener, closer, kind = "\\begin{" .. name .. "}", "\\end{" .. name .. "}", "env"
            end
          end
          skip = i + 2
        elseif l:sub(i + 1, i + 1) == "$" then
          opener, closer, kind = "$$", "$$", "display"
        else
          local nxt, prev = l:sub(i + 1, i + 1), l:sub(i - 1, i - 1)
          if nxt ~= "" and not nxt:match "%s" and prev ~= "\\" then
            opener, closer, kind = "$", "$", "inline"
          end
        end
        if not opener then
          pos = skip or i + 1
        else
          local body_from = i + #opener
          local erow, eend
          if kind == "inline" and closer == "$" then
            -- pandoc rule: no space before the closer, no digit right after it, one line
            local search = body_from
            while true do
              local s, e = l:find("$", search, true)
              if not s then
                break
              end
              local before, after = l:sub(s - 1, s - 1), l:sub(s + 1, s + 1)
              if before ~= "\\" and not before:match "%s" and not after:match "%d" and after ~= "$" and s > body_from then
                erow, eend = row, e
                break
              end
              search = s + 1
            end
          else
            erow, eend = find_closer(masked_lines, row, body_from, closer)
          end
          if erow then
            local body
            local srow, scol = row, i - 1
            local whole = text_between(lines, srow, scol, erow, eend)
            if kind == "env" then
              body = whole
            else
              body = whole:sub(#opener + 1, #whole - #closer)
            end
            if vim.trim(body) ~= "" then
              spans[#spans + 1] = { srow = srow, scol = scol, erow = erow, ecol = eend, kind = kind, body = body, raw = whole }
            end
            if erow == row then
              pos = eend + 1
            else
              row = erow
              l = masked_lines[row + 1]
              pos = eend + 1
            end
          else
            pos = skip or i + #opener
          end
        end
      end
    end
    row = row + 1
  end
  return spans
end

local function scan_typst(lines, masked_lines)
  local spans = {}
  local row = 0
  while row < #lines do
    local l = masked_lines[row + 1]
    local pos = 1
    while pos <= #l do
      local i = l:find("$", pos, true)
      if not i then
        break
      end
      if l:sub(i - 1, i - 1) == "\\" then
        pos = i + 1
      else
        local erow, eend = find_closer(masked_lines, row, i + 1, "$")
        if not erow then
          break
        end
        local raw = text_between(lines, row, i - 1, erow, eend)
        local inner = raw:sub(2, #raw - 1)
        if vim.trim(inner) ~= "" then
          local display = inner:match "^%s" ~= nil and inner:match "%s$" ~= nil
          spans[#spans + 1] = { srow = row, scol = i - 1, erow = erow, ecol = eend, kind = display and "display" or "inline", body = inner, raw = raw }
        end
        if erow ~= row then
          row = erow
          l = masked_lines[row + 1]
        end
        pos = eend + 1
      end
    end
    row = row + 1
  end
  return spans
end

-- Spans of one buffer, grouped by the row the image is shown under.
local function scan(buf)
  local tick = api.nvim_buf_get_changedtick(buf)
  local cached = scans[buf]
  if cached and cached.tick == tick then
    return cached
  end
  local ft = vim.bo[buf].filetype
  local engine = config.engines[ft]
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local masked = {}
  for i, line in ipairs(lines) do
    masked[i] = mask(line, engine, ft)
  end
  local spans = engine == "typst" and scan_typst(lines, masked) or scan_latex(lines, ft, masked)
  local groups, order = {}, {}
  for _, span in ipairs(spans) do
    local g = groups[span.erow]
    if not g then
      g = { anchor = span.erow, first = span.srow, items = {}, engine = engine }
      groups[span.erow] = g
      order[#order + 1] = span.erow
    end
    g.first = math.min(g.first, span.srow)
    g.items[#g.items + 1] = span
  end
  table.sort(order)
  local list = {}
  for _, row in ipairs(order) do
    list[#list + 1] = groups[row]
  end
  scans[buf] = { tick = tick, spans = spans, groups = list, engine = engine }
  return scans[buf]
end

-- ========================
-- Compiling
-- ========================
local function latex_snippet(items)
  local parts, has_env = {}, false
  for _, item in ipairs(items) do
    if item.kind == "env" then
      has_env = true
      local name = item.raw:match "^\\begin{([^}]+)}"
      local starred = name:gsub("%*$", "") .. "*"
      local text = item.raw:gsub("^\\begin{[^}]+}", "\\begin{" .. starred .. "}"):gsub("\\end{[^}]+}$", "\\end{" .. starred .. "}")
      parts[#parts + 1] = text
    elseif item.kind == "display" then
      parts[#parts + 1] = "$\\displaystyle " .. vim.trim(item.body) .. "$"
    else
      parts[#parts + 1] = "$" .. vim.trim(item.body) .. "$"
    end
  end
  return table.concat(parts, has_env and "\n\n" or "\\qquad ")
end

local function typst_snippet(items)
  local parts = {}
  for _, item in ipairs(items) do
    parts[#parts + 1] = item.raw
  end
  return table.concat(parts, " #h(1.5em) ")
end

local function latex_document(body)
  return table.concat({
    "\\documentclass[12pt]{article}",
    config.latex_preamble,
    "\\usepackage{xcolor}",
    -- shrink display environments to their natural width when varwidth is installed
    "\\IfFileExists{varwidth.sty}{\\usepackage{varwidth}\\newenvironment{mrbox}{\\begin{varwidth}{\\textwidth}}{\\end{varwidth}}}{\\newenvironment{mrbox}{}{}}",
    "\\usepackage[active,tightpage]{preview}",
    "\\PreviewBorder=3pt",
    "\\pagestyle{empty}",
    "\\begin{document}",
    "\\color[HTML]{" .. text_color():upper() .. "}",
    "\\begin{preview}\\begin{mrbox}",
    body,
    "\\end{mrbox}\\end{preview}",
    "\\end{document}",
    "",
  }, "\n")
end

local function typst_document(body)
  return table.concat({
    "#set page(width: auto, height: auto, margin: 3pt, fill: none)",
    ('#set text(size: %dpt, fill: rgb("#%s"))'):format(config.font_pt, text_color()),
    body,
    "",
  }, "\n")
end

local function engine_available(engine)
  if engine == "typst" then
    return has "typst"
  end
  return (has "latex" and has "dvipng") or (has "pdflatex" and has "gs")
end

local function png_path(key)
  return config.cache_dir .. "/" .. key .. ".png"
end

local function run_chain(steps, dir, done, index)
  index = index or 1
  local step = steps[index]
  if not step then
    return done(true)
  end
  vim.system(step, { cwd = dir, text = true, timeout = config.timeout_ms }, function(res)
    if res.code ~= 0 then
      local log = (res.stdout or "") .. (res.stderr or "")
      return done(false, vim.trim(log:match "![^\n]*\n[^\n]*" or log:sub(-300)))
    end
    run_chain(steps, dir, done, index + 1)
  end)
end

--- Compile `snippet` (already in the engine's math syntax) into a PNG.
---@param engine "latex"|"typst"
---@param snippet string
---@param dpi number
---@param cb fun(path: string|nil, err: string|nil)
local function compile(engine, snippet, dpi, cb)
  local key = fn.sha256(table.concat({ engine, snippet, text_color(), dpi, config.font_pt, config.latex_preamble }, "\0")):sub(1, 24)
  local out = png_path(key)
  if uv.fs_stat(out) then
    return cb(out)
  end
  if failed[key] then
    return cb(nil, failed[key])
  end
  if pending[key] then
    table.insert(pending[key], cb)
    return
  end
  if not engine_available(engine) then
    local need = engine == "typst" and "typst" or "latex + dvipng (or pdflatex + gs)"
    notify_once("cannot render " .. engine .. " math: " .. need .. " not found", vim.log.levels.WARN)
    return cb(nil, "missing tools")
  end
  pending[key] = { cb }
  local dir = config.cache_dir .. "/work-" .. key
  fn.mkdir(dir, "p")
  local steps
  if engine == "typst" then
    local f = io.open(dir .. "/m.typ", "w")
    f:write(typst_document(snippet))
    f:close()
    steps = { { "typst", "compile", "--format", "png", "--ppi", tostring(dpi), "m.typ", "out.png" } }
  else
    local f = io.open(dir .. "/m.tex", "w")
    f:write(latex_document(snippet))
    f:close()
    if has "latex" and has "dvipng" then
      steps = {
        { "latex", "-interaction=nonstopmode", "-halt-on-error", "m.tex" },
        { "dvipng", "-q", "-T", "tight", "-bg", "Transparent", "-fg", text_color_rgb(), "-D", tostring(dpi), "-o", "out.png", "m.dvi" },
      }
    else
      steps = {
        { "pdflatex", "-interaction=nonstopmode", "-halt-on-error", "m.tex" },
        { "gs", "-q", "-dNOPAUSE", "-dBATCH", "-sDEVICE=pngalpha", "-r" .. dpi, "-dTextAlphaBits=4", "-dGraphicsAlphaBits=4", "-sOutputFile=out.png", "m.pdf" },
      }
    end
  end
  run_chain(steps, dir, function(ok, err)
    vim.schedule(function()
      local result, message
      if ok and uv.fs_stat(dir .. "/out.png") then
        fn.mkdir(config.cache_dir, "p")
        uv.fs_rename(dir .. "/out.png", out)
        result = out
      else
        message = err ~= "" and err or "compilation failed"
        failed[key] = message
      end
      fn.delete(dir, "rf")
      local callbacks = pending[key]
      pending[key] = nil
      for _, callback in ipairs(callbacks or {}) do
        callback(result, message)
      end
    end)
  end)
end

local function dpi_for(p)
  local _, ch = cell_px(p)
  return math.max(40, math.floor(72 * ch / (config.font_pt * 1.2) * config.scale + 0.5))
end

--- Public: compile a snippet for tests and other plugins.
function M.compile(engine, snippet, cb)
  local p = provider()
  compile(engine, snippet, p and dpi_for(p) or 100, cb)
end

-- ========================
-- Placing
-- ========================
local function clear_win(win, keep_buf)
  local list = placed[win]
  if not list then
    return
  end
  for anchor, entry in pairs(list) do
    if not keep_buf or entry.buf ~= keep_buf then
      local p = provider()
      if p then
        pcall(p.clear, entry.handle)
      end
      list[anchor] = nil
    end
  end
  if next(list) == nil then
    placed[win] = nil
  end
end

local function buffer_enabled(buf)
  return config.enabled
    and api.nvim_buf_is_valid(buf)
    and vim.bo[buf].buftype == ""
    and config.engines[vim.bo[buf].filetype] ~= nil
    and not vim.b[buf].math_render_disabled
end

-- Source of finished display equations is hidden unless the cursor is inside.
local function apply_conceal(win)
  local buf = api.nvim_win_get_buf(win)
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if not config.conceal or not placed[win] then
    return
  end
  local cursor_row = api.nvim_win_get_cursor(win)[1] - 1
  local s = scans[buf]
  if not s then
    return
  end
  for _, g in ipairs(s.groups) do
    local entry = placed[win][g.anchor]
    local item = g.items[1]
    if entry and entry.ready and #g.items == 1 and item.kind ~= "inline" and entry.buf == buf then
      local inside = cursor_row >= item.srow and cursor_row <= item.erow
      if not inside then
        for row = item.srow, item.erow - 1 do
          pcall(api.nvim_buf_set_extmark, buf, ns, row, 0, { conceal_lines = "" })
        end
        local line = api.nvim_buf_get_lines(buf, item.erow, item.erow + 1, false)[1] or ""
        pcall(api.nvim_buf_set_extmark, buf, ns, item.erow, 0, {
          virt_text = { { string.rep(" ", fn.strdisplaywidth(line)), "Normal" } },
          virt_text_pos = "overlay",
          virt_text_win_col = 0,
          hl_mode = "replace",
          priority = 200,
        })
      end
    end
  end
end

local function render_window(win)
  if not valid_win(win) or api.nvim_win_get_config(win).relative ~= "" then
    return
  end
  local buf = api.nvim_win_get_buf(win)
  if not buffer_enabled(buf) then
    return clear_win(win)
  end
  local p = provider()
  if not p then
    return clear_win(win)
  end
  clear_win(win, buf) -- placements left over from another buffer
  local s = scan(buf)
  local info = fn.getwininfo(win)[1]
  local height = info.botline - info.topline + 1
  local lo = info.topline - 1 - math.floor(height * config.margin)
  local hi = info.botline - 1 + math.floor(height * config.margin)
  local cw, ch = cell_px(p)
  local dpi = dpi_for(p)
  local max_cells = math.max(8, math.floor(api.nvim_win_get_width(win) * config.max_width_ratio))
  placed[win] = placed[win] or {}
  local wanted = {}
  for _, g in ipairs(s.groups) do
    if g.anchor >= lo and g.first <= hi then
      wanted[g.anchor] = true
      local snippet = g.engine == "typst" and typst_snippet(g.items) or latex_snippet(g.items)
      local key = fn.sha256(g.engine .. dpi .. snippet):sub(1, 16)
      local existing = placed[win][g.anchor]
      if not (existing and existing.key == key) then
        if existing then
          pcall(p.clear, existing.handle)
          placed[win][g.anchor] = nil
        end
        compile(g.engine, snippet, dpi, function(path)
          if not path or not valid_win(win) or api.nvim_win_get_buf(win) ~= buf or not config.enabled then
            return
          end
          local current = scans[buf]
          if not current or current.tick ~= s.tick or (placed[win] and placed[win][g.anchor] and placed[win][g.anchor].key == key) then
            return
          end
          local iw, ih = png_size(path)
          if not iw then
            return
          end
          local wc = math.min(max_cells, math.max(1, math.floor(iw / cw + 0.5)))
          local hc = math.max(1, math.ceil(ih * (wc * cw / iw) / ch - 1e-6))
          local handle = p.place {
            path = path,
            id = ("math:%d:%d:%d"):format(win, buf, g.anchor),
            bufnr = buf,
            winid = win,
            row = g.anchor + 1,
            col = 0,
            width_cells = wc,
            height_cells = hc,
          }
          if handle then
            placed[win] = placed[win] or {}
            placed[win][g.anchor] = { handle = handle, key = key, buf = buf, ready = true }
            apply_conceal(win)
          end
        end)
      end
    end
  end
  for anchor, entry in pairs(placed[win]) do
    if not wanted[anchor] then
      pcall(p.clear, entry.handle)
      placed[win][anchor] = nil
    end
  end
  apply_conceal(win)
end

local function render_all()
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    render_window(win)
  end
end

-- ========================
-- Navigation
-- ========================
local function jump(count, backwards)
  local buf = api.nvim_get_current_buf()
  if not buffer_enabled(buf) then
    return notify "not a math-capable buffer"
  end
  local spans = scan(buf).spans
  local cur = api.nvim_win_get_cursor(0)
  local row, col = cur[1] - 1, cur[2]
  local target, seen = nil, 0
  local first, last, step = 1, #spans, 1
  if backwards then
    first, last, step = #spans, 1, -1
  end
  for i = first, last, step do
    local s = spans[i]
    local after = s.srow > row or (s.srow == row and s.scol > col)
    local before = s.srow < row or (s.srow == row and s.scol < col)
    if (backwards and before) or (not backwards and after) then
      seen = seen + 1
      target = s
      if seen == count then
        break
      end
    end
  end
  if not target then
    return notify(backwards and "no previous equation" or "no next equation")
  end
  vim.cmd "normal! m'"
  api.nvim_win_set_cursor(0, { target.srow + 1, target.scol })
end

-- ========================
-- Public API
-- ========================
function M.spans(buf)
  return scan(buf or api.nvim_get_current_buf()).spans
end

function M.refresh()
  scans = {}
  render_all()
end

function M.clear()
  for win in pairs(placed) do
    clear_win(win)
  end
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_valid(buf) then
      api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
  end
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

command("MathRender", function()
  vim.b.math_render_disabled = nil
  config.enabled = true
  if not provider() then
    notify_once("no image renderer: enable kitty-render.lua or sixel-render.lua", vim.log.levels.WARN)
  end
  M.refresh()
end, "Render the equations of the visible windows")

command("MathClear", M.clear, "Remove every rendered equation")

command("MathToggle", function()
  config.enabled = not config.enabled
  if config.enabled then
    M.refresh()
  else
    M.clear()
  end
  notify("math rendering " .. (config.enabled and "on" or "off"))
end, "Toggle math rendering everywhere")

command("MathBufferToggle", function()
  local buf = api.nvim_get_current_buf()
  vim.b[buf].math_render_disabled = not vim.b[buf].math_render_disabled or nil
  render_all()
end, "Toggle math rendering for this buffer")

command(
  "MathConceal",
  function(o)
    local arg = o.args
    if arg == "on" then
      config.conceal = true
    elseif arg == "off" then
      config.conceal = false
    else
      config.conceal = not config.conceal
    end
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      apply_conceal(win)
    end
    notify("hiding display-equation source: " .. (config.conceal and "on" or "off"))
  end,
  "Hide / show the source of rendered display equations",
  {
    nargs = "?",
    complete = function()
      return { "on", "off", "toggle" }
    end,
  }
)

local function count_of(o)
  return math.max(1, tonumber(o.args) or (o.count > 0 and o.count or 1))
end

command("MathNext", function(o)
  jump(count_of(o), false)
end, "Jump to the next equation", { nargs = "?", count = true })

command("MathPrev", function(o)
  jump(count_of(o), true)
end, "Jump to the previous equation", { nargs = "?", count = true })

-- ========================
-- Autocommands
-- ========================
api.nvim_create_autocmd({ "BufWinEnter", "WinEnter", "WinScrolled", "WinResized", "VimResized", "InsertLeave", "FileType" }, {
  group = group,
  callback = function(ev)
    if not config.enabled then
      return
    end
    local win = api.nvim_get_current_win()
    if ev.event == "WinScrolled" or ev.event == "WinResized" then
      win = tonumber(ev.match) or win
    end
    debounce("win" .. win, config.debounce_ms, function()
      render_window(win)
    end)
  end,
})

api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
  group = group,
  callback = function(ev)
    if not config.enabled or (ev.event == "TextChangedI" and not config.render_in_insert) then
      return
    end
    local win = api.nvim_get_current_win()
    debounce("win" .. win, config.text_debounce_ms, function()
      render_window(win)
    end)
  end,
})

api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "ModeChanged" }, {
  group = group,
  callback = function()
    local win = api.nvim_get_current_win()
    if placed[win] then
      apply_conceal(win)
    end
  end,
})

api.nvim_create_autocmd("WinClosed", {
  group = group,
  callback = function(ev)
    local win = tonumber(ev.match)
    if win then
      clear_win(win)
    end
  end,
})

api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
  group = group,
  callback = function(ev)
    scans[ev.buf] = nil
  end,
})

api.nvim_create_autocmd("ColorScheme", {
  group = group,
  callback = function()
    vim.schedule(M.refresh)
  end,
})

api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  callback = function()
    pcall(M.clear)
  end,
})
