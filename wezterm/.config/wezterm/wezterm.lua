local wezterm = require("wezterm")
local config = wezterm.config_builder()

------------------------------------------------------------
-- Helpers
------------------------------------------------------------
local function schedule(fn)
	wezterm.time.call_after(0.05, fn)
end

------------------------------------------------------------
-- Color Schemes
------------------------------------------------------------
local celeste = {
	background = "#0a0612",
	foreground = "#e2f1f8",

	cursor_bg = "#d94f90",
	cursor_fg = "#0a0612",
	cursor_border = "#d94f90",

	selection_fg = "#0a0612",
	selection_bg = "#4deeea",

	ansi = {
		"#0a0612",
		"#ce801a",
		"#44bd82",
		"#c69858",
		"#40c0bf",
		"#b04077",
		"#42bea0",
		"#a6aebb",
	},
	brights = {
		"#7e8293",
		"#ff9f1c",
		"#52eb9e",
		"#f5bc69",
		"#4deeea",
		"#d94f90",
		"#50ecc4",
		"#e2f1f8",
	},

	tab_bar = {
		background = "#0a0612",
		active_tab = { bg_color = "#1a122e", fg_color = "#52eb9e", intensity = "Bold", underline = "Single" },
		inactive_tab = { bg_color = "#0a0612", fg_color = "#7e8293" },
		inactive_tab_hover = { bg_color = "#1a122e", fg_color = "#e2f1f8" },
		new_tab = { bg_color = "#0a0612", fg_color = "#4deeea" },
		new_tab_hover = { bg_color = "#1a122e", fg_color = "#52eb9e" },
	},
}
config.colors = celeste
config.window_frame = {
	active_titlebar_bg = "#0a0612",
	inactive_titlebar_bg = "#0a0612",
}

------------------------------------------------------------
-- Terminal identity + shell
------------------------------------------------------------
config.term = "xterm-256color"
config.default_prog = { "zsh" }
config.enable_wayland = false

------------------------------------------------------------
-- Appearance
------------------------------------------------------------
config.font = wezterm.font("CaskaydiaCove NF")
config.font_size = 12.0
config.line_height = 1.1
config.window_padding = { left = 6, right = 6, top = 6, bottom = 6 }
config.window_background_opacity = 0.85
config.enable_scroll_bar = false
config.enable_tab_bar = true
config.hide_tab_bar_if_only_one_tab = true
config.use_fancy_tab_bar = true
config.audible_bell = "Disabled"
config.automatically_reload_config = true

-- Matches Alacritty's draw_bold_text_with_bright_colors = true
config.bold_brightens_ansi_colors = "BrightAndBold"

-- hide_window_decorations yes / decorations = "none"
-- "RESIZE" keeps resize handles but removes titlebar/buttons.
config.window_decorations = "RESIZE"

-- Size is set in character cells (columns/rows).
config.initial_cols = 192
config.initial_rows = 54

-- cursor_blink_interval 1 / blink_interval = 1000ms
config.default_cursor_style = "BlinkingBlock"
config.cursor_blink_rate = 1000
config.cursor_blink_ease_in = "Constant"
config.cursor_blink_ease_out = "Constant"

------------------------------------------------------------
-- Performance
------------------------------------------------------------
config.front_end = "WebGpu"
config.webgpu_power_preference = "HighPerformance"
config.max_fps = 60
config.scrollback_lines = 20000
config.mux_output_parser_buffer_size = 1048576
config.mux_output_parser_coalesce_delay_ms = 1
config.prefer_egl = false
config.window_close_confirmation = "NeverPrompt"

------------------------------------------------------------
-- Mouse bindings
------------------------------------------------------------
config.mouse_bindings = {
	{
		event = { Down = { streak = 1, button = "Right" } },
		mods = "NONE",
		action = wezterm.action.PasteFrom("Clipboard"),
	},
	{
		event = { Up = { streak = 1, button = "Left" } },
		mods = "CTRL",
		action = wezterm.action.OpenLinkAtMouseCursor,
	},
}

------------------------------------------------------------
-- Project session
------------------------------------------------------------
local home = wezterm.home_dir

local search_dirs = {
	home .. "/Projects",
	home .. "/Github",
}

local function basename(path)
	return path:match("([^/]+)$") or path
end

local function safe_name(name)
	return (name:gsub("[%.%s]", "_"))
end

local function shell_quote(s)
	return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function shell_lines(cmd)
	local handle = io.popen(cmd .. " 2>/dev/null")
	if not handle then
		return {}
	end
	local lines = {}
	for line in handle:lines() do
		lines[#lines + 1] = line
	end
	handle:close()
	return lines
end

local _cache = {}

local function scan_dirs()
	if _cache.scanned then
		return
	end
	local git_repos = {}
	local seen = {}

	for _, root in ipairs(search_dirs) do
		local cmd = "find " .. shell_quote(root) .. " -mindepth 2 -maxdepth 4 -type d -name '.git'"
		for _, p in ipairs(shell_lines(cmd)) do
			local repo = p:match("^(.+)/%.git$")
			if repo and not seen[repo] then
				seen[repo] = true
				git_repos[#git_repos + 1] = repo
			end
		end
	end

	table.sort(git_repos)

	local basename_counts = {}
	for _, repo in ipairs(git_repos) do
		local b = basename(repo)
		basename_counts[b] = (basename_counts[b] or 0) + 1
	end

	local names = {}
	for _, repo in ipairs(git_repos) do
		local b = basename(repo)
		if basename_counts[b] > 1 then
			local parent = basename(repo:match("^(.+)/[^/]+$") or repo)
			names[repo] = safe_name(parent .. "_" .. b)
		else
			names[repo] = safe_name(b)
		end
	end

	_cache.git_repos = git_repos
	_cache.names = names
	_cache.scanned = true
end

local function open_project(window, pane, project_path)
	local name = (_cache.names and _cache.names[project_path]) or safe_name(basename(project_path))

	for _, ws in ipairs(wezterm.mux.get_workspace_names()) do
		if ws == name then
			window:perform_action(wezterm.action.SwitchToWorkspace({ name = name }), pane)
			return
		end
	end

	local nvim_tab, _, mux_window = wezterm.mux.spawn_window({
		workspace = name,
		cwd = project_path,
		args = { "nvim", "-c", ":Yazi" },
	})

	mux_window:spawn_tab({ cwd = project_path })
	nvim_tab:activate()

	window:perform_action(wezterm.action.SwitchToWorkspace({ name = name }), pane)
end

local function pick_projects(window, pane)
	scan_dirs()
	local paths = _cache.git_repos

	if #paths == 0 then
		window:toast_notification("project-session", "No projects found.", nil, 4000)
		return
	end

	local choices = {}
	for _, p in ipairs(paths) do
		choices[#choices + 1] = { label = p, id = p }
	end

	window:perform_action(
		wezterm.action.InputSelector({
			action = wezterm.action_callback(function(win, pn, id)
				if id then
					open_project(win, pn, id)
				end
			end),
			title = "Projects",
			choices = choices,
			fuzzy = true,
			fuzzy_description = "Search: ",
		}),
		pane
	)
end

local function refresh_projects(window, pane)
	_cache.scanned = false
	pick_projects(window, pane)
end

------------------------------------------------------------
-- Master / stack tiling
------------------------------------------------------------
local MASTER_RATIO = 0.55
local tile_state = {}
local _rebalancing = {}
local _pending_resync = {}

local function get_tile_state(tab)
	local id = tab:tab_id()
	local state = tile_state[id]

	if not state then
		state = { master = nil, stack = {} }
		tile_state[id] = state
	end

	local live = {}
	for _, p in ipairs(tab:panes()) do
		live[p:pane_id()] = true
	end

	if state.master and not live[state.master] then
		state.master = nil
	end

	local stack = {}
	for _, pane_id in ipairs(state.stack) do
		if live[pane_id] and pane_id ~= state.master then
			stack[#stack + 1] = pane_id
		end
	end
	state.stack = stack

	return state
end

local function find_pane(tab, pane_id)
	if not pane_id then
		return nil
	end
	for _, p in ipairs(tab:panes()) do
		if p:pane_id() == pane_id then
			return p
		end
	end
	return nil
end

local function register_existing_layout(tab)
	local state = get_tile_state(tab)
	if state.master then
		return state
	end

	local panes = tab:panes_with_info()
	if #panes == 0 then
		return state
	end

	table.sort(panes, function(a, b)
		if a.left == b.left then
			return a.top < b.top
		end
		return a.left < b.left
	end)

	state.master = panes[1].pane:pane_id()
	for i = 2, #panes do
		state.stack[#state.stack + 1] = panes[i].pane:pane_id()
	end

	return state
end

local function bottom_stack_pane(tab, state)
	local infos = tab:panes_with_info()
	local by_id = {}
	for _, info in ipairs(infos) do
		by_id[info.pane:pane_id()] = info
	end

	local stack_infos = {}
	for _, pane_id in ipairs(state.stack) do
		local info = by_id[pane_id]
		if info then
			stack_infos[#stack_infos + 1] = info
		end
	end

	if #stack_infos == 0 then
		return nil
	end

	table.sort(stack_infos, function(a, b)
		return a.top < b.top
	end)

	return stack_infos[#stack_infos].pane
end

------------------------------------------------------------
-- Enforce master width (called from equalize_stack)
------------------------------------------------------------
local function enforce_master_width(window, tab, state)
	if not state.master then
		return
	end

	local infos = tab:panes_with_info()
	local by_id = {}
	for _, info in ipairs(infos) do
		by_id[info.pane:pane_id()] = info
	end

	local master = by_id[state.master]
	if not master then
		return
	end

	local stack_width = 0
	for _, pid in ipairs(state.stack) do
		local info = by_id[pid]
		if info then
			stack_width = math.max(stack_width, info.width)
		end
	end

	if stack_width == 0 then
		return
	end

	local total = master.width + stack_width + 1
	local desired = math.floor(total * MASTER_RATIO + 0.5)
	desired = math.max(20, math.min(desired, total - 21))

	local delta = desired - master.width
	if math.abs(delta) < 1 then
		return
	end

	local original = tab:active_pane()
	master.pane:activate()

	window:perform_action(
		wezterm.action.AdjustPaneSize({
			delta > 0 and "Right" or "Left",
			math.abs(delta),
		}),
		master.pane
	)

	wezterm.sleep_ms(5)

	if original then
		original:activate()
	end
end

local function equalize_stack(window, tab, state)
	local tab_id = tab:tab_id()
	if _rebalancing[tab_id] then
		return
	end
	_rebalancing[tab_id] = true

	if #state.stack == 0 then
		_rebalancing[tab_id] = nil
		return
	end

	enforce_master_width(window, tab, state)

	if #state.stack < 2 then
		_rebalancing[tab_id] = nil
		return
	end

	local original_active = tab:active_pane()

	for pass = 1, 4 do
		local infos = tab:panes_with_info()
		local by_id = {}
		for _, info in ipairs(infos) do
			by_id[info.pane:pane_id()] = info
		end

		local stack_infos = {}
		for _, pane_id in ipairs(state.stack) do
			local info = by_id[pane_id]
			if info then
				stack_infos[#stack_infos + 1] = info
			end
		end

		table.sort(stack_infos, function(a, b)
			return a.top < b.top
		end)

		if #stack_infos < 2 then
			break
		end

		local first = stack_infos[1]
		local last = stack_infos[#stack_infos]
		local top = first.top
		local bottom = last.top + last.height
		local total = bottom - top
		local count = #stack_infos
		local changed = false

		for i = 1, count - 1 do
			local desired = top + math.floor(total * i / count + 0.5)
			local info = stack_infos[i]
			local current = info.top + info.height
			local delta = desired - current

			if math.abs(delta) >= 1 then
				info.pane:activate()
				window:perform_action(
					wezterm.action.AdjustPaneSize({
						delta > 0 and "Down" or "Up",
						math.abs(delta),
					}),
					info.pane
				)
				changed = true
				wezterm.sleep_ms(5)
			end
		end

		if not changed then
			break
		end
	end

	if original_active then
		original_active:activate()
	end

	_rebalancing[tab_id] = nil
end

------------------------------------------------------------
-- Auto-rebalance on pane close / state resync
------------------------------------------------------------
local _last_pane_count = {}

wezterm.on("update-status", function(window, pane)
	local tab = window:active_tab()
	if not tab then
		return
	end

	local tab_id = tab:tab_id()

	if _pending_resync[tab_id] then
		_pending_resync[tab_id] = nil
		tile_state[tab_id] = nil
		local st = register_existing_layout(tab)
		if st and st.master then
			equalize_stack(window, tab, st)
		end
		return
	end

	local state = tile_state[tab_id]
	if not state then
		return
	end

	local expected = (state.master and 1 or 0) + #state.stack
	local actual = #tab:panes()

	if actual >= expected then
		_last_pane_count[tab_id] = actual
		return
	end

	if _last_pane_count[tab_id] == actual then
		return
	end
	_last_pane_count[tab_id] = actual

	local live = {}
	for _, p in ipairs(tab:panes()) do
		live[p:pane_id()] = true
	end

	local master_alive = state.master and live[state.master]

	local new_stack = {}
	local stack_changed = false
	for _, pid in ipairs(state.stack) do
		if live[pid] then
			new_stack[#new_stack + 1] = pid
		else
			stack_changed = true
		end
	end

	if not master_alive then
		tile_state[tab_id] = nil
		local st = register_existing_layout(tab)
		if st and st.master then
			equalize_stack(window, tab, st)
		end
		return
	end

	if not stack_changed then
		return
	end

	state.stack = new_stack

	if #state.stack >= 1 then
		equalize_stack(window, tab, state)
	end
end)

------------------------------------------------------------
-- Auto-rebalance on window resize
------------------------------------------------------------
wezterm.on("window-resized", function(window, pane)
	local tab = window:active_tab()
	if not tab then
		return
	end

	local tab_id = tab:tab_id()
	if _rebalancing[tab_id] then
		return
	end

	local state = tile_state[tab_id]
	if state and state.master then
		equalize_stack(window, tab, state)
	end
end)

------------------------------------------------------------
-- Spawn / swap / focus / rebalance actions
------------------------------------------------------------
local function spawn_tile(window, pane)
	local tab = window:active_tab()
	if not tab then
		return
	end

	local state = register_existing_layout(tab)

	if not state.master then
		state.master = pane:pane_id()
		return
	end

	if #state.stack == 0 then
		local new_pane = pane:split({
			direction = "Right",
			size = 1 - MASTER_RATIO,
			top_level = true,
		})
		state.stack[#state.stack + 1] = new_pane:pane_id()
		new_pane:activate()
		return
	end

	local new_count = #state.stack + 1
	local anchor = bottom_stack_pane(tab, state)
	if not anchor then
		return
	end

	local new_pane = anchor:split({
		direction = "Bottom",
		size = 1 / new_count,
	})

	state.stack[#state.stack + 1] = new_pane:pane_id()

	wezterm.sleep_ms(10)
	equalize_stack(window, tab, state)
	new_pane:activate()
end

local function swap_master_stack(window, pane)
	local tab = window:active_tab()
	if not tab then
		return
	end

	local state = register_existing_layout(tab)
	if not state.master or #state.stack == 0 then
		return
	end

	_pending_resync[tab:tab_id()] = true

	window:perform_action(
		wezterm.action.PaneSelect({
			mode = "SwapWithActiveKeepFocus",
			show_pane_ids = true,
		}),
		pane
	)
end

local function focus_master_stack(window, pane)
	local tab = window:active_tab()
	if not tab then
		return
	end

	local state = register_existing_layout(tab)
	local master = find_pane(tab, state.master)
	if not master then
		return
	end

	if pane:pane_id() == master:pane_id() then
		local first_stack = find_pane(tab, state.stack[1])
		if first_stack then
			first_stack:activate()
		end
	else
		master:activate()
	end
end

local function rebalance_tiles(window, pane)
	local tab = window:active_tab()
	if not tab then
		return
	end

	local state = register_existing_layout(tab)
	if state and state.master then
		equalize_stack(window, tab, state)
	end
end

------------------------------------------------------------
-- Picker helpers (InputSelector for focus / close / promote)
------------------------------------------------------------
local function pick_pane(window, pane, on_choose)
	local tab = window:active_tab()
	if not tab then
		return
	end

	local choices = {}

	for _, info in ipairs(tab:panes_with_info()) do
		local p = info.pane
		choices[#choices + 1] = {
			label = string.format("%s  %s", tostring(p:pane_id()), p:get_title() or ""),
			id = tostring(p:pane_id()),
		}
	end

	if #choices == 0 then
		return
	end

	window:perform_action(
		wezterm.action.InputSelector({
			action = wezterm.action_callback(function(win, pn, id)
				if id then
					on_choose(win, pn, id)
				end
			end),
			title = "Panes",
			choices = choices,
			fuzzy = true,
			fuzzy_description = "Pane: ",
		}),
		pane
	)
end

local function pick_focus(window, pane)
	pick_pane(window, pane, function(win, pn, id)
		local tab = win:active_tab()
		if not tab then
			return
		end

		for _, p in ipairs(tab:panes()) do
			if tostring(p:pane_id()) == id then
				p:activate()
				break
			end
		end
	end)
end

local function pick_close(window, pane)
	pick_pane(window, pane, function(win, pn, id)
		local tab = win:active_tab()
		if not tab then
			return
		end

		for _, p in ipairs(tab:panes()) do
			if tostring(p:pane_id()) == id then
				p:activate()
				win:perform_action(wezterm.action.CloseCurrentPane({ confirm = false }), p)
				break
			end
		end
	end)
end

local function pick_master_select(window, pane)
	local tab = window:active_tab()
	if not tab then
		return
	end

	_pending_resync[tab:tab_id()] = true

	window:perform_action(
		wezterm.action.PaneSelect({
			mode = "SwapWithActiveKeepFocus",
			show_pane_ids = true,
		}),
		pane
	)
end

------------------------------------------------------------
-- Leader and keybindings
------------------------------------------------------------
config.leader = { key = "Space", mods = "CTRL" }

config.keys = {
	----------------------------------------------------------
	-- Pane navigation (vim-style)
	----------------------------------------------------------
	{ key = "h", mods = "LEADER", action = wezterm.action.ActivatePaneDirection("Left") },
	{ key = "j", mods = "LEADER", action = wezterm.action.ActivatePaneDirection("Down") },
	{ key = "k", mods = "LEADER", action = wezterm.action.ActivatePaneDirection("Up") },
	{ key = "l", mods = "LEADER", action = wezterm.action.ActivatePaneDirection("Right") },

	----------------------------------------------------------
	-- Master / stack tiling (WezTerm-exclusive)
	----------------------------------------------------------
	{ key = "Enter", mods = "LEADER", action = wezterm.action_callback(spawn_tile) },
	{ key = "m", mods = "LEADER", action = wezterm.action_callback(swap_master_stack) },
	{ key = "Tab", mods = "LEADER", action = wezterm.action_callback(focus_master_stack) },
	{ key = "e", mods = "LEADER", action = wezterm.action_callback(rebalance_tiles) },
	{ key = "f", mods = "LEADER", action = wezterm.action_callback(pick_focus) },
	{ key = "x", mods = "LEADER", action = wezterm.action_callback(pick_close) },
	{ key = "M", mods = "LEADER|SHIFT", action = wezterm.action_callback(pick_master_select) },

	----------------------------------------------------------
	-- Pane close
	----------------------------------------------------------
	{ key = "q", mods = "LEADER", action = wezterm.action.CloseCurrentPane({ confirm = false }) },

	----------------------------------------------------------
	-- Tabs
	----------------------------------------------------------
	{ key = "c", mods = "LEADER", action = wezterm.action.SpawnTab("CurrentPaneDomain") },
	{ key = "1", mods = "ALT", action = wezterm.action.ActivateTab(0) },
	{ key = "2", mods = "ALT", action = wezterm.action.ActivateTab(1) },
	{ key = "3", mods = "ALT", action = wezterm.action.ActivateTab(2) },
	{ key = "4", mods = "ALT", action = wezterm.action.ActivateTab(3) },
	{ key = "5", mods = "ALT", action = wezterm.action.ActivateTab(4) },
	{ key = "6", mods = "ALT", action = wezterm.action.ActivateTab(5) },
	{ key = "7", mods = "ALT", action = wezterm.action.ActivateTab(6) },
	{ key = "8", mods = "ALT", action = wezterm.action.ActivateTab(7) },
	{ key = "9", mods = "ALT", action = wezterm.action.ActivateTab(8) },

	----------------------------------------------------------
	-- Workspace / project picker (WezTerm-exclusive)
	----------------------------------------------------------
	{ key = "p", mods = "LEADER", action = wezterm.action_callback(pick_projects) },
	{ key = "P", mods = "LEADER|SHIFT", action = wezterm.action_callback(refresh_projects) },
	{ key = "w", mods = "LEADER", action = wezterm.action.ShowLauncherArgs({ flags = "WORKSPACES" }) },

	----------------------------------------------------------
	-- Clear screen (Ctrl+L = form feed)
	----------------------------------------------------------
	{ key = "l", mods = "CTRL", action = wezterm.action.SendString("\x0c") },

	----------------------------------------------------------
	-- Clipboard
	----------------------------------------------------------
	{ key = "C", mods = "CTRL|SHIFT", action = wezterm.action.CopyTo("ClipboardAndPrimarySelection") },
	{ key = "V", mods = "CTRL|SHIFT", action = wezterm.action.PasteFrom("Clipboard") },
	{ key = "Insert", mods = "SHIFT", action = wezterm.action.PasteFrom("PrimarySelection") },

	----------------------------------------------------------
	-- Font size
	----------------------------------------------------------
	{ key = "0", mods = "CTRL", action = wezterm.action.ResetFontSize },
	{ key = "=", mods = "CTRL", action = wezterm.action.IncreaseFontSize },
	{ key = "+", mods = "CTRL", action = wezterm.action.IncreaseFontSize },
	{ key = "-", mods = "CTRL", action = wezterm.action.DecreaseFontSize },

	----------------------------------------------------------
	-- Window
	----------------------------------------------------------
	{ key = "F11", action = wezterm.action.ToggleFullScreen },
	{ key = "Enter", mods = "CTRL|SHIFT", action = wezterm.action.SpawnWindow },

	----------------------------------------------------------
	-- Scrollback
	----------------------------------------------------------
	{ key = "PageUp", action = wezterm.action.ScrollByPage(-1) },
	{ key = "PageDown", action = wezterm.action.ScrollByPage(1) },
	{ key = "Home", mods = "SHIFT", action = wezterm.action.ScrollToTop },
	{ key = "End", mods = "SHIFT", action = wezterm.action.ScrollToBottom },
	{ key = "K", mods = "CTRL|SHIFT", action = wezterm.action.ClearScrollback("ScrollbackAndViewport") },

	----------------------------------------------------------
	-- Search
	----------------------------------------------------------
	{ key = "S", mods = "CTRL|SHIFT", action = wezterm.action.Search({ CaseSensitiveString = "" }) },
	{ key = "B", mods = "CTRL|SHIFT", action = wezterm.action.Search({ CaseSensitiveString = "" }) },

	----------------------------------------------------------
	-- Copy mode (Ctrl+Escape toggles like Alacritty/Kitty)
	----------------------------------------------------------
	{
		key = "Escape",
		mods = "CTRL",
		action = wezterm.action_callback(function(window, pane)
			local ok, modes = pcall(function()
				return pane:get_current_modes()
			end)
			if ok and modes and modes.copy_mode then
				window:perform_action(wezterm.action.CopyMode("Close"), pane)
			else
				window:perform_action(wezterm.action.ActivateCopyMode, pane)
			end
		end),
	},

	----------------------------------------------------------
	-- Live opacity toggle
	----------------------------------------------------------
	{
		key = "O",
		mods = "CTRL|ALT",
		action = wezterm.action_callback(function(window, pane)
			window:set_config_overrides({ window_background_opacity = 1.0 })
		end),
	},
	{
		key = "O",
		mods = "CTRL|ALT|SHIFT",
		action = wezterm.action_callback(function(window, pane)
			window:set_config_overrides({ window_background_opacity = 0.85 })
		end),
	},

	----------------------------------------------------------
	-- Shift+Enter as ESC+CR
	----------------------------------------------------------
	{ key = "Enter", mods = "SHIFT", action = wezterm.action.SendString("\x1b\r") },

	----------------------------------------------------------
	-- Hints (QuickSelectArgs)
	----------------------------------------------------------

	-- Ctrl+Shift+O: URLs -> xdg-open
	{
		key = "O",
		mods = "CTRL|SHIFT",
		action = wezterm.action.QuickSelectArgs({
			label = "Open URL",
			patterns = {
				[[(?:ipfs:|ipns:|magnet:|mailto:|gemini://|gopher://|https?://|news:|file://|ssh://|git://|/)[^\s<>"'`]+]],
			},
			action = wezterm.action_callback(function(window, pane)
				local url = window:get_selection_text_for_pane(pane)
				if url and url ~= "" then
					wezterm.open_with(url)
				end
			end),
		}),
	},

	-- Ctrl+Shift+E: file:line(:col) -> nvim +{line} {path}
	{
		key = "E",
		mods = "CTRL|SHIFT",
		action = wezterm.action.QuickSelectArgs({
			label = "Open file:line in nvim",
			patterns = {
				[[(?:[\w.\-]+/)*[\w.\-]+\.[A-Za-z0-9_]+(?::\d+){1,2}]],
			},
			action = wezterm.action_callback(function(window, pane)
				local sel = window:get_selection_text_for_pane(pane)
				if not sel or sel == "" then
					return
				end
				local path, line = sel:match("^(.+):(%d+):%d+$")
				if not path then
					path, line = sel:match("^(.+):(%d+)$")
				end
				if not path then
					return
				end
				window:perform_action(
					wezterm.action.SpawnCommandInNewTab({
						args = { "nvim", "+" .. line, path },
					}),
					pane
				)
			end),
		}),
	},

	-- Ctrl+Shift+F: file paths -> nvim
	{
		key = "F",
		mods = "CTRL|SHIFT",
		action = wezterm.action.QuickSelectArgs({
			label = "Open path in nvim",
			patterns = {
				[[(?:[\w.\-]+/)+[\w.\-]+\.[A-Za-z0-9_]+]],
			},
			action = wezterm.action_callback(function(window, pane)
				local path = window:get_selection_text_for_pane(pane)
				if path and path ~= "" then
					window:perform_action(wezterm.action.SpawnCommandInNewTab({ args = { "nvim", path } }), pane)
				end
			end),
		}),
	},

	-- Ctrl+Shift+D: directories -> yazi
	{
		key = "D",
		mods = "CTRL|SHIFT",
		action = wezterm.action.QuickSelectArgs({
			label = "Open directory in yazi",
			patterns = {
				[[(?:[\w.\-]+/)+[\w.\-]+/]],
			},
			action = wezterm.action_callback(function(window, pane)
				local dir = window:get_selection_text_for_pane(pane)
				if dir and dir ~= "" then
					window:perform_action(
						wezterm.action.SpawnCommandInNewTab({
							args = { "yazi", "--cwd-file=/tmp/yazi-cwd" },
							cwd = dir,
						}),
						pane
					)
				end
			end),
		}),
	},

	-- Ctrl+Shift+G: git commit hashes -> git show | moor
	{
		key = "G",
		mods = "CTRL|SHIFT",
		action = wezterm.action.QuickSelectArgs({
			label = "git show | moor",
			patterns = { [[\b[0-9a-f]{7,40}\b]] },
			action = wezterm.action_callback(function(window, pane)
				local hash = window:get_selection_text_for_pane(pane)
				if hash and hash ~= "" then
					window:perform_action(
						wezterm.action.SpawnCommandInNewTab({
							args = { "sh", "-c", 'git show "$1" | moor', "_", hash },
						}),
						pane
					)
				end
			end),
		}),
	},
}

return config
