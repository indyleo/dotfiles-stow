-- pdf-preview.lua
-- PDFs as an image-preview target: a floating page viewer for PDF files, drawn
-- through kitty-render.lua / sixel-render.lua (chafa symbols as a last resort).
-- Works on a path under the cursor (file.pdf, file.pdf:3, file.pdf#page=3), on
-- the current buffer, or on an explicit argument; resting the cursor on a PDF
-- path shows page 1 like image-hover does for images, and `:edit file.pdf`
-- opens the viewer instead of binary garbage.
-- Keymaps live in lua/keymaps.lua (the viewer ones in a FileType autocmd).
if vim.g.loaded_pdf_preview_plugin then
  return
end
vim.g.loaded_pdf_preview_plugin = true

local api, fn, uv = vim.api, vim.fn, vim.uv

-- ========================
-- Configuration
-- ========================
local config = {
  dpi = 110, -- render resolution; the renderer scales the page to the popup
  max_width = 100, -- popup limits, in cells
  max_height = 40,
  zindex = 40, -- below the floating terminal and the media popups
  hover = true, -- rest the cursor on a PDF path to see page 1
  hover_delay_ms = 400,
  open_pdf_buffers = true, -- `:edit file.pdf` opens the viewer
  cache_dir = fn.stdpath "cache" .. "/pdf-preview",
  timeout_ms = 30000,
  ascii_fallback = true, -- chafa symbols when no image renderer is available
}

-- ========================
-- State
-- ========================
local M = { config = config }
package.loaded["pdf-preview"] = M

local group = api.nvim_create_augroup("PdfPreviewCustom", { clear = true })

local viewer -- { win, buf, path, page, pages, handle, hover, token }
local info_cache = {} -- [path .. mtime] = { pages, title }
local hover_timer
local hover_key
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
  if v.focusable then
    cfg.footer = " n next  p prev  gg first  G last  o external  q close "
    cfg.footer_pos = "center"
  end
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
      notify_once("no image renderer (kitty-render / sixel-render) and no chafa for a text fallback", vim.log.levels.WARN)
      set_lines(v, { " no image renderer available" })
    end
  end)
end

local function open_viewer(path, page, hover)
  close_viewer()
  pdf_info(path, function(info)
    local v = { path = path, pages = info.pages, page = math.max(1, math.min(page or 1, info.pages)), hover = hover, focusable = not hover }
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile, vim.bo[buf].modifiable = "nofile", "wipe", false, false
    v.buf = buf
    local mw, mh = max_cells()
    v.win = api.nvim_open_win(buf, not hover, {
      relative = "editor",
      width = math.min(mw, 40),
      height = math.min(mh, 3),
      row = 2,
      col = 2,
      border = "rounded",
      style = "minimal",
      zindex = config.zindex,
      focusable = not hover,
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
--- Show `path` (page `page`) in the popup. `hover = true` makes it a passive popup.
function M.open(path, page, hover)
  if not is_pdf_file(path) then
    return notify("not a PDF file: " .. tostring(path), vim.log.levels.WARN)
  end
  open_viewer(path, page, hover)
end

function M.close()
  close_viewer()
end

function M.is_open()
  return viewer ~= nil and valid_win(viewer.win)
end

function M.state()
  return viewer and { path = viewer.path, page = viewer.page, pages = viewer.pages, win = viewer.win, buf = viewer.buf } or nil
end

--- Go to an absolute page (clamped).
function M.goto_page(page)
  if not viewer then
    return notify "no PDF open (:PdfPreview)"
  end
  local target = math.max(1, math.min(page, viewer.pages))
  if target ~= viewer.page then
    viewer.page = target
    show_page(viewer)
  end
end

function M.step(delta)
  if not viewer then
    return notify "no PDF open (:PdfPreview)"
  end
  M.goto_page(viewer.page + delta)
end

function M.refresh()
  if viewer then
    show_page(viewer)
  end
end

function M.open_external()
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
      return M.open(path, page)
    end
    if o.args ~= "" then
      return notify("not a PDF file: " .. o.args, vim.log.levels.WARN)
    end
    vim.ui.input({ prompt = "PDF file: ", completion = "file" }, function(input)
      if input and input ~= "" then
        local p, pg = find_target(input)
        if p then
          M.open(p, pg)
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
  M.step(count_of(o))
end, "Next PDF page", { nargs = "?", count = true })
command("PdfPrev", function(o)
  M.step(-count_of(o))
end, "Previous PDF page", { nargs = "?", count = true })
command("PdfFirst", function()
  M.goto_page(1)
end, "First PDF page")
command("PdfLast", function()
  if viewer then
    M.goto_page(viewer.pages)
  end
end, "Last PDF page")
command("PdfPage", function(o)
  local n = tonumber(o.args)
  if not n then
    return notify "usage: :PdfPage {number}"
  end
  M.goto_page(n)
end, "Go to PDF page {n}", { nargs = 1 })
command("PdfRefresh", M.refresh, "Re-render the current PDF page")
command("PdfExternal", M.open_external, "Open the PDF in the system viewer")

-- ========================
-- Autocommands
-- ========================
-- Hover: a PDF path under a resting cursor shows page 1 in a passive popup.
local function stop_hover()
  if viewer and viewer.hover then
    close_viewer()
  end
  hover_key = nil
end

api.nvim_create_autocmd("CursorMoved", {
  group = group,
  callback = function()
    if not config.hover then
      return
    end
    if viewer and not viewer.hover then
      return
    end
    local buf = api.nvim_get_current_buf()
    if vim.bo[buf].buftype ~= "" and vim.bo[buf].filetype ~= "pdf" then
      return stop_hover()
    end
    hover_timer = hover_timer or uv.new_timer()
    hover_timer:stop()
    local token = pdf_in_line(api.nvim_get_current_line(), api.nvim_win_get_cursor(0)[2])
    if not token then
      return stop_hover()
    end
    hover_timer:start(
      config.hover_delay_ms,
      0,
      vim.schedule_wrap(function()
        if api.nvim_get_current_buf() ~= buf or (viewer and not viewer.hover) then
          return
        end
        local now = pdf_in_line(api.nvim_get_current_line(), api.nvim_win_get_cursor(0)[2])
        if now ~= token or hover_key == token then
          return
        end
        local path, page = find_target(token)
        if path then
          hover_key = token
          M.open(path, page, true)
        end
      end)
    )
  end,
})

api.nvim_create_autocmd({ "InsertEnter", "BufLeave", "WinLeave" }, {
  group = group,
  callback = function()
    if viewer and viewer.hover then
      stop_hover()
    end
  end,
})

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
      vim.schedule(M.refresh)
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
            M.open(path, vim.b[buf].pdf_preview_page)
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
