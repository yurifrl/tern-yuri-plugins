--!strict
-- Yuri Plugins, host half (once per session daemon): starts the enabled
-- features that have a host part. See README.md and lib/features.luau.

local boot = require("./lib/boot")

boot.run(tern, {
	["claude-state"] = require("./features/claude-state/host"),
	["claude-restore"] = require("./features/claude-restore/host"),
	["tab-status"] = require("./features/tab-status/host"),
	statusline = require("./features/statusline/host"),
})
