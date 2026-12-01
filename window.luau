--!strict
-- Yuri Plugins, window half (one per window): starts the enabled features
-- that have a window part, and the plugin's own palette commands.

local boot = require("./lib/boot")
local features = require("./lib/features")

local settings = boot.run(tern, {
	["claude-restore"] = require("./features/claude-restore/window"),
	["tab-status"] = require("./features/tab-status/window"),
	chirp = require("./features/chirp/window"),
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
		local enabled = settings.section("features", features.DEFAULTS)
		local parts: { string } = {}
		for _, name in features.ORDER do
			table.insert(parts, name .. (if enabled[name] then " on" else " off"))
		end
		cx:toast("info", table.concat(parts, " · "), settings.path())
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
