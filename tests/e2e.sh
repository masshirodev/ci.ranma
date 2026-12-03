#!/bin/bash
# ci.ranma end to end: a private, headless ranma server (its own runtime,
# state and config directories, in a tmux server of its own) loading this
# checkout, against made-up repositories and runner state. Never touches a
# real session or the real ~/.local/state/*-ci. Needs ranma 0.5.0, tmux, git.
#
#   tests/e2e.sh          run it
#   KEEP=1 tests/e2e.sh   leave the work directory for a look afterwards
set -euo pipefail

HERE=$(cd "$(dirname "$0")/.." && pwd)
# The real tmux: inside ranma, PATH may start with ranma's tmux shim.
TMUX_BIN=$(type -ap tmux | grep -v '/ranma/tmux-bin/' | head -n 1)
[ -n "$TMUX_BIN" ] || { echo "needs tmux"; exit 1; }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/ci-e2e.XXXX")
# The socket path must stay short (SUN_LEN): its own small directory.
RT=$(mktemp -d /tmp/ci-rt.XXXX)
CFG=$WORK/cfg CISTATE=$WORK/cistate PROJ=$WORK/projects
SOCK=ci-e2e-$$
T() { "$TMUX_BIN" -L "$SOCK" "$@"; }
ENVV=(env -u SSH_CONNECTION -u SSH_TTY -u SSH_CLIENT -u RANMA -u RANMA_SOCKET -u RANMA_PANE -u TMUX
  "XDG_RUNTIME_DIR=$RT" "XDG_CACHE_HOME=$WORK/cache" "XDG_STATE_HOME=$WORK/state"
  "XDG_DATA_HOME=$WORK/data" "HOME=$WORK/home"
  "RANMA_CONFIG_DIR=$CFG" RANMA_NO_UPDATE_CHECK=1 SHELL=/bin/bash
  GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t
  GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t)

cleanup() {
  T kill-server 2>/dev/null || true
  for p in $(pgrep -x ranma); do
    tr '\0' '\n' <"/proc/$p/environ" 2>/dev/null | grep -qx "XDG_RUNTIME_DIR=$RT" && kill "$p"
  done
  rm -rf "$RT"
  if [ -z "${KEEP:-}" ]; then rm -rf "$WORK"; else echo "kept $WORK"; fi
}
trap cleanup EXIT

scr() { T capture-pane -p -t s; }
fail() { echo "FAIL: $*"; echo "--- screen:"; scr 2>/dev/null || true; exit 1; }
ok() { echo "ok   $*"; }
# Lua in the test's server. It names the test's socket: a pane exports
# RANMA_SOCKET, and the real server is the one it would otherwise reach.
RL() { "${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma lua "$1" 2>&1; }
until_screen() { # pattern, what
  for _ in $(seq 1 80); do scr | grep -q -- "$1" && return 0; sleep 0.25; done
  fail "$2: no '$1' on screen"
}

# A repository with three commits, origin/main on the last; prints its SHAs.
repo() {
  local dir=$PROJ/$1
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  for n in one two three; do
    echo "$n" >"$dir/f"
    "${ENVV[@]}" git -C "$dir" add f
    "${ENVV[@]}" git -C "$dir" commit -q -m "$1 $n"
  done
  git -C "$dir" update-ref refs/remotes/origin/main HEAD
}
repo demo
repo lane
repo bare
DEMO_HEAD=$(git -C "$PROJ/demo" rev-parse HEAD)
DEMO_PREV=$(git -C "$PROJ/demo" rev-parse HEAD^)
LANE_HEAD=$(git -C "$PROJ/lane" rev-parse HEAD)

# demo: the whole tier passed the commit before head and failed head.
RUN=20261203T100000Z-${DEMO_HEAD:0:12}
mkdir -p "$CISTATE/demo-ci/runs/$RUN/logs"
printf '%s\tpass\t2026-12-03T09:00:00Z\t20261203T090000Z-%s\tdemo two\n' "$DEMO_PREV" "${DEMO_PREV:0:12}" >"$CISTATE/demo-ci/tested.tsv"
printf '%s\tfail\t2026-12-03T10:30:00Z\t%s\tdemo three\n' "$DEMO_HEAD" "$RUN" >>"$CISTATE/demo-ci/tested.tsv"
echo "THE-FAILED-STEP-LOG" >"$CISTATE/demo-ci/runs/$RUN/logs/02-test-unit.log"
printf 'setup\tinstall\tpass\t0\t1\t%s\ntest\tunit\tfail\t1\t9\t%s\n' \
  "$CISTATE/demo-ci/runs/$RUN/logs/01-setup-install.log" "$CISTATE/demo-ci/runs/$RUN/logs/02-test-unit.log" \
  >"$CISTATE/demo-ci/runs/$RUN/steps.tsv"
echo "demo CI FAIL · ${DEMO_HEAD:0:12} THE-SUMMARY" >"$CISTATE/demo-ci/runs/$RUN/summary.txt"
# lane: no tier verdict, the nightly lane passed head.
mkdir -p "$CISTATE/lane-ci"
: >"$CISTATE/lane-ci/tested.tsv"
printf '%s\tpass\t2026-12-03T11:00:00Z\t/nowhere\n' "$LANE_HEAD" >"$CISTATE/lane-ci/nightly-lanes.tsv"
# bare has no runner at all.

mkdir -p "$CFG" "$WORK/home"
cat >"$CFG/init.lua" <<EOF
ranma.set { plugin_manager = "none" }
assert(ranma.packadd("$HERE"))
ranma.set { ci = { state = "$CISTATE", interval = 10 } }
ranma.bar { right = { "ci" } }
EOF

T new-session -d -s s -x 140 -y 32 -c "$PROJ/demo" "${ENVV[*]} ranma; sleep 60"
for _ in $(seq 1 40); do RL 'return true' >/dev/null 2>&1 && break; sleep 0.25; done
[ "$(RL 'return ranma.module_shown("ci")')" = "true" ] || fail "the module is not on screen"

# 1. A failed head: the bar, and the pane's badge.
until_screen "✗ demo fail" "a failed head in the bar"
ok "a failed head reads ✗ demo fail"
until_screen "ci fail" "the badge on the pane"
ok "the pane in a failed repository is badged"

# 2. The nightly lane's verdict, in another pane.
RL "ranma.open { cwd = '$PROJ/lane' }" >/dev/null
until_screen "✓ lane pass (nightly)" "the nightly lane's verdict"
ok "a head only the nightly lane judged reads ✓ lane pass (nightly)"

# 3. A repository without a runner shows nothing.
RL "ranma.open { cwd = '$PROJ/bare' }" >/dev/null
for _ in $(seq 1 20); do scr | grep -q "lane pass" || break; sleep 0.25; done
sleep 1
scr | grep -Eq "(demo|lane|bare) (pass|fail|untested)" && fail "a repository without a runner showed a verdict"
ok "a repository without a runner shows nothing"

# 4. A tier run of head in progress: running, until it records a verdict.
RL "ranma.pane():close()" >/dev/null
sleep 0.5
sed -i '$d' "$CISTATE/demo-ci/tested.tsv"
LIVE=$CISTATE/demo-ci/runs/20261203T120000Z-${DEMO_HEAD:0:12}
mkdir -p "$LIVE"
sleep 300 &
PID=$!
printf '{\n  "pid": %s,\n  "sha": "%s",\n  "state": "running"\n}\n' "$PID" "$DEMO_HEAD" >"$LIVE/status.json"
ln -sfn "runs/${LIVE##*/}" "$CISTATE/demo-ci/latest"
RL "for _, p in ipairs(ranma.panes()) do if p:cwd() == '$PROJ/demo' then p:focus() end end" >/dev/null
until_screen "● demo running" "a run of head in progress"
ok "a tier run of head in progress reads ● demo running"
kill "$PID"
wait "$PID" 2>/dev/null || true
until_screen "○ demo untested" "a run whose process is gone"
ok "a run whose process is gone is not running: ○ demo untested"
printf '%s\tfail\t2026-12-03T10:30:00Z\t%s\tdemo three\n' "$DEMO_HEAD" "$RUN" >>"$CISTATE/demo-ci/tested.tsv"
until_screen "✗ demo fail" "the verdict back"

# 5. The screen: the commits with their verdicts, and the failed step's log.
T send-keys -t s C-b B
until_screen "demo · origin/main" "the screen"
scr | grep -q "demo two" || fail "the commit before head is not listed"
until_screen "✓ pass" "the earlier commit's pass"
ok "the screen lists origin/main's commits with their verdicts"
T send-keys -t s l
until_screen "THE-FAILED-STEP-LOG" "the failed step's log in a popup"
ok "l opens the failed step's log"
T send-keys -t s q
until_screen "demo · origin/main" "the screen back after the popup"
ok "the screen comes back when the popup closes"
T send-keys -t s Enter
until_screen "THE-SUMMARY" "the run's summary"
ok "enter opens the run's summary"
T send-keys -t s q
until_screen "demo · origin/main" "the screen back after the summary"
T send-keys -t s a
until_screen "Repositories with a runner" "the list of repositories"
scr | grep -q "lane" || fail "lane is not in the list"
scr | grep -q " bare" && fail "a repository without a runner is in the list"
ok "a lists every repository with a runner"
T send-keys -t s Escape

# 6. Hidden, it reads nothing and takes its badges off.
sed -i 's/ranma.bar { right = { "ci" } }/ranma.bar { right = { "clock" } }/' "$CFG/init.lua"
"${ENVV[@]}" "RANMA_SOCKET=$RT/ranma/1.sock" ranma action reload_config
for _ in $(seq 1 40); do [ "$(RL 'return ranma.module_shown("ci")')" = "false" ] && break; sleep 0.25; done
sleep 1
scr | grep -q "ci fail" && fail "a badge stayed with the module hidden"
ok "with the module hidden, no badge"

echo "all ok"
