-- =============================================================================
-- mermaid-render.lua  --  Mermaid diagram popup (via mmdr), image-hover style
--
-- Target:    Neovim >= 0.12.6
-- Location:  ~/.config/nvim/plugin/mermaid-render.lua (uses lua/media-popup.lua)
--
-- Behaviour (same model as image-hover.lua):
--   * NORMAL mode: when the cursor rests inside a ```mermaid / ```mmd fenced
--     block (or the mouse hovers over it, if enabled), a floating popup shows
--     the rendered diagram.
--   * INSERT mode: nothing is shown; any open popup is closed.
--   * The popup closes when the cursor leaves the block, on InsertEnter, mode
--     change, buffer/window leave, scroll and resize.
--   * Backends: sixel via `_G.sixel_render` (resolved lazily at every call),
--     else ASCII via `chafa --format symbols`, else nothing (one notify_once).
--
-- Dependencies:
--   * shared UI : lua/helpers/media-popup.lua (float, hover triggers, chafa SGR).\n--   * `mmdr` (mermaid-rs-renderer)  REQUIRED (source -> PNG, cached).
--   * sixel popup: sixel-render.lua + a sixel encoder (img2sixel|chafa|magick).
--   * ASCII popup: `chafa`.
--   No third-party Lua plugins, no image.nvim.
--
-- Commands: :MermaidRender (show popup for block under cursor now)
--           :MermaidClear  (close popup)   :MermaidAscii (toggle forced ASCII)
--           :MermaidOpen   (open the PNG in xdg-open / $BROWSER)
--
-- Config: require("mermaid-render").setup{ trigger = "both", max_width = 100 }
--   (call from a VimEnter autocmd / after/ file; `_G.mermaid_render` also
--    exists. Zero-config works: setup{} runs on VimEnter.)
--
-- If you use image.nvim's markdown integration, disable it for fences, e.g.
--   require("image").setup({ integrations = { markdown = { enabled = false } } })
-- =============================================================================

if vim.fn.has "nvim-0.12.6" ~= 1 then
  vim.notify("mermaid-render requires Neovim >= 0.12.6 (found " .. tostring(vim.version()) .. ")", vim.log.levels.ERROR)
  return
end

local api = vim.api
local uv = vim.uv

local M = {}
package.loaded["mermaid-render"] = M
_G.mermaid_render = M

local ns = api.nvim_create_namespace "mermaid-render"
local aug = api.nvim_create_augroup("MermaidRender", { clear = true })

-- -----------------------------------------------------------------------------
-- Config
-- -----------------------------------------------------------------------------
local defaults = {
  enabled = true,
  filetypes = { "markdown" },
  languages = { "mermaid", "mmd" },
  trigger = "cursor", -- "cursor" | "mouse" | "both"
  delay_ms = 250,
  renderer_cmd = { "mmdr", "-i", "-", "-e", "png" }, -- "-w/-H/-o" appended
  node_spacing = nil,
  rank_spacing = nil,
  cache_dir = vim.fs.joinpath(vim.fn.stdpath "cache", "mermaid-render"),
  png_width = 1600,
  png_height = 1200,
  max_width = 80, -- popup size in cells
  max_height = 30,
  border = "rounded",
  -- Optional border for IMAGE popups only (false = use `border`, i.e. rounded).
  -- A glyph border is drawn mid-cell, so a rounded border always leaves ~half a
  -- cell of gap around the picture. To hug the picture instead, use 1/8-block
  -- edges with arc corners, e.g.:
  --   image_border = { "◞", "▁", "◟", "▏", "◜", "▔", "◝", "▕" }
  image_border = false,
  force_ascii = false,
  chafa_cmd = nil, -- nil = { "chafa" }
  chafa_colors = "256", -- "none" | "2" | "16" | "256" | "full"
  chafa_symbols = "block+border+space",
  chafa_extra_args = {},
  highlights = { popup = "MermaidPopup", border = "MermaidPopupBorder" },
}
local cfg = vim.deepcopy(defaults)

-- -----------------------------------------------------------------------------
-- State
-- -----------------------------------------------------------------------------
local popup = {} -- { win, handle, key, span = {s, e}, source, png }
local gen = 0 -- bumped on every close; stale async results compare to it
local job = nil
local mem = {}

local media_popup = require "helpers.media-popup"
local ui = media_popup.new {
  namespace = ns,
  config = function()
    return cfg
  end,
  highlight_prefix = "MermaidChafa_",
}
local failed = {} -- sha -> true (dedupe mmdr failure notifications)
local scan_cache = {} -- bufnr -> { tick, blocks }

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
  if cfg.force_ascii then
    return false
  end
  return provider() ~= nil
end

-- -----------------------------------------------------------------------------
-- Block detection (Treesitter, regex fallback)
-- -----------------------------------------------------------------------------
local function lang_set()
  local s = {}
  for _, l in ipairs(cfg.languages) do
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
-- chafa helpers (local; used by the ASCII backend)
-- -----------------------------------------------------------------------------
--- Base command for chafa: user override or plain `chafa`.
local function chafa_base()
  return cfg.chafa_cmd or { "chafa" }
end

--- True when the executable (string or argv-style table) resolves on $PATH.
local function have(x)
  local c = type(x) == "table" and x[1] or x
  return c ~= nil and vim.fn.exepath(c) ~= ""
end

-- -----------------------------------------------------------------------------
-- Backends
-- -----------------------------------------------------------------------------
--- ASCII backend: `chafa --format symbols` on the mmdr PNG. Shows nothing
--- (plus one notify_once) when chafa is missing.
local function show_ascii(png, anchor, my)
  if not have(chafa_base()) then
    vim.notify_once("mermaid-render: no sixel support and `chafa` not found; " .. "diagram popups are disabled.", vim.log.levels.WARN)
    return
  end
  local w, h = cfg.max_width, cfg.max_height
  local st = uv.fs_stat(png)
  local key = table.concat({ png, st and st.mtime.sec or 0, w .. "x" .. h, cfg.chafa_colors, cfg.chafa_symbols, vim.inspect(cfg.chafa_extra_args) }, "|")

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
  cmd[#cmd + 1] = png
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

--- Sixel backend: float sized to the image, pixels via sixel_render.place
--- (float = true, 0-based window-relative). Any failure falls back to ASCII.
local function show_sixel(png, ctx, my)
  -- Fit inside the room that really exists (the float is clamped to it, and an
  -- image taller than its float is what made the box not contain the image).
  local below, above = ui.room(ctx.anchor)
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
  ui.set_content(vim.fn["repeat"]({ "" }, hc))
  local win, w, h = ui.open_float(wc, hc, ctx.anchor, cfg.image_border or nil)
  popup.win = win
  -- Flush the blank float first, or Neovim's own repaint erases the sixel.
  pcall(vim.cmd, "redraw")
  -- Bordered float: window position is the border cell, so draw at (1,1).
  local off = cfg.border ~= "none" and { 1, 1 } or { 0, 0 }
  vim.defer_fn(function()
    if my ~= gen or not api.nvim_win_is_valid(win) then
      return
    end
    local pos = api.nvim_win_get_position(win)
    local sixel_mod = _G.sixel_render or package.loaded["sixel-render"]
    popup.blank = sixel_mod ~= nil and provider() == sixel_mod
    -- pos is already the BORDER corner (verified), so no -1
    popup.rect = { row = pos[1], col = pos[2], h = h + 2, w = w + 2 }
    local handle = P("place", {
      bufnr = api.nvim_get_current_buf(),
      winid = win,
      row = off[1],
      col = off[2],
      path = png,
      id = "mermaid-popup",
      width_cells = w,
      height_cells = h,
      float = true,
    })
    if not handle then
      pcall(api.nvim_win_close, win, true)
      popup.win = nil
      return show_ascii(png, ctx.anchor, my)
    end
    popup.handle = handle
  end, 20)
end

-- -----------------------------------------------------------------------------
-- Evaluation + triggers
-- -----------------------------------------------------------------------------
local function normal_mode()
  -- Include normal-mode submodes (for example operator-pending) while
  -- excluding insert, replace, visual, and command-line modes.
  return vim.fn.mode(1):sub(1, 1) == "n"
end

local function eligible(bufnr)
  return cfg.enabled and api.nvim_buf_is_valid(bufnr) and vim.tbl_contains(cfg.filetypes, vim.bo[bufnr].filetype) and normal_mode()
end

local function in_span(span, row0)
  return span ~= nil and row0 >= span.s and row0 <= span.e
end

--- Render `block.source` to a cached PNG under `cfg.cache_dir` via `mmdr`,
--- invoking `cb(png)` on success. Deduplicates error notifications per sha.
local function render_png(block, my, cb)
  local cache_dir = cfg.cache_dir
  vim.fn.mkdir(cache_dir, "p")
  local png = vim.fs.joinpath(cache_dir, block.sha .. ".png")
  if uv.fs_stat(png) then
    return cb(png)
  end

  local cmd = vim.list_extend(vim.deepcopy(cfg.renderer_cmd), {
    "-w",
    tostring(cfg.png_width),
    "-H",
    tostring(cfg.png_height),
    "-o",
    png,
  })
  if cfg.node_spacing then
    vim.list_extend(cmd, { "--node-spacing", tostring(cfg.node_spacing) })
  end
  if cfg.rank_spacing then
    vim.list_extend(cmd, { "--rank-spacing", tostring(cfg.rank_spacing) })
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

--- Show/keep/close the popup for the block at (row0). Not in a block, or not
--- in normal mode => popup closed, nothing shown.
local function evaluate(ctx)
  if not eligible(ctx.bufnr) then
    return M.close()
  end
  local b = block_at(ctx.bufnr, ctx.row0)
  if not b then
    return M.close()
  end
  if popup.key == b.sha and popup.win and api.nvim_win_is_valid(popup.win) then
    popup.span = { s = b.start_row, e = b.end_row }
    return
  end
  M.close()
  popup.key, popup.span, popup.source = b.sha, { s = b.start_row, e = b.end_row }, ctx.source
  local my = gen
  if vim.fn.exepath(cfg.renderer_cmd[1]) == "" then
    vim.notify_once("mermaid-render: `mmdr` not found on $PATH.", vim.log.levels.WARN)
    return
  end
  render_png(b, my, function(png)
    if my ~= gen then
      return
    end
    popup.png = png
    if sixel_ok() then
      show_sixel(png, ctx, my)
    else
      show_ascii(png, ctx.anchor, my)
    end
  end)
end

local function cursor_ctx()
  local pos = api.nvim_win_get_cursor(0)
  return { bufnr = api.nvim_get_current_buf(), row0 = pos[1] - 1, anchor = "cursor", source = "cursor" }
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
    return in_span(span, pos[1] - 1)
  end,
  mouse_inside = function(span, mouse)
    return in_span(span, mouse.line - 1)
  end,
  mouse_context = function(mouse, bufnr)
    return {
      bufnr = bufnr,
      row0 = mouse.line - 1,
      anchor = "mouse",
      source = "mouse",
    }
  end,
  normal_mode = normal_mode,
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

--- Configure and activate. Normal mode only: CursorMoved (debounced) and/or
--- <MouseMove> open the popup for the fenced block under the pointer; every
--- leave/insert/scroll/resize event closes it.
---@param opts table|nil
function M.setup(opts)
  cfg = vim.tbl_deep_extend("force", cfg, opts or {})
  M._setup_done = true
  set_highlights()
  api.nvim_clear_autocmds { group = aug }

  api.nvim_create_autocmd("CursorMoved", { group = aug, callback = on_cursor_moved })
  api.nvim_create_autocmd({ "InsertEnter", "BufLeave", "WinLeave", "WinScrolled", "VimResized", "TextChanged" }, {
    group = aug,
    callback = function()
      M.close()
    end,
  })
  api.nvim_create_autocmd("ModeChanged", {
    group = aug,
    callback = function()
      if not normal_mode() then
        M.close()
      end
    end,
  })
  -- Back in normal mode inside a block: show again after the delay.
  api.nvim_create_autocmd("InsertLeave", {
    group = aug,
    callback = function()
      if cfg.trigger ~= "mouse" then
        triggers.schedule(function()
          evaluate(cursor_ctx())
        end, cfg.delay_ms)
      end
    end,
  })
  api.nvim_create_autocmd("BufUnload", {
    group = aug,
    callback = function(ev)
      scan_cache[ev.buf] = nil
    end,
  })
  -- Refresh highlight links after a colorscheme change. Scheduled so
  -- theme.lua's own ColorScheme handler (which runs ":hi clear" and
  -- republishes _G.__colorscheme_palette) completes first. Also re-stamps
  -- winhighlight on an open popup so the new NormalFloat / FloatBorder
  -- definitions take effect immediately.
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
    vim.keymap.set("n", "<MouseMove>", on_mouse_moved, { desc = "mermaid-render: mouse hover", silent = true })
  else
    pcall(vim.keymap.del, "n", "<MouseMove>")
  end
  return M
end

api.nvim_create_user_command("MermaidRender", function()
  evaluate(cursor_ctx())
end, { desc = "Show the mermaid diagram under the cursor now" })
api.nvim_create_user_command("MermaidClear", function()
  M.close()
end, { desc = "Close the mermaid popup" })
api.nvim_create_user_command("MermaidAscii", function()
  cfg.force_ascii = not cfg.force_ascii
  M.close()
  vim.notify("mermaid-render: forced ASCII " .. (cfg.force_ascii and "on" or "off"))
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
