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

	tern.command({
		id = "log",
		title = "Claude Restore: Show last restores",
		icon = "provider-anthropic",
		run = function(cx: any)
			local log = ctx.shared.get("restore-log")
			if type(log) ~= "table" or #log == 0 then
				cx:toast("info", "Claude Restore: no shell has started since the plugin loaded")
				return
			end
			local lines: { string } = {}
			for i = #log, math.max(1, #log - 5), -1 do
				local e = log[i]
				table.insert(lines, string.format("%s %s %s (%s ms)", os.date("%H:%M:%S", e.at), tostring(e.pane), tostring(e.outcome), tostring(e.ms)))
			end
			cx:toast("info", "Claude Restore: last " .. #lines .. " shells", table.concat(lines, " · "))
		end,
	})
end
