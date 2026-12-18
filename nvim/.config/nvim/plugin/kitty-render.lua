-- =============================================================================
-- kitty-render.lua  --  kitty graphics protocol provider for Neovim
--
-- Target:    Neovim >= 0.12.6
-- Location:  ~/.config/nvim/plugin/kitty-render.lua
-- Exposes:   _G.kitty_render  (mirrored to package.loaded["kitty-render"])
--            supports / place / clear / clear_all / refresh / setup / measure
--
-- Known-good kitty-graphics terminals: kitty, WezTerm, Ghostty, Konsole >= 22.04,
--   iTerm2 >= 3.5 (beta), foot (no - sixel only), alacritty (no - neither).
--
-- Protocol notes:
--   * APC sequences: \x1b_G<control>;<payload>\x1b\\
--   * PNG direct (f=100) - no external encoder needed for PNG input
--   * Transmit+display at cursor: a=T
--   * Delete image by id: a=d,d=i,i=<id>
--   * Payload is base64; chunked at <= 4000 chars per APC sequence
--   * q=2 suppresses all terminal responses (important: responses would be
--     read as keyboard input by Neovim)
--
-- WezTerm: fully supports a=t / a=T / a=p / a=d, chunking, PNG (f=100).
-- Use `vim.g.kitty_render_force = true` or setup{ force = true } to override
-- terminal detection.
-- =============================================================================

if vim.fn.has "nvim-0.12.6" ~= 1 then
  vim.notify("kitty-render requires Neovim >= 0.12.6", vim.log.levels.ERROR)
  return
end

if _G.kitty_render and _G.kitty_render._loaded then
  return
end

local api = vim.api
local uv = vim.uv

local M = { _loaded = true }
package.loaded["kitty-render"] = M
_G.kitty_render = M

local ns = api.nvim_create_namespace "kitty-render"
local aug = api.nvim_create_augroup("KittyRender", { clear = true })

-- Escape sequences
local APC = "\x1b_G"
local ST = "\x1b\\"
local SAVE_CUR = "\x1b7"
local REST_CUR = "\x1b8"

-- -----------------------------------------------------------------------------
-- Config
-- -----------------------------------------------------------------------------
local defaults = {
  max_width_cells = nil,
  max_height_cells = nil,
  debounce_ms = 50,
  notify = vim.notify,
  cell_px = nil,
  force = false,
  -- false (default): the terminal scales the image over exactly the wc x hc cell
  --   box (c=/r=), so box and image always match even if the detected cell size
  --   is slightly off. Costs at most a fraction of a cell of stretch.
  -- true: show the pixel-exact resized PNG at native size (no stretch, identical
  --   to sixel) -- only correct when the detected cell px are accurate; otherwise
  --   the box can end up one row taller/wider than the image.
  native = false,
  cache_dir = vim.fs.joinpath(vim.fn.stdpath "cache", "kitty-render"),
}
local cfg = vim.deepcopy(defaults)

-- -----------------------------------------------------------------------------
-- State
-- -----------------------------------------------------------------------------
local placements = {} -- id -> placement record
local supported = nil
local debounce_timer = nil
local cell_cache
local id_counter = 100000 -- start high; avoid colliding with other programs

-- -----------------------------------------------------------------------------
-- Base64 (pure Lua, LuaJIT-friendly: math.floor instead of bitops)
-- -----------------------------------------------------------------------------
local B64_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_BYTES = {}
for i = 1, 64 do
  B64_BYTES[i] = B64_ALPHABET:byte(i)
end

local function b64_encode(s)
  local out = {}
  local len = #s
  local i = 1
  local idx = 0
  while i + 2 <= len do
    local a, b, c = s:byte(i, i + 2)
    local v = a * 65536 + b * 256 + c
    idx = idx + 1
    out[idx] = string.char(
      B64_BYTES[math.floor(v / 262144) % 64 + 1],
      B64_BYTES[math.floor(v / 4096) % 64 + 1],
      B64_BYTES[math.floor(v / 64) % 64 + 1],
      B64_BYTES[v % 64 + 1]
    )
    i = i + 3
  end
  -- remainder
  if i <= len then
    local a = s:byte(i)
    local b = s:byte(i + 1)
    if b then
      local v = a * 65536 + b * 256
      idx = idx + 1
      out[idx] = string.char(
        B64_BYTES[math.floor(v / 262144) % 64 + 1],
        B64_BYTES[math.floor(v / 4096) % 64 + 1],
        B64_BYTES[math.floor(v / 64) % 64 + 1],
        61 -- '='
      )
    else
      local v = a * 65536
      idx = idx + 1
      out[idx] = string.char(B64_BYTES[math.floor(v / 262144) % 64 + 1], B64_BYTES[math.floor(v / 4096) % 64 + 1], 61, 61)
    end
  end
  return table.concat(out)
end

-- -----------------------------------------------------------------------------
-- Terminal writer (same approach as sixel-render: stderr channel)
-- -----------------------------------------------------------------------------
function M._write(bytes)
  if not bytes or bytes == "" then
    return
  end
  local ok = pcall(api.nvim_chan_send, vim.v.stderr, bytes)
  if not ok then
    pcall(function()
      io.stdout:write(bytes)
      io.stdout:flush()
    end)
  end
end

-- -----------------------------------------------------------------------------
-- File helpers
-- -----------------------------------------------------------------------------
local function read_file(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local data = f:read "*a"
  f:close()
  return data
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
  local function be32(i)
    local a, b, c, d = head:byte(i, i + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  return be32(17), be32(21)
end

--- Return a PNG at exactly (wpx, hpx). cb(path, exact): `exact` is true when the
--- file really is wpx x hpx (so it can be shown at native size, pixel-for-pixel
--- like the sixel path). If no converter is available (or it fails) the original
--- is returned with exact=false and the terminal is asked to scale it into the
--- cell box instead (c=/r=).
local function ensure_sized(src, wpx, hpx, cb)
  local iw, ih = png_size(src)
  if not iw then
    return cb(nil)
  end
  if iw == wpx and ih == hpx then
    return cb(src, true)
  end

  local st = uv.fs_stat(src)
  local key = vim.fn.sha256(src .. (st and st.mtime.sec or 0) .. ":" .. wpx .. "x" .. hpx)
  local out = vim.fs.joinpath(cfg.cache_dir, key .. ".png")
  if uv.fs_stat(out) then
    return cb(out, true)
  end

  local bin
  for _, b in ipairs { "magick", "convert", "ffmpeg" } do
    if vim.fn.exepath(b) ~= "" then
      bin = b
      break
    end
  end
  if not bin then
    return cb(src, false)
  end -- no converter: let the terminal scale into the cell box

  vim.fn.mkdir(cfg.cache_dir, "p")
  local tmp = out .. ".part.png"
  local cmd
  if bin == "ffmpeg" then
    cmd = { "ffmpeg", "-v", "error", "-y", "-i", src, "-vf", string.format("scale=%d:%d", wpx, hpx), "-frames:v", "1", tmp }
  else
    cmd = { bin, src, "-resize", string.format("%dx%d!", wpx, hpx), tmp }
  end

  local ok = pcall(
    vim.system,
    cmd,
    { text = true },
    vim.schedule_wrap(function(res)
      if res.code == 0 and uv.fs_stat(tmp) then
        pcall(uv.fs_rename, tmp, out)
        return cb(out, true)
      end
      pcall(uv.fs_unlink, tmp)
      cb(src, false) -- fall back to the original
    end)
  )
  if not ok then
    cb(src, false)
  end
end

-- -----------------------------------------------------------------------------
-- Cell size in pixels (same detection as sixel-render)
-- -----------------------------------------------------------------------------
local function detect_cell_px()
  local ok, ffi = pcall(require, "ffi")
  if not ok then
    return nil
  end
  pcall(
    ffi.cdef,
    [[
    typedef struct { unsigned short row, col, xpixel, ypixel; } kr_winsize;
    int ioctl(int fd, unsigned long req, ...);
  ]]
  )
  local ok2, res = pcall(function()
    local sys = uv.os_uname().sysname
    local req = (sys == "Darwin" or sys:find "BSD") and 0x40087468 or 0x5413
    local ws = ffi.new "kr_winsize"
    for _, fd in ipairs { 1, 2, 0 } do
      if ffi.C.ioctl(fd, req, ws) == 0 and ws.xpixel > 0 and ws.ypixel > 0 and ws.col > 0 and ws.row > 0 then
        return { ws.xpixel / ws.col, ws.ypixel / ws.row }
      end
    end
  end)
  return ok2 and res or nil
end

local function cell_px()
  if cfg.cell_px then
    return cfg.cell_px
  end
  local shared = rawget(vim.g, "__media_cell_px")
  if shared then
    return shared
  end
  if not cell_cache then
    cell_cache = detect_cell_px() or { 10, 20 }
  end
  return cell_cache
end
M.cell_px = cell_px

--- Ask the terminal for its real cell pixel size (CSI 16 t -> "\e[6;H;Wt").
--- Also accepts the text-area reply (CSI 14 t -> "\e[4;H;Wt") and divides by
--- the grid. Falls back to ioctl / {10,20} if the terminal never answers.
local function query_cell_px()
  if cfg.cell_px or M._probing_cell then
    return
  end
  M._probing_cell = true
  api.nvim_create_autocmd("TermResponse", {
    group = aug,
    callback = function(ev)
      local seq = (ev.data and ev.data.sequence) or vim.v.termresponse or ""
      local ch, cw = seq:match "^\x1b%[6;(%d+);(%d+)t$" -- CSI 16 t: cell px
      if not ch then
        local h, w = seq:match "^\x1b%[4;(%d+);(%d+)t$" -- CSI 14 t: text-area px
        if h and tonumber(vim.o.lines) > 0 and tonumber(vim.o.columns) > 0 then
          ch = tonumber(h) / vim.o.lines
          cw = tonumber(w) / vim.o.columns
        end
      end
      if not ch then
        return
      end
      local cw_n, ch_n = tonumber(cw), tonumber(ch)
      if cw_n and ch_n and cw_n > 0 and ch_n > 0 then
        cfg.cell_px = { cw_n, ch_n }
        vim.g.__media_cell_px = cfg.cell_px -- publish to the other module
        cell_cache = nil
        vim.schedule(function()
          M.refresh(nil)
        end)
        return true
      end
      return true
    end,
  })
  M._write "\x1b[16t"
  -- give up silently after 300 ms if the terminal ignored the query
  vim.defer_fn(function()
    M._probing_cell = false
  end, 300)
end

-- -----------------------------------------------------------------------------
-- Fit: same maths as sixel-render EXCEPT the 6px band snap. That snap only
-- exists because sixel paints in 6px bands; applied here it shrank the image
-- (and, via the aspect ratio, its width) whenever the cell height was not a
-- multiple of 6 -- e.g. 19px cells in WezTerm -- leaving the image smaller than
-- the float. Kitty has no such constraint.
-- -----------------------------------------------------------------------------
local function fit(opts, iw, ih)
  local cpx = cell_px()
  local cw, ch = cpx[1], cpx[2]
  local maxw = math.min(opts.width_cells or math.huge, cfg.max_width_cells or math.huge)
  local maxh = math.min(opts.height_cells or math.huge, cfg.max_height_cells or math.huge)
  local wpx, hpx
  if not iw or not ih then
    wpx = (maxw == math.huge and 80 or maxw) * cw
    hpx = (maxh == math.huge and 25 or maxh) * ch
  else
    if maxw == math.huge and maxh == math.huge then
      maxw = 80
    end
    if maxw ~= math.huge then
      wpx = maxw * cw
      hpx = wpx * ih / iw
      if maxh ~= math.huge and hpx > maxh * ch then
        hpx = maxh * ch
        wpx = hpx * iw / ih
      end
    else
      hpx = maxh * ch
      wpx = hpx * iw / ih
    end
  end
  wpx, hpx = math.max(1, math.floor(wpx)), math.max(1, math.floor(hpx))
  -- epsilon: float cell sizes (ioctl px / cols) must not push an exact fit up a cell
  return wpx, hpx, math.max(1, math.ceil(wpx / cw - 1e-6)), math.max(1, math.ceil(hpx / ch - 1e-6))
end

-- -----------------------------------------------------------------------------
-- Terminal detection
-- -----------------------------------------------------------------------------
local function term_looks_kitty()
  if cfg.force or vim.g.kitty_render_force then
    return true
  end
  local term = (vim.env.TERM or ""):lower()
  local prog = (vim.env.TERM_PROGRAM or ""):lower()
  if vim.env.KITTY_WINDOW_ID or term:find("kitty", 1, true) then
    return true
  end
  if prog:find("wezterm", 1, true) then
    return true
  end
  if vim.env.GHOSTTY_RESOURCES_DIR or prog:find("ghostty", 1, true) then
    return true
  end
  if vim.env.KONSOLE_VERSION then
    local v = tonumber(vim.env.KONSOLE_VERSION)
    if v and v >= 220400 then
      return true
    end
  end
  if prog:find("iterm", 1, true) then
    return true
  end
  return false
end

function M.supports()
  if supported == nil then
    supported = term_looks_kitty()
  end
  return supported
end

-- -----------------------------------------------------------------------------
-- Emit helpers
-- -----------------------------------------------------------------------------
local function redraw(bufnr)
  vim.schedule(function()
    if bufnr ~= 0 and not api.nvim_buf_is_valid(bufnr) then
      return
    end
    pcall(api.nvim__redraw, { buf = bufnr, valid = false, flush = true })
  end)
end

--- Build the chunked APC transmit+display sequence for a base64 PNG.
--- native=true: no c=/r= -> displayed at its own pixel size (PNG was resized to
--- the fitted size), identical to what the sixel path draws. Otherwise the
--- terminal stretches it over wc x hc cells.
local function build_transmit(b64, image_id, wc, hc, native)
  local CHUNK = 4000
  local chunks = {}
  for i = 1, #b64, CHUNK do
    chunks[#chunks + 1] = b64:sub(i, i + CHUNK - 1)
  end

  local seqs = {}
  for i, chunk in ipairs(chunks) do
    local m = i < #chunks and 1 or 0
    if i == 1 then
      local ctl
      if native then
        ctl = string.format("a=T,f=100,q=2,C=1,i=%d,m=%d;", image_id, m)
      else
        ctl = string.format("a=T,f=100,q=2,C=1,c=%d,r=%d,i=%d,m=%d;", wc, hc, image_id, m)
      end
      seqs[#seqs + 1] = APC .. ctl .. chunk .. ST
    else
      seqs[#seqs + 1] = APC .. string.format("m=%d;", m) .. chunk .. ST
    end
  end
  return table.concat(seqs)
end

local function delete_image(image_id)
  M._write(APC .. string.format("a=d,d=i,i=%d", image_id) .. ST)
end

-- -----------------------------------------------------------------------------
-- Position computation (same semantics as sixel-render)
-- -----------------------------------------------------------------------------
local function target_pos(p)
  local win = p.winid
  if not api.nvim_win_is_valid(win) then
    return nil
  end
  if p.float then
    local pos = api.nvim_win_get_position(win)
    return pos[1] + p.row + 1, pos[2] + p.col + 1
  end
  if api.nvim_win_get_buf(win) ~= p.bufnr then
    return nil
  end
  local marks = api.nvim_buf_get_extmarks(p.bufnr, ns, p.ext, p.ext, { details = true })
  if not marks[1] then
    return nil
  end
  local lnum = marks[1][2] + 1
  local sp = vim.fn.screenpos(win, lnum, 1)
  if sp.row == 0 then
    return nil
  end
  local info = vim.fn.getwininfo(win)[1]
  local rows = 1
  if vim.wo[win].wrap then
    local line = api.nvim_buf_get_lines(p.bufnr, lnum - 1, lnum, false)[1] or ""
    local w = info.width - info.textoff
    if w > 0 then
      rows = math.max(1, math.ceil(vim.fn.strdisplaywidth(line) / w))
    end
  end
  local top = sp.row + rows
  local bottom = info.winrow + info.height - 1
  if top + p.hc - 1 > bottom then
    return nil
  end
  return top, sp.col + p.col
end

--- Emit one placement: move cursor, transmit+display, restore cursor.
--- Skips re-transmit when position is unchanged (kitty images persist across
--- text redraws; the settle mechanism is unnecessary here).
local function emit(p)
  if not p.b64 then
    return
  end
  local r, c = target_pos(p)
  if p.shown and r and p.shown.r == r and p.shown.c == c then
    return
  end
  if p.shown then
    delete_image(p.image_id)
    p.shown = nil
  end
  if not r then
    return
  end
  local seq = SAVE_CUR .. string.format("\x1b[%d;%dH", r, c) .. build_transmit(p.b64, p.image_id, p.wc, p.hc, p.native) .. REST_CUR
  M._write(seq)
  p.shown = { r = r, c = c }
  redraw(p.bufnr)
end

-- -----------------------------------------------------------------------------
-- Public API
-- -----------------------------------------------------------------------------
local function resolve_buf(bufnr)
  if bufnr == nil or bufnr == 0 then
    return api.nvim_get_current_buf()
  end
  return bufnr
end

function M.place(opts)
  if not M.supports() then
    vim.notify_once("kitty-render: kitty graphics protocol unavailable (terminal not recognised).", vim.log.levels.WARN)
    return nil
  end
  if type(opts) ~= "table" or type(opts.path) ~= "string" or type(opts.id) ~= "string" then
    return nil
  end
  if not uv.fs_stat(opts.path) then
    return nil
  end

  local bufnr = resolve_buf(opts.bufnr)
  local winid = (not opts.winid or opts.winid == 0) and api.nvim_get_current_win() or opts.winid
  if not api.nvim_buf_is_valid(bufnr) or not api.nvim_win_is_valid(winid) then
    return nil
  end

  if placements[opts.id] then
    M.clear(placements[opts.id].handle)
  end

  local iw, ih = png_size(opts.path)
  if not iw then
    -- kitty path requires PNG (f=100). Callers should convert first.
    return nil
  end
  local wpx, hpx, wc, hc = fit(opts, iw, ih)
  local handle = {
    id = opts.id,
    bufnr = bufnr,
    winid = winid,
    row = opts.row,
    col = opts.col or 0,
    path = opts.path,
  }
  id_counter = id_counter + 1
  local p = {
    handle = handle,
    bufnr = bufnr,
    winid = winid,
    row = opts.row or 0,
    col = opts.col or 0,
    float = opts.float and true or false,
    path = opts.path,
    wpx = wpx,
    hpx = hpx,
    wc = wc,
    hc = hc,
    image_id = id_counter,
  }

  if not p.float then
    local reserve = vim
      .iter(vim.fn.range(hc))
      :map(function()
        return { { "", "Normal" } }
      end)
      :totable()
    local row0 = math.max(0, math.min((opts.row or 1) - 1, api.nvim_buf_line_count(bufnr) - 1))
    local ok, id = pcall(api.nvim_buf_set_extmark, bufnr, ns, row0, 0, {
      virt_lines = reserve,
      virt_lines_overflow = "scroll",
      hl_mode = "combine",
      priority = 10,
    })
    if not ok then
      return nil
    end
    p.ext = id
  end

  placements[opts.id] = p

  vim.schedule(function()
    if placements[opts.id] ~= p then
      return
    end
    ensure_sized(opts.path, wpx, hpx, function(pngpath, exact)
      if placements[opts.id] ~= p then
        return
      end
      if not pngpath then
        cfg.notify("kitty-render: cannot read " .. opts.path, vim.log.levels.WARN)
        M.clear(handle)
        return
      end
      local png = read_file(pngpath)
      if not png then
        cfg.notify("kitty-render: cannot read " .. pngpath, vim.log.levels.WARN)
        M.clear(handle)
        return
      end
      p.b64 = b64_encode(png)
      p.native = cfg.native and exact and true or false
      emit(p)
    end)
  end)

  return handle
end

function M.measure(path, width_cells, height_cells)
  local iw, ih = png_size(path)
  if not iw then
    return nil
  end
  local _, _, wc, hc = fit({ width_cells = width_cells, height_cells = height_cells }, iw, ih)
  return wc, hc
end

function M.clear(handle)
  if not handle then
    return
  end
  local p = placements[handle.id]
  if not p or p.handle ~= handle then
    return
  end
  placements[handle.id] = nil
  if p.image_id then
    delete_image(p.image_id)
  end
  if p.ext and api.nvim_buf_is_valid(p.bufnr) then
    pcall(api.nvim_buf_del_extmark, p.bufnr, ns, p.ext)
  end
  redraw(p.bufnr)
end

function M.clear_all(bufnr)
  local target = bufnr ~= nil and resolve_buf(bufnr) or nil
  local victims = {}
  for _, p in pairs(placements) do
    if target == nil or p.bufnr == target then
      victims[#victims + 1] = p.handle
    end
  end
  for _, h in ipairs(victims) do
    M.clear(h)
  end
end

function M.refresh(bufnr)
  local target = bufnr ~= nil and resolve_buf(bufnr) or nil
  local list = {}
  for _, p in pairs(placements) do
    if target == nil or p.bufnr == target then
      list[#list + 1] = p
    end
  end
  for _, p in ipairs(list) do
    if not api.nvim_win_is_valid(p.winid) or not api.nvim_buf_is_valid(p.bufnr) then
      M.clear(p.handle)
    else
      emit(p)
    end
  end
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend("force", cfg, opts or {})
  if not opts or opts.cell_px == nil then
    cfg.cell_px = rawget(vim.g, "__media_cell_px") or cfg.cell_px
  end
  supported = nil
  M.supports()
  query_cell_px()
  return M
end

-- -----------------------------------------------------------------------------
-- Autocmds (mirrors sixel-render)
-- -----------------------------------------------------------------------------
local function debounced_refresh()
  cell_cache = nil
  if not debounce_timer then
    debounce_timer = uv.new_timer()
  end
  debounce_timer:stop()
  debounce_timer:start(
    cfg.debounce_ms,
    0,
    vim.schedule_wrap(function()
      M.refresh(nil)
    end)
  )
end

api.nvim_create_autocmd({ "WinScrolled", "VimResized", "BufWinEnter", "TextChanged", "TextChangedI", "FocusGained" }, {
  group = aug,
  callback = debounced_refresh,
})

api.nvim_create_autocmd("WinClosed", {
  group = aug,
  callback = function(ev)
    local win = tonumber(ev.match)
    local victims = {}
    for _, p in pairs(placements) do
      if p.winid == win then
        victims[#victims + 1] = p.handle
      end
    end
    for _, h in ipairs(victims) do
      M.clear(h)
    end
  end,
})

api.nvim_create_autocmd("BufWipeout", {
  group = aug,
  callback = function(ev)
    M.clear_all(ev.buf)
  end,
})

api.nvim_create_autocmd("VimLeavePre", {
  group = aug,
  callback = function()
    M.clear_all(nil)
    if debounce_timer then
      debounce_timer:stop()
      debounce_timer:close()
      debounce_timer = nil
    end
  end,
})

api.nvim_create_autocmd("ColorScheme", {
  group = aug,
  callback = function()
    for _, p in pairs(placements) do
      p.shown = nil
      p.settle = true
    end
    M.refresh(nil)
  end,
})

M.supports()
query_cell_px()
return M
