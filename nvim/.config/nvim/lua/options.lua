-- options.lua
local opt = vim.opt
local cmd = vim.cmd

-- ========================
-- Vim Commands
-- ========================
cmd [[
let g:netrw_liststyle = 1
let g:netrw_banner = 0
let g:netrw_preview = 1
]]

-- ========================
-- Disable providers
-- ========================
local providers = { "node", "perl", "ruby" }
for _, provider in ipairs(providers) do
  vim.g["loaded_" .. provider .. "_provider"] = 0
end

-- ========================
-- Boolean options
-- ========================
local bool_opts = {
  backup = false,
  writebackup = false,
  swapfile = false,
  undofile = true,
  cursorline = true,
  number = true,
  relativenumber = true,
  wrap = false,
  smartindent = true,
  smoothscroll = true,
  showmode = false,
  title = true,
  foldenable = true,
  termguicolors = true,
  linebreak = true,
  splitbelow = true,
  splitright = true,
  ignorecase = true,
  smartcase = true,
}
for k, v in pairs(bool_opts) do
  opt[k] = v
end

-- ========================
-- Number options
-- ========================
local num_opts = {
  timeoutlen = 300,
  updatetime = 300,
  scrolloff = 8,
  sidescrolloff = 8,
  shiftwidth = 2,
  tabstop = 2,
  numberwidth = 4,
  cmdheight = 1,
  pumheight = 10,
  foldlevel = 99,
  foldlevelstart = 99,
  laststatus = 3,
}
for k, v in pairs(num_opts) do
  opt[k] = v
end

-- ========================
-- String options
-- ========================
local str_opts = {
  clipboard = "unnamedplus",
  fileencoding = "utf-8",
  signcolumn = "yes",
  shell = "zsh",
  mouse = "",
  inccommand = "split",
  winborder = "rounded",
  foldmethod = "expr",
  foldexpr = "v:lua.vim.treesitter.foldexpr()",
  foldcolumn = "1",
  completeopt = "menuone,noselect",
  titlestring = (vim.g.neovide and "Neovide" or "Neovim") .. " - %t (%{expand('%:p:h')})",
}
for k, v in pairs(str_opts) do
  opt[k] = v
end

-- ========================
-- Append / remove options
-- ========================
opt.shortmess:append "c"
opt.whichwrap:append "<,>,[,],h,l"
opt.iskeyword:append "-"
opt.formatoptions:remove { "c", "r", "o" }
opt.fillchars = { eob = " ", foldopen = "▾", foldclose = "▸" }

-- ==========
-- Filetypes
-- ==========
-- Register filetype names that LSP configs list but Neovim doesn't know,
-- so `:checkhealth vim.lsp` stops warning about them. The dummy "_ft_"
-- extensions match no real files, so existing detection isn't overridden
-- (e.g. .erb stays eruby and .hbs stays handlebars).
local lsp_only_filetypes = {
  -- clangd
  "c.doxygen",
  "cpp.doxygen",
  -- htmx
  "aspnetcorerazor",
  "astro-markdown",
  "django-html",
  "edge",
  "ejs",
  "erb",
  "gohtml",
  "gohtmltmpl",
  "hbs",
  "html-eex",
  "jade",
  "leaf",
  "njk",
  "nunjucks",
  "slim",
  "reason",
  -- qmlls
  "qmljs",
}

local dummy_extensions = {}
for _, ft in ipairs(lsp_only_filetypes) do
  dummy_extensions["_ft_" .. ft] = ft
end
vim.filetype.add { extension = dummy_extensions }

-- No official MDX Treesitter parser: use the markdown parser,
-- with davidmh/mdx.nvim supplying the extra MDX queries.
vim.treesitter.language.register("markdown", "mdx")
