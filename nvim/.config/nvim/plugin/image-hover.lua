-- =============================================================================
-- image-hover.lua  --  one hover popup for images, PDFs, math and Mermaid
--
-- Target:    Neovim >= 0.12
-- Location:  ~/.config/nvim/plugin/image-hover.lua
--            (replaces pdf-preview.lua, math-render.lua and mermaid-render.lua:
--             delete those three)
-- Needs:     lua/helpers/media-popup.lua and kitty-render.lua, as before
--
-- Rest the cursor (or mouse) on:
--   an image path          -> the image
--   a PDF path             -> page 1, or the page in file.pdf:3 / file.pdf#page=3
--   an equation (markdown, tex, typst) -> the rendered math
--   a ```mermaid / ```mmd block (normal mode) -> the diagram (needs `mmdr`)
--
-- :PdfPreview still opens the focusable page viewer, as does `:edit file.pdf`.
-- =============================================================================

if vim.fn.has "nvim-0.12" ~= 1 then
  vim.notify("image-hover requires Neovim >= 0.12 (found " .. tostring(vim.version()) .. ")", vim.log.levels.ERROR)
  return
end

vim.g.loaded_pdf_preview_plugin = true
vim.g.loaded_math_render_plugin = true
-- a leftover mermaid-render.lua has no load guard: it must be deleted

local api, fn, uv = vim.api, vim.fn, vim.uv

local M = {}
package.loaded["image-hover"] = M
_G.image_hover = M

local ns = api.nvim_create_namespace "image-hover"
local aug = api.nvim_create_augroup("ImageHover", { clear = true })

-- -----------------------------------------------------------------------------
-- Config
-- -----------------------------------------------------------------------------
local defaults = {
  enabled = true,
  trigger = "cursor",
  delay_ms = 250,
  max_width = 60,
  max_height = 25,
  pdf_max_width = 100,
  pdf_max_height = 40,
  math_max_width = 100,
  mermaid = {
    filetypes = { "markdown" },
    languages = { "mermaid", "mmd" },
    renderer_cmd = { "mmdr", "-i", "-", "-e", "png" }, -- "-w/-H/-o" appended
    node_spacing = nil,
    rank_spacing = nil,
    cache_dir = vim.fs.joinpath(vim.fn.stdpath "cache", "mermaid-render"),
    png_width = 1600,
    png_height = 1200,
    max_width = 80, -- popup size in cells
    max_height = 30,
    force_ascii = false,
  },
  border = "rounded",
  -- Optional border for IMAGE popups only (false = use `border`, i.e. rounded).
  -- A glyph border is drawn mid-cell, so a rounded border always leaves ~half a
  -- cell of gap around the picture. To hug the picture instead, use 1/8-block
  -- edges with arc corners, e.g.:
  --   image_border = { "◞", "▁", "◟", "▏", "◜", "▔", "◝", "▕" }
  image_border = false,
  buftypes = { "" },
  exclude_filetypes = {},
  cache_dir = vim.fs.joinpath(vim.fn.stdpath "cache", "image-hover"),
  convert = true,
  chafa_cmd = nil,
  chafa_colors = "256",
  chafa_symbols = "block+border+space",
  chafa_extra_args = {},
  pad_cols = 0,
  pad_rows = 0,
  offset = nil, -- { row, col } of the image inside the float; default { 1, 1 } with a border
  highlights = { popup = "ImageHoverPopup", border = "ImageHoverBorder" },
}
local cfg = vim.deepcopy(defaults)

-- -----------------------------------------------------------------------------
-- State
-- -----------------------------------------------------------------------------
local popup = {} -- cleared in place: the triggers hold a reference to it
local gen = 0
local job = nil
local mem = {}

local media_popup = require "helpers.media-popup"
local ui = media_popup.new {
  namespace = ns,
  config = function()
    return cfg
  end,
  highlight_prefix = "ImageHoverChafa_",
}

-- -----------------------------------------------------------------------------
-- Image provider (kitty graphics), lazy and null-safe
-- -----------------------------------------------------------------------------
local function provider()
  local kitty = _G.kitty_render or package.loaded["kitty-render"]
  if kitty and kitty.supports() then
    return kitty
  end
  return nil
end

local function P(fn, ...)
  local p = provider()
  if not p then
    return nil
  end
  return p[fn](...)
end

local function image_ok()
  return provider() ~= nil
end

local function chafa_base()
  return cfg.chafa_cmd or { "chafa" }
end

local function have_chafa()
  return vim.fn.exepath(chafa_base()[1]) ~= ""
end

-- Filled in by the PDF, math and Mermaid sections below.
local pdf, mathr, merm

-- -----------------------------------------------------------------------------
-- Path discovery under the cursor / mouse
-- -----------------------------------------------------------------------------
local PAIRS = { { "(", ")" }, { "[", "]" }, { "<", ">" }, { '"', '"' }, { "'", "'" }, { "`", "`" }, { "{", "}" } }

local function enclosed(line, col)
  local out = {}
  for _, pr in ipairs(PAIRS) do
    local o, c = pr[1], pr[2]
    local s, e
    if o == c then
      local open
      for i = 1, #line do
        if line:sub(i, i) == o then
          if not open then
            open = i
          else
            if open <= col and col <= i then
              s, e = open, i
            end
            open = nil
          end
        end
      end
    else
      for i = col - 1, 1, -1 do
        if line:sub(i, i) == o then
          s = i
          break
        end
      end
      for i = col + 1, #line do
        if line:sub(i, i) == c then
          e = i
          break
        end
      end
    end
    if s and e and e - s > 1 then
      out[#out + 1] = { text = line:sub(s + 1, e - 1), s = s + 1, e = e - 1 }
    end
  end
  table.sort(out, function(a, b)
    return (a.e - a.s) < (b.e - b.s)
  end)
  return out
end

local function is_delim(ch)
  return ch == "" or ch:match "[%s\"'`()<>%[%]{}|,;]" ~= nil
end

local function token(line, col)
  if is_delim(line:sub(col, col)) then
    return nil
  end
  local s, e = col, col
  while s > 1 and not is_delim(line:sub(s - 1, s - 1)) do
    s = s - 1
  end
  while e < #line and not is_delim(line:sub(e + 1, e + 1)) do
    e = e + 1
  end
  return { text = line:sub(s, e), s = s, e = e }
end

local function clean(s)
  s = vim.trim(s)
  s = s:gsub("%s+[\"'].*$", "")
  s = s:gsub("[?#].*$", "")
  s = s:gsub(":%d+:?%d*$", "")
  s = s:gsub("[%.,:;!?]+$", "")
  return s
end

local function is_file(p)
  local st = uv.fs_stat(p)
  return st ~= nil and st.type == "file"
end

local function resolve(s, bufname)
  s = s:gsub("^file://", "")
  if s == "" or s:match "^%a[%w+.-]*://" then
    return nil
  end
  if s:find "[~$]" then
    s = vim.fs.normalize(s)
  end
  local bdir
  if bufname ~= "" then
    bdir = vim.fs.dirname(vim.fs.normalize(vim.fn.fnamemodify(bufname, ":p")))
  end
  local cands = {}
  if s:match "^/" or s:match "^%a:[/\\]" then
    cands[1] = s
  else
    if bdir then
      cands[#cands + 1] = vim.fs.joinpath(bdir, s)
    end
    cands[#cands + 1] = vim.fs.joinpath(uv.cwd(), s)
  end
  for _, c in ipairs(cands) do
    c = vim.fs.normalize(c)
    if is_file(c) then
      return c
    end
  end
  if bdir and not s:match "^/" then
    local ok, f = pcall(vim.fn.findfile, s, bdir .. ";")
    if ok and f ~= "" then
      return vim.fs.normalize(vim.fn.fnamemodify(f, ":p"))
    end
  end
  return nil
end

local function sniff(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local head = f:read(512)
  f:close()
  if not head or #head < 4 then
    return nil
  end
  local ext = (path:match "%.(%w+)$" or ""):lower()
  if head:sub(1, 8) == "\137PNG\r\n\26\n" then
    return "png"
  end
  if head:sub(1, 3) == "\255\216\255" then
    return "jpeg"
  end
  if head:sub(1, 4) == "GIF8" then
    return "gif"
  end
  if head:sub(1, 4) == "RIFF" and head:sub(9, 12) == "WEBP" then
    return "webp"
  end
  if head:sub(1, 4) == "II*\0" or head:sub(1, 4) == "MM\0*" then
    return "tiff"
  end
  if head:sub(1, 2) == "BM" and ext == "bmp" then
    return "bmp"
  end
  if head:sub(5, 8) == "ftyp" and (head:sub(9, 12) == "avif" or head:sub(9, 12) == "avis") then
    return "avif"
  end
  if head:find("%PDF-", 1, true) then
    return "pdf"
  end
  if ext == "svg" and head:find("<svg", 1, true) then
    return "svg"
  end
  return nil
end

local function find_target(bufnr, row0, col0)
  local line = api.nvim_buf_get_lines(bufnr, row0, row0 + 1, false)[1]
  if not line or line == "" then
    return nil
  end
  local col = col0 + 1
  local cands = enclosed(line, col)
  local tok = token(line, col)
  if tok then
    cands[#cands + 1] = tok
  end
  local bufname = api.nvim_buf_get_name(bufnr)
  for _, c in ipairs(cands) do
    for _, raw in ipairs { c.text, c.text:match "^%S+" or "" } do
      -- file.pdf:3 / file.pdf#page=3 (read before clean() strips the suffix)
      local page = tonumber(raw:match "%.[pP][dD][fF][:#]%a*=?(%d+)")
      local variant = clean(raw)
      local path = variant ~= "" and resolve(variant, bufname) or nil
      if path then
        local kind = sniff(path)
        if kind then
          return { path = path, kind = kind, page = page, mtime = uv.fs_stat(path).mtime.sec, span = { row = row0, s = c.s, e = c.e } }
        end
      end
    end
  end
  return nil
end

function M.close()
  gen = gen + 1
  if job then
    pcall(job.kill, job, "sigterm")
    job = nil
  end
  -- Kitty images are a separate layer: deleting the image is all the clearing needed.
  if popup.handle then
    P("clear", popup.handle)
  end
  if popup.win and api.nvim_win_is_valid(popup.win) then
    pcall(api.nvim_win_close, popup.win, true)
  end
  for k in pairs(popup) do
    popup[k] = nil
  end
end

-- =============================================================================
-- PDF: page rendering and the :PdfPreview viewer
-- =============================================================================
do
-- ========================
-- Configuration
-- ========================
local config = {
  dpi = 110, -- render resolution; the renderer scales the page to the popup
  max_width = 100, -- popup limits, in cells
  max_height = 40,
  zindex = 40, -- below the floating terminal and the media popups
  open_pdf_buffers = true, -- `:edit file.pdf` opens the viewer
  cache_dir = fn.stdpath "cache" .. "/pdf-preview",
  timeout_ms = 30000,
  ascii_fallback = true, -- chafa symbols when no image renderer is available
}

-- ========================
-- State
-- ========================
local P_ = { config = config }
package.loaded["pdf-preview"] = P_

local group = api.nvim_create_augroup("PdfPreviewCustom", { clear = true })

local viewer -- { win, buf, path, page, pages, handle, token }
local info_cache = {} -- [path .. mtime] = { pages, title }
local warned = {}

-- ========================
-- Helpers
-- ========================
local function notify(msg, level)
  vim.notify("pdf-preview: " .. msg, level or vim.log.levels.INFO)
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

local function has(bin)
  return fn.executable(bin) == 1
end

local function is_pdf_file(path)
  if fn.filereadable(path) ~= 1 then
    return false
  end
  local f = io.open(path, "rb")
  if not f then
    return false
  end
  local head = f:read(1024) or ""
  f:close()
  return head:find("%PDF-", 1, true) ~= nil
end

local function stat_key(path)
  local st = uv.fs_stat(path)
  return path .. ":" .. (st and (st.mtime.sec .. ":" .. st.size) or "0")
end

-- ========================
-- Finding the target
-- ========================
local function resolve_path(raw, buf)
  local path = raw:gsub("^file://", "")
  path = fn.expand(path)
  if path:sub(1, 1) ~= "/" then
    local name = buf and api.nvim_buf_get_name(buf) or ""
    local candidates = {}
    if name ~= "" then
      candidates[#candidates + 1] = fn.fnamemodify(name, ":p:h") .. "/" .. path
    end
    candidates[#candidates + 1] = fn.getcwd() .. "/" .. path
    for _, candidate in ipairs(candidates) do
      if fn.filereadable(candidate) == 1 then
        return fn.fnamemodify(candidate, ":p")
      end
    end
  end
  return fn.fnamemodify(path, ":p")
end

-- Split "file.pdf:3" / "file.pdf#page=3" into path and page.
local function split_page(text)
  local path, page = text:match "^(.-%.[pP][dD][fF])[:#]%a*=?(%d+)$"
  if path then
    return path, tonumber(page)
  end
  return text, nil
end

-- A PDF reference in `line` (under column `col` when given, else the first).
local function pdf_in_line(line, col)
  local first
  local init = 1
  while true do
    local s, e, token = line:find("([^%s\"'`()<>%[%]{}|,;]+%.[pP][dD][fF][:#]?[%a=]*%d*)", init)
    if not s then
      break
    end
    first = first or token
    if col and col + 1 >= s and col + 1 <= e then
      return token
    end
    init = e + 1
  end
  return not col and first or nil
end

--- The PDF the user means: explicit text, the path under the cursor, or the buffer itself.
local function find_target(arg, allow_line)
  local buf = api.nvim_get_current_buf()
  local text = arg
  if not text or text == "" then
    local line = api.nvim_get_current_line()
    text = pdf_in_line(line, api.nvim_win_get_cursor(0)[2])
    if not text and allow_line then
      text = pdf_in_line(line)
    end
  end
  if not text or text == "" then
    local name = api.nvim_buf_get_name(buf)
    if name:lower():match "%.pdf$" then
      return name, vim.b[buf].pdf_preview_page
    end
    return nil
  end
  local path, page = split_page(text)
  path = resolve_path(path, buf)
  if not is_pdf_file(path) then
    return nil
  end
  return path, page
end

-- ========================
-- Page count and rendering
-- ========================
local function count_pages_fallback(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local data = f:read "*a"
  f:close()
  local best
  for n in data:gmatch "/Type%s*/Pages[^>]-/Count%s+(%d+)" do
    best = math.max(best or 0, tonumber(n))
  end
  if not best then
    for n in data:gmatch "/Count%s+(%d+)[^>]-/Type%s*/Pages" do
      best = math.max(best or 0, tonumber(n))
    end
  end
  return best
end

local function pdf_info(path, cb)
  local key = stat_key(path)
  if info_cache[key] then
    return cb(info_cache[key])
  end
  local function done(pages, title)
    info_cache[key] = { pages = pages or count_pages_fallback(path) or 1, title = title }
    cb(info_cache[key])
  end
  if has "pdfinfo" then
    vim.system({ "pdfinfo", path }, { text = true, timeout = 10000 }, function(res)
      vim.schedule(function()
        local out = res.stdout or ""
        done(tonumber(out:match "Pages:%s*(%d+)"), out:match "Title:%s*([^\n]+)")
      end)
    end)
  elseif has "mutool" then
    vim.system({ "mutool", "info", path }, { text = true, timeout = 10000 }, function(res)
      vim.schedule(function()
        done(tonumber((res.stdout or ""):match "Pages:%s*(%d+)"))
      end)
    end)
  else
    done()
  end
end

local function converter_command(path, page, out)
  local dpi = tostring(config.dpi)
  if has "pdftoppm" then
    local prefix = out:gsub("%.png$", "")
    return { "pdftoppm", "-png", "-r", dpi, "-f", tostring(page), "-l", tostring(page), "-singlefile", path, prefix }
  elseif has "mutool" then
    return { "mutool", "draw", "-q", "-r", dpi, "-o", out, path, tostring(page) }
  elseif has "gs" then
    return {
      "gs",
      "-q",
      "-dNOPAUSE",
      "-dBATCH",
      "-sDEVICE=png16m",
      "-r" .. dpi,
      "-dFirstPage=" .. page,
      "-dLastPage=" .. page,
      "-dTextAlphaBits=4",
      "-dGraphicsAlphaBits=4",
      "-sOutputFile=" .. out,
      path,
    }
  elseif has "magick" or has "convert" then
    return { has "magick" and "magick" or "convert", "-density", dpi, path .. "[" .. (page - 1) .. "]", "-background", "white", "-alpha", "remove", out }
  end
end

--- Render one page to a cached PNG.
local function render_page(path, page, cb)
  fn.mkdir(config.cache_dir, "p")
  local key = fn.sha256(stat_key(path) .. ":" .. page .. ":" .. config.dpi):sub(1, 24)
  local out = config.cache_dir .. "/" .. key .. ".png"
  if uv.fs_stat(out) then
    return cb(out)
  end
  local cmd = converter_command(path, page, out)
  if not cmd then
    notify_once("no PDF converter found (pdftoppm, mutool, gs or ImageMagick)", vim.log.levels.ERROR)
    return cb(nil, "no converter")
  end
  vim.system(cmd, { text = true, timeout = config.timeout_ms }, function(res)
    vim.schedule(function()
      if res.code == 0 and uv.fs_stat(out) then
        cb(out)
      else
        cb(nil, vim.trim(res.stderr or "conversion failed"))
      end
    end)
  end)
end

-- ========================
-- The popup
-- ========================
local function close_viewer()
  if not viewer then
    return
  end
  local v = viewer
  viewer = nil
  v.token = (v.token or 0) + 1
  local p = provider()
  if p and v.handle then
    pcall(p.clear, v.handle)
  end
  if valid_win(v.win) then
    pcall(api.nvim_win_close, v.win, true)
  end
  if api.nvim_buf_is_valid(v.buf) then
    pcall(api.nvim_buf_delete, v.buf, { force = true })
  end
end

local function max_cells()
  return math.max(10, math.min(config.max_width, vim.o.columns - 6)), math.max(5, math.min(config.max_height, vim.o.lines - 6))
end

local function title_of(v)
  return (" %s  %d/%d "):format(fn.fnamemodify(v.path, ":t"), v.page, v.pages)
end

local function set_lines(v, lines)
  if api.nvim_buf_is_valid(v.buf) then
    vim.bo[v.buf].modifiable = true
    api.nvim_buf_set_lines(v.buf, 0, -1, false, lines)
    vim.bo[v.buf].modifiable = false
  end
end

local function resize(v, wc, hc)
  if not valid_win(v.win) then
    return
  end
  local cfg = {
    relative = "editor",
    width = wc,
    height = hc,
    row = math.max(0, math.floor((vim.o.lines - hc) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - wc) / 2)),
    title = title_of(v),
    title_pos = "center",
  }
  cfg.footer = " n next  p prev  gg first  G last  o external  q close "
  cfg.footer_pos = "center"
  api.nvim_win_set_config(v.win, cfg)
end

local function show_page(v)
  local token = (v.token or 0) + 1
  v.token = token
  local mw, mh = max_cells()
  set_lines(v, { " rendering page " .. v.page .. " ..." })
  render_page(v.path, v.page, function(png, err)
    if viewer ~= v or v.token ~= token or not valid_win(v.win) then
      return
    end
    if not png then
      set_lines(v, { " cannot render page " .. v.page .. ": " .. (err or "unknown error") })
      return
    end
    local p = provider()
    if p then
      if v.handle then
        pcall(p.clear, v.handle)
        v.handle = nil
      end
      local wc, hc = p.measure(png, mw, mh)
      if not wc then
        return set_lines(v, { " cannot read the rendered page" })
      end
      set_lines(v, {})
      resize(v, wc, hc)
      v.handle = p.place { path = png, id = "pdf-preview", bufnr = v.buf, winid = v.win, float = true, row = 0, col = 0, width_cells = wc, height_cells = hc }
    elseif config.ascii_fallback and has "chafa" then
      vim.system({ "chafa", "--format", "symbols", "--colors", "none", "--size", mw .. "x" .. mh, png }, { text = true, timeout = 10000 }, function(res)
        vim.schedule(function()
          if viewer ~= v or v.token ~= token or not valid_win(v.win) then
            return
          end
          local lines = vim.split(res.stdout or "", "\n", { plain = true, trimempty = true })
          local width = 1
          for _, line in ipairs(lines) do
            width = math.max(width, fn.strdisplaywidth(line))
          end
          set_lines(v, lines)
          resize(v, width, math.max(1, #lines))
        end)
      end)
    else
      notify_once("no image renderer (kitty-render) and no chafa for a text fallback", vim.log.levels.WARN)
      set_lines(v, { " no image renderer available" })
    end
  end)
end

local function open_viewer(path, page)
  M.close() -- drop the hover popup
  close_viewer()
  pdf_info(path, function(info)
    local v = { path = path, pages = info.pages, page = math.max(1, math.min(page or 1, info.pages)) }
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile, vim.bo[buf].modifiable = "nofile", "wipe", false, false
    v.buf = buf
    local mw, mh = max_cells()
    v.win = api.nvim_open_win(buf, true, {
      relative = "editor",
      width = math.min(mw, 40),
      height = math.min(mh, 3),
      row = 2,
      col = 2,
      border = "rounded",
      style = "minimal",
      zindex = config.zindex,
      title = title_of(v),
      title_pos = "center",
    })
    vim.wo[v.win].winhighlight = "Normal:NormalFloat,FloatBorder:FloatBorder,FloatTitle:FloatTitle"
    vim.bo[buf].filetype = "pdfpreview"
    viewer = v
    show_page(v)
  end)
end

-- ========================
-- Public API
-- ========================
--- Show `path` (page `page`) in the viewer.
function P_.open(path, page)
  if not is_pdf_file(path) then
    return notify("not a PDF file: " .. tostring(path), vim.log.levels.WARN)
  end
  open_viewer(path, page)
end

function P_.close()
  close_viewer()
end

function P_.is_open()
  return viewer ~= nil and valid_win(viewer.win)
end

function P_.state()
  return viewer and { path = viewer.path, page = viewer.page, pages = viewer.pages, win = viewer.win, buf = viewer.buf } or nil
end

--- Go to an absolute page (clamped).
function P_.goto_page(page)
  if not viewer then
    return notify "no PDF open (:PdfPreview)"
  end
  local target = math.max(1, math.min(page, viewer.pages))
  if target ~= viewer.page then
    viewer.page = target
    show_page(viewer)
  end
end

function P_.step(delta)
  if not viewer then
    return notify "no PDF open (:PdfPreview)"
  end
  P_.goto_page(viewer.page + delta)
end

function P_.refresh()
  if viewer then
    show_page(viewer)
  end
end

function P_.open_external()
  local path = viewer and viewer.path or find_target()
  if not path then
    return notify "no PDF to open"
  end
  local ok, err = pcall(vim.ui.open, path)
  if not ok then
    notify(tostring(err), vim.log.levels.ERROR)
  end
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

command(
  "PdfPreview",
  function(o)
    local path, page = find_target(o.args, true)
    if path then
      if o.count > 0 then
        page = o.count
      end
      return P_.open(path, page)
    end
    if o.args ~= "" then
      return notify("not a PDF file: " .. o.args, vim.log.levels.WARN)
    end
    vim.ui.input({ prompt = "PDF file: ", completion = "file" }, function(input)
      if input and input ~= "" then
        local p, pg = find_target(input)
        if p then
          P_.open(p, pg)
        else
          notify("not a PDF file: " .. input, vim.log.levels.WARN)
        end
      end
    end)
  end,
  "Preview a PDF: :PdfPreview [file[:page]] (default: path under cursor, else this buffer)",
  {
    nargs = "?",
    count = true,
    complete = "file",
  }
)

command("PdfClose", close_viewer, "Close the PDF preview")

local function count_of(o)
  return math.max(1, tonumber(o.args) or (o.count > 0 and o.count or 1))
end

command("PdfNext", function(o)
  P_.step(count_of(o))
end, "Next PDF page", { nargs = "?", count = true })
command("PdfPrev", function(o)
  P_.step(-count_of(o))
end, "Previous PDF page", { nargs = "?", count = true })
command("PdfFirst", function()
  P_.goto_page(1)
end, "First PDF page")
command("PdfLast", function()
  if viewer then
    P_.goto_page(viewer.pages)
  end
end, "Last PDF page")
command("PdfPage", function(o)
  local n = tonumber(o.args)
  if not n then
    return notify "usage: :PdfPage {number}"
  end
  P_.goto_page(n)
end, "Go to PDF page {n}", { nargs = 1 })
command("PdfRefresh", P_.refresh, "Re-render the current PDF page")
command("PdfExternal", P_.open_external, "Open the PDF in the system viewer")

api.nvim_create_autocmd("WinClosed", {
  group = group,
  callback = function(ev)
    if viewer and tonumber(ev.match) == viewer.win then
      close_viewer()
    end
  end,
})

api.nvim_create_autocmd("VimResized", {
  group = group,
  callback = function()
    if viewer then
      vim.schedule(P_.refresh)
    end
  end,
})

-- `:edit file.pdf` shows a short summary and the viewer, not binary data.
api.nvim_create_autocmd("BufReadCmd", {
  group = group,
  pattern = { "*.pdf", "*.PDF" },
  callback = function(ev)
    local path = fn.fnamemodify(ev.file, ":p")
    local buf = ev.buf
    vim.bo[buf].buftype, vim.bo[buf].swapfile, vim.bo[buf].bufhidden = "nofile", false, "hide"
    vim.bo[buf].filetype = "pdf"
    if not is_pdf_file(path) then
      api.nvim_buf_set_lines(buf, 0, -1, false, { "Not a readable PDF: " .. path })
      vim.bo[buf].modifiable = false
      return
    end
    pdf_info(path, function(info)
      if not api.nvim_buf_is_valid(buf) then
        return
      end
      vim.bo[buf].modifiable = true
      api.nvim_buf_set_lines(buf, 0, -1, false, {
        "PDF: " .. fn.fnamemodify(path, ":~"),
        "Pages: " .. info.pages,
        info.title and ("Title: " .. info.title) or "",
        "",
        ":PdfPreview opens the page viewer (n / p to turn pages).",
      })
      vim.bo[buf].modifiable = false
      vim.bo[buf].modified = false
      if config.open_pdf_buffers and api.nvim_get_current_buf() == buf then
        vim.schedule(function()
          if api.nvim_get_current_buf() == buf then
            P_.open(path, vim.b[buf].pdf_preview_page)
          end
        end)
      end
    end)
  end,
})

api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  callback = close_viewer,
})

P_.hooks = { moved = function() end, close = function() end, toggle = function() end }

-- what the hover popup needs from this section
pdf = {
  info = pdf_info,
  render = render_page,
  viewer_open = function()
    return P_.is_open()
  end,
}
end

-- =============================================================================
-- Math: scanning and compiling equations
-- =============================================================================
do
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
  font_pt = 12, -- the size one text line of the document maps to
  scale = 1.0,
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
local R = { config = config }
package.loaded["math-render"] = R

local group = api.nvim_create_augroup("MathRenderCustom", { clear = true })

local scans = {} -- [buf] = { tick, spans, groups }
local pending = {} -- [key] = { callbacks }
local failed = {} -- [key] = message
local tools = {} -- cached executable probes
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

local function has(bin)
  if tools[bin] == nil then
    tools[bin] = fn.executable(bin) == 1
  end
  return tools[bin]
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
function R.compile(engine, snippet, cb)
  local p = provider()
  compile(engine, snippet, p and dpi_for(p) or 100, cb)
end

local function buffer_enabled(buf)
  return config.enabled
    and api.nvim_buf_is_valid(buf)
    and vim.bo[buf].buftype == ""
    and config.engines[vim.bo[buf].filetype] ~= nil
    and not vim.b[buf].math_render_disabled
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
-- Public API and commands
-- ========================
function R.spans(buf)
  return scan(buf or api.nvim_get_current_buf()).spans
end

function R.clear()
  M.close()
end

function R.refresh()
  scans = {}
  M.close()
end

local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

command("MathRender", function()
  vim.b.math_render_disabled = nil
  config.enabled = true
  if not provider() then
    notify_once("no image renderer: enable kitty-render.lua", vim.log.levels.WARN)
  end
  M.show()
end, "Show the equation under the cursor")

command("MathClear", R.clear, "Close the math popup")

command("MathToggle", function()
  config.enabled = not config.enabled
  R.refresh()
  notify("math popups " .. (config.enabled and "on" or "off"))
end, "Toggle math popups everywhere")

command("MathBufferToggle", function()
  local buf = api.nvim_get_current_buf()
  vim.b[buf].math_render_disabled = not vim.b[buf].math_render_disabled or nil
  R.refresh()
end, "Toggle math popups for this buffer")

local function count_of(o)
  return math.max(1, tonumber(o.args) or (o.count > 0 and o.count or 1))
end

command("MathNext", function(o)
  jump(count_of(o), false)
end, "Jump to the next equation", { nargs = "?", count = true })

command("MathPrev", function(o)
  jump(count_of(o), true)
end, "Jump to the previous equation", { nargs = "?", count = true })

api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
  group = group,
  callback = function(ev)
    scans[ev.buf] = nil
  end,
})

api.nvim_create_autocmd("ColorScheme", {
  group = group,
  callback = function()
    vim.schedule(R.refresh)
  end,
})

-- what the hover popup needs from this section
mathr = {
  --- The equation containing (row0, col0), if this buffer renders math.
  target = function(buf, row0, col0)
    if not buffer_enabled(buf) then
      return nil
    end
    local s = scan(buf)
    for _, span in ipairs(s.spans) do
      local after_start = row0 > span.srow or (row0 == span.srow and col0 >= span.scol)
      local before_end = row0 < span.erow or (row0 == span.erow and col0 < span.ecol)
      if after_start and before_end then
        local snippet = s.engine == "typst" and typst_snippet { span } or latex_snippet { span }
        return {
          kind = "math",
          engine = s.engine,
          snippet = snippet,
          span = { row = span.srow, s = span.scol + 1, erow = span.erow, e = span.ecol },
        }
      end
    end
  end,
  compile = compile,
  dpi_for = dpi_for,
  cell_px = cell_px,
  png_size = png_size,
}
end

-- =============================================================================
-- Mermaid: finding fenced blocks and rendering them with mmdr
-- =============================================================================
do
local R = {}
package.loaded["mermaid-render"] = R
_G.mermaid_render = R

local group = api.nvim_create_augroup("MermaidRender", { clear = true })
local failed = {} -- sha -> true (dedupe mmdr failure notifications)
local scan_cache = {} -- bufnr -> { tick, blocks }

-- -----------------------------------------------------------------------------
-- Block detection (Treesitter, regex fallback)
-- -----------------------------------------------------------------------------
local function lang_set()
  local s = {}
  for _, l in ipairs(cfg.mermaid.languages) do
    s[l] = true
  end
  return s
end

local function make_block(bufnr, sr, end_row)
  local lines = api.nvim_buf_get_lines(bufnr, sr, end_row + 1, false)
  local last = lines[#lines] or ""
  local closed = #lines >= 2 and last:match "^%s*[`~][`~][`~]+%s*$" ~= nil
  local body = vim.list_slice(lines, 2, closed and #lines - 1 or #lines)
  local text = table.concat(body, "\n")
  local ok, out = pcall(vim.text.indent, 0, text) -- dedent fences inside lists
  local source = ok and out or text
  return { start_row = sr, end_row = end_row, source = source, sha = vim.fn.sha256(source) }
end

local function detect_ts(bufnr)
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, "markdown")
  if not ok or not parser then
    return nil
  end
  local okp, trees = pcall(function()
    return parser:parse()
  end)
  if not okp or not trees or not trees[1] then
    return nil
  end
  local okq, q = pcall(vim.treesitter.query.parse, "markdown", "(fenced_code_block (info_string (language) @lang)) @block")
  if not okq or not q then
    return nil
  end
  local idx = {}
  for i, name in ipairs(q.captures) do
    idx[name] = i
  end
  local langs, found = lang_set(), {}
  for _, match in q:iter_matches(trees[1]:root(), bufnr, 0, -1, { all = true }) do
    local ln, bn = match[idx.lang], match[idx.block]
    ln, bn = ln and (ln[1] or ln), bn and (bn[1] or bn)
    if ln and bn then
      local lang = vim.treesitter.get_node_text(ln, bufnr)
      if langs[lang] then
        local sr, _, er, ec = bn:range()
        found[#found + 1] = make_block(bufnr, sr, ec == 0 and er - 1 or er)
      end
    end
  end
  return found
end

local function detect_regex(bufnr)
  local langs, found = lang_set(), {}
  local lines = api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local open_row, open_lang
  for i, line in ipairs(lines) do
    if not open_row then
      local info = line:match "^%s*```+%s*([%w_%-]*)%s*$"
      if info then
        open_row, open_lang = i - 1, info
      end
    elseif line:match "^%s*```+%s*$" then
      if langs[open_lang] then
        found[#found + 1] = make_block(bufnr, open_row, i - 1)
      end
      open_row = nil
    end
  end
  if open_row and langs[open_lang] then
    found[#found + 1] = make_block(bufnr, open_row, #lines - 1)
  end
  return found
end

--- Blocks of `bufnr`, cached per changedtick.
local function get_blocks(bufnr)
  local tick = api.nvim_buf_get_changedtick(bufnr)
  local c = scan_cache[bufnr]
  if c and c.tick == tick then
    return c.blocks
  end
  local blocks = detect_ts(bufnr) or detect_regex(bufnr)
  scan_cache[bufnr] = { tick = tick, blocks = blocks }
  return blocks
end

local function block_at(bufnr, row0)
  return vim.iter(get_blocks(bufnr)):find(function(b)
    return row0 >= b.start_row and row0 <= b.end_row
  end)
end

local function normal_mode()
  -- Include normal-mode submodes (for example operator-pending) while
  -- excluding insert, replace, visual, and command-line modes.
  return vim.fn.mode(1):sub(1, 1) == "n"
end


--- Render `block.source` to a cached PNG under `cfg.mermaid.cache_dir` via `mmdr`,
--- invoking `cb(png)` on success. Deduplicates error notifications per sha.
local function render_png(block, my, cb)
  local cache_dir = cfg.mermaid.cache_dir
  vim.fn.mkdir(cache_dir, "p")
  local png = vim.fs.joinpath(cache_dir, block.sha .. ".png")
  if uv.fs_stat(png) then
    return cb(png)
  end

  local cmd = vim.list_extend(vim.deepcopy(cfg.mermaid.renderer_cmd), {
    "-w",
    tostring(cfg.mermaid.png_width),
    "-H",
    tostring(cfg.mermaid.png_height),
    "-o",
    png,
  })
  if cfg.mermaid.node_spacing then
    vim.list_extend(cmd, { "--node-spacing", tostring(cfg.mermaid.node_spacing) })
  end
  if cfg.mermaid.rank_spacing then
    vim.list_extend(cmd, { "--rank-spacing", tostring(cfg.mermaid.rank_spacing) })
  end

  local ok, obj = pcall(
    vim.system,
    cmd,
    { stdin = block.source, text = false },
    vim.schedule_wrap(function(res)
      if my ~= gen then
        return
      end
      job = nil
      if res.code ~= 0 or not uv.fs_stat(png) then
        if not failed[block.sha] then
          failed[block.sha] = true
          local err = res.stderr and vim.trim(res.stderr) or ("exit code " .. tostring(res.code))
          vim.notify("mermaid-render: mmdr failed: " .. err, vim.log.levels.WARN)
        end
        return
      end
      cb(png)
    end)
  )
  if ok then
    job = obj
  end
end

api.nvim_create_user_command("MermaidRender", function()
  M.show()
end, { desc = "Show the mermaid diagram under the cursor now" })
api.nvim_create_user_command("MermaidClear", function()
  M.close()
end, { desc = "Close the mermaid popup" })
api.nvim_create_user_command("MermaidAscii", function()
  cfg.mermaid.force_ascii = not cfg.mermaid.force_ascii
  M.close()
  vim.notify("mermaid-render: forced ASCII " .. (cfg.mermaid.force_ascii and "on" or "off"))
end, { desc = "Toggle forced ASCII rendering" })
api.nvim_create_user_command("MermaidOpen", function()
  local bufnr = api.nvim_get_current_buf()
  local b = block_at(bufnr, api.nvim_win_get_cursor(0)[1] - 1)
  if not b then
    return vim.notify("mermaid-render: no mermaid block under cursor", vim.log.levels.WARN)
  end
  render_png(b, gen, function(png)
    local opener = vim.env.BROWSER or (vim.fn.has "mac" == 1 and "open" or "xdg-open")
    local ok = pcall(vim.system, { opener, png }, { detach = true })
    if not ok then
      pcall(vim.ui.open, png)
    end
  end)
end, { desc = "Open the rendered PNG of the block under cursor" })

api.nvim_create_autocmd("BufUnload", {
  group = group,
  callback = function(ev)
    scan_cache[ev.buf] = nil
  end,
})

-- old setup{} calls keep working: diagram options go under cfg.mermaid
function R.setup(opts)
  local shared, own = {}, {}
  for k, v in pairs(opts or {}) do
    if cfg.mermaid[k] ~= nil or k == "node_spacing" or k == "rank_spacing" then
      own[k] = v
    else
      shared[k] = v
    end
  end
  shared.mermaid = own
  M.setup(shared)
  return R
end

R.close = function()
  M.close()
end

-- plugin/preview.lua: only insert_leave does anything, the rest is handled by image-hover
R.hooks = {
  moved = function() end,
  mouse = function() end,
  close = function() end,
  toggle = function() end,
  insert_leave = function()
    M.hooks.insert_leave()
  end,
}

merm = {
  target = function(buf, row0)
    if not vim.tbl_contains(cfg.mermaid.filetypes, vim.bo[buf].filetype) or not normal_mode() then
      return nil
    end
    local b = block_at(buf, row0)
    if b then
      return { kind = "mermaid", block = b, span = { row = b.start_row, s = 0, erow = b.end_row, e = math.huge } }
    end
  end,
  render = render_png,
}
end

-- -----------------------------------------------------------------------------
-- Backends
-- -----------------------------------------------------------------------------
local function show_ascii(t, anchor, my, max_w, max_h)
  if not have_chafa() then
    vim.notify_once("image-hover: no kitty graphics support and `chafa` not found; " .. "image popups are disabled.", vim.log.levels.WARN)
    return
  end
  local w, h = max_w or cfg.max_width, max_h or cfg.max_height
  local key = table.concat({ t.path, t.mtime, w .. "x" .. h, cfg.chafa_colors, cfg.chafa_symbols, vim.inspect(cfg.chafa_extra_args) }, "|")

  local function render(raw)
    local width, height = ui.render_ascii(raw, cfg.chafa_colors)
    if not width then
      return
    end
    popup.win = ui.open_float(width, height, anchor)
  end

  if mem[key] then
    return render(mem[key])
  end
  local cmd = vim.list_extend(vim.deepcopy(chafa_base()), {
    "--format",
    "symbols",
    "--colors",
    cfg.chafa_colors,
    "--symbols",
    cfg.chafa_symbols,
    "--size",
    w .. "x" .. h,
    "--animate",
    "off",
  })
  vim.list_extend(cmd, cfg.chafa_extra_args)
  cmd[#cmd + 1] = t.path
  local ok, obj = pcall(
    vim.system,
    cmd,
    { text = true },
    vim.schedule_wrap(function(res)
      if my ~= gen then
        return
      end
      job = nil
      if res.code ~= 0 or not res.stdout or res.stdout == "" then
        return
      end
      if vim.tbl_count(mem) > 20 then
        mem = {}
      end
      mem[key] = res.stdout
      render(res.stdout)
    end)
  )
  if ok then
    job = obj
  end
end

local function ensure_png(t, cb)
  if t.kind == "png" then
    return cb(t.path)
  end
  if not cfg.convert then
    return cb(nil)
  end
  local dir = vim.fs.joinpath(cfg.cache_dir, "converted")
  local out = vim.fs.joinpath(dir, vim.fn.sha256(t.path .. t.mtime) .. ".png")
  if uv.fs_stat(out) then
    return cb(out)
  end
  local tmp = out .. ".part.png"
  local cmd
  if t.kind == "svg" and vim.fn.exepath "rsvg-convert" ~= "" then
    cmd = { "rsvg-convert", "-o", tmp, t.path }
  else
    for _, bin in ipairs { "magick", "convert" } do
      if vim.fn.exepath(bin) ~= "" then
        cmd = { bin, t.path .. "[0]", tmp }
        break
      end
    end
    if not cmd and vim.fn.exepath "ffmpeg" ~= "" then
      cmd = { "ffmpeg", "-v", "error", "-y", "-i", t.path, "-frames:v", "1", tmp }
    end
  end
  if not cmd then
    return cb(nil)
  end
  vim.fn.mkdir(dir, "p")
  local my = gen
  local ok, obj = pcall(
    vim.system,
    cmd,
    { text = true },
    vim.schedule_wrap(function(res)
      if my ~= gen then
        return
      end
      job = nil
      if res.code == 0 and uv.fs_stat(tmp) then
        pcall(uv.fs_rename, tmp, out)
        return cb(out)
      end
      cb(nil)
    end)
  )
  if ok then
    job = obj
  else
    cb(nil)
  end
end

-- Draw `png` in a float of at most wc x hc cells; `fallback` runs if placing fails.
local function place_png(png, wc, hc, anchor, my, title, fallback)
    local padc, padr = cfg.pad_cols, cfg.pad_rows
    ui.set_content(vim.fn["repeat"]({ "" }, hc + padr))
    local win, w, fh = ui.open_float(wc + padc, hc + padr, anchor, cfg.image_border or nil)
    popup.win = win
    if title and cfg.border ~= "none" then
      pcall(api.nvim_win_set_config, win, { title = title, title_pos = "center" })
    end
    pcall(vim.cmd, "redraw")
    local off = cfg.offset or (cfg.border ~= "none" and { 1, 1 } or { 0, 0 })
    vim.defer_fn(function()
      if my ~= gen or not api.nvim_win_is_valid(win) then
        return
      end
      local handle = P("place", {
        bufnr = api.nvim_get_current_buf(),
        winid = win,
        row = off[1],
        col = off[2],
        path = png,
        id = "image-hover",
        width_cells = w,
        height_cells = fh,
        float = true,
      })
      if not handle then
        pcall(api.nvim_win_close, win, true)
        popup.win = nil
        return fallback and fallback()
      end
      popup.handle = handle
    end, 20)
end


local function max_size(anchor, max_w, max_h)
  local below, above = ui.room(anchor)
  return math.min(max_w, vim.o.columns - 4), math.max(1, math.min(max_h, math.max(below, above)))
end

local function show_png(png, t, anchor, my, max_w, max_h, title)
  local wc, hc = max_size(anchor, max_w, max_h)
  local p = provider()
  if p and p.measure then
    local a, b = p.measure(png, wc, hc)
    if a then
      wc, hc = a, b
    end
  end
  place_png(png, wc, math.max(1, hc), anchor, my, title, function()
    show_ascii({ path = png, mtime = t.mtime }, anchor, my, max_w, max_h)
  end)
end

local function show_image(t, anchor, my)
  if not image_ok() then
    return show_ascii(t, anchor, my)
  end
  ensure_png(t, function(png)
    if my ~= gen then
      return
    end
    if not png then
      return show_ascii(t, anchor, my)
    end
    show_png(png, t, anchor, my, cfg.max_width, cfg.max_height)
  end)
end

local function show_pdf(t, anchor, my)
  pdf.info(t.path, function(info)
    if my ~= gen then
      return
    end
    local page = math.max(1, math.min(t.page or 1, info.pages))
    pdf.render(t.path, page, function(png, err)
      if my ~= gen then
        return
      end
      if not png then
        return vim.notify_once("image-hover: cannot render PDF: " .. (err or "unknown error"), vim.log.levels.WARN)
      end
      if not image_ok() then
        return show_ascii({ path = png, mtime = t.mtime }, anchor, my)
      end
      local title = (" %s  %d/%d "):format(fn.fnamemodify(t.path, ":t"), page, info.pages)
      show_png(png, t, anchor, my, cfg.pdf_max_width, cfg.pdf_max_height, title)
    end)
  end)
end

-- Math keeps its natural text size (never scaled up), shrinking only to fit.
local function show_math(t, anchor, my)
  local p = provider()
  if not p then
    return
  end
  mathr.compile(t.engine, t.snippet, mathr.dpi_for(p), function(png, err)
    if my ~= gen then
      return
    end
    if not png then
      return vim.notify("math-render: " .. (err or "compilation failed"), vim.log.levels.WARN)
    end
    local iw, ih = mathr.png_size(png)
    if not iw then
      return
    end
    local cw, ch = mathr.cell_px(p)
    local mw, mh = max_size(anchor, cfg.math_max_width, cfg.max_height)
    local scale = math.min(1, mw * cw / iw, mh * ch / ih)
    local wc = math.max(1, math.ceil(iw * scale / cw - 1e-6))
    local hc = math.max(1, math.ceil(ih * scale / ch - 1e-6))
    place_png(png, wc, hc, anchor, my)
  end)
end

local function show_mermaid(t, anchor, my)
  local m = cfg.mermaid
  if fn.exepath(m.renderer_cmd[1]) == "" then
    return vim.notify_once("mermaid-render: `mmdr` not found on $PATH.", vim.log.levels.WARN)
  end
  merm.render(t.block, my, function(png)
    if my ~= gen then
      return
    end
    local file = { path = png, mtime = uv.fs_stat(png).mtime.sec }
    if m.force_ascii or not image_ok() then
      return show_ascii(file, anchor, my, m.max_width, m.max_height)
    end
    show_png(png, file, anchor, my, m.max_width, m.max_height)
  end)
end

-- -----------------------------------------------------------------------------
-- Evaluation + triggers
-- -----------------------------------------------------------------------------
local function eligible(bufnr)
  return cfg.enabled
    and api.nvim_buf_is_valid(bufnr)
    and (vim.tbl_contains(cfg.buftypes, vim.bo[bufnr].buftype) or vim.bo[bufnr].filetype == "pdf")
    and not vim.tbl_contains(cfg.exclude_filetypes, vim.bo[bufnr].filetype)
end

local function in_span(span, row0, col1)
  if not span then
    return false
  end
  local erow = span.erow or span.row
  if row0 < span.row or row0 > erow then
    return false
  end
  return (row0 > span.row or col1 >= span.s) and (row0 < erow or col1 <= span.e)
end

local cursor_ctx

local function evaluate(ctx)
  if not cfg.enabled or not api.nvim_buf_is_valid(ctx.bufnr) or pdf.viewer_open() then
    return M.close()
  end
  -- inside a mermaid block the diagram wins; elsewhere a path wins over math
  local t = merm.target(ctx.bufnr, ctx.row0)
  if not t and eligible(ctx.bufnr) then
    t = find_target(ctx.bufnr, ctx.row0, ctx.col0) or mathr.target(ctx.bufnr, ctx.row0, ctx.col0)
  end
  if not t then
    return M.close()
  end
  local key = t.kind == "mermaid" and ("mermaid|" .. t.block.sha) or t.kind == "math" and (t.engine .. "|" .. t.snippet) or (t.path .. "|" .. t.mtime .. "|" .. (t.page or 1))
  if popup.key == key and popup.win and api.nvim_win_is_valid(popup.win) then
    popup.span = t.span
    return
  end
  M.close()
  popup.key, popup.span, popup.source = key, t.span, ctx.source
  local show = t.kind == "mermaid" and show_mermaid or t.kind == "math" and show_math or t.kind == "pdf" and show_pdf or show_image
  show(t, ctx.anchor, gen)
end

function M.show()
  evaluate(cursor_ctx())
end

function cursor_ctx()
  local pos = api.nvim_win_get_cursor(0)
  return { bufnr = api.nvim_get_current_buf(), row0 = pos[1] - 1, col0 = pos[2], anchor = "cursor", source = "cursor" }
end

local triggers = media_popup.new_triggers {
  config = function()
    return cfg
  end,
  popup = popup,
  close = M.close,
  evaluate = evaluate,
  cursor_context = cursor_ctx,
  cursor_inside = function(span, pos)
    return in_span(span, pos[1] - 1, pos[2] + 1)
  end,
  mouse_inside = function(span, mouse)
    return in_span(span, mouse.line - 1, mouse.column)
  end,
  mouse_context = function(mouse, bufnr)
    return {
      bufnr = bufnr,
      row0 = mouse.line - 1,
      col0 = math.max(0, mouse.column - 1),
      anchor = "mouse",
      source = "mouse",
    }
  end,
  normal_mode = function()
    return vim.fn.mode() == "n"
  end,
}
local on_cursor_moved = triggers.on_cursor_moved
local on_mouse_moved = triggers.on_mouse_moved

-- Setup / commands
-- -----------------------------------------------------------------------------
local function set_highlights()
  api.nvim_set_hl(0, cfg.highlights.popup, { default = true, link = "NormalFloat" })
  api.nvim_set_hl(0, cfg.highlights.border, { default = true, link = "FloatBorder" })
  ui.reset_highlights()
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend("force", cfg, opts or {})
  M._setup_done = true
  set_highlights()
  api.nvim_clear_autocmds { group = aug }

  -- Refresh highlight links after a colorscheme change. Scheduled so
  -- theme.lua's own ColorScheme handler (which republishes
  -- _G.__colorscheme_palette and runs ":hi clear") completes first.
  -- Also re-stamps winhighlight on an open popup so the new NormalFloat /
  -- FloatBorder definitions take effect immediately.
  api.nvim_create_autocmd("ColorScheme", {
    group = aug,
    callback = function()
      vim.schedule(function()
        set_highlights()
        if popup.win and api.nvim_win_is_valid(popup.win) then
          vim.wo[popup.win].winhighlight = "Normal:" .. cfg.highlights.popup .. ",FloatBorder:" .. cfg.highlights.border
        end
      end)
    end,
  })
  api.nvim_create_autocmd("VimLeavePre", {
    group = aug,
    callback = function()
      M.close()
      triggers.close_timer()
    end,
  })

  return M
end

api.nvim_create_user_command("ImageHover", function()
  evaluate(cursor_ctx())
end, { desc = "Show the image, PDF, equation or diagram under the cursor" })

api.nvim_create_user_command("ImageHoverClose", function()
  M.close()
end, { desc = "Close the image hover popup" })

api.nvim_create_user_command("ImageHoverWipe", function()
  M.close()
  P "clear_all"
  vim.cmd "redraw!"
end, { desc = "Delete every kitty image still on screen" })

-- Triggers are wired up by plugin/preview.lua.
M.hooks = {
  moved = on_cursor_moved,
  mouse = on_mouse_moved,
  close = function()
    M.close()
  end,
  -- back in normal mode: show the popup again after the delay
  insert_leave = function()
    if cfg.trigger ~= "mouse" then
      triggers.schedule(function()
        evaluate(cursor_ctx())
      end, cfg.delay_ms)
    end
  end,
  toggle = function(enabled)
    cfg.enabled = enabled
  end,
}

set_highlights()
api.nvim_create_autocmd("VimEnter", {
  group = aug,
  once = true,
  callback = function()
    if not M._setup_done then
      M.setup {}
    end
  end,
})

return M
