local current_directory = ya.sync(function()
	return cx.active.current.cwd
end)

local function notify_error(message)
	ya.notify({
		title = "fzf",
		content = tostring(message),
		timeout = 5,
		level = "error",
	})
end

return {
	entry = function()
		local cwd = current_directory()
		local permit = ui.hide()
		local ok, output, err = pcall(function()
			local child, spawn_err = Command("fzf")
				:arg({ "--walker=file,dir,hidden", "--print0" })
				:cwd(tostring(cwd))
				:stdin(Command.INHERIT)
				:stdout(Command.PIPED)
				:stderr(Command.INHERIT)
				:spawn()
			if not child then
				return nil, spawn_err
			end
			return child:wait_with_output()
		end)
		permit:drop()

		if not ok then
			notify_error(output)
			return
		end
		if not output then
			notify_error(err or "Unable to run fzf.")
			return
		end

		local selected = output.stdout:match("([^\0]+)")
		if selected then
			ya.emit("reveal", { cwd:join(selected) })
		end
	end,
}
