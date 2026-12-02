--!strict
-- Runs the plugin's features inside one Tern plugin.
--
-- A feature half (features/<name>/host.luau or window.luau) is a module that
-- returns `function(tern, ctx)`. It gets its own view of the Tern API, so
-- features cannot step on each other:
--   kv        keys stored as "<name>.<key>"
--   command   ids registered as "<name>-<id>"
--   css       sheets named "<name>-<id>"
--   block     block.define ids registered as "<name>-<id>" (declare them so in
--             plugin.toml [[blocks]])
--   on        handlers join one dispatcher per event (see `bus`), so two
--             features may listen to the same event; a `spawn` handler's
--             returned spec feeds the next one
--   log       lines start with "<name>:"
--   plugin    .dir is the feature's folder; .data and the rest are the plugin's
-- Everything else is Tern's own API. `ctx` carries what the root shares:
--   ctx.config   the config.yaml reader (lib/config.luau)
--   ctx.shared   data features exchange: get/set, one file per key (M.shared)

local M = {}

-- Load order: claude-state publishes what tab-status and chirp read.
M.ORDER = { "claude-state", "claude-restore", "tab-status", "chirp", "statusline" }

-- `features` in config.yaml: every feature on unless switched off.
M.DEFAULTS = {
	["claude-state"] = true,
	["claude-restore"] = true,
	["tab-status"] = true,
	chirp = true,
	statusline = true,
} :: { [string]: any }

export type Bus = {
	add: (event: string, fn: (...any) -> any) -> (),
	-- Handlers per event, for tests.
	handlers: { [string]: { (...any) -> any } },
}

-- One Tern handler per event, fanning out to every feature's. A handler that
-- raises is logged and skipped; the others still run.
function M.bus(tern: any): Bus
	local handlers: { [string]: { (...any) -> any } } = {}
	local self: Bus
	self = {
		handlers = handlers,
		add = function(event: string, fn: (...any) -> any)
			local list = handlers[event]
			if list then
				table.insert(list, fn)
				return
			end
			list = { fn }
			handlers[event] = list
			if event == "spawn" then
				-- Each handler gets the last one's spec; nil leaves it as is.
				tern.on(event, function(spec: any, ...: any): any
					for _, h in list :: { (...any) -> any } do
						local ok, result = pcall(h, spec, ...)
						if not ok then
							tern.log.error("yuri-plugins: spawn handler failed", result)
						elseif result ~= nil then
							spec = result
						end
					end
					return spec
				end)
			elseif event == "reopen" then
				-- A handler returns the command to run instead; the next sees it as ev.command.
				tern.on(event, function(ev: any, ...: any): any
					local command: any = nil
					for _, h in list :: { (...any) -> any } do
						local ok, result = pcall(h, ev, ...)
						if not ok then
							tern.log.error("yuri-plugins: reopen handler failed", result)
						elseif result ~= nil then
							command = result
							ev.command = result
						end
					end
					return command
				end)
			else
				-- The first truthy result (an action handler's "consumed") is returned;
				-- for *_action events the remaining handlers are skipped.
				local consumes = string.sub(event, -7) == "_action"
				tern.on(event, function(...: any): any
					for _, h in list :: { (...any) -> any } do
						local ok, result = pcall(h, ...)
						if not ok then
							tern.log.error("yuri-plugins: " .. event .. " handler failed", result)
						elseif result and consumes then
							return result
						end
					end
					return nil
				end)
			end
		end,
	}
	return self
end

--- What one feature publishes for others: one JSON file per key under
--- <plugin data>/shared/, kept out of kv.json so a busy publisher doesn't
--- share a file with every window's writes. A read that fails (a write in
--- progress) returns the last good value; a missing file is nil.
function M.shared(tern: any): any
	local dir = tern.plugin.data .. "/shared"
	local last: { [string]: any } = {}
	local function path(key: string): string
		return dir .. "/" .. key .. ".json"
	end
	return {
		get = function(key: string): any
			local ok, value = pcall(function(): any
				local p = path(key)
				if not tern.fs.exists(p) then
					return nil
				end
				return tern.json.decode(tern.fs.read(p, 1048576))
			end)
			if ok then
				last[key] = value
			end
			return last[key]
		end,
		set = function(key: string, value: any)
			local ok, err = pcall(function()
				if not tern.fs.exists(dir) then
					tern.fs.mkdir(dir)
				end
				tern.fs.write(path(key), tern.json.encode(value))
			end)
			if not ok then
				tern.log.warn("yuri-plugins: writing shared " .. key .. " failed", err)
			end
		end,
	}
end

--- Feature `name`'s view of `tern`, rooted at folder `dir`.
function M.scope(tern: any, name: string, dir: string, bus: Bus): any
	local prefix = name .. "."
	local log = {}
	for _, level in { "debug", "info", "warn", "error" } do
		log[level] = function(...: any)
			tern.log[level](name .. ":", ...)
		end
	end
	local view = {
		kv = {
			get = function(key: string): any
				return tern.kv.get(prefix .. key)
			end,
			set = function(key: string, value: any)
				tern.kv.set(prefix .. key, value)
			end,
		},
		command = function(spec: any): any
			local scoped = table.clone(spec)
			scoped.id = name .. "-" .. spec.id
			return tern.command(scoped)
		end,
		css = function(id: string, css: string): any
			return tern.css(name .. "-" .. id, css)
		end,
		block = setmetatable({
			define = function(id: string, spec: any): any
				return tern.block.define(name .. "-" .. id, spec)
			end,
		}, {
			__index = function(_, key: string): any
				return tern.block[key]
			end,
		}),
		on = function(event: string, fn: (...any) -> any)
			bus.add(event, fn)
		end,
		log = log,
		plugin = setmetatable({ dir = dir }, {
			__index = function(_, key: string): any
				return tern.plugin[key]
			end,
		}),
	}
	return setmetatable(view, {
		__index = function(_, key: string): any
			return tern[key]
		end,
	})
end

export type Half = (tern: any, ctx: any) -> ()

--- Runs the enabled halves in M.ORDER. `halves` maps a feature to its module
--- function (a feature without this half is absent); `enabled` is the merged
--- `features` config. A half that raises is logged; the rest still start.
--- Returns the names started.
function M.start(tern: any, halves: { [string]: Half }, enabled: { [string]: any }, ctx: any, root: string): { string }
	local bus = M.bus(tern)
	local started: { string } = {}
	for _, name in M.ORDER do
		local half = halves[name]
		if half and enabled[name] == true then
			local view = M.scope(tern, name, root .. "/features/" .. name, bus)
			local ok, err = pcall(half, view, ctx)
			if ok then
				table.insert(started, name)
			else
				-- Handlers or timers it set up before failing stay live until a reload.
				tern.log.error("yuri-plugins: feature " .. name .. " failed to start", err)
			end
		end
	end
	return started
end

return M
