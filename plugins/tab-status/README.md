# Tern Tab Status (Yuri's fork)

Status dots in Tern's tab bar and sidebar for agent panes: **OMP**, **pi**
and **Claude Code**. Forked from
[yoyooyooo/tern-tab-status](https://github.com/yoyooyooo/tern-tab-status)
at `2a196a0` (0.2.0); see [CHANGELOG.md](./CHANGELOG.md) for what this fork
adds.

## Read the colors

| Dot | Meaning |
| --- | --- |
| Blue | An agent pane is working |
| Yellow | An agent pane waits for you (Claude: a permission prompt or question) |
| Green | An unseen result needs attention, usually a finished turn |
| Red | An unseen failure or nonzero exit |

A tab combines its panes in this order: red, yellow, green, blue, then the
tab's own color.

## Which panes count

- `omp` and `pi`, as upstream: pi's working dot waits for the daemon's
  progress flag (`tern inspect --json`).
- **Claude Code**: any pane the
  [claude-state](https://github.com/yurifrl/tern-yuri-plugins/blob/main/plugins/claude-state/CONTRACT.md)
  plugin publishes, plus panes recognised by name. By default only the
  `claude` program, or a shell running `claude …`, counts; wrappers are
  listed in the bundle's config file, read on every refresh:

  ```yaml
  # ~/.config/tern-yuri-plugins/config.yaml
  claude:
    programs: [c, claude, headroom]   # pane programs that are Claude Code
    command_prefixes: [c, claude]     # first word of a shell's command line
  ```

  With claude-state installed, the blue and yellow dots follow Claude Code's
  own status (`busy`, `waiting`, `idle`); without it, they follow Tern's.

## Commands

- **New OMP Tab**, **New Pi Tab**: start that agent in a new tab.
- **Tern Tab Status: Pause and Restore Tab Colors** / **Resume**.
- **Tern Tab Status: Disable Sweep Effects** / **Enable Sweep Effects**.

## Install

Part of [tern-yuri-plugins](https://github.com/yurifrl/tern-yuri-plugins); on its own:

```sh
tern plugin install github.com/yurifrl/tern-yuri-plugins/plugins/tab-status
```

## Develop

```sh
npm ci
npm run check   # compiles both halves, runs tests/behavior.luau, checks doc links
```

`scripts/verify-native.mjs` and `scripts/status-pixels.mjs` are upstream's
live-window checks; [docs/readiness.md](./docs/readiness.md) is upstream's
verification record for OMP and pi.
