local selected_paths = ya.sync(function()
	local paths = {}
	for _, file in pairs(cx.active.selected) do
		paths[#paths + 1] = tostring(file.url.path)
	end
	if #paths == 0 then
		local hovered = cx.active.current.hovered
		if hovered then
			paths[1] = tostring(hovered.url.path)
		end
	end
	return paths
end)

local function to_bash_path(path)
	if ya.target_os() ~= "windows" then
		return path
	end

	path = path:gsub("\\", "/")
	if path:sub(1, 8):lower() == "//?/unc/" then
		path = "//" .. path:sub(9)
	elseif path:match("^//%?/[A-Za-z]:/") then
		path = path:sub(5)
	end
	path = path:gsub("^/([A-Za-z]:/)", "%1")
	local drive, tail = path:match("^([A-Za-z]):/(.*)$")
	if not drive then
		return path
	end
	return "/" .. drive:lower() .. "/" .. tail
end

return {
	entry = function()
		local paths = selected_paths()
		if #paths == 0 then
			ya.notify({
				title = "Copy Bash path",
				content = "No file or folder is selected.",
				timeout = 3,
				level = "warn",
			})
			return
		end

		local bash_paths = {}
		for _, path in ipairs(paths) do
			bash_paths[#bash_paths + 1] = to_bash_path(path)
		end
		ya.clipboard(table.concat(bash_paths, "\n"))
		ya.notify({
			title = "Copy Bash path",
			content = #bash_paths == 1 and "Copied Bash path." or ("Copied " .. #bash_paths .. " Bash paths."),
			timeout = 3,
		})
	end,
}
