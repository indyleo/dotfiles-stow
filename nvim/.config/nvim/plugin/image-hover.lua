-- =============================================================================
-- image-hover.lua  --  hover a file path, see the image in a popup
--
-- Target:    Neovim >= 0.12.6
-- Location:  ~/.config/nvim/plugin/image-hover.lua (uses lua/media-popup.lua)
--
-- What it does: when the cursor rests on (or the mouse hovers over) a file path
-- in ANY buffer -- absolute, relative, ~/..., $VAR/..., file://..., markdown
-- `![alt](img.png)`, quoted strings, `path.png:12` -- it resolves the path,
-- checks the FILE CONTENT (magic bytes, not just the extension) and, only if it
-- is an image, opens a floating popup:
--   1. sixel   : via the companion `sixel-render.lua` (_G.sixel_render),
--                resolved lazily at every call.
--   2. ASCII   : when sixel is unsupported, conversion fails, or placement
--                fails: `chafa --format symbols` (coloured with --colors 256
--                by default, `chafa_colors = "none"` for plain text).
--   3. nothing : not an image / file not found / no renderer available
--                (one vim.notify_once in the last case).
--
-- Dependencies:
--   * shared UI : lua/helpers/media-popup.lua (float, hover triggers, chafa SGR).\n--   * sixel path : sixel-render.lua (+ img2sixel | chafa | ImageMagick).
--   * ASCII path : `chafa` (any image format it can read).
--   * Non-PNG images (jpg/gif/webp/bmp/tiff/avif/svg) need ONE converter for
--     the sixel path: `magick`/`convert`, `ffmpeg`, or `rsvg-convert` (svg).
--     Without a converter those files fall back to chafa ASCII.
--   No third-party Lua plugins, no image.nvim.
--
-- Triggers (cfg.trigger): "cursor" (default; cursor rests `delay_ms` on a path),
--   "mouse" (needs 'mousemoveevent', set automatically), or "both".
--
-- Commands: :ImageHover  :ImageHoverClose  :ImageHoverToggle
--
-- Config (all optional):
--   require("image-hover").setup{ trigger = "both", max_width = 70 }
--   (call from a VimEnter autocmd / after/ file; `_G.image_hover` also exists.
--    Zero-config works: setup{} runs on VimEnter.)
-- =============================================================================

if vim.fn.has "nvim-0.12.6" ~= 1 then
  vim.notify("image-hover requires Neovim >= 0.12.6 (found " .. tostring(vim.version()) .. ")", vim.log.levels.ERROR)
  return
end

local api = vim.api
local uv = vim.uv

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
  sixel_pad_cols = 0,
  sixel_pad_rows = 0,
  sixel_offset = nil,
  highlights = { popup = "ImageHoverPopup", border = "ImageHoverBorder" },
}
local cfg = vim.deepcopy(defaults)

-- -----------------------------------------------------------------------------
-- State
-- -----------------------------------------------------------------------------
local popup = {}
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
-- Provider cascade: kitty -> sixel, lazy and null-safe
-- -----------------------------------------------------------------------------
local function provider()
  local kitty = _G.kitty_render or package.loaded["kitty-render"]
  if kitty and kitty.supports() then
    return kitty
  end
  local sixel = _G.sixel_render or package.loaded["sixel-render"]
  if sixel and sixel.supports() then
    return sixel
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

local function sixel_ok()
  return provider() ~= nil
end

local function chafa_base()
  return cfg.chafa_cmd or { "chafa" }
end

local function have_chafa()
  return vim.fn.exepath(chafa_base()[1]) ~= ""
end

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
    for _, variant in ipairs { clean(c.text), clean(c.text:match "^%S+" or "") } do
      local path = variant ~= "" and resolve(variant, bufname) or nil
      if path then
        local kind = sniff(path)
        if kind then
          return { path = path, kind = kind, mtime = uv.fs_stat(path).mtime.sec, span = { row = row0, s = c.s, e = c.e } }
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
  -- Only sixel pixels live in the cell grid and need blanking; kitty images are
  -- a separate layer (clear = delete image), so blanking text for them only
  -- leaves holes. Blank solely for sixel placements.
  local had_sixel = popup.handle ~= nil and popup.blank == true
  if popup.handle then
    P("clear", popup.handle)
  end
  if had_sixel then
    ui.erase_rect(popup.rect)
  end
  if popup.win and api.nvim_win_is_valid(popup.win) then
    pcall(api.nvim_win_close, popup.win, true)
  end
  popup = {}
  if had_sixel then
    vim.defer_fn(function()
      pcall(vim.cmd, "redraw!")
    end, 30)
  end
end

-- -----------------------------------------------------------------------------
-- Backends
-- -----------------------------------------------------------------------------
local function show_ascii(t, anchor, my)
  if not have_chafa() then
    vim.notify_once("image-hover: no sixel support and `chafa` not found; " .. "image popups are disabled.", vim.log.levels.WARN)
    return
  end
  local w, h = cfg.max_width, cfg.max_height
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

local function show_sixel(t, anchor, my)
  ensure_png(t, function(png)
    if my ~= gen then
      return
    end
    if not png then
      return show_ascii(t, anchor, my)
    end
    local below, above = ui.room(anchor)
    local wc = math.min(cfg.max_width, vim.o.columns - 4)
    local hc = math.max(1, math.min(cfg.max_height, math.max(below, above)))
    local p = provider()
    if p and p.measure then
      local a, b = p.measure(png, wc, hc)
      if a then
        wc, hc = a, b
      end
    end
    hc = math.max(1, hc)
    local padc, padr = cfg.sixel_pad_cols, cfg.sixel_pad_rows
    ui.set_content(vim.fn["repeat"]({ "" }, hc + padr))
    local win, w, fh = ui.open_float(wc + padc, hc + padr, anchor, cfg.image_border or nil)
    popup.win = win
    pcall(vim.cmd, "redraw")
    local off = cfg.sixel_offset or (cfg.border ~= "none" and { 1, 1 } or { 0, 0 })
    vim.defer_fn(function()
      if my ~= gen or not api.nvim_win_is_valid(win) then
        return
      end
      local pos = api.nvim_win_get_position(win)
      local sixel_mod = _G.sixel_render or package.loaded["sixel-render"]
      popup.blank = sixel_mod ~= nil and provider() == sixel_mod
      -- pos is already the BORDER corner (verified), so no -1
      popup.rect = { row = pos[1], col = pos[2], h = fh + 2, w = w + 2 }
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
        return show_ascii(t, anchor, my)
      end
      popup.handle = handle
    end, 20)
  end)
end

-- -----------------------------------------------------------------------------
-- Evaluation + triggers
-- -----------------------------------------------------------------------------
local function eligible(bufnr)
  return cfg.enabled
    and api.nvim_buf_is_valid(bufnr)
    and vim.tbl_contains(cfg.buftypes, vim.bo[bufnr].buftype)
    and not vim.tbl_contains(cfg.exclude_filetypes, vim.bo[bufnr].filetype)
end

local function in_span(span, row0, col1)
  return span ~= nil and span.row == row0 and col1 >= span.s and col1 <= span.e
end

local function evaluate(ctx)
  if not eligible(ctx.bufnr) then
    return M.close()
  end
  local t = find_target(ctx.bufnr, ctx.row0, ctx.col0)
  if not t then
    return M.close()
  end
  local key = t.path .. "|" .. t.mtime
  if popup.key == key and popup.win and api.nvim_win_is_valid(popup.win) then
    popup.span = t.span
    return
  end
  M.close()
  popup.key, popup.span, popup.source = key, t.span, ctx.source
  local my = gen
  if sixel_ok() then
    show_sixel(t, ctx.anchor, my)
  else
    show_ascii(t, ctx.anchor, my)
  end
end

local function cursor_ctx()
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

  api.nvim_create_autocmd("CursorMoved", { group = aug, callback = on_cursor_moved })
  api.nvim_create_autocmd({ "InsertEnter", "BufLeave", "WinLeave", "WinScrolled", "VimResized" }, {
    group = aug,
    callback = function()
      M.close()
    end,
  })
  api.nvim_create_autocmd("ModeChanged", {
    group = aug,
    pattern = "n:*",
    callback = function()
      M.close()
    end,
  })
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

  if cfg.trigger == "mouse" or cfg.trigger == "both" then
    vim.o.mousemoveevent = true
    vim.keymap.set("n", "<MouseMove>", on_mouse_moved, { desc = "image-hover: mouse hover", silent = true })
  else
    pcall(vim.keymap.del, "n", "<MouseMove>")
  end
  return M
end

api.nvim_create_user_command("ImageHover", function()
  evaluate(cursor_ctx())
end, { desc = "Show the image under the cursor path now" })

api.nvim_create_user_command("ImageHoverClose", function()
  M.close()
end, { desc = "Close the image hover popup" })

api.nvim_create_user_command("ImageHoverWipe", function()
  M.close()
  ui.erase_rect { row = 0, col = 0, h = vim.o.lines, w = vim.o.columns }
  vim.cmd "redraw!"
end, { desc = "Erase every leftover sixel pixel on screen" })

api.nvim_create_user_command("ImageHoverToggle", function()
  cfg.enabled = not cfg.enabled
  if not cfg.enabled then
    M.close()
  end
  vim.notify("image-hover " .. (cfg.enabled and "enabled" or "disabled"))
end, { desc = "Toggle image hover" })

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
