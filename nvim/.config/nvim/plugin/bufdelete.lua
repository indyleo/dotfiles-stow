-- Safe buffer deletion commands. Window replacement is shared with bufferline.
if vim.g.loaded_bufdelete_plugin then
  return
end
vim.g.loaded_bufdelete_plugin = true

local api = vim.api
local buffers = require("helpers.buffer-manager")

local function delete_current(force)
  return buffers.delete_current({
    force = force,
    require_listed = true,
    check_modified = true,
    modified_message = "Buffer has unsaved changes. Use :Bdelete! to force.",
  })
end

local function wipeout_current(force)
  return buffers.delete_current({
    force = force,
    unload = true,
    require_listed = true,
    check_modified = true,
    modified_message = "Buffer has unsaved changes. Use :Bwipeout! to force.",
  })
end

local function delete_by_target(target, force)
  local buf = buffers.resolve_target(target)
  if buf == -1 or not api.nvim_buf_is_valid(buf) then
    vim.notify("Invalid buffer: " .. tostring(target), vim.log.levels.ERROR)
    return false
  end
  return buffers.delete(buf, { force = force })
end

api.nvim_create_user_command("Bdelete", function(opts)
  if opts.args ~= "" then
    delete_by_target(opts.args, opts.bang)
  else
    delete_current(opts.bang)
  end
end, {
  bang = true,
  nargs = "?",
  complete = "buffer",
  desc = "Delete buffer without closing windows",
})

api.nvim_create_user_command("Bwipeout", function(opts)
  wipeout_current(opts.bang)
end, {
  bang = true,
  desc = "Wipeout buffer without closing windows",
})
