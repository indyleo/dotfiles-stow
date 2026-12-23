-- Palette colours (see theme.toml)
local GREEN, CYAN, AMBER, PINK, ORANGE = "#52eb9e", "#4deeea", "#f5bc69", "#d94f90", "#ff9f1c"

-- git status signs next to file names (plugin: yazi-rs/plugins:git)
th.git = th.git or {}
th.git.unstaged = ui.Style():fg(AMBER)
th.git.staged = ui.Style():fg(GREEN)
th.git.added = ui.Style():fg(GREEN)
th.git.untracked = ui.Style():fg(CYAN)
th.git.ignored = ui.Style():fg("#7e8293")
th.git.deleted = ui.Style():fg(PINK):bold()
th.git.updated = ui.Style():fg(ORANGE)
require("git"):setup()

-- keep zoxide's database fresh on every cd (lf's on-cd hook)
require("zoxide"):setup({ update_db = true })

-- owner:group in the status bar (lf's eza ruler)
Status:children_add(function()
	local h = cx.active.current.hovered
	if not h or ya.target_family() ~= "unix" then
		return ""
	end
	return ui.Line({
		ui.Span(ya.user_name(h.cha.uid) or tostring(h.cha.uid)):fg(CYAN),
		ui.Span(":"):fg("#7e8293"),
		ui.Span(ya.group_name(h.cha.gid) or tostring(h.cha.gid)):fg(CYAN),
		" ",
	})
end, 500, Status.RIGHT)
