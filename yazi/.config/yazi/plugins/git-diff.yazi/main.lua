--- @since 26.8.15
-- lf's preview: show `git diff` for modified tracked files, else the normal code preview.

local M = {}

function M:peek(job)
	local path = job.file.path
	local out = Command("git")
		:cwd(tostring(Url(path).parent))
		:arg({ "--no-optional-locks", "diff", "--color=always", "HEAD", "--", tostring(path) })
		:output()

	if not out or not out.status.success or out.stdout == "" then
		return require("code"):peek(job)
	end

	local lines, n = {}, 0
	for line in out.stdout:gmatch("[^\n]*\n") do
		n = n + 1
		if n > job.skip then
			lines[#lines + 1] = line
		end
		if n >= job.skip + job.area.h then
			break
		end
	end

	if job.skip > 0 and n < job.skip + job.area.h then
		return ya.emit("peek", { math.max(0, n - job.area.h), only_if = job.file.url, upper_bound = true })
	end

	local text = table.concat(lines):gsub("\t", string.rep(" ", rt.preview.tab_size))
	ya.preview_widget(job, ui.Text.parse(text):area(job.area))
end

function M:seek(job) require("code"):seek(job) end

return M
