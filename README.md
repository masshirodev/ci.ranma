# ci.ranma

A plugin for [ranma](https://github.com/masshirodev/ranma), the terminal tiling window manager: the verdict of the workstation CI runner on `origin/main`, in the bar, so a red main is seen when it happens and not at release time.

It reads the state a local CI runner leaves under `~/.local/state/<repo>-ci/` (a systemd user timer that tests each new head of `origin/main` and records `tested.tsv`, the pattern in the owner's dotfiles, `CI-RUNNER.md`). Without such a runner it shows nothing.

## Install

With [hako](https://github.com/masshirodev/hako.ranma), in `~/.config/ranma/lua/specs/ci.lua`:

```lua
return { "masshirodev/ci.ranma" }
```

Or by hand, as ranma loads any package under `pack/*/start/`:

```sh
git clone https://github.com/masshirodev/ci.ranma ~/.config/ranma/pack/plugins/start/ci.ranma
```

Then put the module in the bar, which no plugin does for you:

```lua
ranma.bar { right = { "ci", "datetime" } }
```

Add it to the bar only once the plugin is installed: a bar naming a module that no installed plugin declares makes every config reload fail.

Needs: ranma 0.5.0 or newer (`module_shown` and its hooks, screens, badges), `git`, `sh`, `awk`, `less`.

## What it does

```text

Repositories on this kind of box run CI from a systemd user timer instead
of GitHub Actions (~/.config/myconf/CI-RUNNER.md): the runner tests each
new head of origin/main and writes its verdict to
~/.local/state/<repo>-ci/tested.tsv. This plugin reads those files so a red
main is seen when it happens, not at release time.

The `ci` bar module shows the verdict for the head of origin/main of the
repository the focused pane is in, when that repository has a runner:
  ✓ kata pass   ✗ kata fail   ● kata running   ○ kata untested
Nothing in a repository without one, or outside a repository. A worktree
counts as its repository (~/projects/worktrees/kumiko-x is kumiko). Put it
in the bar yourself:
  ranma.bar { right = { "ci", "datetime" } }

Where the verdict comes from, the first that has one:
  1. tested.tsv's row for the head: the whole tier's pass, fail or error;
  2. a tier run of the head in progress (runs/<id>/status.json says
     running and its process is alive): running;
  3. the nightly lane (Kumiko's fast gate, nightly-lanes.tsv and
     nightly.lock), marked "(nightly)": pass, fail, undeployed, waiting,
     or running;
  4. otherwise untested: the timer has not reached it yet, or is paused.
The head is read from the checkout's own refs (`git rev-parse
origin/main`); the plugin never fetches, so it is the head as of your last
fetch or push. Nothing is written anywhere.

A pane inside a repository whose head failed gets a ✗ ci badge on its
border (ci.badges).

leader shift+b (or a click on the module, or `ci` in the palette) opens a
screen of the repository's recent commits on origin/main, each with its
verdict. On a commit: enter shows its run (the summary, or the log being
written while it runs), l the failed step's log, c copies the SHA. a lists
every repository with a runner, r reads everything again. The screen
closes while a log is open in its popup, and comes back on the same commit
when the popup closes.

Cost: one `sh` reading two small files and one `git rev-parse` per
repository per look, at most one in flight per repository, every
ci.interval seconds, and only while the module is on screen or the screen
is open. Hidden, it reads nothing and takes its badges off.

Options (settings panel, "ci" group): ci.repos, ci.interval, ci.format,
ci.badges, ci.remote, ci.branch, ci.state, ci.checkouts, ci.commits,
ci.float.

```

| Key | Does |
| --- | --- |
| `leader shift+b` | the screen, on the focused pane's repository (every repository with a runner when it has none) |
| a click on the module | the same |
| `ci` in the palette | the same |
| `enter` on a commit | its run in a popup: `summary.txt`, or the log being written while it runs |
| `l` on a commit | the failed step's log, from the end (`steps.tsv`'s first `fail`) |
| `c` on a commit | copy its full SHA |
| `a` | every repository with a runner, each with its head's verdict; `enter` lists its commits |
| `r` | read the verdicts again now |
| `o` | the plugin's options |

## Where the badge goes

The badge's owner is `ci`. ranma shows it with every other plugin's
badge, wherever `ranma.titlebar` lists `badges`. To put it somewhere of its
own, name it: `ranma.titlebar { left = { "title", "badge:ci" }, right = { "badges" } }`.
That needs a ranma with `ranma.has("badge_owner")`; on an older one the badge
stays with the others.

## Options

In ranma's settings panel under `ci`, or with hako's `opts` (`{ "masshirodev/ci.ranma", opts = { ... } }`), or `ranma.set { ci = { ... } }`.

| Option | Default | |
| --- | --- | --- |
| `ci.repos` | `""` | The repositories to watch, by name, separated by spaces or commas (`"kumiko, kata, wayfarer"`). Empty: every repository with a runner. |
| `ci.interval` | `60` | Seconds between two looks, while the module is on screen or the screen is open (10 to 3600). |
| `ci.format` | `"{glyph} {repo} {verdict}{lane}"` | The module's text. `{glyph}` ✓ ✗ ● ○ …; `{repo}`; `{verdict}` `pass`, `fail`, `error`, `running`, `untested`, `undeployed`, `waiting`; `{lane}` ` (nightly)` when the nightly lane gave the verdict; `{sha}` the head's short SHA. |
| `ci.badges` | `true` | A `✗ ci fail` badge on every pane inside a repository whose head failed. |
| `ci.remote` | `"origin"` | The remote whose branch the runner tests. |
| `ci.branch` | `"main"` | That branch. |
| `ci.state` | `""` | The folder holding `<repo>-ci/`. Empty: `$XDG_STATE_HOME`, else `~/.local/state`. |
| `ci.checkouts` | `"~/projects/{name} ~/projects/*/{name} ~/.cache/{name}-ci/checkout"` | Where to find a checkout of a repository no pane is in, for the screen's list: the first that is a git repository. `{name}` is the repository; globs are allowed. |
| `ci.commits` | `30` | How many commits of `origin/main` the screen lists (5 to 200). |
| `ci.float` | `85` | The log popup's width and height, in percent of the workspace. |

## What it reads

Per repository, in `<state>/<repo>-ci/`, all of it read and nothing written:

| File | For |
| --- | --- |
| `tested.tsv` | The whole tier's verdict per commit: `sha`, `result`, `finished`, `run id`, `subject` (later rows win: a commit retried says what it says now). |
| `latest` → `runs/<id>/status.json` | A run in progress: `"state": "running"`, its `sha`, and a `pid` that is still alive. |
| `runs/<id>/summary.txt`, `steps.tsv`, `run.log`, `logs/` | What `enter` and `l` open. |
| `nightly-lanes.tsv`, `nightly.lock`, `nightly-runs/<time>-<sha12>/` | Kumiko's nightly lane, its fast gate on every head since the whole tier runs by hand there: the lane's verdict, and whether one is running (the lock held, read from `/proc/locks` without taking it). |

A repository is one whose `<state>/<repo>-ci/` has `tested.tsv` or `nightly-lanes.tsv`. Its name is the folder its `.git` is in, so a worktree elsewhere (`~/projects/worktrees/kumiko-x`) counts as `kumiko`.

## Notes

- **The head is your checkout's `origin/main`, not GitHub's.** The plugin never fetches: it reads the remote-tracking ref as your last fetch or push left it, so a commit pushed from another machine shows once this checkout has fetched. The runner fetches on its own every few minutes, into its own clone.
- **`untested` is not a failure.** It means the runner has not judged this head: its timer has not reached it, is paused, or (Kumiko) runs the tier by hand. The commit before it may well have passed: the screen shows.
- A run's folder is pruned after a while (the runner keeps its last runs), so an old commit's `enter` may say the folder is gone.
- A pane whose shell is on another host (ssh, by OSC 7) is not looked at: its directory is not this machine's.
- The module is blank while a ranma nested inside this one is focused (`nested = "hide"`).

## Tests

`lua tests/core.lua` checks the parsing and the verdict rules in plain Lua. `tests/e2e.sh` starts a private, headless ranma in a tmux server of its own (its own runtime, state and config directories) against made-up repositories and runner state, and checks the bar, the badge, a run in progress, the screen and its popups, and that a hidden module takes its badges off. CI runs both, and loads the plugin into the latest ranma release.

## License

MIT or Apache-2.0, as ranma.
