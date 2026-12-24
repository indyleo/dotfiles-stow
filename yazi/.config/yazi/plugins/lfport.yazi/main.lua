--- @since 26.8.15
-- lf commands that need to see Yazi's state: glob select / unselect, select by
-- extension, and bulk rename ("selection, else every file").

local listing = ya.sync(function()
	local files = {}
	for i = 1, #cx.active.current.files do
		local f = cx.active.current.files[i]
		files[#files + 1] = { name = f.name, url = f.url }
	end
	local h = cx.active.current.hovered
	return files, h and h.name
end)

local selection = ya.sync(function()
	local t = {}
	for _, f in pairs(cx.active.selected) do
		t[#t + 1] = tostring(f.url)
	end
	table.sort(t)
	return t
end)

-- Shell glob (* ? [..]) to an anchored Lua pattern
local function to_pattern(glob)
	local out, i = { "^" }, 1
	while i <= #glob do
		local c = glob:sub(i, i)
		local close = c == "[" and glob:find("]", i + 2, true)
		if c == "*" then
			out[#out + 1] = ".*"
		elseif c == "?" then
			out[#out + 1] = "."
		elseif close then
			local set = glob:sub(i + 1, close - 1):gsub("%%", "%%%%"):gsub("^!", "^")
			out[#out + 1] = "[" .. set .. "]"
			i = close
		else
			out[#out + 1] = c:gsub("%p", "%%%0")
		end
		i = i + 1
	end
	out[#out + 1] = "$"
	return table.concat(out)
end

local function toggle(files, pattern, state)
	local matched = {}
	for _, f in ipairs(files) do
		if tostring(f.name):find(pattern) then
			matched[#matched + 1] = fs.file(f.url)
		end
	end
	if #matched == 0 then
		return ya.notify { title = "Select", content = "No files match", timeout = 3 }
	end
	matched.state = state
	ya.emit("toggle_all", matched)
end

local function glob(state, title)
	local value, event = ya.input { title = title, pos = { "top-center", y = 2, w = 50 } }
	if event == 1 and value ~= "" then
		toggle(listing(), to_pattern(value), state)
	end
end

local function bulk_rename()
	local cmd = { "bash ~/.config/yazi/scripts/tools.sh bulk_rename ''" }
	for _, path in ipairs(selection()) do
		-- "%" is Yazi's shell placeholder, so a literal one is doubled
		cmd[#cmd + 1] = ya.quote(path):gsub("%%", "%%%%")
	end
	ya.emit("shell", { table.concat(cmd, " "), block = true })
end

local function entry(_, job)
	local action = job.args[1]
	if action == "select" then
		glob("on", "Glob to select:")
	elseif action == "unselect" then
		glob("off", "Glob to unselect:")
	elseif action == "select-ext" then
		local files, name = listing()
		local ext = name and tostring(name):match("^.+%.([^.]+)$")
		if not ext then
			return ya.notify { title = "Select", content = "No extension on this file", timeout = 3 }
		end
		toggle(files, to_pattern("*." .. ext), "on")
	elseif action == "bulk-rename" then
		bulk_rename()
	end
end

return { entry = entry }
