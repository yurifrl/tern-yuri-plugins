--!strict
-- What both entry points do: read config.yaml once, build the shared ctx and
-- start the enabled features' halves (lib/features.luau).

local config = require("./config")
local features = require("./features")

local M = {}

--- Starts `halves` (feature name -> module function) with Tern's `tern`.
--- Returns the config reader, the names started and the ctx.
function M.run(tern: any, halves: { [string]: features.Half }): (any, { string }, any)
	local settings = config.reader({
		getenv = tern.getenv,
		exists = tern.fs.exists,
		read = tern.fs.read,
		warn = function(msg: string)
			tern.log.warn(msg)
		end,
	})
	local enabled = settings.section("features", features.DEFAULTS)
	local ctx = { config = settings, shared = features.shared(tern) }
	local started = features.start(tern, halves, enabled, ctx, tern.plugin.dir)
	-- What actually runs, for "Show features" (the config may have changed since).
	ctx.shared.set("started-" .. tostring(tern.context), started)
	tern.log.info("yuri-plugins: " .. tostring(tern.context) .. " features: " .. table.concat(started, ", "))
	return settings, started, ctx
end

return M
