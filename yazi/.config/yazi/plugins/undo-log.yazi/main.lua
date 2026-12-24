--- @since 26.8.15
-- Records Yazi's own trash / paste / rename so `tools.sh undo` can revert them.
-- Same line format as the script: action <US> field <US> field ...

local SEP = "\31"

local function log_path()
	local state = os.getenv("XDG_STATE_HOME")
	if not state or state == "" then
		state = os.getenv("HOME") .. "/.local/state"
	end
	return state .. "/yazi", state .. "/yazi/undo.log"
end

local function write(action, fields)
	if #fields == 0 then
		return
	end
	for _, v in ipairs(fields) do
		if v:find("[\n\31]") then
			return -- cannot be stored in a line-based log
		end
	end

	local dir, path = log_path()
	local file = io.open(path, "a")
	if not file then
		os.execute("mkdir -p " .. ya.quote(dir))
		file = io.open(path, "a")
	end
	if file then
		file:write(action, SEP, table.concat(fields, SEP), "\n")
		file:close()
	end
end

-- lf kept the log bounded: past 1000 lines, keep the newest 500
local function trim()
	local _, path = log_path()
	local file = io.open(path, "r")
	if not file then
		return
	end
	local lines = {}
	for line in file:lines() do
		lines[#lines + 1] = line
	end
	file:close()

	if #lines > 1000 then
		file = io.open(path, "w")
		if file then
			file:write(table.concat(lines, "\n", #lines - 499), "\n")
			file:close()
		end
	end
end

local function setup()
	trim()

	ps.sub("trash", function(body)
		local t = {}
		for _, url in ipairs(body.urls) do
			t[#t + 1] = tostring(url)
		end
		write("trash", t)
	end)

	-- cut + paste
	ps.sub("move", function(body)
		local t = {}
		for _, item in ipairs(body.items) do
			t[#t + 1] = tostring(item.from)
			t[#t + 1] = tostring(item.to)
		end
		write("move", t)
	end)

	-- copy + paste
	ps.sub("duplicate", function(body)
		local t = {}
		for _, item in ipairs(body.items) do
			t[#t + 1] = tostring(item.to)
		end
		write("copy", t)
	end)

	ps.sub("rename", function(body)
		write("rename", { tostring(body.from), tostring(body.to) })
	end)

	ps.sub("bulk-rename", function(body)
		local t = {}
		for from, to in pairs(body) do
			t[#t + 1] = tostring(from)
			t[#t + 1] = tostring(to)
		end
		write("bulk_rename", t)
	end)
end

return { setup = setup }
