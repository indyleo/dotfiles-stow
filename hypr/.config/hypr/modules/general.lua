hl.config({
	general = {
		gaps_in = 10,
		gaps_out = 10,

		border_size = 3,

		-- Celeste: Aurora Summit Theme Colors
		["col.active_border"] = { colors = { "rgba(52eb9eee)", "rgba(4deeeaee)" }, angle = 45 },
		["col.inactive_border"] = "rgba(1a122eaa)",

		-- Set to true to enable resizing windows by clicking and dragging on borders and gaps
		resize_on_border = false,

		allow_tearing = false,

		layout = "master",
	},
	misc = {
		enable_swallow = true,
		swallow_regex = "^(footclient|alacritty|kitty|wezterm|foot|Alacritty)$",
	},
})
