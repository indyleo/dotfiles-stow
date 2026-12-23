-- rust.lua
local keymap = vim.keymap.set
local bufnr = vim.api.nvim_get_current_buf()
local rsopts = function(desc)
  return { desc = "Rust: " .. desc, buffer = bufnr, noremap = true, silent = true }
end

keymap("n", "<leader>rb", "<cmd>Cargo build<CR>", rsopts "Cargo build")
keymap("n", "<leader>rr", "<cmd>Cargo run<CR>", rsopts "Cargo run")
keymap("n", "<leader>rc", "<cmd>Cargo check<CR>", rsopts "Cargo check")
