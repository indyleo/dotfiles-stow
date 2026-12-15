-- plugin/debug.lua
-- Debugging with nvim-dap + dap-ui. Does nothing until the plugins are installed

local ok, dap = pcall(require, "dap")
if not ok then
  return
end

-- ── UI ───────────────────────────────────────────────────────────────────
local ui_ok, dapui = pcall(require, "dapui")
if ui_ok then
  dapui.setup()
  dap.listeners.before.attach.dapui_config = dapui.open
  dap.listeners.before.launch.dapui_config = dapui.open
  dap.listeners.before.event_terminated.dapui_config = dapui.close
  dap.listeners.before.event_exited.dapui_config = dapui.close
end

vim.fn.sign_define("DapBreakpoint", { text = "●", texthl = "DiagnosticError" })
vim.fn.sign_define("DapBreakpointCondition", { text = "◆", texthl = "DiagnosticWarn" })
vim.fn.sign_define("DapStopped", { text = "▶", texthl = "DiagnosticOk", linehl = "Visual" })

-- ── Adapters ─────────────────────────────────────────────────────────────
-- Mason puts its bin directory on PATH, so these resolve once installed.

-- C / C++ / Rust (codelldb)
dap.adapters.codelldb = {
  type = "server",
  port = "${port}",
  executable = { command = "codelldb", args = { "--port", "${port}" } },
}
local function ask_executable()
  return vim.fn.input("Executable: ", vim.fn.getcwd() .. "/", "file")
end
local native = {
  {
    name = "Launch executable",
    type = "codelldb",
    request = "launch",
    program = ask_executable,
    cwd = "${workspaceFolder}",
    stopOnEntry = false,
  },
}
dap.configurations.c = native
dap.configurations.cpp = native
dap.configurations.rust = native

-- Go (delve)
dap.adapters.delve = {
  type = "server",
  port = "${port}",
  executable = { command = "dlv", args = { "dap", "-l", "127.0.0.1:${port}" } },
}
dap.configurations.go = {
  { type = "delve", name = "Debug file", request = "launch", program = "${file}" },
  { type = "delve", name = "Debug package tests", request = "launch", mode = "test", program = "${fileDirname}" },
}

-- Python (debugpy installed by Mason)
local py_ok, dap_python = pcall(require, "dap-python")
if py_ok then
  local debugpy_python = vim.fn.stdpath "data" .. "/mason/packages/debugpy/venv/bin/python"
  if vim.uv.fs_stat(debugpy_python) then
    dap_python.setup(debugpy_python)
  end
end
