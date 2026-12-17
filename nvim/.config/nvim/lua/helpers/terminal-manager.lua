-- lua/terminal-manager.lua
-- Shared floating terminal manager. plugin/terminal.lua loads this module.
------------------------------------------------------------
-- State
------------------------------------------------------------
local M = {}
package.loaded["terminal-manager"] = M

local termstate = { floating = { buf = -1, win = -1 } }
local gitstate = { floating = { buf = -1, win = -1 } }
local claudestate = { floating = { buf = -1, win = -1 }, server_job_id = nil }
local cmdstate = { floating = { buf = -1, win = -1 } }
local foreverstate = { floating = { buf = -1, win = -1 } }

------------------------------------------------------------
-- Helpers
------------------------------------------------------------
local function is_git_repo()
  local output = vim.fn.systemlist { "sh", "-c", "git rev-parse --is-inside-work-tree" }
  return vim.v.shell_error == 0 and output[1] == "true"
end

local function get_float_dimensions()
  local width = math.floor(vim.o.columns * 0.8)
  local height = math.floor(vim.o.lines * 0.8)

  return {
    width = width,
    height = height,
    col = math.floor((vim.o.columns - width) / 2),
    row = math.floor((vim.o.lines - height) / 2),
  }
end

local function create_floating_window(opts)
  opts = opts or {}

  local size = get_float_dimensions()

  local width = opts.width or size.width
  local height = opts.height or size.height
  local col = math.floor((vim.o.columns - width) / 2)
  local row = math.floor((vim.o.lines - height) / 2)

  local buf
  if vim.api.nvim_buf_is_valid(opts.buf) then
    buf = opts.buf
  else
    buf = vim.api.nvim_create_buf(false, true)
  end

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    col = col,
    row = row,
    style = "minimal",
    border = "rounded",
  })

  return { buf = buf, win = win }
end

local function resize_floating_window(win)
  if not vim.api.nvim_win_is_valid(win) then
    return
  end

  local size = get_float_dimensions()

  vim.api.nvim_win_set_config(win, {
    relative = "editor",
    width = size.width,
    height = size.height,
    col = size.col,
    row = size.row,
  })
end

------------------------------------------------------------
-- Terminal: Toggle general terminal
------------------------------------------------------------
local function toggle_terminal()
  if not vim.api.nvim_win_is_valid(termstate.floating.win) then
    termstate.floating = create_floating_window { buf = termstate.floating.buf }
    if vim.bo[termstate.floating.buf].buftype ~= "terminal" then
      vim.cmd "terminal"
    end
    vim.cmd "startinsert"
  else
    vim.api.nvim_win_hide(termstate.floating.win)
  end
end

------------------------------------------------------------
-- Terminal: Git terminal
------------------------------------------------------------
local function toggle_git()
  if not is_git_repo() then
    vim.notify("Not in a git repo", vim.log.levels.WARN)
    return
  end

  if not vim.api.nvim_win_is_valid(gitstate.floating.win) then
    gitstate.floating = create_floating_window { buf = gitstate.floating.buf }
    if vim.bo[gitstate.floating.buf].buftype ~= "terminal" then
      vim.fn.termopen { "sh", "-c", "lazygit" }
    end
    vim.cmd "startinsert"

    vim.defer_fn(function()
      if vim.api.nvim_win_is_valid(gitstate.floating.win) then
        vim.api.nvim_set_current_win(gitstate.floating.win)
        vim.cmd "startinsert"
      end
    end, 50)
  else
    vim.api.nvim_win_hide(gitstate.floating.win)
  end
end

------------------------------------------------------------
-- Terminal: Claude terminal
------------------------------------------------------------
local function open_claude_window()
  if not vim.api.nvim_win_is_valid(claudestate.floating.win) then
    claudestate.floating = create_floating_window { buf = claudestate.floating.buf }

    if vim.bo[claudestate.floating.buf].buftype ~= "terminal" then
      vim.fn.termopen { "sh", "-c", 'ANTHROPIC_AUTH_TOKEN="freecc" ANTHROPIC_BASE_URL="http://localhost:8082" claude' }
    end

    vim.cmd "startinsert"

    vim.defer_fn(function()
      if vim.api.nvim_win_is_valid(claudestate.floating.win) then
        vim.api.nvim_set_current_win(claudestate.floating.win)
        vim.cmd "startinsert"
      end
    end, 50)
  else
    vim.api.nvim_win_hide(claudestate.floating.win)
  end
end

local function toggle_claude()
  -- 1. If the server is already running in this Neovim session, just open
  -- the window immediately -- no need to wait for anything.
  if claudestate.server_job_id then
    open_claude_window()
    return
  end

  -- 2. Start the server silently in the background.
  claudestate.server_job_id = vim.fn.jobstart({ "fcc-server" }, {
    -- Clear the job ID if the server crashes/exits so it can be restarted
    on_exit = function()
      claudestate.server_job_id = nil
    end,
  })

  -- 3. Poll for the server to come up instead of blocking the entire
  -- Neovim UI with `sleep`. Checks every 150ms for up to ~1.5s, then opens
  -- the window regardless -- if the server genuinely never came up, the
  -- CLI itself will surface a connection error inside the terminal.
  local attempts, max_attempts = 0, 10
  local function wait_for_server()
    attempts = attempts + 1
    vim.system({ "curl", "-s", "-o", "/dev/null", "-w", "%{http_code}", "http://localhost:8082" }, {}, function(res)
      local ready = res.code == 0
      vim.schedule(function()
        if ready or attempts >= max_attempts then
          open_claude_window()
        else
          vim.defer_fn(wait_for_server, 150)
        end
      end)
    end)
  end
  wait_for_server()
end

------------------------------------------------------------
-- Terminal: Run command once
------------------------------------------------------------
local function command_run(cmd)
  if not vim.api.nvim_win_is_valid(cmdstate.floating.win) then
    cmdstate.floating = create_floating_window { buf = cmdstate.floating.buf }
    if vim.bo[cmdstate.floating.buf].buftype ~= "terminal" then
      vim.fn.termopen { "sh", "-c", cmd }
    end
    vim.cmd "startinsert"
    vim.defer_fn(function()
      if vim.api.nvim_win_is_valid(cmdstate.floating.win) then
        vim.api.nvim_set_current_win(cmdstate.floating.win)
        vim.cmd "startinsert"
      end
    end, 50)
  end
end

--- Run a shell command in the shared floating command terminal.
---@param cmd string
function M.run(cmd)
  assert(type(cmd) == "string" and cmd ~= "", "terminal-manager.run expects a command")
  command_run(cmd)
end

------------------------------------------------------------
-- Terminal: Run command forever (toggle)
------------------------------------------------------------
local function command_run_forever(cmd)
  if not vim.api.nvim_win_is_valid(foreverstate.floating.win) then
    foreverstate.floating = create_floating_window { buf = foreverstate.floating.buf }
    if vim.bo[foreverstate.floating.buf].buftype ~= "terminal" then
      vim.fn.termopen { "sh", "-c", cmd }
    end
    vim.cmd "startinsert"
    vim.defer_fn(function()
      if vim.api.nvim_win_is_valid(foreverstate.floating.win) then
        vim.api.nvim_set_current_win(foreverstate.floating.win)
        vim.cmd "startinsert"
      end
    end, 50)
  else
    vim.api.nvim_win_hide(foreverstate.floating.win)
  end
end

------------------------------------------------------------
-- Autocommands
------------------------------------------------------------

local mkau = vim.api.nvim_create_autocmd

mkau("VimResized", {
  callback = function()
    resize_floating_window(termstate.floating.win)
    resize_floating_window(gitstate.floating.win)
    resize_floating_window(claudestate.floating.win)
    resize_floating_window(cmdstate.floating.win)
    resize_floating_window(foreverstate.floating.win)
  end,
})

------------------------------------------------------------
-- User Commands
------------------------------------------------------------
local mkcmd = vim.api.nvim_create_user_command

mkcmd("ToggleTerminal", toggle_terminal, {
  nargs = 0,
  desc = "Toggle general floating terminal",
})

mkcmd("ToggleGit", toggle_git, {
  nargs = 0,
  desc = "Toggle lazygit terminal",
})

mkcmd("ToggleClaude", toggle_claude, {
  nargs = 0,
  desc = "Toggle Claude terminal",
})

mkcmd("CommandRun", function(args)
  command_run(args.args)
end, {
  nargs = "+",
  complete = "shellcmd",
  desc = "Run a shell command in a floating terminal",
})

mkcmd("CommandRunForever", function(args)
  command_run_forever(args.args)
end, {
  nargs = "+",
  complete = "shellcmd",
  desc = "Run a command repeatedly in a floating terminal",
})
return M
