--!strict
-- Yuri Plugins, window half (one per window): starts the enabled features
-- that have a window part, and the plugin's own palette commands.

local boot = require("./lib/boot")
local features = require("./lib/features")

local settings, _, ctx = boot.run(tern, {
	["claude-restore"] = require("./features/claude-restore/window"),
	["tab-status"] = require("./features/tab-status/window"),
	chirp = require("./features/chirp/window"),
	statusline = require("./features/statusline/window"),
})

local function tern_bin(): string
	local local_bin = (tern.getenv("HOME") or "") .. "/.local/bin/tern"
	return if tern.fs.exists(local_bin) then local_bin else "tern"
end

tern.command({
	id = "features",
	title = "Yuri Plugins: Show features",
	icon = "provider-anthropic",
	run = function(cx: WindowCx)
		-- What runs now (each half records its own), and what config.yaml asks for.
		local running: { [string]: boolean } = {}
		for _, half in { "host", "window" } do
			local list = ctx.shared.get("started-" .. half)
			if type(list) == "table" then
				for _, name in list do
					running[name] = true
				end
			end
		end
		local wanted = settings.section("features", features.DEFAULTS)
		local parts: { string } = {}
		local stale = false
		for _, name in features.ORDER do
			table.insert(parts, name .. (if running[name] then " on" else " off"))
			stale = stale or (wanted[name] == true) ~= (running[name] == true)
		end
		cx:toast(
			if stale then "error" else "info",
			table.concat(parts, " · "),
			if stale then "Not what config.yaml asks for: run Yuri Plugins: Reload, or check the log" else settings.path()
		)
	end,
})

tern.command({
	id = "reload",
	title = "Yuri Plugins: Reload (apply config.yaml features)",
	icon = "provider-anthropic",
	run = function(cx: WindowCx)
		tern.process.run({ tern_bin(), "plugin", "reload", "tern-yuri-plugins" }, { timeout_ms = 30000 }, function(res: ProcessResult)
			if res.status ~= 0 then
				cx:toast("error", "Yuri Plugins: reload failed", res.stderr)
			end
		end)
	end,
})
