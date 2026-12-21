-- img-clip.lua
-- Paste images into text files, in the spirit of hakonharnes/img-clip.nvim:
-- an image on the clipboard (or an image path / URL on the clipboard, or
-- dropped onto the terminal) is saved next to your notes and a filetype
-- specific link is inserted. The inserted path is picked up by image-hover.lua
-- (and so by the sixel / kitty renderers). Keymaps live in lua/keymaps.lua.
if vim.g.loaded_img_clip_plugin then
  return
end
vim.g.loaded_img_clip_plugin = true

local api, fn = vim.api, vim.fn

-- ========================
-- Configuration
-- ========================
local config = {
  default = {
    dir_path = "assets", -- string, or a function returning one
    extension = "png", -- used when process_cmd converts; otherwise the clipboard's own format
    file_name = "%Y-%m-%d-%H-%M-%S", -- os.date format
    use_absolute_path = false,
    relative_to_current_file = false, -- dir_path relative to the buffer instead of the cwd
    url_encode_path = false,
    template = "$FILE_PATH", -- $FILE_PATH $FILE_NAME $FILE_NAME_NO_EXT $LABEL $CURSOR
    prompt_for_file_name = true,
    show_dir_path_in_prompt = false,
    insert_mode_after_paste = false, -- upstream defaults to true
    embed_image_as_base64 = false, -- put a data: URI in $FILE_PATH instead of a file
    max_base64_size = 10, -- KB
    process_cmd = "", -- shell filter: image bytes on stdin, result on stdout
    copy_images = false, -- copy local image files found on the clipboard into dir_path
    download_images = true, -- download image URLs found on the clipboard into dir_path
    drag_and_drop = { enabled = true, insert_mode = false },
    preview = true, -- run :ImageHover on the new link afterwards, when it exists
  },
  -- Per-filetype overrides, merged over `default`.
  filetypes = {
    markdown = { url_encode_path = true, template = "![$CURSOR]($FILE_PATH)", download_images = false },
    vimwiki = { url_encode_path = true, template = "![$CURSOR]($FILE_PATH)" },
    html = { template = '<img src="$FILE_PATH" alt="$CURSOR">' },
    tex = {
      relative_to_current_file = true,
      template = "\\begin{figure}[h]\n  \\centering\n  \\includegraphics[width=0.8\\textwidth]{$FILE_PATH}\n  \\caption{$CURSOR}\n  \\label{fig:$LABEL}\n\\end{figure}",
    },
    typst = { template = '#figure(\n  image("$FILE_PATH"),\n  caption: [$CURSOR],\n) <fig-$LABEL>' },
    rst = { template = ".. image:: $FILE_PATH\n   :alt: $CURSOR" },
    asciidoc = { template = "image::$FILE_PATH[$CURSOR]" },
    org = { template = "#+BEGIN_CENTER\n#+ATTR_ORG: :width 500\n[[$FILE_PATH]]\n#+END_CENTER" },
  },
}
config.filetypes.markdown_inline = config.filetypes.markdown
config.filetypes.mdx = config.filetypes.markdown
config.filetypes.quarto = config.filetypes.markdown
config.filetypes.rmd = config.filetypes.markdown
config.filetypes.latex = config.filetypes.tex
config.filetypes.plaintex = config.filetypes.tex

local image_exts =
  { png = true, jpg = true, jpeg = true, gif = true, webp = true, bmp = true, svg = true, avif = true, tif = true, tiff = true, ico = true, heic = true }
local mime_ext = {
  ["image/png"] = "png",
  ["image/jpeg"] = "jpg",
  ["image/jpg"] = "jpg",
  ["image/gif"] = "gif",
  ["image/webp"] = "webp",
  ["image/bmp"] = "bmp",
  ["image/tiff"] = "tiff",
  ["image/svg+xml"] = "svg",
}
local ext_mime = {
  png = "image/png",
  jpg = "image/jpeg",
  jpeg = "image/jpeg",
  gif = "image/gif",
  webp = "image/webp",
  bmp = "image/bmp",
  svg = "image/svg+xml",
  tif = "image/tiff",
  tiff = "image/tiff",
}
local mime_preference = { "image/png", "image/jpeg", "image/webp", "image/gif", "image/bmp", "image/tiff", "image/svg+xml" }

-- ========================
-- State
-- ========================
local M = { config = config }
package.loaded["img-clip"] = M

local group = api.nvim_create_augroup("ImgClipCustom", { clear = true })

-- ========================
-- Small helpers
-- ========================
local function notify(msg, level)
  vim.notify("img-clip: " .. msg, level or vim.log.levels.INFO)
end

local function run(cmd, opts)
  opts = vim.tbl_extend("force", { timeout = 10000 }, opts or {})
  local ok, proc = pcall(vim.system, cmd, opts)
  if not ok then
    return nil
  end
  return proc:wait()
end

local function exists(bin)
  return fn.executable(bin) == 1
end

local function ext_of(path)
  return (path:match "%.([%w]+)$" or ""):lower()
end

local function is_url(text)
  return text:match "^https?://[^%s]+$" ~= nil
end

-- Terminals paste dropped files quoted, escaped, or as file:// URIs.
local function clean_dropped(text)
  text = vim.trim(text)
  text = text:gsub("^file://", "")
  text = text:gsub("^'(.*)'$", "%1"):gsub('^"(.*)"$', "%1")
  text = text:gsub("\\(.)", "%1")
  if text:match "^~" then
    text = fn.expand(text)
  end
  return (text:gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end))
end

local function image_source(text)
  if not text or text == "" or text:find "\n" then
    return nil
  end
  local trimmed = vim.trim(text)
  if is_url(trimmed) then
    local ext = ext_of((trimmed:gsub("[?#].*$", "")))
    return image_exts[ext] and { kind = "url", value = trimmed } or nil
  end
  local path = clean_dropped(text)
  if image_exts[ext_of(path)] and fn.filereadable(path) == 1 then
    return { kind = "file", value = fn.fnamemodify(path, ":p") }
  end
end

local function url_encode(path)
  return (path:gsub("[^%w%-%._~/:]", function(c)
    return ("%%%02X"):format(c:byte())
  end))
end

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local data = f:read "*a"
  f:close()
  return data
end

local function write_file(path, data)
  local f, err = io.open(path, "wb")
  if not f then
    return false, err
  end
  f:write(data)
  f:close()
  return true
end

-- ========================
-- Clipboard backends
-- ========================
local function backend()
  if fn.has "mac" == 1 then
    return "mac"
  elseif fn.has "win32" == 1 or (fn.has "wsl" == 1 and exists "powershell.exe") then
    return "windows"
  elseif vim.env.WAYLAND_DISPLAY and exists "wl-paste" then
    return "wayland"
  elseif vim.env.DISPLAY and exists "xclip" then
    return "xclip"
  end
end

-- MIME types of the image formats currently on the clipboard.
local function clipboard_image_types()
  local kind = backend()
  local out = {}
  if kind == "wayland" or kind == "xclip" then
    local res = kind == "wayland" and run { "wl-paste", "--list-types" } or run { "xclip", "-selection", "clipboard", "-t", "TARGETS", "-o" }
    if res and res.code == 0 then
      for line in (res.stdout or ""):gmatch "[^\n]+" do
        if mime_ext[line] then
          out[#out + 1] = line
        end
      end
    end
  elseif kind == "mac" then
    local res = run { "osascript", "-e", "clipboard info" }
    local text = res and res.stdout or ""
    if text:find "PNGf" or text:find "TIFF" or text:find "JPEG" then
      out[1] = "image/png"
    end
  elseif kind == "windows" then
    local res = run { "powershell.exe", "-NoProfile", "-Command", "Add-Type -AssemblyName System.Windows.Forms; [Windows.Forms.Clipboard]::ContainsImage()" }
    if res and (res.stdout or ""):lower():find "true" then
      out[1] = "image/png"
    end
  end
  return out
end

local function best_type(types)
  for _, mime in ipairs(mime_preference) do
    if vim.tbl_contains(types, mime) then
      return mime
    end
  end
  return types[1]
end

-- Raw bytes of the clipboard image in `mime`.
local function clipboard_image_bytes(mime)
  local kind = backend()
  local res
  if kind == "wayland" then
    res = run({ "wl-paste", "--no-newline", "--type", mime }, { text = false })
  elseif kind == "xclip" then
    res = run({ "xclip", "-selection", "clipboard", "-t", mime, "-o" }, { text = false })
  elseif kind == "mac" then
    local tmp = fn.tempname() .. ".png"
    if exists "pngpaste" then
      res = run { "pngpaste", tmp }
    else
      res = run {
        "osascript",
        "-e",
        'set f to open for access POSIX file "' .. tmp .. '" with write permission',
        "-e",
        "write (the clipboard as \u{ab}class PNGf\u{bb}) to f",
        "-e",
        "close access f",
      }
    end
    local data = res and res.code == 0 and read_file(tmp)
    os.remove(tmp)
    return data or nil
  elseif kind == "windows" then
    local tmp = fn.tempname() .. ".png"
    local win_tmp = tmp
    if fn.has "wsl" == 1 and exists "wslpath" then
      win_tmp = vim.trim(fn.system { "wslpath", "-w", tmp })
    end
    res = run {
      "powershell.exe",
      "-NoProfile",
      "-Command",
      "Add-Type -AssemblyName System.Windows.Forms; $i = [Windows.Forms.Clipboard]::GetImage(); $i.Save('"
        .. win_tmp
        .. "', [Drawing.Imaging.ImageFormat]::Png)",
    }
    local data = res and res.code == 0 and read_file(tmp)
    os.remove(tmp)
    return data or nil
  end
  if res and res.code == 0 and res.stdout and #res.stdout > 0 then
    return res.stdout
  end
end

local function clipboard_text()
  local ok, text = pcall(fn.getreg, "+")
  if ok and text ~= "" then
    return text
  end
  return fn.getreg "*"
end

-- ========================
-- Options and paths
-- ========================
local function resolve_options(buf, overrides)
  local ft = vim.bo[buf].filetype
  local opts = vim.tbl_deep_extend("force", vim.deepcopy(config.default), vim.deepcopy(config.filetypes[ft] or {}), overrides or {})
  if type(opts.dir_path) == "function" then
    opts.dir_path = opts.dir_path()
  end
  return opts
end

local function target_dir(buf, opts)
  local dir = opts.dir_path
  if dir:sub(1, 1) == "~" then
    dir = fn.expand(dir)
  end
  if dir:sub(1, 1) ~= "/" and not dir:match "^%a:[/\\]" then
    local base = fn.getcwd()
    if opts.relative_to_current_file then
      local name = api.nvim_buf_get_name(buf)
      base = name ~= "" and fn.fnamemodify(name, ":p:h") or base
    end
    dir = base .. "/" .. dir
  end
  return (fn.fnamemodify(dir, ":p"):gsub("/$", ""))
end

local function unique_path(dir, name, ext)
  local path = ("%s/%s.%s"):format(dir, name, ext)
  local n = 0
  while fn.filereadable(path) == 1 do
    n = n + 1
    path = ("%s/%s-%d.%s"):format(dir, name, n, ext)
  end
  return path
end

-- The text that goes into the buffer for a file on disk.
local function link_path(buf, opts, absolute)
  local path = absolute
  if not opts.use_absolute_path then
    local base = fn.getcwd()
    if opts.relative_to_current_file then
      local name = api.nvim_buf_get_name(buf)
      base = name ~= "" and fn.fnamemodify(name, ":p:h") or base
    end
    base = base:gsub("/$", "")
    if vim.startswith(absolute, base .. "/") then
      path = absolute:sub(#base + 2)
    end
  end
  return opts.url_encode_path and url_encode(path) or path
end

-- ========================
-- Inserting
-- ========================
local function slug(text)
  return (text:gsub("[^%w%-]+", "-"):gsub("^%-+", ""):gsub("%-+$", ""))
end

local function expand_template(template, vars)
  local text = template
  for _, key in ipairs { "FILE_PATH", "FILE_NAME_NO_EXT", "FILE_NAME", "LABEL" } do
    text = text:gsub("%$" .. key, function()
      return vars[key] or ""
    end)
  end
  return text
end

--- Put `template` into the buffer at the stored position.
local function insert(ctx, opts, vars)
  local buf = ctx.buf
  if not api.nvim_buf_is_valid(buf) then
    return
  end
  local selected = ctx.selection
  local text = expand_template(opts.template, vars)
  text = text:gsub("%$CURSOR", function()
    return selected or "\0"
  end)
  local lines = vim.split(text, "\n", { plain = true })
  local cur_row, cur_col
  for i, line in ipairs(lines) do
    local at = line:find("\0", 1, true)
    if at then
      cur_row, cur_col = i, at - 1
      lines[i] = line:gsub("%z", "", 1)
      break
    end
  end
  local indent = (api.nvim_buf_get_lines(buf, ctx.row, ctx.row + 1, false)[1] or ""):match "^%s*"
  for i = 2, #lines do
    lines[i] = indent .. lines[i]
  end
  local start_row, start_col, end_row, end_col = ctx.row, ctx.col, ctx.row, ctx.col
  if ctx.selection_range then
    start_row, start_col, end_row, end_col = unpack(ctx.selection_range)
  end
  api.nvim_buf_set_text(buf, start_row, start_col, end_row, end_col, lines)
  local final_row, final_col
  if cur_row then
    final_row = start_row + cur_row - 1
    final_col = (cur_row == 1 and start_col or #indent) + cur_col
  else
    final_row = start_row + #lines - 1
    final_col = (#lines == 1 and start_col or 0) + #lines[#lines] - 1
  end
  local win = ctx.win
  if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf then
    pcall(api.nvim_win_set_cursor, win, { final_row + 1, math.max(final_col, 0) })
  end
  if opts.insert_mode_after_paste then
    vim.cmd(final_col >= #(api.nvim_buf_get_lines(buf, final_row, final_row + 1, false)[1] or "") and "startinsert!" or "startinsert")
  end
end

-- ========================
-- The paste pipeline
-- ========================
local function capture_context(mode_visual)
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local cursor = api.nvim_win_get_cursor(win)
  local line = api.nvim_buf_get_lines(buf, cursor[1] - 1, cursor[1], false)[1] or ""
  local ctx = { buf = buf, win = win, row = cursor[1] - 1, col = line == "" and 0 or math.min(cursor[2] + 1, #line) }
  if api.nvim_get_mode().mode:match "^[iR]" then
    ctx.col = cursor[2]
  end
  if mode_visual then
    local s, e = fn.getpos "'<", fn.getpos "'>"
    local vmode = fn.visualmode()
    local srow, scol, erow, ecol = s[2] - 1, s[3] - 1, e[2] - 1, e[3]
    if vmode == "V" then
      scol, ecol = 0, #(api.nvim_buf_get_lines(buf, erow, erow + 1, false)[1] or "")
    end
    local last = api.nvim_buf_get_lines(buf, erow, erow + 1, false)[1] or ""
    ecol = math.min(ecol, #last)
    local text = api.nvim_buf_get_text(buf, srow, scol, erow, ecol, {})
    ctx.selection = table.concat(text, " ")
    ctx.selection_range = { srow, scol, erow, ecol }
  end
  return ctx
end

local function finish(ctx, opts, path, display_path)
  local name = fn.fnamemodify(path or display_path, ":t")
  local base = name:gsub("%.[^.]+$", "")
  local vars = {
    FILE_PATH = display_path,
    FILE_NAME = name,
    FILE_NAME_NO_EXT = base,
    LABEL = slug(base),
  }
  insert(ctx, opts, vars)
  api.nvim_exec_autocmds("User", { pattern = "ImgClipPasted", data = { path = path, buf = ctx.buf }, modeline = false })
  if opts.preview and fn.exists ":ImageHover" == 2 then
    vim.schedule(function()
      if api.nvim_get_current_buf() == ctx.buf then
        pcall(vim.cmd, "silent! ImageHover")
      end
    end)
  end
  return true
end

local function process(opts, bytes)
  if opts.process_cmd == "" then
    return bytes
  end
  local cmd = type(opts.process_cmd) == "table" and opts.process_cmd or { "sh", "-c", opts.process_cmd }
  local res = run(cmd, { stdin = bytes, text = false })
  if not res or res.code ~= 0 or not res.stdout or #res.stdout == 0 then
    notify("process_cmd failed: " .. vim.trim(res and res.stderr or ""), vim.log.levels.ERROR)
    return nil
  end
  return res.stdout
end

local function with_file_name(ctx, opts, ext, callback, default_name)
  local name = default_name or os.date(opts.file_name)
  if not opts.prompt_for_file_name then
    return callback(name)
  end
  local dir_hint = opts.show_dir_path_in_prompt and (opts.dir_path .. "/") or ""
  vim.ui.input({ prompt = "File name: ", default = dir_hint .. name .. "." .. ext }, function(input)
    if input == nil or vim.trim(input) == "" then
      return notify "cancelled"
    end
    input = vim.trim(input)
    if dir_hint ~= "" then
      input = input:gsub("^" .. vim.pesc(dir_hint), "")
    end
    callback((input:gsub("%." .. ext .. "$", "")))
  end)
end

local function save_bytes(ctx, opts, bytes, ext, default_name)
  local dir = target_dir(ctx.buf, opts)
  if opts.embed_image_as_base64 then
    if #bytes > opts.max_base64_size * 1024 then
      return notify(("image is larger than max_base64_size (%d KB)"):format(opts.max_base64_size), vim.log.levels.WARN)
    end
    local uri = ("data:%s;base64,%s"):format(ext_mime[ext] or "image/png", vim.base64.encode(bytes))
    return finish(ctx, opts, nil, uri)
  end
  with_file_name(ctx, opts, ext, function(name)
    if fn.mkdir(dir, "p") == 0 and fn.isdirectory(dir) == 0 then
      return notify("cannot create " .. dir, vim.log.levels.ERROR)
    end
    local path = unique_path(dir, name, ext)
    local ok, err = write_file(path, bytes)
    if not ok then
      return notify("cannot write " .. path .. ": " .. tostring(err), vim.log.levels.ERROR)
    end
    finish(ctx, opts, path, link_path(ctx.buf, opts, path))
  end, default_name)
end

local function from_source(ctx, opts, source)
  if source.kind == "file" then
    if not opts.copy_images then
      return finish(ctx, opts, source.value, link_path(ctx.buf, opts, source.value))
    end
    local bytes = read_file(source.value)
    if not bytes then
      return notify("cannot read " .. source.value, vim.log.levels.ERROR)
    end
    bytes = process(opts, bytes)
    if bytes then
      save_bytes(ctx, opts, bytes, opts.process_cmd ~= "" and opts.extension or ext_of(source.value), fn.fnamemodify(source.value, ":t:r"))
    end
  else
    if not opts.download_images then
      return finish(ctx, opts, nil, source.value)
    end
    local tmp = fn.tempname()
    local res = run { "curl", "-fsSL", "--max-time", "20", "-o", tmp, source.value }
    local bytes = res and res.code == 0 and read_file(tmp)
    os.remove(tmp)
    if not bytes then
      return notify("download failed: " .. source.value, vim.log.levels.ERROR)
    end
    bytes = process(opts, bytes)
    if bytes then
      local ext = opts.process_cmd ~= "" and opts.extension or ext_of((source.value:gsub("[?#].*$", "")))
      save_bytes(ctx, opts, bytes, image_exts[ext] and ext or "png", fn.fnamemodify((source.value:gsub("[?#].*$", "")), ":t:r"))
    end
  end
end

--- Paste an image into the current buffer.
---@param overrides table|nil  option overrides (see config.default)
---@param input string|nil     image path or URL; nil = look at the clipboard
---@param from_visual boolean|nil  replace the last visual selection
---@return boolean started
function M.paste_image(overrides, input, from_visual)
  local buf = api.nvim_get_current_buf()
  if vim.bo[buf].buftype ~= "" or not vim.bo[buf].modifiable then
    notify("this buffer cannot be modified", vim.log.levels.WARN)
    return false
  end
  local opts = resolve_options(buf, overrides)
  local ctx = capture_context(from_visual)
  if input and input ~= "" then
    local source = image_source(input)
    if not source then
      notify("not an image file or URL: " .. input, vim.log.levels.WARN)
      return false
    end
    from_source(ctx, opts, source)
    return true
  end
  local types = clipboard_image_types()
  if #types > 0 then
    local mime = best_type(types)
    local bytes = clipboard_image_bytes(mime)
    if bytes then
      local ext = mime_ext[mime] or "png"
      local processed = process(opts, bytes)
      if processed then
        save_bytes(ctx, opts, processed, opts.process_cmd ~= "" and opts.extension or ext)
        return true
      end
      return false
    end
  end
  local source = image_source(clipboard_text())
  if source then
    from_source(ctx, opts, source)
    return true
  end
  if not backend() then
    notify("no clipboard tool found (wl-paste, xclip, pngpaste or powershell)", vim.log.levels.ERROR)
  else
    notify "no image on the clipboard"
  end
  return false
end

-- ========================
-- Drag and drop
-- ========================
-- A terminal "drop" arrives as a bracketed paste of the file path.
local original_paste = vim.paste
vim.paste = function(lines, phase)
  local dnd = config.default.drag_and_drop
  if dnd.enabled and (phase == -1 or phase == 1) and #lines >= 1 and (#lines == 1 or (#lines == 2 and lines[2] == "")) then
    local mode = api.nvim_get_mode().mode
    local allowed = mode:sub(1, 1) == "n" or (dnd.insert_mode and mode:sub(1, 1) == "i")
    local buf = api.nvim_get_current_buf()
    if allowed and vim.bo[buf].buftype == "" and vim.bo[buf].modifiable and image_source(lines[1]) then
      vim.schedule(function()
        M.paste_image({}, lines[1])
      end)
      return true
    end
  end
  return original_paste(lines, phase)
end

-- ========================
-- User commands
-- ========================
local function command(name, callback, desc, opts)
  api.nvim_create_user_command(name, callback, vim.tbl_extend("force", { desc = desc }, opts or {}))
end

local function parse_value(s)
  if s == "true" then
    return true
  elseif s == "false" then
    return false
  end
  return tonumber(s) or s
end

command(
  "PasteImage",
  function(o)
    local overrides, input = {}, nil
    for _, token in ipairs(o.fargs) do
      local k, v = token:match "^([%w_%.]+)=(.*)$"
      if k then
        local parts = vim.split(k, ".", { plain = true })
        local t = overrides
        for i = 1, #parts - 1 do
          t[parts[i]] = t[parts[i]] or {}
          t = t[parts[i]]
        end
        t[parts[#parts]] = parse_value(v)
      else
        input = input and (input .. " " .. token) or token
      end
    end
    M.paste_image(overrides, input, o.range > 0)
  end,
  "Paste an image from the clipboard, a path or a URL: :PasteImage [path|url] [key=value ...]",
  {
    nargs = "*",
    range = true,
    complete = "file",
  }
)

command("ImgClipConfig", function()
  local ft = vim.bo.filetype
  notify(vim.inspect(resolve_options(api.nvim_get_current_buf())) .. "\n(filetype: " .. ft .. ")")
end, "Show the img-clip options that apply to this buffer")

command("ImgClipDebug", function()
  local types = clipboard_image_types()
  local text = clipboard_text()
  notify(table.concat({
    "backend: " .. tostring(backend()),
    "image types: " .. (#types > 0 and table.concat(types, ", ") or "none"),
    "text source: " .. vim.inspect(image_source(text)),
  }, "\n"))
end, "Show what img-clip sees on the clipboard")

M._internal = { image_source = image_source, url_encode = url_encode, clean_dropped = clean_dropped }

api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  callback = function()
    vim.paste = original_paste
  end,
})
