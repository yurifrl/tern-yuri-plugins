# tern-yuri-plugins

My [Tern](https://stencil.so/tern) plugins in one package. The root plugin
installs the five it ships; each one also installs on its own.

| Plugin | What it does |
| --- | --- |
| [`claude-state`](claude-state/CONTRACT.md) | Publishes what each Claude Code TUI in a Tern pane is doing (working, waiting, idle, last message) to a shared file. The data source for the two below. |
| [`claude-cli-restore`](claude-cli-restore/host.luau) | Resumes a `c --cli` Claude Code TUI in its pane after the session daemon restarts, and gives Claude panes the Anthropic icon. Uses `cly`'s per-pane records. |
| [`claude`](claude/window.luau) | Palette commands **New Claude chat**, **New Codex chat** and **Continue last …**: `tclaude`/`tcodex` from [tern-agents-ui](https://github.com/saanuregh/tern-agents-ui) beside the focused pane. |
| [`tern-tab-status`](tern-tab-status/README.md) | Tab status dots for agent panes. Fork of [yoyooyooo/tern-tab-status](https://github.com/yoyooyooo/tern-tab-status) that adds **Claude Code**. |
| [`chirp`](chirp/README.md) | A short robot beep when an agent finishes or needs you. Fork of [Noctivoro/tern-chirp](https://github.com/Noctivoro/tern-chirp) that adds **Claude Code**. |

## How Claude Code support works

A Claude Code TUI (`claude`, `c --cli`) is a plain program in a shell pane,
not a Tern agent block, so `cx.agents:list()` never has it. But Claude Code
keeps `~/.claude/sessions/<pid>.json` current with a `status` (`busy`,
`shell`, `waiting`, `idle`), and every process started in a Tern pane
inherits `TERN_PANE`. `claude-state`'s host half joins the two once a second
(one poller per daemon, however many windows are open), reads a pane's
transcript tail when its turn ends, and writes
`~/.local/state/tern-yuri-plugins/claude-panes.json`
([contract](claude-state/CONTRACT.md)).

- `tern-tab-status` treats those panes as agent panes: a blue dot while Claude
  is `busy`, a yellow one while it `waiting`s on you, green when an unseen
  turn finishes.
- `chirp` merges them into the agent list it watches, so a finished Claude
  turn or a permission prompt beeps, read from Claude's last message.

Both fall back to their upstream behavior when `claude-state` is not running
(file missing or more than 15 s old). No Claude Code hooks or settings are
needed.

## Install

Everything, from the root:

```sh
tern plugin install github.com/yurifrl/tern-yuri-plugins
```

One at a time:

```sh
tern plugin install github.com/yurifrl/tern-yuri-plugins/claude-state
tern plugin install github.com/yurifrl/tern-yuri-plugins/chirp
# … claude-cli-restore, claude, tern-tab-status
```

While developing: `tern plugin link /path/to/tern-yuri-plugins` (and link a
child to work on it in place; the root never touches linked plugins).

## How the root installs the bundle

Tern has no plugin dependencies: `tern plugin install` copies one package,
and the loader reads only the plugins folder's direct children, so the copies
inside this package stay inert until installed. The root's host half (it runs
once per session daemon) does it on every load:

1. `tern plugin dir`, then for each bundled plugin, in order (`claude-state`
   first):
   - **linked** (`<id>.path`): left alone;
   - **missing**: `tern plugin install <root>/<id>`;
   - **outdated** (installed `plugin.toml` differs from the bundled one, e.g.
     an upstream `chirp`): `tern plugin install <root>/<id> --force`;
   - **current**: nothing.
2. At most one install per pass. Each install reloads every plugin, and the
   reload runs the next pass, so the bundle converges in a few reloads.
3. The root remembers the bundled manifest it tried for each plugin and does
   not retry it until it lands, so a failing install cannot loop. Once a
   plugin is current the record goes, so removing it later reinstalls it. A
   new bundled version is tried again; **Yuri's Plugins: Retry bundled
   installs** forgets past attempts and runs a fresh pass.

**Yuri's Plugins: Bundle status** shows each plugin as linked, current,
missing or outdated. `TERN_EXE` overrides the `tern` binary the root calls.

Updating the root updates the children: bump a child's `version` (any change
to its `plugin.toml`) and the next pass reinstalls it.

## Develop

```sh
mise install     # luau 0.743 and node
npm test         # every plugin's checks
```

| Check | Covers |
| --- | --- |
| `test/run.luau` | the root's install decisions (`lib/bundle.luau`) |
| `claude-state/test/run.luau` | status mapping, pid→pane parsing, session picking, transcript reading |
| `chirp/test/run.luau` | upstream's synth/voice checks, plus merging Claude panes into the agent list |
| `tern-tab-status/tests/behavior.luau` | upstream's behavior scenarios, plus Claude detection and dots |

`luau-analyze` type-checks every `lib/` and `test/` file, so logic lives in
`lib/` where it can be tested. The plugin halves (`host.luau`, `window.luau`)
use Tern's API, which the standalone analyzer cannot see: they are only
compiled, except tern-tab-status's, which its behavior tests also run against
a fake `tern`. Check them in an editor with luau-lsp and the types
`tern plugin types <dir>` writes.

## Credits

`tern-tab-status` © yoyooyooo, `chirp` © Nicholas DiMoro, `tclaude`/`tcodex`
© saanuregh, all MIT; their licenses sit in their folders.
