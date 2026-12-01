--!strict
-- claude-restore (window): the Anthropic icon on tabs, pane rows and parked
-- cards for panes whose program runs Claude Code. Wrappers (`c`,
-- `headroom wrap claude`) would otherwise get the shell icon. The names are
-- `claude.programs` in config.yaml, read at start: reload after changing them.

local config = require("../../lib/config")

return function(tern: any, ctx: any)
	for _, program in ctx.config.section("claude", config.CLAUDE).programs do
		tern.chrome.program_icon(program, "provider-anthropic")
	end
end
