--- @since 26.8.15
-- lf's ruler: branch name, "·" when dirty, commits behind / ahead of upstream.

local current = ya.sync(function() return tostring(cx.active.current.cwd) end)

local update = ya.sync(function(st, cwd, text)
	if cwd == tostring(cx.active.current.cwd) then
		st.cwd, st.text = cwd, text
		ui.render()
	end
end)

local function git(cwd, args)
	local out = Command("git"):cwd(cwd):arg({ "--no-optional-locks" }):arg(args):output()
	if out and out.status.success then
		return (out.stdout:gsub("%s+$", ""))
	end
end

local function entry()
	local cwd = current()
	local branch = git(cwd, { "symbolic-ref", "--short", "HEAD" }) or git(cwd, { "rev-parse", "--short", "HEAD" })
	if not branch or branch == "" then
		return update(cwd, "")
	end

	local text = "  " .. branch
	local dirty = git(cwd, { "status", "--porcelain" })
	if dirty and dirty ~= "" then
		text = text .. " ·"
	end

	local counts = git(cwd, { "rev-list", "--left-right", "--count", "@{u}...HEAD" })
	if counts then
		local behind, ahead = counts:match("(%d+)%s+(%d+)")
		if behind and behind ~= "0" then
			text = text .. " ↓" .. behind
		end
		if ahead and ahead ~= "0" then
			text = text .. " ↑" .. ahead
		end
	end
	update(cwd, text)
end

local function setup(st)
	Header:children_add(function(self)
		if st.cwd ~= tostring(self._current.cwd) or st.text == "" then
			return ""
		end
		return ui.Span(st.text):fg("#f5bc69")
	end, 1100, Header.LEFT)

	local refresh = function() ya.emit("plugin", { "git-branch" }) end
	for _, kind in ipairs({ "cd", "tab", "rename", "bulk-rename", "move", "trash", "delete", "duplicate" }) do
		ps.sub(kind, refresh)
	end
end

return { setup = setup, entry = entry }
