# AGENTS.md

ci.ranma is a ranma plugin in Lua: `plugin/ci.lua` asks (the bar module, the
badges, the screen, the shell it runs), `lua/ci/core.lua` parses the answers
and decides the verdict, without ranma. `plugin/ci.lua`'s header comment is
the reference that `README.md` repeats. ranma's API is
https://github.com/masshirodev/ranma/blob/main/doc/CONFIG.md (`ranma --dump-types` prints it as LuaLS annotations).

- Push to `main`.
- A change to what it does changes the header comment and `README.md` in the
  same commit, and an option goes in the README's table.
- **Read-only, always.** It reads the runner's files and the checkout's refs;
  it never fetches, never writes into `<repo>-ci/`, and never takes a
  runner's lock (whether one is held is read from `/proc/locks`). A lane or
  a run starting the moment a plugin held its lock would skip a cycle.
- **Nothing runs while nothing shows it.** Looks run only while the module is
  on screen (`ranma.module_shown`, the `module_shown` and `module_hidden`
  hooks) or the screen is open: one `sh` per repository per `ci.interval`, at
  most one in flight per repository. A module's `render` only reads tables.
- The runner's formats are not this repository's: before changing what is
  read, look at the real files (`~/.local/state/<repo>-ci/`) and the runner
  that writes them (`~/.config/myconf/ci-runner/`, a repository's
  `scripts/ci/run.sh` and `doc/CI.md`). Kumiko's nightly lane is its own
  (`kumiko/doc/CI.md`, "The nightly lane").
- Before a commit: `lua tests/core.lua` and `tests/e2e.sh`. The e2e starts a
  private, headless ranma (its own runtime, state and config directories, in
  a tmux server of its own) and never touches a real session: `ranma lua`
  talks to whatever `RANMA_SOCKET` names, and every ranma pane exports it,
  so keep the `env -u RANMA_SOCKET …` and the explicit socket in place. A
  change to behaviour comes with a step in it. CI
  (`.github/workflows/ci.yml`) runs both and loads the plugin into the latest
  ranma release.
- `AGENTS.local.md` (gitignored) carries what is true of one checkout on one
  machine. Never commit it.
