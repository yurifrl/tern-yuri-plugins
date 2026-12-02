-- Behavior scenarios for features/tab-status (upstream yoyooyooo/tern-tab-status's,
-- plus Claude Code). Each half runs against a fake `tern`, unscoped, so kv keys
-- here are the feature's own ("read" marks); shared data lives in files under plugin.data/shared.
local config = require("../lib/config")
local features = require("../lib/features")
local tab_host = require("../features/tab-status/host")
local tab_window = require("../features/tab-status/window")

local function context(api)
    return {
        config = config.reader({
            getenv = api.getenv or function() return nil end,
            exists = if api.fs then api.fs.exists else function() return false end,
            read = if api.fs then api.fs.read else function() return "" end,
            warn = function(msg) if api.log then api.log.warn(msg) end end,
        }),
        shared = features.shared(api),
    }
end
-- `scoped`: run the half through the real loader (lib/features.luau), as Tern
-- does, so its kv keys, command ids and css names carry "tab-status".
local function run_half(half, api, scoped)
    if scoped then
        local view = features.scope(api, "tab-status", "/plugin/features/tab-status", features.bus(api))
        half(view, context(api))
    else
        half(api, context(api))
    end
end
local function load_host_plugin(api, scoped) run_half(tab_host, api, scoped) end
local function load_window_plugin(api, scoped) run_half(tab_window, api, scoped) end

local cases = 0
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function test(label, run)
    local ok, err = pcall(run)
    assert(ok, label .. ": " .. tostring(err))
    cases += 1
end
local null = {}
local function clone(value)
    if type(value) ~= "table" or value == null then return value end
    local copy = {}
    for key, item in pairs(value) do copy[key] = clone(item) end
    return copy
end

local function environment(store, scoped)
    local e = {store = store or {}, native = {}, handlers = {}, scoped = scoped}
    local function get(key) return clone(e.store[key]) end
    local function set(key, value)
        e.store[key] = clone(value)
    end
    e.kv = {get = get, set = set}
    load_host_plugin({
        kv = e.kv,
        plugin = {data = "/data"},
        pane = {list = function() return clone(e.native) end},
        on = function(name, fn) e.handlers[name] = fn end,
        timer = function(ms, fn)
            e.host_timer = {ms = ms, fn = fn}
            return {cancel = function() end}
        end,
    }, scoped)
    function e:tick_host()
        local timer = self.host_timer
        assert(timer, "Host refresh scheduled")
        self.host_timer = nil
        timer.fn()
    end
    return e
end

local function runtime(e)
    e = e or environment()
    local r = {
        env = e, store = e.store, panes = {}, tabs = {}, surfaces = {}, files = {}, focused = nil,
        pane_reads = 0, surface_reads = 0, color_writes = 0, css_calls = 0,
    }
    r.cx = {
        agents = {list = function() error("Agent snapshots must not be read") end},
        session = {
            pane = function(_, exact)
                assert(type(exact) == "string", "Native pane lookup keeps the exact string ID")
                r.pane_reads += 1
                return r.panes[exact]
            end,
            focused = function() return r.focused end,
            tabs = function() return clone(r.tabs) end,
            surface = function(_, exact, options)
                r.surface_reads += 1
                equal(options.nodes, 1, "Surface node budget")
                equal(options.depth, 1, "Surface depth budget")
                equal(options.max_chars, 128, "Surface text budget")
                return r.surfaces[exact]
            end,
        },
        layout = {color_tab = function(_, id, color)
            r.color_writes += 1
            if r.unaddressable == id then return end
            for _, tab in ipairs(r.tabs) do
                if tab.id == id then tab.color = color; return end
            end
            error("Unknown tab " .. tostring(id))
        end},
    }
    function r:boot()
        if self.timer then self.timer:cancel() end
        self.handlers, self.commands = {}, {}
        local api = {
            json = {null = null, decode = function(value) return value end}, kv = e.kv,
            getenv = function(name) return if name == "HOME" then "/home/test" else nil end,
            log = {warn = function(msg) self.warnings = (self.warnings or 0) + 1; self.last_warning = msg end},
            plugin = {data = "/data"},
            fs = {
                exists = function(path) return self.files[path] ~= nil end,
                read = function(path) return assert(self.files[path], "Missing file " .. path) end,
            },
            css = function(name, css)
                self.css_name = name
                self.css = css
                self.css_calls += 1
            end,
            on = function(event, fn) self.handlers[event] = fn end,
            command = function(spec) self.commands[spec.id] = spec end,
            timer = function(ms, fn)
                local timer = {ms = ms, fn = fn, canceled = false}
                function timer:cancel() self.canceled = true end
                self.timer = timer
                return timer
            end,
        }
        api.process = {run = function(_, _, callback)
            self.inspect_callback = callback
        end}
        load_window_plugin(api, e.scoped)
    end
    function r:tick()
        local timer = self.timer
        assert(timer and not timer.canceled, "Window refresh scheduled")
        self.timer = nil
        timer.fn(self.cx)
    end
    function r:event(name, event) self.handlers[name](event or {}, self.cx) end
    function r:command(name) self.commands[name].run(self.cx) end
    function r:available(name)
        local command = assert(self.commands[name], "Unknown command " .. name)
        return not command.available or command.available(self.cx)
    end
    function r:add(id, program, event_id)
        local exact = string.format("%.0f", id)
        local pane = {pane = event_id or id, program = program or "omp", focused = false, alert = false}
        self.panes[exact] = pane
        table.insert(e.native, {pane = id})
        e:tick_host()
        return pane, exact
    end
    function r:focus(pane)
        for _, item in pairs(self.panes) do item.focused = item == pane end
        self.focused = pane and pane.pane or nil
    end
    r:boot()
    return r
end
local function read(r, pane) return (r.store["read"] or {})[tostring(pane.pane)] end
local function tab_fixture(color, store)
    local r = runtime(environment(store))
    local tab = {id = 7, session = 4, color = color}
    table.insert(r.tabs, tab)
    return r, tab
end

test("host publishes exact native pane IDs and refreshes the roster", function()
    local e = environment()
    e.native = {{pane = 360382115872779}, {pane = 360382115872777}}
    e:tick_host()
    local published = {}
    for _, id in ipairs(e.store["native-panes"]) do published[id] = true end
    equal(#e.store["native-panes"], 2, "Initial roster size")
    equal(published["360382115872777"], true, "First complete ID")
    equal(published["360382115872779"], true, "Second complete ID")
    e.native = {{pane = 360382115872779}, {pane = 186951336460348}}
    e:tick_host()
    published = {}
    for _, id in ipairs(e.store["native-panes"]) do published[id] = true end
    equal(#e.store["native-panes"], 2, "Replacement roster size")
    equal(published["186951336460348"], true, "New native pane published")
    equal(published["360382115872777"], nil, "Removed native pane unpublished")
end)

test("lifecycle events discover panes without a timer callback", function()
    local e = environment()
    local r = runtime(e)
    r:tick()
    local exact = "360382115872777"
    e.native = {{pane = 360382115872777}}
    r.panes[exact] = {pane = 8538394984457, program = "omp", focused = false, alert = false}
    local handler = e.handlers.title
    assert(handler, "Host title event refreshes the native roster")
    handler({pane = 360382115872777})
    r:event("pane_created", {pane = 8538394984457})
    assert(string.find(r.css, exact, 1, true), "New pane gets status styling without firing either timer")
    r.store.enabled = false
    r:event("command_finished", {pane = 8538394984457})
    equal(r.css, "", "Shared pause applies on a lifecycle event without a timer")
end)

test("window start installs persisted pane styles without a timer callback", function()
    local r = runtime()
    local _, exact = r:add(360382115872779, "pi", 8538394984459)
    r.handlers.window_start(r.cx)
    assert(string.find(r.css, exact, 1, true), "Window start installs styles directly")
end)

test("focused done and failed results are read immediately", function()
    for _, result in ipairs({"done", "failed"}) do
        local r = runtime()
        local pane = r:add(1)
        r:focus(pane)
        r:event("agent_finished", {pane = pane.pane, result = result})
        equal(read(r, pane), true, "Focused result read before polling")
        equal(pane.alert, false, "Completion does not change native attention")
        r:focus(nil)
        pane.alert = true
        r:tick()
        equal(read(r, pane), true, "Delayed attention remains read after leaving")
    end
end)

test("each new away result replaces a prior read result", function()
    local r = runtime()
    local pane = r:add(1)
    for _, result in ipairs({"failed", "done", "failed"}) do
        r:focus(pane)
        r:event("focus")
        equal(read(r, pane), true, "Prior result viewed")
        r:focus(nil)
        pane.alert = true
        r:event("agent_finished", {pane = pane.pane, result = result})
        equal(read(r, pane), nil, "New away result is unread")
        equal(pane.alert, true, "Native attention retained")
    end
end)

test("focus acknowledges only the focused pane", function()
    local r = runtime()
    local first = r:add(1)
    local second = r:add(2)
    first.alert, second.alert = true, true
    r:focus(first)
    r:event("focus")
    equal(read(r, first), true, "Focused pane read")
    equal(read(r, second), nil, "Other pane remains unread")
    r:focus(second)
    r:event("focus")
    equal(read(r, first), true, "Previous pane stays read")
    equal(read(r, second), true, "Second pane read independently")
end)

test("focused snapshot acknowledges only supported panes", function()
    local r = runtime()
    local first = r:add(1)
    local second = r:add(2)
    first.alert, second.alert = true, true
    r:focus(first)
    r:tick()
    equal(read(r, first), true, "Focused snapshot read")
    equal(read(r, second), nil, "Other snapshot remains unread")
end)

test("read persists across leaving and window reload", function()
    local r = runtime()
    local pane = r:add(1)
    pane.alert = true
    r:focus(pane)
    r:tick()
    r:focus(nil)
    r:boot()
    r:tick()
    equal(read(r, pane), true, "Read marker survives reload")
    equal(pane.alert, true, "Reload does not acknowledge native attention")
    r:event("agent_finished", {pane = pane.pane, result = "done"})
    equal(read(r, pane), nil, "New result resets persisted read")
end)

test("pane closure removes only its own persisted read", function()
    local r = runtime()
    local first = r:add(1)
    local second = r:add(2)
    r:focus(first); r:event("focus")
    r:focus(second); r:event("focus")
    r:event("pane_closed", {pane = first.pane})
    equal(read(r, first), nil, "Closed pane marker removed")
    equal(read(r, second), true, "Other pane marker retained")
end)

test("paused events still maintain per-pane read state", function()
    local r = runtime()
    local first = r:add(1)
    local second = r:add(2)
    r:command("pause")
    r:focus(first)
    r:event("agent_finished", {pane = first.pane, result = "failed"})
    equal(read(r, first), true, "Paused focused result read")
    r:focus(second)
    r:event("focus")
    equal(read(r, second), true, "Paused focus recorded")
    r:event("agent_finished", {pane = first.pane, result = "done"})
    equal(read(r, first), nil, "Paused away result replaces prior read")
    equal(read(r, second), true, "Other paused read preserved")
    r:command("resume")
    equal(read(r, first), nil, "Resume preserves unread result")
end)

test("shared pause crosses windows and survives reload without metadata reads", function()
    local e = environment()
    local first, second = runtime(e), runtime(e)
    first:add(1)
    second:add(2, "/bin/zsh")
    second.surfaces["2"] = {surface = {role = "omp.session"}}
    first:tick(); second:tick()
    assert(first.css ~= "" and second.css ~= "", "Enabled windows install styles")
    first:command("pause")
    for _, r in ipairs({first, second}) do
        r.cx.session.pane = function() error("Paused pane metadata unavailable") end
        r.cx.session.surface = function() error("Paused surface unavailable") end
    end
    second:tick()
    equal(first.css, "", "Initiating window removes styles")
    equal(second.css, "", "Other window observes pause")
    second:boot(); second:tick()
    equal(second.css, "", "Paused reload removes styles without metadata")
    equal(e.store.enabled, false, "Pause persisted in shared storage")
end)

test("resume is shared between windows", function()
    local e = environment({enabled = false})
    local first, second = runtime(e), runtime(e)
    first:tick(); second:tick()
    first:command("resume")
    second:tick()
    equal(e.store.enabled, true, "Resume persisted")
    assert(first.css ~= "" and second.css ~= "", "Both windows resume styles")
end)

test("sweep preference is shared, persistent and independent of pause", function()
    local e = environment()
    local first, second = runtime(e), runtime(e)
    equal(first:available("disable_sweep"), true, "Native sweep is enabled by default")
    equal(first:available("enable_sweep"), false, "No redundant enable action")
    first:command("disable_sweep")
    equal(e.store.disable_sweep, true, "Disabled preference persists")
    equal(second:available("disable_sweep"), false, "Other window sees disabled preference without polling")
    equal(second:available("enable_sweep"), true, "Other window offers restore")
    first:command("pause")
    second:boot()
    equal(second:available("enable_sweep"), true, "Reload while paused retains disabled preference")
    first:command("resume")
    equal(e.store.disable_sweep, true, "Resume does not reset sweep preference")
    second:command("enable_sweep")
    equal(e.store.disable_sweep, false, "Enabled preference persists")
    first:boot()
    equal(first:available("disable_sweep"), true, "Reload keeps native sweeps enabled")
    equal(first:available("enable_sweep"), false, "Restore no longer offered")
    equal(e.store.enabled, true, "Sweep change does not pause status")
end)

test("new native panes and old OMP shells become eligible on refresh", function()
    local r = runtime()
    r:tick()
    local pane, exact = r:add(186951336460348, "/bin/zsh", 12345)
    pane.alert = true
    r:focus(pane)
    r:tick()
    equal(read(r, pane), nil, "Ordinary shell ignored")
    r.surfaces[exact] = {surface = {role = "omp.session"}}
    r:tick()
    equal(read(r, pane), true, "Old OMP shell identified after surface appears")
    equal((r.store["read"] or {})[exact], nil, "Read uses event SDK ID rather than native ID")
end)

test("direct executable basenames identify OMP and Pi without surfaces", function()
    for _, program in ipairs({"omp", "pi", "/opt/bin/omp", "/opt/bin/pi", "C:\\tools\\omp", "C:\\tools\\pi"}) do
        local r = runtime()
        local pane = r:add(1, program)
        pane.alert = true
        r:focus(pane)
        r.cx.session.surface = function() error("Direct executable needs no surface") end
        r:tick()
        equal(read(r, pane), true, "Supported executable " .. program)
    end
end)

test("unknown programs and unrelated shell surfaces remain unsupported", function()
    for _, program in ipairs({"unknown", "myomp", "/opt/bin/omp-helper", "pi.exe", "", null}) do
        local r = runtime()
        local pane, exact = r:add(1, program)
        pane.alert = true
        r:focus(pane)
        r.surfaces[exact] = {surface = {role = "omp.session"}}
        r:tick()
        equal(read(r, pane), nil, "Unsupported executable")
        equal(r.surface_reads, 0, "Unknown executables do not request surfaces")
    end
    for _, response in ipairs({null, {surface = null}, {surface = {role = "shell"}}}) do
        local r = runtime()
        local pane, exact = r:add(1, "zsh")
        pane.alert = true
        r:focus(pane)
        r.surfaces[exact] = response
        r:tick()
        equal(read(r, pane), nil, "Unrelated or absent shell surface")
    end
end)

test("other windows and closed native panes can be absent from a window lookup", function()
    local e = environment()
    local first, second = runtime(e), runtime(e)
    local pane = second:add(2)
    pane.alert = true
    second:focus(pane)
    first:tick(); second:tick()
    equal(read(second, pane), true, "Owning window can read its pane")
    second.panes["2"] = nil
    e.native = {}
    e:tick_host()
    first:tick(); second:tick()
    equal(#e.store["native-panes"], 0, "Closed pane removed from native roster")
end)

test("active status never mutates manual tab colors", function()
    local r, tab = tab_fixture("purple")
    local pane = r:add(1)
    r:tick()
    tab.color = "orange"
    r:event("agent_finished", {pane = pane.pane, result = "failed"})
    r:tick()
    r:command("pause"); r:command("resume")
    equal(tab.color, "orange", "Manual tab color retained")
    equal(r.color_writes, 0, "No status color mutations")
end)

test("both launch commands preserve panes, cwd and launch preferences", function()
    for _, program in ipairs({"pi", "omp"}) do
        for _, placement in ipairs({"split", "replace_if_alone", "new_tab"}) do
            local r, original = tab_fixture("purple")
            local preferences = {agent_command = "omp --model custom", agent_placement = placement}
            local pane = r:add(1)
            pane.tab, pane.cwd = original.id, "/work/current project"
            r:focus(pane)
            local launched
            local action_count = 0
            r.cx.settings = {
                get = function(_, key) return preferences[key] end,
                set_many = function(_, patch)
                    for key, value in pairs(patch) do preferences[key] = value end
                end,
            }
            r.cx.actions = {run = function(_, action, ...)
                action_count += 1
                equal(action, "new_agent_block", "Native agent launch action")
                equal(select("#", ...), 0, "Launch sends no initial prompt or extra action payload")
                equal(preferences.agent_placement, "new_tab", "Launch creates a separate tab")
                local source = r.panes[tostring(r.focused)]
                local cwd = source.cwd
                local destination = original
                if preferences.agent_placement == "replace_if_alone" then
                    r.panes[tostring(r.focused)] = nil
                elseif preferences.agent_placement == "new_tab" then
                    destination = {id = 8, session = original.session}
                    table.insert(r.tabs, destination)
                end
                launched = r:add(2, preferences.agent_command)
                launched.tab, launched.cwd = destination.id, cwd
                r:focus(launched)
            end}
            r:command(if program == "pi" then "new_pi_tab" else "new_omp_tab")
            equal(r.panes["1"], pane, "Existing conversation preserved")
            equal(pane.tab, original.id, "Existing pane remains in its tab")
            equal(pane.cwd, "/work/current project", "Existing cwd preserved")
            equal(#r.tabs, 2, "Native launch creates another tab")
            equal(launched.tab, 8, "New conversation has its own tab")
            equal(r.focused, launched.pane, "New conversation receives focus")
            equal(launched.cwd, pane.cwd, "Native action inherits focused cwd")
            equal(launched.program, program, "Chosen executable has no initial prompt")
            equal(action_count, 1, "One native launch action")
            equal(preferences.agent_command, "omp --model custom", "Custom command restored")
            equal(preferences.agent_placement, placement, "Placement restored")
        end
    end
end)

test("both failed launch commands restore settings and propagate failure", function()
    for _, program in ipairs({"pi", "omp"}) do
        for _, placement in ipairs({"split", "replace_if_alone", "new_tab"}) do
            local r = runtime()
            local preferences = {agent_command = "omp --model custom", agent_placement = placement}
            r.cx.settings = {
                get = function(_, key) return preferences[key] end,
                set_many = function(_, patch)
                    for key, value in pairs(patch) do preferences[key] = value end
                end,
            }
            r.cx.actions = {run = function() error("Launch refused") end}
            local ok, err = pcall(function()
                r:command(if program == "pi" then "new_pi_tab" else "new_omp_tab")
            end)
            equal(ok, false, "Launch failure reported")
            assert(string.find(tostring(err), "Launch refused", 1, true), "Original launch error propagated")
            equal(preferences.agent_command, "omp --model custom", "Custom command restored after failure")
            equal(preferences.agent_placement, placement, "Placement restored after failure")
        end
    end
end)

local function claude_file(r, panes, age_ms)
    r.files["/data/shared/claude-panes.json"] = {version = 1, updated = os.time() * 1000 - (age_ms or 0), panes = panes}
end
local function has(css, needle) return string.find(css, needle, 1, true) ~= nil end

local CONFIG_FILE = "/home/test/.config/tern-yuri-plugins/config.yaml"
local CLY_CONFIG = "claude:\n  programs: [c, claude, headroom]\n  command_prefixes: [c, claude]\n"

test("without a config, only claude counts as Claude Code", function()
    for _, program in ipairs({"claude", "/Users/me/.local/bin/claude"}) do
        local r = runtime()
        local pane = r:add(1, program)
        pane.alert = true
        r:focus(pane)
        r.cx.session.surface = function() error("Claude executable needs no surface") end
        r:tick()
        equal(read(r, pane), true, "Supported executable " .. program)
    end
    for _, program in ipairs({"c", "headroom", "tclaude"}) do
        local r = runtime()
        local pane = r:add(1, program)
        pane.alert = true
        r:focus(pane)
        r:tick()
        equal(read(r, pane), nil, "Wrapper " .. program .. " needs the config")
    end
    local r = runtime()
    local pane, exact = r:add(1, "/opt/homebrew/bin/fish")
    pane.running = {line = "claude --resume abc", ms = 10}
    r:tick()
    assert(has(r.css, 'data-pane="' .. exact .. '"'), "Shell running claude is styled")
    pane.running = {line = "c --cli", ms = 10}
    r:tick()
    equal(has(r.css, 'data-pane="' .. exact .. '"'), false, "c needs the config")
end)

test("the config's programs and command prefixes identify Claude Code panes", function()
    for _, program in ipairs({"c", "claude", "headroom"}) do
        local r = runtime()
        r.files[CONFIG_FILE] = CLY_CONFIG
        local pane = r:add(1, program)
        pane.alert = true
        r:focus(pane)
        r:tick()
        equal(read(r, pane), true, "Configured executable " .. program)
    end
    for _, line in ipairs({"c --cli", "claude --resume abc", "c"}) do
        local r = runtime()
        r.files[CONFIG_FILE] = CLY_CONFIG
        local pane, exact = r:add(1, "/opt/homebrew/bin/fish")
        pane.running = {line = line, ms = 10}
        r:tick()
        assert(has(r.css, 'data-pane="' .. exact .. '"'), "Shell running " .. line .. " is styled")
    end
    local r = runtime()
    r.files[CONFIG_FILE] = CLY_CONFIG
    local pane, exact = r:add(1, "/opt/homebrew/bin/fish")
    pane.running = {line = "cat claude.txt", ms = 10}
    r:tick()
    equal(has(r.css, 'data-pane="' .. exact .. '"'), false, "Other commands mentioning claude stay unstyled")
end)

test("config edits apply on the next refresh, and a broken config warns and keeps defaults", function()
    local r = runtime()
    local _pane, exact = r:add(1, "c")
    r:tick()
    equal(has(r.css, 'data-pane="' .. exact .. '"'), false, "c unknown without config")
    r.files[CONFIG_FILE] = CLY_CONFIG
    r:tick()
    assert(has(r.css, 'data-pane="' .. exact .. '"'), "c known after the edit, no reload")
    r.files[CONFIG_FILE] = "claude:\n  programs: [c\n"
    r:tick()
    equal(has(r.css, 'data-pane="' .. exact .. '"'), false, "Broken config falls back to defaults")
    equal(r.warnings, 1, "One warning")
    assert(string.find(r.last_warning, "line 2", 1, true), "Warning names the line")
    r:tick()
    equal(r.warnings, 1, "Not repeated on every refresh")
end)

test("claude-state panes are supported whatever the pane program", function()
    local r = runtime()
    local _pane, exact = r:add(1, "/opt/homebrew/bin/fish")
    claude_file(r, {[exact] = {state = "idle", status = "idle"}})
    r.cx.session.surface = function() error("Published Claude pane needs no surface") end
    r:tick()
    assert(has(r.css, 'data-pane="' .. exact .. '"'), "Published pane styled")
    equal(has(r.css, "[data-st='working']::after{display:block"), false, "Idle Claude shows no working dot")
end)

test("claude-state working, waiting and idle drive the dots", function()
    local r = runtime()
    local _, exact = r:add(1, "claude")
    local selector = '.tn-dk-c[data-pane="' .. exact .. '"]'
    claude_file(r, {[exact] = {state = "working", status = "busy"}})
    r:tick()
    assert(has(r.css, selector .. "[data-st='working']::after{display:block"), "Working dot while busy")
    assert(not has(r.css, selector .. "[data-st]::after"), "No forced waiting while busy")
    claude_file(r, {[exact] = {state = "waiting_input", status = "waiting"}})
    r:tick()
    assert(not has(r.css, selector .. "[data-st='working']::after{display:block"), "No working dot while waiting")
    local forced = selector .. "[data-st]::after{display:block !important;background:#e3c04b !important;animation:none !important;}"
    assert(has(r.css, forced), "Waiting forces the yellow dot over the pulse")
    local green = string.find(r.css, selector .. "[data-st='done']::after", 1, true)
    assert(green and green < string.find(r.css, forced, 1, true), "Forced waiting comes after the green rule")
    claude_file(r, {[exact] = {state = "idle", status = "idle"}})
    r:tick()
    assert(not has(r.css, selector .. "[data-st='working']::after{display:block"), "Idle shows no working dot")
    assert(not has(r.css, selector .. "[data-st]::after"), "Idle shows no forced waiting")
end)

test("a Claude turn that ends away from the pane shows green until visited", function()
    local r = runtime()
    local pane, exact = r:add(1, "claude")
    local green = '.tn-dk-c[data-pane="' .. exact .. '"][data-st]::after{display:block !important;background:#4cbb70 !important;animation:none !important;}'
    claude_file(r, {[exact] = {state = "working", status = "busy"}})
    r:tick()
    equal(has(r.css, green), false, "No green while working")
    claude_file(r, {[exact] = {state = "idle", status = "idle"}})
    r:tick()
    assert(has(r.css, green), "Green once the turn ends unseen")
    r:tick()
    assert(has(r.css, green), "Green stays until visited")
    r:focus(pane)
    r:event("focus")
    equal(has(r.css, green), false, "Visiting clears green")
    -- A turn that ends while focused never goes green.
    claude_file(r, {[exact] = {state = "working", status = "busy"}})
    r:tick()
    claude_file(r, {[exact] = {state = "idle", status = "idle"}})
    r:tick()
    equal(has(r.css, green), false, "Watched turn stays plain")
    -- Working again clears a pending green.
    r:focus(nil)
    claude_file(r, {[exact] = {state = "working", status = "busy"}})
    r:tick()
    claude_file(r, {[exact] = {state = "idle", status = "idle"}})
    r:tick()
    assert(has(r.css, green), "Green after another unseen turn")
    claude_file(r, {[exact] = {state = "working", status = "busy"}})
    r:tick()
    equal(has(r.css, green), false, "Working again clears it")
end)

test("idle Claude panes seen at startup are not green", function()
    local r = runtime()
    local _, exact = r:add(1, "claude")
    claude_file(r, {[exact] = {state = "idle", status = "idle"}})
    r:tick()
    equal(has(r.css, "#4cbb70 !important"), false, "No turn ended while watching")
end)

test("a stale or missing claude-state file falls back to Tern's own status", function()
    for _, age in ipairs({60000, -1}) do
        local r = runtime()
        local _, exact = r:add(1, "claude")
        if age >= 0 then claude_file(r, {[exact] = {state = "idle", status = "idle"}}, age) end
        r:tick()
        assert(has(r.css, '.tn-dk-c[data-pane="' .. exact .. "\"][data-st='working']::after{display:block"), "Native working status trusted")
    end
end)

test("read marks are pruned to panes that still exist", function()
    local r = runtime()
    local pane = r:add(1)
    r:focus(pane)
    r:event("focus")
    equal(read(r, pane), true, "Viewed")
    r.store["read"]["999"] = true
    r:tick()
    equal(r.store["read"]["999"], nil, "Closed pane's mark pruned")
    equal(read(r, pane), true, "Live pane's mark kept")
end)

test("a refresh that raises still schedules the next one", function()
    local r = runtime()
    r:add(1)
    r.cx.session.pane = function() error("kv mid-write") end
    r:tick()
    assert(r.timer and not r.timer.canceled, "Next refresh scheduled after a failure")
end)

test("under the real loader, keys, commands and css carry the feature name", function()
    local r = runtime(environment(nil, true))
    local pane = r:add(1, "claude")
    assert(r.store["tab-status.native-panes"], "Host roster under tab-status.")
    equal(r.store["native-panes"], nil, "No unprefixed roster")
    r:focus(pane)
    r:event("focus")
    equal((r.store["tab-status.read"] or {})[tostring(pane.pane)], true, "Read mark under tab-status.")
    r:tick()
    equal(r.css_name, "tab-status-status", "Sheet named for the feature")
    assert(r.commands["tab-status-pause"], "Command id prefixed")
    r.files["/data/shared/claude-panes.json"] = {version = 1, updated = os.time() * 1000, panes = {["1"] = {state = "waiting_input"}}}
    r:tick()
    assert(string.find(r.css, "#e3c04b !important", 1, true), "Shared Claude snapshot reaches the scoped half")
end)

return cases
