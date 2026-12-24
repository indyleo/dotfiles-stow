--- @since 26.8.15
-- Cover thumbnails for epub and comic archives (lf's preview script).
-- Args: the thumbnailer (epub-thumbnailer | comicthumb), called as `tool in out.jpg 1024`.

local M = {}

local function fallback(job)
	local text
	for _, tool in ipairs({ "epub-meta", "exiftool" }) do
		if tool ~= "epub-meta" or job.args[1] == "epub-thumbnailer" then
			local out = Command(tool):arg({ tostring(job.file.path) }):output()
			if out and out.status.success and out.stdout ~= "" then
				text = out.stdout
				break
			end
		end
	end
	ya.preview_widget(job, ui.Text.parse(text or "No preview available"):area(job.area):wrap(ui.Wrap.YES))
end

function M:peek(job)
	local start, cache = os.clock(), ya.file_cache({ file = job.file, skip = 0 })
	if not cache then
		return
	end

	if not fs.cha(cache) then
		local tmp = tostring(cache) .. ".jpg"
		local out = Command(job.args[1]):arg({ tostring(job.file.path), tmp, "1024" }):output()
		if not out or not out.status.success or not fs.cha(Url(tmp)) then
			return fallback(job)
		end
		os.rename(tmp, tostring(cache))
	end

	ya.sleep(math.max(0, rt.preview.image_delay / 1000 + start - os.clock()))
	local _, err = ya.image_show(cache, job.area)
	ya.preview_widget(job, err)
end

function M:seek() end

return M
