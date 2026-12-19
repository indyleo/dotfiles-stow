-- yazi.lua
if vim.g.loaded_yazi_plugin then
  return
end
vim.g.loaded_yazi_plugin = true

local api, fn = vim.api, vim.fn
local uv = vim.uv or vim.loop

local yazi_win = nil
local yazi_buf = nil
local yazi_job = nil

local function normalize_path(path)
  if not path or path == "" then
    return nil
  end

  local resolved = uv.fs_realpath(path) or fn.fnamemodify(path, ":p")

  if resolved:sub(-1) == "/" and #resolved > 1 then
    resolved = resolved:sub(1, -2)
  end

  return resolved
end

local function get_float_dimensions()
  local max_width = math.max(1, vim.o.columns - 2)
  local max_height = math.max(1, vim.o.lines - vim.o.cmdheight - 2)

  local width = math.min(max_width, math.max(1, math.floor(vim.o.columns * 0.9)))
  local height = math.min(max_height, math.max(1, math.floor(max_height * 0.9)))

  return {
    width = width,
    height = height,
    row = math.max(0, math.floor((max_height - height) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
  }
end

local function close_yazi(stop_job)
  local win, job = yazi_win, yazi_job

  yazi_win, yazi_buf, yazi_job = nil, nil, nil

  if stop_job and job and job > 0 then
    pcall(fn.jobstop, job)
  end

  if win and api.nvim_win_is_valid(win) then
    pcall(api.nvim_win_close, win, true)
  end
end

local function resize_yazi()
  if not yazi_win or not api.nvim_win_is_valid(yazi_win) then
    return
  end

  local size = get_float_dimensions()

  pcall(api.nvim_win_set_config, yazi_win, {
    relative = "editor",
    width = size.width,
    height = size.height,
    row = size.row,
    col = size.col,
  })
end

local function open_yazi_in_float(opts)
  opts = opts or {}

  if fn.executable "yazi" == 0 then
    vim.notify("yazi not found in PATH", vim.log.levels.ERROR)
    return
  end

  if yazi_win and api.nvim_win_is_valid(yazi_win) then
    api.nvim_set_current_win(yazi_win)
    return
  end

  local start_dir = normalize_path(opts.start_dir or fn.getcwd())

  if not start_dir or fn.isdirectory(start_dir) == 0 then
    vim.notify("Invalid Yazi starting directory", vim.log.levels.ERROR)
    return
  end

  local size = get_float_dimensions()
  local origin_win = api.nvim_get_current_win()

  local buf = api.nvim_create_buf(false, true)
  yazi_buf = buf

  api.nvim_set_option_value("filetype", "yazi", { buf = buf })
  api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
  api.nvim_set_option_value("swapfile", false, { buf = buf })

  local win = api.nvim_open_win(buf, true, {
    relative = "editor",
    width = size.width,
    height = size.height,
    row = size.row,
    col = size.col,
    border = "rounded",
    style = "minimal",
  })

  yazi_win = win

  api.nvim_set_option_value("winhl", "Normal:Normal,FloatBorder:FloatBorder", { win = win })

  local cache_dir = fn.stdpath "cache"
  fn.mkdir(cache_dir, "p")

  local cwd_file = cache_dir .. "/yazi_cwd"
  local chooser_file = cache_dir .. "/yazi_selection"

  -- Prevent stale results from previous sessions.
  os.remove(cwd_file)
  os.remove(chooser_file)

  local function set_cwd(new_dir)
    local normalized_new = normalize_path(new_dir)

    if not normalized_new or fn.isdirectory(normalized_new) == 0 then
      return
    end

    local normalized_current = normalize_path(fn.getcwd())

    if normalized_current ~= normalized_new then
      vim.cmd("cd " .. fn.fnameescape(normalized_new))

      api.nvim_echo({
        { " cwd: " .. normalized_new, "Directory" },
      }, false, {})
    end
  end

  local function open_file(file_path)
    if not file_path or file_path == "" then
      return
    end

    local absolute_path = fn.fnamemodify(file_path, ":p")

    if fn.filereadable(absolute_path) ~= 1 and fn.isdirectory(absolute_path) ~= 1 then
      vim.notify("Selected path does not exist: " .. absolute_path, vim.log.levels.WARN)
      return
    end

    local file_dir = fn.fnamemodify(absolute_path, ":h")
    set_cwd(file_dir)

    if origin_win and api.nvim_win_is_valid(origin_win) then
      api.nvim_set_current_win(origin_win)
    end

    vim.cmd("edit " .. fn.fnameescape(absolute_path))
  end

  local job_id = fn.termopen({
    "yazi",
    "--cwd-file",
    cwd_file,
    "--chooser-file",
    chooser_file,
    start_dir,
  }, {
    cwd = start_dir,

    on_exit = function(_, exit_code)
      vim.schedule(function()
        -- Ignore callbacks from older Yazi instances.
        if yazi_buf ~= buf then
          return
        end

        local final_cwd

        local cwd_handle = io.open(cwd_file, "r")

        if cwd_handle then
          final_cwd = cwd_handle:read "*l"
          cwd_handle:close()
          os.remove(cwd_file)
        end

        if final_cwd and final_cwd ~= "" then
          set_cwd(final_cwd)
        end

        local selected = {}
        local selection_handle = io.open(chooser_file, "r")

        if selection_handle then
          for line in selection_handle:lines() do
            local trimmed = vim.trim(line)

            if trimmed ~= "" then
              local absolute = fn.fnamemodify(trimmed, ":p")

              if fn.filereadable(absolute) == 1 then
                selected[#selected + 1] = absolute
              end
            end
          end

          selection_handle:close()
          os.remove(chooser_file)
        end

        local win = yazi_win
        yazi_win, yazi_buf, yazi_job = nil, nil, nil

        if win and api.nvim_win_is_valid(win) then
          pcall(api.nvim_win_close, win, true)
        end

        if #selected > 0 then
          open_file(selected[1])

          if #selected > 1 then
            for i = 2, #selected do
              vim.cmd("argadd " .. fn.fnameescape(selected[i]))
            end

            vim.notify(string.format("Added %d additional files to arglist", #selected - 1), vim.log.levels.INFO)
          end
        elseif origin_win and api.nvim_win_is_valid(origin_win) then
          api.nvim_set_current_win(origin_win)
        end

        if exit_code ~= 0 then
          vim.notify("Yazi exited with code " .. tostring(exit_code), vim.log.levels.WARN)
        end
      end)
    end,
  })

  if type(job_id) ~= "number" or job_id <= 0 then
    vim.notify("Failed to start Yazi", vim.log.levels.ERROR)
    close_yazi(false)

    if origin_win and api.nvim_win_is_valid(origin_win) then
      api.nvim_set_current_win(origin_win)
    end

    return
  end

  yazi_job = job_id

  local function map(lhs, desc)
    vim.keymap.set("t", lhs, function()
      close_yazi(true)

      if origin_win and api.nvim_win_is_valid(origin_win) then
        api.nvim_set_current_win(origin_win)
      end
    end, {
      buffer = buf,
      silent = true,
      nowait = true,
      desc = desc,
    })
  end

  map("<Esc>", "Close Yazi")
  map("<C-q>", "Close Yazi")

  vim.cmd "startinsert"
end

api.nvim_create_autocmd("VimResized", {
  callback = resize_yazi,
  desc = "Resize Yazi floating window",
})

api.nvim_create_autocmd({ "WinClosed", "BufWipeout" }, {
  callback = function()
    if yazi_win and not api.nvim_win_is_valid(yazi_win) then
      local job = yazi_job

      yazi_win, yazi_buf, yazi_job = nil, nil, nil

      if job and job > 0 then
        pcall(fn.jobstop, job)
      end
    elseif yazi_buf and not api.nvim_buf_is_valid(yazi_buf) then
      close_yazi(true)
    end
  end,
  desc = "Clean up Yazi state when its window or buffer closes",
})

api.nvim_create_user_command("Yazi", function(cmd_opts)
  open_yazi_in_float {
    start_dir = cmd_opts.args ~= "" and cmd_opts.args or nil,
  }
end, {
  nargs = "?",
  complete = "dir",
  desc = "Open Yazi in floating window (optional: specify directory)",
})

return {
  open = open_yazi_in_float,
}
