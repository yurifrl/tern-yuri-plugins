-- tab-status (window): status dots in Tern's tab bar and sidebar for agent
-- panes: OMP, pi and Claude Code. Forked from yoyooyooo/tern-tab-status 0.2.0
-- (MIT, LICENSE beside this file).
--
-- Blue: working. Yellow: waiting for you. Green: an unseen finished turn.
-- Red: an unseen failure. Claude Code panes are the ones claude-state
-- publishes (ctx.shared, lib/claude.luau) plus those matching `claude` in
-- config.yaml; with claude-state, their dots follow Claude's own status.

local config = require("../../lib/config")
local claude_lib = require("../../lib/claude")

local POLL_MS = 750
local shells = {sh = true, bash = true, zsh = true, fish = true, dash = true, ksh = true, csh = true, tcsh = true}

return function(tern, ctx)
local pending = nil
local previous_css = nil
local pi_working = {}
local inspecting = false
local claude_states = {}
-- Which panes run Claude Code: `claude` in config.yaml (program names and
-- command-line first words), read on every refresh.
local function claude_names()
    local cfg = ctx.config.section("claude", config.CLAUDE)
    local programs, prefixes = {}, {}
    for _, name in ipairs(cfg.programs) do programs[name] = true end
    for _, word in ipairs(cfg.command_prefixes) do prefixes[word] = true end
    return programs, prefixes
end
local function optional(value)
    return if value == tern.json.null then nil else value
end
-- Read marks, one table under kv "read" keyed by the pane's event id (pruned in
-- sync to the panes that still exist, so closed panes don't pile up).
local function marks()
    local ok, value = pcall(tern.kv.get, "read")
    return if ok and type(value) == "table" then value else {}
end
local function is_read(pane_id)
    return marks()[tostring(pane_id)] == true
end
local function set_read(pane_id, value)
    local m = marks()
    local key = tostring(pane_id)
    if m[key] == (value or nil) then return end
    m[key] = value or nil
    tern.kv.set("read", m)
end
-- Claude turns that ended while their pane was not focused, under kv "done"
-- by the pane's event id: Tern never marks a Claude TUI pane done (its `c`
-- command keeps running), so this is what shows green for it. Cleared when
-- the pane is focused or Claude starts working again; pruned with "read".
local function done_marks()
    local ok, value = pcall(tern.kv.get, "done")
    return if ok and type(value) == "table" then value else {}
end
local function set_done(pane_id, value)
    local m = done_marks()
    local key = tostring(pane_id)
    if m[key] == (value or nil) then return end
    m[key] = value or nil
    tern.kv.set("done", m)
end
local function supported(cx, pane, exact, claude)
    if claude and claude[exact] then return "claude" end
    local program = optional(pane.program)
    local name = program and string.match(program, "([^/\\]+)$")
    if name == "omp" or name == "pi" then return name end
    local programs, prefixes = claude_names()
    if programs[name] then return "claude" end
    local running = optional(pane.running)
    local line = running and optional(running.line)
    if type(line) == "string" and prefixes[string.match(line, "^(%S+)") or ""] then
        return "claude"
    end
    if not shells[name] then return false end
    local tree = optional(cx.session:surface(exact, {nodes = 1, depth = 1, max_chars = 128}))
    local surface = tree and optional(tree.surface)
    return if surface ~= nil and surface.role == "omp.session" then "omp" else nil
end
local BASE = [[
:is(#sidebar,#tabbar) .tn-dk {position:static;display:flex;align-items:center;gap:2px;width:auto;height:16px;z-index:1;}
/* Keep wrappers unanimated to prevent split stacking from trapping status beneath manual color; ::before owns the icon sweep. */
:is(#sidebar,#tabbar) .tn-dk-c {position:static;display:grid;width:13px;height:13px;transform:none;filter:none;animation:none;z-index:auto;}
:is(#sidebar,#tabbar) .tn-dk-c .tn-dk-g {position:static;width:100%;height:100%;}
#sidebar .nav-row {padding-right:24px;}
#tabbar .tt {padding-right:24px;}
:is(#sidebar,#tabbar) .tn-tc {position:absolute;right:10px;top:50%;margin-top:-3.5px;z-index:0;}
#tabbar .tt .fc {display:none;}
:is(#sidebar,#tabbar) .tn-dk-c[data-st]::after {display:none;right:10px;top:50%;bottom:auto;margin-top:-3.5px;width:7px;height:7px;animation:none;opacity:1;}
:is(#sidebar,#tabbar) .tn-dk-c[data-st='working']::after {animation:ternTabStatusWorking 2.4s ease-in-out infinite;}
@keyframes ternTabStatusWorking {0%,100%{background-color:#4c9eff;}50%{background-color:#3065a3;}}
@media (prefers-reduced-motion:reduce) {:is(#sidebar,#tabbar) .tn-dk-c[data-st='working']::after {animation:none;}}
]]
local DISABLE_SWEEP = [[
:is(#sidebar,#tabbar) .tn-dk-c[data-st='working']::before {display:none;animation:none;}
#sidebar .tn-vt .nav-row.working .lbl,#tabbar .tt.working .nm {animation:none;background:none;color:inherit;}
]]
local function sync(cx, sampled)
    local rules = {}
    local has_pi = false
    local late = {}
    local claude = claude_lib.panes(ctx.shared)
    local live, roster
    if tern.kv.get("enabled") ~= false then
        table.insert(rules, BASE)
        if tern.kv.get("disable_sweep") == true then table.insert(rules, DISABLE_SWEEP) end
        live, roster = {}, tern.kv.get("native-panes") or {}
        for _, exact in ipairs(roster) do
            local pane = cx.session:pane(exact)
            if pane then live[tostring(pane.pane)] = true end
            local program = pane and supported(cx, pane, exact, claude)
            if program then
                if program == "pi" then has_pi = true end
                -- Claude's own status, when claude-state publishes it, beats the pane's busy flag.
                local agent = if program == "claude" and claude then claude[exact] else nil
                local agent_state = if type(agent) == "table" then agent.state else nil
                -- Claude TUIs send no agent_finished: a turn that ends while the pane is
                -- unfocused is remembered as done (green) until the pane is visited.
                local before = claude_states[exact]
                claude_states[exact] = agent_state
                if agent_state == "working" or pane.focused then
                    set_done(pane.pane, nil)
                elseif before == "working" and agent_state == "idle" then
                    set_done(pane.pane, true)
                end
                local read = is_read(pane.pane)
                if pane.focused and pane.alert and not read then
                    read = true
                    set_read(pane.pane, true)
                end
                local selector = ':is(#sidebar,#tabbar) .tn-dk-c[data-pane="' .. exact .. '"]'
                local working = if program == "pi" then pi_working[exact] == true
                    elseif agent_state ~= nil then agent_state == "working"
                    else true
                if working then
                    table.insert(rules, selector .. "[data-st='working']::after{display:block;background:#4c9eff;z-index:1;}")
                end
                table.insert(rules, selector .. "[data-st='waiting']::after{display:block;background:#e3c04b;z-index:3;}")
                if agent_state == "idle" and done_marks()[tostring(pane.pane)] == true then
                    -- Forced like waiting: Tern's own status for the pane stays "working".
                    table.insert(late, selector .. "[data-st]::after{display:block !important;background:#4cbb70 !important;animation:none !important;}")
                end
                if agent_state == "waiting_input" then
                    -- Claude asks through a notification, which Tern shows as any status: paint it
                    -- waiting over the working pulse (an animation beats plain declarations) and the
                    -- green/red rules that come later, hence !important.
                    table.insert(late, selector .. "[data-st]::after{display:block !important;background:#e3c04b !important;animation:none !important;}")
                end
                if not read then
                    table.insert(rules, selector .. "[data-st='done']::after," .. selector .. "[data-st='bell']::after{display:block;background:#4cbb70;z-index:2;}")
                    table.insert(rules, selector .. "[data-st='failed']::after{display:block;background:#ef6b73;z-index:4;}")
                end
            end
        end
    end
    if live and #roster > 0 then
        local m, changed = marks(), false
        for key in pairs(m) do
            if not live[key] then m[key] = nil; changed = true end
        end
        if changed then tern.kv.set("read", m) end
        local d, dchanged = done_marks(), false
        for key in pairs(d) do
            if not live[key] then d[key] = nil; dchanged = true end
        end
        if dchanged then tern.kv.set("done", d) end
    end
    for _, rule in ipairs(late) do table.insert(rules, rule) end
    local css = table.concat(rules, "\n")
    if css ~= previous_css then
        tern.css("status", css)
        previous_css = css
    end
    if has_pi and not sampled and not inspecting then
        inspecting = true
        -- Window busy includes the long-lived shell command; daemon working is agent progress.
        local started = pcall(tern.process.run, {"tern", "inspect", "--json"}, {timeout_ms = 1500}, function(result, current)
            inspecting = false
            pi_working = {}
            if result.status == 0 then
                local ok, value = pcall(tern.json.decode, result.stdout)
                if ok and type(value) == "table" and type(value.panes) == "table" then
                    for _, item in ipairs(value.panes) do
                        if type(item.pane) == "number" and type(item.working) == "boolean" then
                            pi_working[string.format("%.0f", item.pane)] = item.working
                        end
                    end
                end
            end
            if current then sync(current, true) end
        end)
        if not started then
            inspecting = false
            pi_working = {}
            sync(cx, true)
        end
    end
end
local tick
local function schedule(ms)
    if pending then pending:cancel() end
    pending = tern.timer(ms, tick)
end
tick = function(cx)
    pending = nil
    if not cx then return end
    -- A failed read (kv.json mid-write raises) must not end the poll.
    local ok, err = pcall(sync, cx)
    if not ok then tern.log.warn("refresh failed", err) end
    schedule(POLL_MS)
end
local function refresh(_, cx)
    sync(cx)
    schedule(POLL_MS)
end
tern.on("agent_finished", function(ev, cx)
    set_read(ev.pane, if cx.session:focused() == ev.pane then true else nil)
    sync(cx)
    schedule(POLL_MS)
end)
tern.on("focus", function(_, cx)
    local pane = cx.session:focused()
    if pane then
        set_read(pane, true)
        set_done(pane, nil)
    end
    sync(cx)
    schedule(POLL_MS)
end)
tern.on("pane_closed", function(ev, cx)
    set_read(ev.pane, nil)
    refresh(ev, cx)
end)
tern.on("window_start", function(cx) refresh(nil, cx) end)
for _, event in ipairs({"pane_created", "tab_created", "tab_closed", "command_started", "command_finished", "title", "cwd"}) do
    tern.on(event, refresh)
end
local function new_agent_tab(cx, command)
    local original = cx.settings:get("agent_command")
    local placement = cx.settings:get("agent_placement")
    cx.settings:set_many({agent_command = command, agent_placement = "new_tab"})
    local ok, err = pcall(function() cx.actions:run("new_agent_block") end)
    cx.settings:set_many({agent_command = original, agent_placement = placement})
    if not ok then error(err) end
end
tern.command({id = "new_omp_tab", title = "New OMP Tab", group = "Agents", run = function(cx) new_agent_tab(cx, "omp") end})
tern.command({id = "new_pi_tab", title = "New Pi Tab", group = "Agents", run = function(cx) new_agent_tab(cx, "pi") end})
tern.command({id = "pause", title = "Tab Status: Pause", run = function(cx)
    tern.kv.set("enabled", false)
    sync(cx)
    schedule(POLL_MS)
end})
tern.command({id = "resume", title = "Tab Status: Resume", run = function(cx)
    tern.kv.set("enabled", true)
    sync(cx)
    schedule(POLL_MS)
end})
tern.command({id = "disable_sweep", title = "Tab Status: Disable Sweep Effects",
    available = function() return tern.kv.get("disable_sweep") ~= true end,
    run = function(cx)
        tern.kv.set("disable_sweep", true)
        sync(cx)
        schedule(POLL_MS)
    end,
})
tern.command({id = "enable_sweep", title = "Tab Status: Enable Sweep Effects",
    available = function() return tern.kv.get("disable_sweep") == true end,
    run = function(cx)
        tern.kv.set("disable_sweep", false)
        sync(cx)
        schedule(POLL_MS)
    end,
})
schedule(0)
end
