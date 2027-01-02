-- ################################################################## --
-- __        ___           _                 ____        _            --
-- \ \      / (_)_ __   __| | _____      __ |  _ \ _   _| | ___  ___  --
--  \ \ /\ / /| | '_ \ / _` |/ _ \ \ /\ / / | |_) | | | | |/ _ \/ __| --
--   \ V  V / | | | | | (_| | (_) \ V  V /  |  _ <| |_| | |  __/\__ \ --
--    \_/\_/  |_|_| |_|\__,_|\___/ \_/\_/   |_| \_\\__,_|_|\___||___/ --
-- ################################################################## --

-- ========================= MONITORS ================================ --

local MON_TOP = "HDMI-A-1"
local MON_MAIN = "DP-1"
local MON_TOUCH = "HDMI-A-4"

-- ========================= HELPERS ================================= --

-- Window rules take a plain workspace ID. Under hyprsplit, IDs 1-5 / 6-10 /
-- 11-15 already belong to monitors 0 / 1 / 2, so the monitor is implied.
-- (The "N monitor:X" form is workspace-rule syntax, not window-rule syntax.)
local function ws(number, _monitor)
	return tostring(number)
end

-- Open windows of a class on a fixed workspace, every time they are
-- launched (not just at startup).
local function place(name, class, workspace, monitor)
	hl.window_rule({
		name = name,
		match = { class = class },
		workspace = ws(workspace, monitor),
	})
end

-- ========================= GENERAL RULES =========================== --

-- Ignore maximize requests from windows
hl.window_rule({
	name = "suppress-maximize",
	match = { class = ".*" },
	suppress_event = "maximize",
})

-- Stop empty XWayland windows from stealing focus (fixes dragging issues)
hl.window_rule({
	name = "xwayland-fix",
	match = {
		class = "^$",
		title = "^$",
		xwayland = true,
	},
	no_focus = true,
})

-- Overlay For Controller
hl.window_rule({
	name = "periscope-overlay",
	match = { class = "(?i).*periscope.*" },
	monitor = "OVERLAY silent",
	float = true,
	size = { 640, 360 },
	move = { 24, 24 },
	no_initial_focus = true,
	border_size = 0,
	rounding = 0,
	no_shadow = true,
	no_blur = true,
	no_anim = true,
})

-- ========================= PICTURE IN PICTURE ====================== --

-- Floating, pinned PiP window in the top-left corner
hl.window_rule({
	name = "picture-in-picture",
	match = {
		title = "^(Picture-in-Picture)$",
	},
	float = true,
	pin = true,
	size = { 480, 270 },
	move = { 14, 12 },
})

-- ========================= FEISHIN ================================= --

-- Feishin -> Workspace 13 (first workspace of the touch monitor)
hl.window_rule({
	name = "feishin-touch-display",
	match = {
		class = "^(feishin)$",
	},
	monitor = MON_TOUCH,
	workspace = ws(13, MON_TOUCH),
	fullscreen = false,
})

-- ========================= GAMING ================================== --

-- Steam games (class steam_app_<id>) open fullscreen
hl.window_rule({
	name = "steam-game-fullscreen",
	match = {
		class = "^steam_app_[1-9][0-9]*$",
	},
	float = false,
	fullscreen = true,
})

-- StarCraft II: fullscreen by title, for when the class doesn't match
hl.window_rule({
	name = "starcraft-2-fullscreen",
	match = {
		title = "^(StarCraft II)$",
	},
	float = false,
	fullscreen = true,
})

-- Brood War: fullscreen by title, for when the class doesn't match
hl.window_rule({
	name = "brood-war-fullscreen",
	match = {
		title = "^(Brood War)$",
	},
	float = false,
	fullscreen = true,
})

-- ========================= AUTO PLACEMENT ========================== --

-- Kitty titled "Terminal" (the one startup-apps.sh opens) -> Workspace 9, main monitor
-- Terminals with any other title open on whatever workspace you're on.
hl.window_rule({
	name = "main-terminal",
	match = {
		class = "^Kitty$",
		title = "^Terminal$",
	},
	workspace = ws(9, MON_MAIN),
})

-- btop -> Workspace 1, top monitor
place("btop-workspace", "^btop$", 1, MON_TOP)

-- Discord / Vesktop -> Workspace 8, main monitor
place("vesktop-workspace", "^vesktop$", 8, MON_MAIN)

-- Steam client -> Workspace 10, main monitor
place("steam-workspace", "^steam$", 10, MON_MAIN)

-- Mocktail Multi -> Workspace 11, main monitor
place("mocktail-multi", "^mocktail-multi", 11, MON_MAIN)

-- Roblox -> Workspace 11, main monitor
place("space.bigrat.mocktail", "^space.bigrat.mocktail$", 11, MON_MAIN)

-- Faugus Launcher -> Workspace 11, main monitor
place("io.github.Faugus.faugus-launcher", "^io.github.Faugus.faugus-launcher$", 11, MON_MAIN)

-- Prisim Launcher -> Workspace 11, main monitor
place("org.prismlauncher.PrismLauncher", "^org.prismlauncher.PrismLauncher$", 11, MON_MAIN)

-- Heroic -> Workspace 11, main monitor
place("heroic", "^heroic$", 11, MON_MAIN)

-- Eden -> Workspace 11, main monitor
place("eden", "^eden$", 11, MON_MAIN)

-- Tkmm -> Workspace 11, main monitor
place("Tkmm", "^Tkmm$", 11, MON_MAIN)

-- LibreWolf -> Workspace 7, main monitor
place("librewolf-workspace", "^librewolf$", 7, MON_MAIN)

-- Obs Studios -> Workspace 12, main monitor
place("com.obsproject.Studio", "^com.obsproject.Studio$", 12, MON_MAIN)

-- ========================= LAYER RULES ============================== --

-- Qs Stream
hl.layer_rule({
	match = { namespace = "qs-stream" },
	no_anim = true,
})

-- Rofi: blur the background
hl.layer_rule({
	match = {
		namespace = "rofi",
	},
	blur = true,
	ignore_alpha = 0.5,
})

-- Notifications: blur the background
hl.layer_rule({
	match = {
		namespace = "notifications",
	},
	blur = true,
	ignore_alpha = 0.5,
})

-- Quickshell: blur the background
hl.layer_rule({
	match = {
		namespace = "quickshell",
	},
	blur = true,
	ignore_alpha = 0.5,
})

-- Quickshell Screenshot: No Animation On
hl.layer_rule({
	match = {
		namespace = "qs-screenshot",
	},
	no_anim = true,
})
