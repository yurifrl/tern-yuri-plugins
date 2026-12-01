--!strict
-- Show the Anthropic icon on tabs, pane rows and parked cards for panes whose
-- program runs Claude Code. Wrappers (`c`, `headroom wrap claude`) would
-- otherwise get the shell icon. The names are `claude.programs` in
-- ~/.config/tern-yuri-plugins/config.yaml, read at load: reload plugins after
-- changing them.

local config = require("./lib/config")

local settings = config.reader({
	getenv = tern.getenv,
	exists = tern.fs.exists,
	read = tern.fs.read,
	warn = function(msg: string)
		tern.log.warn(msg)
	end,
})

for _, program in settings.section("claude", config.CLAUDE).programs do
	tern.chrome.program_icon(program, "provider-anthropic")
end
