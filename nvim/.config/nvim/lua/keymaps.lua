-- keymaps.lua
local keymap = vim.keymap.set

local function opts(desc)
  return { noremap = true, silent = true, desc = desc }
end

-- `extra` is optional and merged into the options, e.g. { buffer = bufnr }.
local function map(modes, lhs, rhs, desc, extra)
  keymap(modes, lhs, rhs, vim.tbl_extend("force", opts(desc), extra or {}))
end

-- Leader key
map("", "<Space>", "<Nop>", "Disable space")
vim.g.mapleader = " "
vim.g.maplocalleader = " "

-- General keymaps ------------------------------------------------------------

-- Disable arrow keys in normal and visual modes
for _, key in ipairs { "<Up>", "<Down>", "<Left>", "<Right>" } do
  map({ "n", "v", "x" }, key, "<Nop>", "Disable " .. key)
end

-- Window navigation
for _, k in pairs { h = "h", j = "j", k = "k", l = "l" } do
  map("n", "<C-" .. k .. ">", "<C-w>" .. k, "Move to window " .. k)
end

-- Resize splits
local resize_map = { h = "+2", l = "-2", j = "+2", k = "-2" }
for k, v in pairs(resize_map) do
  local cmd = (k == "h" or k == "l") and ":vertical resize " .. v .. "<CR>" or ":resize " .. v .. "<CR>"
  map("n", "<M-" .. k .. ">", cmd, "Resize " .. k)
end
map("n", "<M-=>", "<C-w>=", "Equalize window sizes")

-- Master/stack tiling (plugin/tile.lua)
map("n", "<M-CR>", ":TileSpawn<CR>", "Vertical split")
map("n", "<M-q>", ":close!<CR>", "Close split")
map("n", "<leader>wm", ":TileSwapMaster<CR>", "Tile: swap with master")
map("n", "<leader>wf", ":TileFocus<CR>", "Tile: focus master/stack")
map("n", "<leader>we", ":TileEqualize<CR>", "Tile: re-equalize stack")
map("n", "<leader>wp", ":TilePick<CR>", "Tile: pick window")
map("n", "<leader>ws", ":TilePickSwap<CR>", "Tile: swap buffers with picked window")
map("n", "<leader>wM", ":TilePickMaster<CR>", "Tile: make picked window the master")
map("n", "<leader>wc", ":TilePickClose<CR>", "Tile: close picked window")

-- Buffer navigation
map("n", "<S-l>", ":BufferLineCycleNext<CR>", "Next buffer")
map("n", "<S-h>", ":BufferLineCyclePrev<CR>", "Previous buffer")
map("n", "<S-q>", ":Bdelete!<CR>", "Delete buffer")

-- Bufferline (plugin/bufferline.lua)
map("n", "<M-.>", ":BufferLineMoveNext<CR>", "Buffer: move right")
map("n", "<M-,>", ":BufferLineMovePrev<CR>", "Buffer: move left")
map("n", "gb", ":BufferLinePick<CR>", "Buffer: pick")
map("n", "gB", ":BufferLinePickClose<CR>", "Buffer: pick to close")
for i = 1, 9 do
  map("n", "<leader>B" .. i, ":BufferLineGoToBuffer " .. i .. "<CR>", "Buffer: go to " .. i)
end
map("n", "<leader>B0", ":BufferLineGoToBuffer -1<CR>", "Buffer: go to last")
map("n", "<leader>Bp", ":BufferLineTogglePin<CR>", "Buffer: pin/unpin")
map("n", "<leader>Bo", ":BufferLineCloseOthers<CR>", "Buffer: close others")
map("n", "<leader>Bh", ":BufferLineCloseLeft<CR>", "Buffer: close to the left")
map("n", "<leader>Bl", ":BufferLineCloseRight<CR>", "Buffer: close to the right")
map("n", "<leader>Bn", ":BufferLineSortByName<CR>", "Buffer: sort by name")
map("n", "<leader>Be", ":BufferLineSortByExtension<CR>", "Buffer: sort by extension")
map("n", "<leader>Bd", ":BufferLineSortByDirectory<CR>", "Buffer: sort by directory")

-- Sticky context (plugin/treesitter-context.lua)
map("n", "[c", function()
  if vim.wo.diff then
    vim.cmd("normal! " .. vim.v.count1 .. "[c") -- keep "previous change" in diffs
  else
    vim.cmd("TSContextGoUp " .. vim.v.count1)
  end
end, "Context: jump to enclosing scope")
map("n", "<leader>cp", ":TSContextPick<CR>", "Context: pick line")
map("n", "<leader>ct", ":TSContextToggle<CR>", "Context: toggle")

-- Outline (plugin/aerial.lua)
map("n", "<leader>oo", ":AerialToggle<CR>", "Outline: toggle")
map("n", "<leader>of", ":AerialFocus<CR>", "Outline: focus / back to source")
map("n", "<leader>og", ":AerialGo<CR>", "Outline: pick symbol")
map("n", "]o", function()
  vim.cmd("AerialNext " .. vim.v.count1)
end, "Outline: next symbol")
map("n", "[o", function()
  vim.cmd("AerialPrev " .. vim.v.count1)
end, "Outline: previous symbol")

-- Outline: act on the symbol around the cursor in the source window, with or
-- without the outline open (plugin/aerial.lua).
map("n", "<leader>oc", ":AerialComment<CR>", "Outline: toggle comment on the scope around the cursor")
map("n", "<leader>oz", ":AerialFold toggle<CR>", "Outline: toggle the fold of the symbol around the cursor")
map("n", "<leader>ov", ":AerialSelect scope<CR>", "Outline: select the scope around the cursor")
map("n", "<leader>oy", ":AerialYank scope<CR>", "Outline: yank the scope around the cursor")

-- Inside the outline: act on the symbol under its cursor. Free keys only; the
-- outline itself (aerial.lua) keeps <CR> <C-v> <C-s> p o l h f r a q ? <Esc> za zo zc zR zM.
vim.api.nvim_create_autocmd("FileType", {
  pattern = "aerial",
  group = vim.api.nvim_create_augroup("AerialKeymaps", { clear = true }),
  callback = function(ev)
    local function outline(lhs, rhs, desc)
      map("n", lhs, rhs, "Outline: " .. desc, { buffer = ev.buf, nowait = true })
    end

    outline("c", ":AerialComment<CR>", "comment / uncomment scope")
    outline("v", ":AerialSelect name<CR>", "select symbol name in source")
    outline("V", ":AerialSelect scope<CR>", "select scope in source")
    outline("y", ":AerialYank scope<CR>", "yank scope")
    outline("Y", ":AerialYank name<CR>", "yank symbol name")
    outline("dd", ":AerialDelete<CR>", "delete scope")
    outline("R", ":AerialRename<CR>", "rename symbol (LSP)")
    outline("zA", ":AerialFold toggle<CR>", "toggle source fold")
    outline("zO", ":AerialFold open<CR>", "open source fold")
    outline("zC", ":AerialFold close<CR>", "close source fold")
    outline("zD", ":AerialFold delete<CR>", "delete source fold")
  end,
})

-- Reference highlighting (plugin/illuminate.lua)
map("n", "]r", function()
  vim.cmd("IlluminateNext " .. vim.v.count1)
end, "Reference: next")
map("n", "[r", function()
  vim.cmd("IlluminatePrev " .. vim.v.count1)
end, "Reference: previous")
map({ "o", "x" }, "ir", ":<C-u>IlluminateSelect<CR>", "Reference: text object")
map("n", "<leader>ci", ":IlluminateToggle<CR>", "Reference highlight: toggle")

-- Rainbow delimiters (plugin/rainbow-delimiters.lua)
map("n", "<leader>cR", ":RainbowToggle<CR>", "Rainbow delimiters: toggle")

-- Treesitter text objects (plugin/textobjects.lua)
local textobjects = {
  f = "function",
  c = "class",
  a = "parameter",
  i = "conditional",
  l = "loop",
  ["/"] = "comment",
}
for key, object in pairs(textobjects) do
  for _, kind in ipairs { "inner", "outer" } do
    map({ "x", "o" }, (kind == "inner" and "i" or "a") .. key, function()
      vim.cmd(("TextObjSelect %s %s %d"):format(object, kind, vim.v.count1))
    end, ("Text object: %s %s"):format(kind, object))
  end
end

local function jump_to(object, edge, direction)
  return function()
    vim.cmd(("TextObjGoto %s %s %s %d"):format(object, edge, direction, vim.v.count1))
  end
end
map({ "n", "x", "o" }, "]m", jump_to("function", "start", "next"), "Function: next start")
map({ "n", "x", "o" }, "[m", jump_to("function", "start", "prev"), "Function: previous start")
map({ "n", "x", "o" }, "]M", jump_to("function", "end", "next"), "Function: next end")
map({ "n", "x", "o" }, "[M", jump_to("function", "end", "prev"), "Function: previous end")
map({ "n", "x", "o" }, "]k", jump_to("class", "start", "next"), "Class: next start")
map({ "n", "x", "o" }, "[k", jump_to("class", "start", "prev"), "Class: previous start")
map({ "n", "x", "o" }, "]K", jump_to("class", "end", "next"), "Class: next end")
map({ "n", "x", "o" }, "[K", jump_to("class", "end", "prev"), "Class: previous end")
map({ "n", "x", "o" }, "]a", jump_to("parameter", "start", "next"), "Parameter: next")
map({ "n", "x", "o" }, "[a", jump_to("parameter", "start", "prev"), "Parameter: previous")
map("n", "<leader>a", ":TextObjSwap next<CR>", "Swap parameter with next")
map("n", "<leader>A", ":TextObjSwap prev<CR>", "Swap parameter with previous")

-- Todo comments (plugin/todo-comments.lua)
map("n", "]t", function()
  vim.cmd(("%dTodoNext"):format(vim.v.count1))
end, "Todo: next comment")
map("n", "[t", function()
  vim.cmd(("%dTodoPrev"):format(vim.v.count1))
end, "Todo: previous comment")
map("n", "<leader>ft", ":TodoFzf<CR>", "Todo: search project (fzf)")
map("n", "<leader>fT", ":TodoQuickFix<CR>", "Todo: project todos in quickfix")
map("n", "<leader>cT", ":TodoToggle<CR>", "Todo highlight: toggle")

-- Clear highlights
map("n", "<leader>hl", ":nohlsearch<CR>", "Clear highlights")

-- Increment/Decrement numbers (<C-a> / <C-x> still work; `a` and `q` are the native append / macro keys again)
map("n", "<M-a>", "<C-a>", "Increment number")
map("n", "<M-x>", "<C-x>", "Decrement number")

-- Commenting
map("n", "<leader>/", ":ToggleComment<CR>", "Toggle comment")
map("v", "<leader>/", ":ToggleCommentVisual<CR>", "Toggle comment (visual)")

-- Folding
map("n", "<leader>za", ":ToggleAllFolds<CR>", "Toggle all folds")
map("n", "<leader>zs", ":ToggleFold<CR>", "Toggle fold under cursor")
map("n", "<leader>zq", ":PeekFold<CR>", "Peek folded lines under cursor")
map("n", "]z", ":NextFold<CR>", "Go to next fold")
map("n", "[z", ":PrevFold<CR>", "Goes to previous fold")
map("n", "<leader>zR", ":FoldsForceRefresh<CR>", "Refresh all folds forcefully")
map("n", "<leader>zr", ":FoldsRefresh<CR>", "Refresh all folds")

-- Yazi file manager
map("n", "<leader>ee", ":Yazi<CR>", "Open file manager")

-- Undotree
map("n", "<leader>u", function()
  vim.cmd.packadd "nvim.undotree"
  vim.cmd "Undotree"
end, "Toggle undotree")

-- Jump
map("n", "<leader>jj", ":Jump<CR>", "Jump to search mark")
map("n", "<leader>jw", ":JumpWord<CR>", "Jump to word prefix")

-- Find & Replace
map("n", "<c-r>", ":FindReplace<CR>", "Find and replace in current file")

-- Test runner (plugin/runner.lua)
map("n", "<leader>Tt", ":TestRun<CR>", "Test: project")
map("n", "<leader>Tf", ":TestFile<CR>", "Test: current file")
map("n", "<leader>Tl", ":TestLast<CR>", "Test: repeat last")

-- Multicursor (plugin/multicursor.lua) ---------------------------------------
map("n", "<leader>va", ":MultiCursorAdd<CR>", "Multicursor: add here")
map("n", "<leader>vw", ":MultiCursorAddWord<CR>", "Multicursor: add at word start")
map("n", "<leader>vn", ":MultiCursorAddNext<CR>", "Multicursor: add next occurrence")
map("n", "<leader>vs", ":MultiCursorSkip<CR>", "Multicursor: skip occurrence")
map("n", "<leader>vA", ":MultiCursorAddAll<CR>", "Multicursor: add all occurrences")
map("n", "<leader>vj", ":MultiCursorDown<CR>", "Multicursor: add below")
map("n", "<leader>vk", ":MultiCursorUp<CR>", "Multicursor: add above")
map("n", "<leader>vt", ":MultiCursorToggle<CR>", "Multicursor: toggle cursor here")
map("n", "<leader>vv", ":MultiCursorFollow<CR>", "Multicursor: toggle motion follow")
map("n", "<leader>vc", ":MultiCursorClear<CR>", "Multicursor: clear")

-- Git conflicts (plugin/git-conflict.lua)
map("n", "]x", function()
  vim.cmd("GitConflictNext " .. vim.v.count1)
end, "Conflict: next")
map("n", "[x", function()
  vim.cmd("GitConflictPrev " .. vim.v.count1)
end, "Conflict: previous")
map("n", "<leader>gco", ":GitConflictChooseOurs<CR>", "Conflict: choose ours (current)")
map("n", "<leader>gct", ":GitConflictChooseTheirs<CR>", "Conflict: choose theirs (incoming)")
map("n", "<leader>gcb", ":GitConflictChooseBoth<CR>", "Conflict: keep both")
map("n", "<leader>gc0", ":GitConflictChooseNone<CR>", "Conflict: drop both")
map("n", "<leader>gcB", ":GitConflictChooseBase<CR>", "Conflict: choose base (diff3)")
map("n", "<leader>gcao", ":GitConflictChooseOurs!<CR>", "Conflict: choose ours in the whole buffer")
map("n", "<leader>gcat", ":GitConflictChooseTheirs!<CR>", "Conflict: choose theirs in the whole buffer")
map("n", "<leader>gcab", ":GitConflictChooseBoth!<CR>", "Conflict: keep both in the whole buffer")
map("n", "<leader>gca0", ":GitConflictChooseNone!<CR>", "Conflict: drop both in the whole buffer")
map("n", "<leader>gcq", ":GitConflictListQf<CR>", "Conflict: list project conflicts")

-- Git signs, hunks, blame and inline diff (plugin/git-conflict.lua, replaces gitsigns / git-blame / inlinediff)
map("n", "]h", function()
  vim.cmd("GitHunkNext " .. vim.v.count1)
end, "Git: next hunk")
map("n", "[h", function()
  vim.cmd("GitHunkPrev " .. vim.v.count1)
end, "Git: previous hunk")
map("n", "<leader>hs", ":GitHunkStage<CR>", "Git: stage hunk")
map("x", "<leader>hs", ":GitHunkStage<CR>", "Git: stage selected lines")
map("n", "<leader>hr", ":GitHunkReset<CR>", "Git: reset hunk")
map("x", "<leader>hr", ":GitHunkReset<CR>", "Git: reset selected lines")
map("n", "<leader>hS", ":GitBufferStage<CR>", "Git: stage buffer")
map("n", "<leader>hR", ":GitBufferReset<CR>", "Git: reset buffer")
map("n", "<leader>hU", ":GitBufferUnstage<CR>", "Git: unstage buffer")
map("n", "<leader>hu", ":GitHunkUndoStage<CR>", "Git: undo stage hunk")
map("n", "<leader>hp", ":GitHunkPreview<CR>", "Git: preview hunk")
map("n", "<leader>hP", ":GitHunkPreviewInline<CR>", "Git: preview hunk inline")
map("n", "<leader>hb", ":GitBlameLine full<CR>", "Git: blame line (popup)")
map("n", "<leader>hB", ":GitBlameToggle<CR>", "Git: toggle line blame")
map("n", "<leader>hd", ":GitDiffThis<CR>", "Git: diff this")
map("n", "<leader>hD", ":GitDiffThis ~<CR>", "Git: diff this ~")
map({ "o", "x" }, "ih", ":<C-U>GitHunkSelect<CR>", "Git: select hunk")
map("n", "<leader>gB", ":GitBlame<CR>", "Git: blame column")
map("n", "<leader>gi", ":InlineDiff toggle<CR>", "Git: toggle inline diff")
map("n", "<leader>gs", ":GitSignsToggle<CR>", "Git: toggle signs")
map("n", "<leader>gn", ":GitNumhlToggle<CR>", "Git: toggle number highlight")
map("n", "<leader>gl", ":GitLinehlToggle<CR>", "Git: toggle line highlight")
map("n", "<leader>gw", ":GitWordDiffToggle<CR>", "Git: toggle word diff")
map("n", "<leader>gd", ":GitDeletedToggle<CR>", "Git: toggle deleted lines")
map("n", "<leader>gq", ":GitHunksQf attached<CR>", "Git: hunks of open buffers to quickfix")
map("n", "<leader>gQ", ":GitHunksQf all<CR>", "Git: hunks of the whole repo to quickfix")
map("n", "<leader>gu", ":GitBlameOpenCommitURL<CR>", "Git: open commit URL of this line")
map("n", "<leader>gy", ":GitBlameCopyCommitURL<CR>", "Git: copy commit URL of this line")
map("n", "<leader>gY", ":GitBlameCopySHA<CR>", "Git: copy commit SHA of this line")
map({ "n", "x" }, "<leader>go", ":GitBlameOpenFileURL<CR>", "Git: open file URL (lines)")
map({ "n", "x" }, "<leader>gO", ":GitBlameCopyFileURL<CR>", "Git: copy file URL (lines)")

-- Inside the git popups and the blame column
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "gitpreview", "git", "gitblame" },
  group = vim.api.nvim_create_augroup("GitPopupKeymaps", { clear = true }),
  callback = function(ev)
    local ft = vim.bo[ev.buf].filetype
    if ft == "gitblame" then
      map("n", "q", ":GitBlame<CR>", "Git blame: close", { buffer = ev.buf, nowait = true })
      map("n", "<CR>", ":GitBlameShowCommit<CR>", "Git blame: show commit", { buffer = ev.buf, nowait = true })
      map("n", "y", function()
        local sha = (vim.b[ev.buf].git_blame_shas or {})[vim.api.nvim_win_get_cursor(0)[1]]
        if sha and sha ~= "" then
          vim.fn.setreg("+", sha)
          vim.notify("git: copied " .. sha)
        end
      end, "Git blame: copy commit SHA", { buffer = ev.buf, nowait = true })
    elseif vim.b[ev.buf].git_popup then
      for _, lhs in ipairs { "q", "<Esc>" } do
        map("n", lhs, ":close<CR>", "Git popup: close", { buffer = ev.buf, nowait = true })
      end
    end
  end,
})

-- Smooth scrolling (plugin/neoscroll.lua). <C-f> / <C-b> still scroll noice's LSP documentation window first.
local function neoscroll(action, doc_delta)
  return function()
    if doc_delta then
      local ok, lsp = pcall(require, "noice.lsp")
      if ok and lsp.scroll(doc_delta) then
        return
      end
    end
    vim.cmd(("NeoScroll %s %d"):format(action, vim.v.count))
  end
end

local function scroll_maps()
  local specs = {
    { "<C-d>", "ctrl_d", nil, "Scroll down half a page" },
    { "<C-u>", "ctrl_u", nil, "Scroll up half a page" },
    { "<C-f>", "ctrl_f", 4, "Scroll down a page" },
    { "<C-b>", "ctrl_b", -4, "Scroll up a page" },
    { "<C-e>", "line_down", nil, "Scroll down a line" },
    { "<C-y>", "line_up", nil, "Scroll up a line" },
    { "zt", "zt", nil, "Cursor line to the top" },
    { "zz", "zz", nil, "Cursor line to the middle" },
    { "zb", "zb", nil, "Cursor line to the bottom" },
  }
  for _, s in ipairs(specs) do
    map({ "n", "x" }, s[1], neoscroll(s[2], s[3]), "Smooth scroll: " .. s[4]:sub(1, 1):lower() .. s[4]:sub(2))
  end
end
scroll_maps()
-- config.pack maps noice's <C-f> / <C-b> after this file has run; map ours again once startup is done.
vim.api.nvim_create_autocmd("VimEnter", {
  group = vim.api.nvim_create_augroup("NeoScrollKeymaps", { clear = true }),
  callback = scroll_maps,
})

-- Autopairs (plugin/autopairs.lua); the expr maps hand the typed key to the plugin and fall back to it
local function autopairs(method, char)
  return function()
    local mod = package.loaded["autopairs"]
    if not mod then
      return char or vim.keycode("<" .. method:upper() .. ">")
    end
    return mod[method](char)
  end
end
local expr = { expr = true, replace_keycodes = false }
-- "-" completes "<!--"
for _, char in ipairs { "(", "[", "{", ")", "]", "}", '"', "'", "`", "-" } do
  map("i", char, autopairs("key", char), "Autopairs: " .. char, expr)
end
map("i", "<CR>", autopairs "cr", "Autopairs: expand pair on enter", expr)
map("i", "<BS>", autopairs "bs", "Autopairs: delete pair", expr)
map("i", "<M-e>", function()
  vim.cmd "AutopairsFastWrap"
end, "Autopairs: fast wrap")

-- Trouble lists (plugin/trouble.lua)
map("n", "<leader>xx", ":Trouble diagnostics toggle<CR>", "Trouble: workspace diagnostics")
map("n", "<leader>xX", ":Trouble diagnostics_buffer toggle<CR>", "Trouble: buffer diagnostics")
map("n", "<leader>xs", ":Trouble lsp_document_symbols toggle<CR>", "Trouble: document symbols")
map("n", "<leader>xl", ":Trouble lsp toggle<CR>", "Trouble: definitions / references / calls")
map("n", "<leader>xr", ":Trouble lsp_references toggle<CR>", "Trouble: references")
map("n", "<leader>xi", ":Trouble lsp_implementations toggle<CR>", "Trouble: implementations")
map("n", "<leader>xt", ":Trouble lsp_type_definitions toggle<CR>", "Trouble: type definitions")
map("n", "<leader>xq", ":Trouble qflist toggle<CR>", "Trouble: quickfix list")
map("n", "<leader>xL", ":Trouble loclist toggle<CR>", "Trouble: location list")
map("n", "<leader>xf", ":TroubleFocus<CR>", "Trouble: focus the open list")
map("n", "<leader>xc", ":TroubleClose<CR>", "Trouble: close all lists")
-- Shadows Neovim's default ]q / [q (:cnext / :cprevious); they still work when no list is open.
map("n", "]q", function()
  vim.cmd("TroubleNext " .. vim.v.count1)
end, "Trouble: next item (quickfix when no list is open)")
map("n", "[q", function()
  vim.cmd("TroublePrev " .. vim.v.count1)
end, "Trouble: previous item (quickfix when no list is open)")

-- Inside a Trouble list. The window itself is plugin/trouble.lua; filetype is "Trouble".
vim.api.nvim_create_autocmd("FileType", {
  pattern = "Trouble",
  group = vim.api.nvim_create_augroup("TroubleKeymaps", { clear = true }),
  callback = function(ev)
    local function list(lhs, action, desc)
      map("n", lhs, function()
        vim.cmd(("TroubleAction %s %d"):format(action, vim.v.count1))
      end, "Trouble: " .. desc, { buffer = ev.buf, nowait = true })
    end

    list("<CR>", "jump", "jump to item / toggle group")
    list("o", "jump_close", "jump and close the list")
    list("<C-s>", "jump_split", "jump in a split")
    list("<C-v>", "jump_vsplit", "jump in a vertical split")
    list("<C-t>", "jump_tab", "jump in a new tab")
    list("q", "close", "close")
    list("<Esc>", "cancel", "close the preview")
    list("r", "refresh", "refresh")
    list("R", "toggle_refresh", "toggle auto refresh")
    list("p", "preview", "toggle preview of this item")
    list("P", "toggle_preview", "toggle auto preview")
    list("}", "next", "next item")
    list("{", "prev", "previous item")
    list("za", "fold_toggle", "toggle fold")
    list("zo", "fold_open", "open fold")
    list("zc", "fold_close", "close fold")
    list("zR", "fold_open_all", "open all folds")
    list("zM", "fold_close_all", "close all folds")
    list("s", "severity", "cycle severity filter")
    list("b", "filter_buffer", "toggle current-buffer filter")
    list("i", "inspect", "inspect item")
    list("?", "help", "list keys")
  end,
})

-- Minimap (plugin/neominimap.lua)
map("n", "<leader>Mm", ":NeominimapToggle<CR>", "Minimap: toggle")
map("n", "<leader>Mf", ":NeominimapFocus<CR>", "Minimap: focus / back to source")
map("n", "<leader>Mr", ":NeominimapRefresh<CR>", "Minimap: refresh")
map("n", "<leader>Mw", ":Neominimap winToggle<CR>", "Minimap: toggle for this window")
map("n", "<leader>Mb", ":Neominimap bufToggle<CR>", "Minimap: toggle for this buffer")

-- Inside the minimap (focus mode): j k gg G <C-d> ... move the source cursor too.
vim.api.nvim_create_autocmd("FileType", {
  pattern = "neominimap",
  group = vim.api.nvim_create_augroup("NeominimapKeymaps", { clear = true }),
  callback = function(ev)
    map("n", "<CR>", ":Neominimap unfocus<CR>", "Minimap: back to the source here", { buffer = ev.buf, nowait = true })
    map("n", "q", ":Neominimap unfocus<CR>", "Minimap: back to the source", { buffer = ev.buf, nowait = true })
    map("n", "<Esc>", ":Neominimap unfocus<CR>", "Minimap: back to the source", { buffer = ev.buf, nowait = true })
  end,
})

-- Paste images (plugin/img-clip.lua)
map({ "n", "x" }, "<leader>pi", ":PasteImage<CR>", "Paste image from the clipboard (selection becomes the alt text)")

-- Math rendering (plugin/math-render.lua)
map("n", "<leader>cm", ":MathToggle<CR>", "Math rendering: toggle")
map("n", "<leader>cM", ":MathConceal<CR>", "Math rendering: toggle hiding display-equation source")
map("n", "]e", function()
  vim.cmd("MathNext " .. vim.v.count1)
end, "Math: next equation")
map("n", "[e", function()
  vim.cmd("MathPrev " .. vim.v.count1)
end, "Math: previous equation")

-- PDF preview (plugin/pdf-preview.lua)
map("n", "<leader>pv", ":PdfPreview<CR>", "PDF: preview the path under the cursor / this buffer")

-- Inside the PDF page viewer popup.
vim.api.nvim_create_autocmd("FileType", {
  pattern = "pdfpreview",
  group = vim.api.nvim_create_augroup("PdfPreviewKeymaps", { clear = true }),
  callback = function(ev)
    local function viewer(lhs, rhs, desc)
      map("n", lhs, rhs, "PDF: " .. desc, { buffer = ev.buf, nowait = true })
    end
    for _, lhs in ipairs { "n", "<Space>", "<C-f>", "<Right>", "]]", "j" } do
      viewer(lhs, function()
        vim.cmd("PdfNext " .. vim.v.count1)
      end, "next page")
    end
    for _, lhs in ipairs { "p", "<BS>", "<C-b>", "<Left>", "[[", "k" } do
      viewer(lhs, function()
        vim.cmd("PdfPrev " .. vim.v.count1)
      end, "previous page")
    end
    viewer("gg", ":PdfFirst<CR>", "first page")
    viewer("G", function()
      vim.cmd(vim.v.count > 0 and ("PdfPage " .. vim.v.count) or "PdfLast")
    end, "last page (or page {count})")
    viewer("r", ":PdfRefresh<CR>", "re-render")
    viewer("o", ":PdfExternal<CR>", "open in the system viewer")
    viewer("q", ":PdfClose<CR>", "close")
    viewer("<Esc>", ":PdfClose<CR>", "close")
  end,
})

-- A `.pdf` buffer (shows the summary text; the viewer opens on its own).
vim.api.nvim_create_autocmd("FileType", {
  pattern = "pdf",
  group = vim.api.nvim_create_augroup("PdfBufferKeymaps", { clear = true }),
  callback = function(ev)
    map("n", "<CR>", ":PdfPreview<CR>", "PDF: open the page viewer", { buffer = ev.buf })
  end,
})

-- Insert mode
map("i", "jk", "<Esc>", "Exit insert mode")

-- Visual mode
map("v", "<", "<gv", "Indent left")
map("v", ">", ">gv", "Indent right")
map("v", "J", ":m '>+1<CR>gv=gv", "Move selection down")
map("v", "K", ":m '<-2<CR>gv=gv", "Move selection up")
map("v", "p", "P", "Paste over selection")
map("v", "P", '"_dP', "Paste over selection without overwriting register")

-- Terminal mode
map("t", "<Esc><Esc>", "<C-\\><C-n>", "Exit terminal to normal mode")

-- Terminal toggles
map({ "n", "t" }, "<leader>tr", ":ToggleTerminal<CR>", "Toggle terminal")
map({ "n", "t" }, "<leader>tg", ":ToggleGit<CR>", "Toggle lazygit")

-- Plugin keymaps -------------------------------------------------------------

-- Noice
map("n", "<leader>nh", ":NoiceDismiss<CR>", "Dismiss noice notifications")

-- FzfLua
local fzf = {
  ff = "files",
  fr = "oldfiles",
  fs = "grep",
  fc = "grep_cword",
  fg = "git_files",
  fh = "helptags",
  fk = "keymaps",
}
for k, v in pairs(fzf) do
  map("n", "<leader>" .. k, ":FzfLua " .. v .. "<CR>", "FzfLua " .. v)
end

-- Formatting and linting
map("n", "<leader>ml", function()
  require("lint").try_lint()
end, "Lint current file")
map({ "n", "v" }, "<leader>mf", function()
  require("conform").format { lsp_fallback = true, async = false, timeout_ms = 1000 }
end, "Format file or selection")

-- LSP keymaps (buffer-local)
vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("LspKeymaps", { clear = true }),
  callback = function(args)
    local bufnr = args.buf
    local lspopts = function(desc)
      return { buffer = bufnr, noremap = true, silent = true, desc = desc }
    end

    local lsp_maps = {
      ["gR"] = ":FzfLua lsp_references<CR>",
      ["gD"] = vim.lsp.buf.declaration,
      ["gd"] = ":FzfLua lsp_definitions<CR>",
      ["gi"] = ":FzfLua lsp_implementations<CR>",
      ["gt"] = ":FzfLua lsp_typedefs<CR>",
      ["<leader>ca"] = vim.lsp.buf.code_action,
      ["<leader>rn"] = vim.lsp.buf.rename,
      ["<leader>D"] = ":FzfLua diagnostics_document<CR>",
      ["<leader>d"] = vim.diagnostic.open_float,
      ["[d"] = function()
        vim.diagnostic.jump { count = -1 }
      end,
      ["]d"] = function()
        vim.diagnostic.jump { count = 1 }
      end,
      ["gK"] = vim.lsp.buf.hover,
      ["<leader>rs"] = ":LspRestart<CR>",
      ["<leader>ih"] = function()
        vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled())
      end,
    }

    for k, v in pairs(lsp_maps) do
      keymap("n", k, v, lspopts(k))
    end

    vim.notify("LSP attached to: " .. vim.fn.expand "%:t", vim.log.levels.INFO)
  end,
})

-- DAP keymaps (plugin/debug.lua) ---------------------------------------------
local dap_ok, dap = pcall(require, "dap")
if dap_ok then
  local dapopts = function(desc)
    return { noremap = true, silent = true, desc = "Debug: " .. desc }
  end

  local dap_maps = {
    ["<F5>"] = { dap.continue, "continue / start" },
    ["<F6>"] = { dap.step_over, "step over" },
    ["<F7>"] = { dap.step_into, "step into" },
    ["<F8>"] = { dap.step_out, "step out" },
    ["<F9>"] = { dap.toggle_breakpoint, "toggle breakpoint" },
    ["<leader>bb"] = { dap.toggle_breakpoint, "toggle breakpoint" },
    ["<leader>bB"] = {
      function()
        dap.set_breakpoint(vim.fn.input "Breakpoint condition: ")
      end,
      "conditional breakpoint",
    },
    ["<leader>bc"] = { dap.continue, "continue / start" },
    ["<leader>bo"] = { dap.step_over, "step over" },
    ["<leader>bi"] = { dap.step_into, "step into" },
    ["<leader>bO"] = { dap.step_out, "step out" },
    ["<leader>br"] = { dap.repl.toggle, "toggle REPL" },
    ["<leader>bl"] = { dap.run_last, "run last" },
    ["<leader>bx"] = { dap.terminate, "terminate" },
  }

  for k, v in pairs(dap_maps) do
    keymap("n", k, v[1], dapopts(v[2]))
  end

  local dapui_ok, dapui = pcall(require, "dapui")
  if dapui_ok then
    keymap("n", "<leader>bu", dapui.toggle, dapopts "toggle UI")
    keymap({ "n", "v" }, "<leader>be", dapui.eval, dapopts "evaluate expression")
  end
end

-- Neovide keymaps ------------------------------------------------------------
if vim.g.neovide then
  -- Font scaling
  local function resize_font(delta)
    vim.g.neovide_scale_factor = math.max(0.5, (vim.g.neovide_scale_factor or 1.0) + delta)
  end
  map({ "n", "i" }, "<C-=>", function()
    resize_font(0.1)
  end, "Neovide: increase font scale")
  map({ "n", "i" }, "<C-->", function()
    resize_font(-0.1)
  end, "Neovide: decrease font scale")
  map({ "n", "i" }, "<C-0>", function()
    vim.g.neovide_scale_factor = 1.0
  end, "Neovide: reset font scale")

  -- Fullscreen toggle
  map("n", "<F11>", function()
    vim.g.neovide_fullscreen = not vim.g.neovide_fullscreen
  end, "Neovide: toggle fullscreen")

  -- Opacity toggle (handy when you need to peek at what's behind the window)
  map("n", "<leader>gt", function()
    vim.g.neovide_opacity = (vim.g.neovide_opacity < 1.0) and 1.0 or 0.85
  end, "Neovide: toggle transparency")

  -- System clipboard copy/paste using the OS modifier (Cmd on macOS, Ctrl elsewhere via neovide_input_use_logo)
  map("v", "<D-c>", '"+y', "Neovide: copy to system clipboard")
  map({ "n", "v" }, "<D-v>", '"+p', "Neovide: paste from system clipboard")
  map("i", "<D-v>", "<C-r>+", "Neovide: paste from system clipboard (insert)")
  map("c", "<D-v>", "<C-r>+", "Neovide: paste from system clipboard (cmdline)")
  map("t", "<D-v>", '<C-\\><C-n>"+pi', "Neovide: paste from system clipboard (terminal)")
end
