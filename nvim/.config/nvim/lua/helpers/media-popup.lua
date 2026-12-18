-- Shared popup layout and chafa SGR parsing for image-hover and mermaid-render.
-- Keep plugin-specific state/configuration in the callers.
local api = vim.api

local M = {}

local ANSI = {
  [0] = "#000000",
  "#cd0000",
  "#00cd00",
  "#cdcd00",
  "#0000ee",
  "#cd00cd",
  "#00cdcd",
  "#e5e5e5",
  "#7f7f7f",
  "#ff0000",
  "#00ff00",
  "#ffff00",
  "#5c5cff",
  "#ff00ff",
  "#00ffff",
  "#ffffff",
}

local function palette256(n)
  if n < 16 then
    return ANSI[n]
  end
  if n >= 232 then
    local g = 8 + (n - 232) * 10
    return string.format("#%02x%02x%02x", g, g, g)
  end
  local lv = { [0] = 0, 95, 135, 175, 215, 255 }
  n = n - 16
  return string.format("#%02x%02x%02x", lv[math.floor(n / 36)], lv[math.floor(n / 6) % 6], lv[n % 6])
end

local function sgr(params, state)
  local codes = vim
    .iter(vim.split(params, ";", { plain = true }))
    :map(function(x)
      return tonumber(x) or 0
    end)
    :totable()
  local i = 1
  while i <= #codes do
    local c, adv = codes[i], 1
    if c == 0 then
      state.fg, state.bg = nil, nil
    elseif c == 39 then
      state.fg = nil
    elseif c == 49 then
      state.bg = nil
    elseif c >= 30 and c <= 37 then
      state.fg = ANSI[c - 30]
    elseif c >= 90 and c <= 97 then
      state.fg = ANSI[c - 90 + 8]
    elseif c >= 40 and c <= 47 then
      state.bg = ANSI[c - 40]
    elseif c >= 100 and c <= 107 then
      state.bg = ANSI[c - 100 + 8]
    elseif c == 38 or c == 48 then
      local color
      if codes[i + 1] == 5 and codes[i + 2] then
        color, adv = palette256(codes[i + 2]), 3
      elseif codes[i + 1] == 2 and codes[i + 4] then
        color = string.format("#%02x%02x%02x", codes[i + 2], codes[i + 3], codes[i + 4])
        adv = 5
      end
      if c == 38 then
        state.fg = color
      else
        state.bg = color
      end
    end
    i = i + adv
  end
end

local function parse_line(line)
  local chunks, state, pos = {}, {}, 1
  local function push(value)
    if value == "" then
      return
    end
    local last = chunks[#chunks]
    if last and last.fg == state.fg and last.bg == state.bg then
      last.text = last.text .. value
    else
      chunks[#chunks + 1] = { text = value, fg = state.fg, bg = state.bg }
    end
  end
  while pos <= #line do
    local s, e, params, final = line:find("\27%[([%d;?]*)(%a)", pos)
    push(line:sub(pos, (s or #line + 1) - 1))
    if not s then
      break
    end
    if final == "m" then
      sgr(params, state)
    end
    pos = e + 1
  end
  return chunks
end

function M.new(opts)
  opts = opts or {}
  local ns = assert(opts.namespace, "media-popup requires a namespace")
  local get_config = assert(opts.config, "media-popup requires a config callback")
  local prefix = opts.highlight_prefix or "MediaPopupChafa_"
  local scratch_buf
  local hl_made = {}

  local function cfg()
    return get_config()
  end

  local function scratch()
    if not scratch_buf or not api.nvim_buf_is_valid(scratch_buf) then
      scratch_buf = api.nvim_create_buf(false, true)
      vim.bo[scratch_buf].bufhidden = "hide"
    end
    return scratch_buf
  end

  local function set_content(lines)
    local buf = scratch()
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    return buf
  end

  local function room(anchor)
    local row = anchor == "mouse" and vim.fn.getmousepos().screenrow or vim.fn.screenrow()
    local last = vim.o.lines - vim.o.cmdheight
    return math.max(1, last - row - 4), math.max(1, row - 4)
  end

  local function open_float(width, height, anchor, border)
    local config = cfg()
    width = math.max(1, math.min(width, vim.o.columns - 4))
    local below, above = room(anchor)
    local flip = height > below and above > below
    height = math.max(1, math.min(height, flip and above or below))
    -- Pin the float to absolute editor coordinates NOW. A relative="cursor"/"mouse"
    -- float follows the cursor, which jumps to the command line on `:` -- the float
    -- then moves away from the rectangle we recorded/erase later, and the erase
    -- blanks cells Neovim believes are unchanged (never repainted -> cut-off text).
    local srow, scol
    if anchor == "mouse" then
      local m = vim.fn.getmousepos()
      srow, scol = m.screenrow, m.screencol
    else
      srow, scol = vim.fn.screenrow(), vim.fn.screencol()
    end
    local frow = flip and (srow - 1) - (height + 2) or srow
    local fcol = math.max(0, math.min(scol - 1, vim.o.columns - (width + 2)))
    local win = api.nvim_open_win(scratch(), false, {
      relative = "editor",
      row = math.max(0, frow),
      col = fcol,
      width = width,
      height = height,
      style = "minimal",
      border = border or config.border,
      focusable = false,
      noautocmd = true,
      zindex = 60,
    })
    vim.wo[win].winhighlight = "Normal:" .. config.highlights.popup .. ",FloatBorder:" .. config.highlights.border
    vim.wo[win].wrap = false
    return win, width, height
  end

  local function erase_rect(rect)
    if not rect then
      return
    end
    local r0 = math.max(0, rect.row)
    local r1 = math.min(vim.o.lines - 1, rect.row + rect.h - 1)
    local c0 = math.max(0, rect.col)
    local width = math.min(vim.o.columns, rect.col + rect.w) - c0
    if width <= 0 then
      return
    end
    local out = { "\0277" }
    for row = r0, r1 do
      out[#out + 1] = string.format("\27[%d;%dH%s", row + 1, c0 + 1, string.rep(" ", width))
    end
    out[#out + 1] = "\0278"
    local data = table.concat(out)
    if not pcall(api.nvim_ui_send, data) then
      io.stdout:write(data)
      io.stdout:flush()
    end
  end

  local function chunk_hl(fg, bg)
    local name = prefix .. vim.fn.sha256((fg or "") .. "|" .. (bg or ""))
    if not hl_made[name] then
      api.nvim_set_hl(0, name, { fg = fg, bg = bg, default = true })
      hl_made[name] = true
    end
    return name
  end

  local function render_ascii(raw, colors)
    local lines = vim.split(raw, "\n", { plain = true })
    while #lines > 0 and lines[#lines] == "" do
      table.remove(lines)
    end
    if #lines == 0 then
      return nil
    end

    local texts, rows, width = {}, {}, 1
    for i, line in ipairs(lines) do
      if colors == "none" then
        texts[i] = line:gsub("\27%[[%d;?]*%a", "")
      else
        local chunks = parse_line(line)
        rows[i] = chunks
        texts[i] = vim
          .iter(chunks)
          :map(function(chunk)
            return chunk.text
          end)
          :join ""
      end
      width = math.max(width, vim.fn.strdisplaywidth(texts[i]))
    end

    local buf = set_content(texts)
    for row, chunks in pairs(rows) do
      local col = 0
      for _, chunk in ipairs(chunks) do
        local len = #chunk.text
        if chunk.fg or chunk.bg then
          api.nvim_buf_set_extmark(buf, ns, row - 1, col, {
            end_col = col + len,
            hl_group = chunk_hl(chunk.fg, chunk.bg),
            priority = 100,
          })
        end
        col = col + len
      end
    end
    return width, #texts
  end

  return {
    set_content = set_content,
    open_float = open_float,
    room = room,
    erase_rect = erase_rect,
    render_ascii = render_ascii,
    reset_highlights = function()
      hl_made = {}
    end,
  }
end

--- Shared cursor/mouse trigger controller used by both media popups.
--- Plugin-specific cursor columns and NORMAL-mode semantics are injected.
function M.new_triggers(opts)
  opts = opts or {}
  local popup = assert(opts.popup, "media-popup triggers require popup state")
  local get_config = assert(opts.config, "media-popup triggers require config")
  local close = assert(opts.close, "media-popup triggers require close callback")
  local evaluate = assert(opts.evaluate, "media-popup triggers require evaluate callback")
  local uv = vim.uv
  local timer

  local function config()
    return get_config()
  end

  local function schedule(fn, ms)
    if not timer then
      timer = uv.new_timer()
    end
    timer:stop()
    timer:start(ms, 0, vim.schedule_wrap(fn))
  end

  local function on_cursor_moved()
    local cfg = config()
    if not cfg.enabled or cfg.trigger == "mouse" then
      return
    end
    if api.nvim_win_get_config(0).relative ~= "" then
      return
    end
    if popup.win and popup.source == "mouse" then
      return
    end
    local pos = api.nvim_win_get_cursor(0)
    if popup.win and opts.cursor_inside(popup.span, pos) then
      return
    end
    close()
    if not opts.normal_mode() then
      return
    end
    schedule(function()
      if opts.normal_mode() then
        evaluate(opts.cursor_context())
      end
    end, cfg.delay_ms)
  end

  local function on_mouse_moved()
    local cfg = config()
    if not cfg.enabled or cfg.trigger == "cursor" then
      return
    end
    local mouse = vim.fn.getmousepos()
    if mouse.winid == 0 then
      return
    end
    if popup.win and mouse.winid == popup.win then
      return
    end
    if mouse.line == 0 or not api.nvim_win_is_valid(mouse.winid) then
      if popup.source == "mouse" then
        close()
      end
      return
    end
    if popup.win and popup.source == "cursor" then
      return
    end
    if popup.win and opts.mouse_inside(popup.span, mouse) then
      return
    end
    if popup.source == "mouse" then
      close()
    end
    local bufnr = api.nvim_win_get_buf(mouse.winid)
    schedule(function()
      evaluate(opts.mouse_context(mouse, bufnr))
    end, cfg.delay_ms)
  end

  return {
    on_cursor_moved = on_cursor_moved,
    on_mouse_moved = on_mouse_moved,
    schedule = schedule,
    close_timer = function()
      if timer then
        timer:stop()
        timer:close()
        timer = nil
      end
    end,
  }
end

return M
