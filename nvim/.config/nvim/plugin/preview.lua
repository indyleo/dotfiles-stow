-- One set of triggers for every "preview what's under the cursor" popup.
-- image-hover, mermaid-render and pdf-preview do the rendering and expose
-- `hooks`; only this file listens for cursor, mouse and mode events.
if vim.g.loaded_preview then
  return
end
vim.g.loaded_preview = true

local api = vim.api
local enabled = true

local function run(hook, ...)
  for _, name in ipairs { "image-hover", "mermaid-render", "pdf-preview" } do
    local mod = package.loaded[name]
    local fn = type(mod) == "table" and mod.hooks and mod.hooks[hook]
    if fn then
      local ok, err = pcall(fn, ...)
      if not ok then
        vim.notify_once(name .. ": " .. tostring(err), vim.log.levels.ERROR)
      end
    end
  end
end

local group = api.nvim_create_augroup("Preview", { clear = true })
local function on(events, callback)
  api.nvim_create_autocmd(events, { group = group, callback = callback })
end

on("CursorMoved", function()
  run "moved"
end)
on({ "InsertEnter", "BufLeave", "WinLeave", "WinScrolled", "VimResized", "TextChanged" }, function(ev)
  -- the PDF viewer redraws itself on resize/scroll rather than closing
  if ev.event == "InsertEnter" or ev.event == "BufLeave" or ev.event == "WinLeave" then
    run "close"
  else
    for _, name in ipairs { "image-hover", "mermaid-render" } do
      local mod = package.loaded[name]
      if mod and mod.hooks then
        mod.hooks.close()
      end
    end
  end
end)
on("ModeChanged", function()
  if vim.fn.mode() ~= "n" then
    run "close"
  end
end)
on("InsertLeave", function()
  run "insert_leave"
end)

-- Only does anything when a source's `trigger` is "mouse" or "both".
vim.keymap.set("n", "<MouseMove>", function()
  run "mouse"
end, { silent = true, desc = "Preview: mouse hover" })

api.nvim_create_user_command("PreviewToggle", function()
  enabled = not enabled
  if not enabled then
    run "close"
  end
  run("toggle", enabled)
  vim.notify("Previews " .. (enabled and "enabled" or "disabled"))
end, { desc = "Toggle image, mermaid and PDF previews" })
