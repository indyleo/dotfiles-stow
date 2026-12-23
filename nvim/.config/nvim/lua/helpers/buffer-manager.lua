-- Shared buffer deletion and window-preservation logic for the bufferline and :Bdelete.
local api, fn = vim.api, vim.fn
local M = {}

local function is_valid(buf, require_listed)
  return type(buf) == "number"
    and api.nvim_buf_is_valid(buf)
    and (not require_listed or vim.bo[buf].buflisted)
end

local function get_alternate_buffer(current, preferred)
  if is_valid(preferred, true) and preferred ~= current then
    return preferred
  end

  local alternate = fn.bufnr "#"
  if is_valid(alternate, true) and alternate ~= current then
    return alternate
  end

  for _, buf in ipairs(api.nvim_list_bufs()) do
    if is_valid(buf, true) and buf ~= current then
      return buf
    end
  end
end

local function switch_windows(buf, alternate)
  for _, win in ipairs(fn.win_findbuf(buf)) do
    if fn.win_gettype(win) == "" then
      if alternate then
        api.nvim_win_set_buf(win, alternate)
      else
        api.nvim_win_set_buf(win, api.nvim_create_buf(true, false))
      end
    end
  end
end

local function has_unsaved_changes(buf)
  return vim.bo[buf].modified and vim.bo[buf].buftype == ""
end

-- Delete a buffer without closing its normal windows.
-- Options: force, unload, alternate, require_listed, check_modified,
-- and silent_modified. Returns true on success, false otherwise.
function M.delete(buf, opts)
  opts = opts or {}
  local force = opts.force == true

  if not is_valid(buf, opts.require_listed == true) then
    if not opts.silent_invalid then
      vim.notify("Buffer is not valid or not listed", vim.log.levels.WARN)
    end
    return false
  end

  if opts.check_modified and has_unsaved_changes(buf) and not force then
    if not opts.silent_modified then
      vim.notify(opts.modified_message or "Buffer has unsaved changes", vim.log.levels.WARN)
    end
    return false
  end

  local alternate = get_alternate_buffer(buf, opts.alternate)
  switch_windows(buf, alternate)

  local delete_opts = { force = force }
  if opts.unload then
    delete_opts.unload = true
  end

  local ok, err = pcall(api.nvim_buf_delete, buf, delete_opts)
  if not ok then
    vim.notify("Failed to delete buffer: " .. tostring(err), vim.log.levels.ERROR)
    return false
  end

  return true
end

function M.delete_current(opts)
  return M.delete(api.nvim_get_current_buf(), opts)
end

function M.resolve_target(target)
  if type(target) == "number" then
    return target
  elseif type(target) == "string" then
    return fn.bufnr(target)
  end
  return api.nvim_get_current_buf()
end

return M
