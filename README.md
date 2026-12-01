# tern-yuri-plugins

My [Tern](https://stencil.so/tern) plugins in one package: the root
(`plugin.toml` here) plus four plugins in `plugins/<id>/`, each folder named
after its plugin id. The root plugin
installs the four it ships; each one also installs on its own. Settings live in
one file, [`config.yaml`](#configuration).

| Plugin | What it does |
| --- | --- |
| [`claude-state`](plugins/claude-state/CONTRACT.md) | Publishes what each Claude Code TUI in a Tern pane is doing (working, waiting, idle, last message) to a shared file. The data source for the two below. |
| [`claude-cli-restore`](plugins/claude-cli-restore/host.luau) | Resumes a Claude Code TUI in its pane after the session daemon restarts, and gives Claude panes the Anthropic icon. Reads per-pane records a Claude Code hook writes (e.g. `cly claude-tern-pane`); the resume command is configured. |
| [`tab-status`](plugins/tab-status/README.md) | Tab status dots for agent panes. Fork of [yoyooyooo/tern-tab-status](https://github.com/yoyooyooo/tern-tab-status) that adds **Claude Code**. |
| [`chirp`](plugins/chirp/README.md) | A short robot beep when an agent finishes or needs you. Fork of [Noctivoro/tern-chirp](https://github.com/Noctivoro/tern-chirp) that adds **Claude Code**. |

## How Claude Code support works

A Claude Code TUI (`claude`, `c --cli`) is a plain program in a shell pane,
not a Tern agent block, so `cx.agents:list()` never has it. But Claude Code
keeps `~/.claude/sessions/<pid>.json` current with a `status` (`busy`,
`shell`, `waiting`, `idle`), and every process started in a Tern pane
inherits `TERN_PANE`. `claude-state`'s host half joins the two once a second
(one poller per daemon, however many windows are open), reads a pane's
transcript tail when its turn ends, and writes
`~/.local/state/tern-yuri-plugins/claude-panes.json`
([contract](plugins/claude-state/CONTRACT.md)).

- `tab-status` treats those panes as agent panes: a blue dot while Claude
  is `busy`, a yellow one while it `waiting`s on you, green when an unseen
  turn finishes.
- `chirp` merges them into the agent list it watches, so a finished Claude
  turn or a permission prompt beeps, read from Claude's last message.

Both fall back to their upstream behavior when `claude-state` is not running
(file missing or more than 15 s old). No Claude Code hooks or settings are
needed.

## Configuration

One file for the whole bundle, `~/.config/tern-yuri-plugins/config.yaml`
(`TERN_YURI_PLUGINS_CONFIG` overrides the path), one section per plugin. Every
key is optional; without the file the plugins run on generic defaults (plain
`claude`, restore off). A child installed on its own reads the same file.

```yaml
claude:                        # tab-status, and claude-cli-restore's icons
  programs: [c, claude, headroom]      # pane programs that are Claude Code   (default: [claude])
  command_prefixes: [c, claude]        # first word of a shell command line    (default: [claude])

claude-cli-restore:
  records: ~/.local/state/cly/tern-claude   # where the hook writes <pane>.json (default: none = off)
  resume: "c {flags} --resume {session}"    # default: claude {flags} --resume {session}
  replay: "c {flags} {args}"                # no transcript yet; default: claude {flags} {args}
  default_flags: [--cli]                    # when a record has no flags      (default: [])
```

- tab-status reads it on every refresh and claude-cli-restore at every pane
  spawn, so edits apply at once; the Anthropic icons are set at load (reload
  plugins after changing `claude.programs`).
- A wrong type or unknown key is logged (`tern.log`, once per change) and that
  key keeps its default; a file that doesn't parse is logged with its line and
  the defaults apply. The plugins never fail on a bad config.
- The reader (`shared/yaml.luau`) takes a YAML subset: maps, block and flow
  lists, flow maps, quoted and plain scalars, comments. No anchors, tags or
  multi-line strings.

## Install

Everything, from the root:

```sh
tern plugin install github.com/yurifrl/tern-yuri-plugins
```

One at a time:

```sh
tern plugin install github.com/yurifrl/tern-yuri-plugins/plugins/claude-state
tern plugin install github.com/yurifrl/tern-yuri-plugins/chirp
# … plugins/claude-cli-restore, plugins/tab-status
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
   - **missing**: `tern plugin install <root>/plugins/<id>`;
   - **outdated** (installed `plugin.toml` differs from the bundled one, e.g.
     an upstream `chirp`): `tern plugin install <root>/plugins/<id> --force`;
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
| `shared/test.luau` | the YAML reader and config loader; `scripts/sync-shared.sh --check` keeps the plugins' copies identical |
| `plugins/claude-state/test/run.luau` | status mapping, pid→pane parsing, session picking, transcript reading |
| `plugins/claude-cli-restore/test/run.luau` | resume/replay command building from records and config |
| `plugins/chirp/test/run.luau` | upstream's synth/voice checks, plus merging Claude panes into the agent list |
| `plugins/tab-status/tests/behavior.luau` | upstream's behavior scenarios, plus Claude detection and dots |

`luau-analyze` type-checks every `lib/` and `test/` file, so logic lives in
`lib/` where it can be tested. The plugin halves (`host.luau`, `window.luau`)
use Tern's API, which the standalone analyzer cannot see: they are only
compiled, except tab-status's, which its behavior tests also run against
a fake `tern`. Check them in an editor with luau-lsp and the types
`tern plugin types <dir>` writes.

## Credits

`tab-status` © yoyooyooo and `chirp` © Nicholas DiMoro, both MIT; their
licenses sit in their folders.
