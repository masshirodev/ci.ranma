-- ci: the workstation CI's verdict on origin/main, in the bar.
--
-- Repositories on this kind of box run CI from a systemd user timer instead
-- of GitHub Actions (~/.config/myconf/CI-RUNNER.md): the runner tests each
-- new head of origin/main and writes its verdict to
-- ~/.local/state/<repo>-ci/tested.tsv. This plugin reads those files so a red
-- main is seen when it happens, not at release time.
--
-- The `ci` bar module shows the verdict for the head of origin/main of the
-- repository the focused pane is in, when that repository has a runner:
--   ✓ kata pass   ✗ kata fail   ● kata running   ○ kata untested
-- Nothing in a repository without one, or outside a repository. A worktree
-- counts as its repository (~/projects/worktrees/kumiko-x is kumiko). Put it
-- in the bar yourself:
--   ranma.bar { right = { "ci", "datetime" } }
--
-- Where the verdict comes from, the first that has one:
--   1. tested.tsv's row for the head: the whole tier's pass, fail or error;
--   2. a tier run of the head in progress (runs/<id>/status.json says
--      running and its process is alive): running;
--   3. the nightly lane (Kumiko's fast gate, nightly-lanes.tsv and
--      nightly.lock), marked "(nightly)": pass, fail, undeployed, waiting,
--      or running;
--   4. otherwise untested: the timer has not reached it yet, or is paused.
-- The head is read from the checkout's own refs (`git rev-parse
-- origin/main`); the plugin never fetches, so it is the head as of your last
-- fetch or push. Nothing is written anywhere.
--
-- A pane inside a repository whose head failed gets a ✗ ci badge on its
-- border (ci.badges).
--
-- leader shift+b (or a click on the module, or `ci` in the palette) opens a
-- screen of the repository's recent commits on origin/main, each with its
-- verdict. On a commit: enter shows its run (the summary, or the log being
-- written while it runs), l the failed step's log, c copies the SHA. a lists
-- every repository with a runner, r reads everything again. The screen
-- closes while a log is open in its popup, and comes back on the same commit
-- when the popup closes.
--
-- Cost: one `sh` reading two small files and one `git rev-parse` per
-- repository per look, at most one in flight per repository, every
-- ci.interval seconds, and only while the module is on screen or the screen
-- is open. Hidden, it reads nothing and takes its badges off.
--
-- Options (settings panel, "ci" group): ci.repos, ci.interval, ci.format,
-- ci.badges, ci.remote, ci.branch, ci.state, ci.checkouts, ci.commits,
-- ci.float.
--
-- Needs ranma 0.5.0 (module_shown and its hooks, screens, badges).
--
-- ranma's plugin API: https://github.com/masshirodev/ranma/blob/main/doc/CONFIG.md ("The bar",
-- "Screens", "Timers and processes", "Hooks").

local core = require("ci.core")

ranma.option("ci.repos", {
  type = "string", default = "",
  name = "Repositories",
  desc = "Names to watch, separated by spaces or commas (kumiko, kata). Empty: every repository with a runner.",
})
ranma.option("ci.interval", {
  type = "int", min = 10, max = 3600, step = 10, default = 60, slider = false,
  name = "Look every", desc = "Seconds between two looks at the verdicts, while the module is shown.",
})
ranma.option("ci.format", {
  type = "string", default = "{glyph} {repo} {verdict}{lane}",
  name = "Bar format",
  desc = "{glyph} ✓ ✗ ● ○; {repo}; {verdict} pass, fail, running, untested; {lane} ' (nightly)' for the nightly lane's verdict; {sha}.",
})
ranma.option("ci.badges", {
  type = "bool", default = true,
  name = "Badges", desc = "Mark panes inside a repository whose origin/main head failed: ✗ ci.",
})
ranma.option("ci.remote", {
  type = "string", default = "origin",
  name = "Remote", desc = "The remote whose branch the runner tests.",
})
ranma.option("ci.branch", {
  type = "string", default = "main",
  name = "Branch", desc = "The branch the runner tests.",
})
ranma.option("ci.state", {
  type = "string", default = "",
  name = "State folder",
  desc = "Where the runners keep <repo>-ci/. Empty: $XDG_STATE_HOME, else ~/.local/state.",
})
ranma.option("ci.checkouts", {
  type = "string", default = "~/projects/{name} ~/projects/*/{name} ~/.cache/{name}-ci/checkout",
  name = "Checkouts",
  desc = "Where to find a repository no pane is in (for the screen's list), first that exists; {name} is the repository.",
})
ranma.option("ci.commits", {
  type = "int", min = 5, max = 200, step = 5, default = 30, slider = false,
  name = "Commits listed", desc = "How many commits of origin/main the screen lists.",
})
ranma.option("ci.float", {
  type = "int", min = 20, max = 100, step = 5, default = 85,
  name = "Log size", desc = "The log popup's width and height, in percent of the workspace.",
})

local OWNER = "ci"
-- Declared, so a title row can place this badge by name (badge:ci); a
-- ranma without it shows it at `badges` as ever.
if ranma.has and ranma.has("badge_owner") then ranma.badge_owner(OWNER) end
local HOME = os.getenv("HOME") or ""

-- Where a pane's directory is: its worktree's top and the repository's name.
local WHERE = { "git", "rev-parse", "--show-toplevel", "--path-format=absolute", "--git-common-dir" }

-- One look at one repository. $1 its checkout (empty: search $6), $2 its
-- name, $3 the state folder, $4 the remote, $5 the branch, $6 the checkouts
-- to search. Prints the lines core.parse_look reads. Reads only.
local LOOK = [=[
s="$3/$2-ci"
{ [ -f "$s/tested.tsv" ] || [ -f "$s/nightly-lanes.tsv" ]; } || { echo norunner; exit 0; }
d=$1
if [ -z "$d" ]; then
  for c in $6; do
    if git -C "$c" rev-parse --git-dir >/dev/null 2>&1; then d=$c; break; fi
  done
fi
[ -n "$d" ] || { echo nodir; exit 0; }
echo "dir $d"
head=$(git -C "$d" rev-parse --verify -q "refs/remotes/$4/$5^{commit}") || { echo nohead; exit 0; }
echo "head $head"
if [ -f "$s/tested.tsv" ]; then
  awk -F'\t' -v sha="$head" '
    $1 == sha { r = $2; id = $4 }
    NF > 1 { ls = $1; lr = $2 }
    END { if (r != "") print "tier", r, id; if (ls != "") print "last", ls, lr }' "$s/tested.tsv"
fi
# A tier run of head in progress: the newest run says so and its process is
# alive (a run cut off by a reboot says running for ever).
f="$s/latest/status.json"
if [ -f "$f" ] && grep -q '"state": *"running"' "$f" && grep -q "\"sha\": *\"$head\"" "$f"; then
  pid=$(sed -n 's/^ *"pid": *\([0-9][0-9]*\).*/\1/p' "$f" | head -n 1)
  if [ -n "$pid" ] && [ -d "/proc/$pid" ]; then
    echo "running $(basename "$(readlink -f "$s/latest")")"
  fi
fi
if [ -f "$s/nightly-lanes.tsv" ]; then
  awk -F'\t' -v sha="$head" '$1 == sha { r = $2; d = $4 } END { if (r != "") print "nightly", r, d }' "$s/nightly-lanes.tsv"
fi
# The nightly lane holds nightly.lock while it runs. Whether a lock is held
# is read from /proc/locks, never by taking it: a lane starting that same
# moment would find it taken and skip a cycle.
if [ -f "$s/nightly.lock" ]; then
  ino=$(stat -c %i "$s/nightly.lock" 2>/dev/null)
  if [ -n "$ino" ] && grep -q ":$ino " /proc/locks; then
    r=$(ls -1d "$s/nightly-runs/"*"-$(printf %.12s "$head")" 2>/dev/null | tail -n 1)
    if [ -n "$r" ] && [ ! -f "$r/summary.txt" ]; then echo "nightly_running $r"; fi
  fi
fi
]=]

-- The screen's list: $1 checkout, $2 remote, $3 branch, $4 how many, $5 the
-- repository's state folder. Prints the lines core.parse_commits reads.
local COMMITS = [=[
git -C "$1" log -n "$4" --format='c%x09%H%x09%ct%x09%s' "refs/remotes/$2/$3" -- || exit 1
[ -f "$5/tested.tsv" ] && awk -F'\t' 'NF > 1 { print "t\t" $1 "\t" $2 "\t" $4 }' "$5/tested.tsv"
[ -f "$5/nightly-lanes.tsv" ] && awk -F'\t' 'NF > 1 { print "n\t" $1 "\t" $2 "\t" $4 }' "$5/nightly-lanes.tsv"
exit 0
]=]

-- Every repository with a runner: $1 the state folder.
local LIST = [=[
for d in "$1"/*-ci; do
  { [ -f "$d/tested.tsv" ] || [ -f "$d/nightly-lanes.tsv" ]; } || continue
  n=${d##*/}; echo "${n%-ci}"
done
]=]

-- A run in the popup: $1 its folder, $2 "failed" for the failed step's log.
-- A run still going has no summary yet: follow what it is writing.
local SHOW = [=[
d=$1
say() { printf '%s\n' "$1" | less; }
[ -d "$d" ] || { say "The run's folder is gone: $d (runners keep only their last runs)."; exit 0; }
if [ "$2" = failed ]; then
  f=$(awk -F'\t' '$3 == "fail" { print $6; exit }' "$d/steps.tsv" 2>/dev/null)
  if [ -n "$f" ] && [ -f "$f" ]; then exec less -R +G "$f"; fi
  say "No failed step in $d."; exit 0
fi
[ -f "$d/summary.txt" ] && exec less -R "$d/summary.txt"
f=$d/run.log
[ -f "$f" ] || f=$(ls -1t "$d"/logs/* 2>/dev/null | head -n 1)
[ -n "$f" ] && [ -f "$f" ] && exec less -R +F "$f"
say "Nothing written in $d yet."
]=]

local function expand(path)
  return (path:gsub("^~/", HOME .. "/"):gsub("^~$", HOME))
end

local function state_root()
  local s = ranma.get("ci.state")
  if s ~= "" then return expand(s) end
  return os.getenv("XDG_STATE_HOME") or (HOME .. "/.local/state")
end

local function allowed(name)
  local set = core.names(ranma.get("ci.repos"))
  return set == nil or set[name] == true
end

local function hostname()
  local f = io.open("/proc/sys/kernel/hostname", "r")
  if not f then return os.getenv("HOSTNAME") end
  local h = f:read("l")
  f:close()
  return h
end
local function short(h) return h and h:match("^[^.]*"):lower() end
local HOST = short(hostname())

-- pane id -> true while its shell reports (OSC 7) being on another host: its
-- directory is not one of this machine's.
local elsewhere = {}

-- cwd -> { name, top } or false outside a repository; looked up once each.
local where = {}
local asking = {}
local REMEMBER, remembered = 256, 0
-- name -> the checkout a pane showed it in, for the look and the screen.
local dirs = {}
-- name -> { look, verdict, at }; looking[name] while one runs.
local looks = {}
local looking = {}
-- pane id -> true while it carries our badge.
local badged = {}

local screen = nil
local view = nil       -- "commits" or "repos"
local screen_repo = nil

local function cwd_of(p)
  if not p or elsewhere[p.id] then return nil end
  local ok, cwd = pcall(p.cwd, p)
  return ok and cwd or nil
end

local function active()
  return screen ~= nil or ranma.module_shown("ci")
end

local refresh_screen

local function badge_panes()
  local on = ranma.get("ci.badges") and active()
  local seen = {}
  for _, p in ipairs(ranma.panes()) do
    local w = where[cwd_of(p) or ""]
    local l = w and looks[w.name]
    local v = l and l.verdict
    if on and v and v.role == "urgent" and allowed(w.name) then
      seen[p.id] = true
      p:badge(OWNER, "✗", "ci " .. v.word, "urgent")
      badged[p.id] = true
    end
  end
  for id in pairs(badged) do
    if not seen[id] then
      local p = ranma.pane(id)
      if p then p:badge(OWNER) end
      badged[id] = nil
    end
  end
end

local function look(name)
  if looking[name] then return end
  looking[name] = true
  ranma.spawn({ "sh", "-c", LOOK, "sh", dirs[name] or "", name, state_root(),
                ranma.get("ci.remote"), ranma.get("ci.branch"),
                (ranma.get("ci.checkouts"):gsub("~/", HOME .. "/"):gsub("{name}", name)) }, {
    timeout = 20,
    on_exit = function(r)
      looking[name] = nil
      if r.error or r.signal or r.code ~= 0 then
        -- Keep what was known; try again at the next tick, not at once.
        if looks[name] then looks[name].at = os.time() end
        return
      end
      local l = core.parse_look(r.stdout)
      if l.dir and not dirs[name] then dirs[name] = l.dir end
      looks[name] = { look = l, verdict = core.verdict(l), at = os.time() }
      if ranma.module_shown("ci") then ranma.refresh_module("ci") end
      badge_panes()
      if screen and (view == "repos" or screen_repo == name) then refresh_screen(name) end
    end,
  })
end

-- Learn which repository cwd is in, then `fn(where)`.
local function identify(cwd, fn)
  if not cwd or where[cwd] ~= nil or asking[cwd] then return end
  asking[cwd] = true
  ranma.spawn(WHERE, { cwd = cwd, timeout = 10, on_exit = function(r)
    asking[cwd] = nil
    remembered = remembered + 1
    if remembered > REMEMBER then where, remembered = {}, 1 end
    local w = (not r.error and r.code == 0) and core.parse_where(r.stdout) or nil
    where[cwd] = w or false
    if w and not dirs[w.name] then dirs[w.name] = w.top end
    if fn then fn(where[cwd]) end
  end })
end

local function stale(name)
  local l = looks[name]
  if not l then return true end
  -- A repository without a runner is asked again only now and then.
  local every = (l.look and l.look.none == "norunner") and 600 or ranma.get("ci.interval")
  return os.time() - l.at >= every
end

local function look_if_stale(name)
  if allowed(name) and stale(name) then look(name) end
end

-- Every repository a pane is in (badges are on any pane), plus the screen's.
local function poll()
  if not active() then return end
  local names = {}
  for _, p in ipairs(ranma.panes()) do
    local cwd = cwd_of(p)
    if cwd then
      local w = where[cwd]
      if w == nil then
        identify(cwd, function(found) if found then look_if_stale(found.name) end end)
      elseif w then
        names[w.name] = true
      end
    end
  end
  if screen_repo then names[screen_repo] = true end
  for name in pairs(names) do look_if_stale(name) end
end

-- The poll runs only while something shows what it reads. A generation
-- number ends an old chain when a new one starts.
local gen = 0
local function tick(g)
  if g ~= gen or not active() then return end
  poll()
  ranma.defer(ranma.get("ci.interval") * 1000, function() tick(g) end)
end
local function start()
  gen = gen + 1
  local g = gen
  ranma.defer(0, function() tick(g) end)
end

local open

-- A path under home as ~/…, for showing.
local function tilde(path)
  if HOME ~= "" and path:sub(1, #HOME) == HOME then return "~" .. path:sub(#HOME + 1) end
  return path
end

local function focused_repo()
  local cwd = cwd_of(ranma.pane())
  local w = cwd and where[cwd]
  if w and allowed(w.name) then return w.name, cwd end
  return nil, cwd
end

ranma.module("ci", {
  render = function()
    local name, cwd = focused_repo()
    if not name then
      if cwd and where[cwd] == nil then
        identify(cwd, function(w)
          if w then look_if_stale(w.name) end
          ranma.refresh_module("ci")
        end)
      end
      return nil
    end
    look_if_stale(name)
    local l = looks[name]
    local v = l and l.verdict
    if not v then return nil end
    return { text = core.text(ranma.get("ci.format"), name, v), style = v.role }
  end,
  on_click = function() ranma.defer(0, function() open() end) end,
  -- About the focused pane, so it means nothing for a nested ranma's.
  nested = "hide",
})

-- Screen ---------------------------------------------------------------------

local function run_dir(name, v)
  if v.run then return state_root() .. "/" .. name .. "-ci/runs/" .. v.run end
  return v.dir
end

-- A run in a popup. The popup is a job (`ranma popup`, its output sent to
-- the popup's terminal, since less draws there); `back` runs when it closes.
local function popup(title, dir, mode, back)
  local size = tostring(ranma.get("ci.float"))
  local cmd = "sh -c " .. core.quote(SHOW) .. " sh " .. core.quote(dir) .. " " .. (mode or "summary")
  ranma.spawn({ "ranma", "popup", "-W", size, "-H", size, "-t", title, "--",
                "{ " .. cmd .. "\n} >/dev/tty" }, {
    on_exit = function(r)
      if r.error then return ranma.notify("ci: " .. r.error) end
      if back then back() end
    end,
  })
end

-- The commit to select once the list is read again (after a popup).
local select_next = nil

-- sha -> { name, verdict } for the commits on the screen, for its keys.
local rows = {}

local function show_run(sha, mode)
  local row = sha and rows[sha]
  if not row then return end
  local dir = run_dir(row.name, row.verdict)
  if not dir then return ranma.notify("ci: " .. sha:sub(1, 12) .. " has no run to show") end
  -- A screen keeps the keyboard, so the popup would not get it: the screen
  -- closes for the popup and comes back on the same commit after.
  local repo = screen_repo
  if screen then
    screen:close()
    screen, view, screen_repo = nil, nil, nil
  end
  popup((mode == "failed" and "failed step · " or "run · ") .. row.name .. " " .. sha:sub(1, 12), dir, mode,
    function() open(repo, sha) end)
end

local function value_of(v)
  return { v.glyph .. " " .. v.word .. (v.lane and (" · " .. v.lane) or ""), v.role }
end

local commit_keys = {
  { "enter", "its run", function(sha) show_run(sha, "summary") end },
  { "l", "failed step's log", function(sha) show_run(sha, "failed") end },
  { "c", "copy SHA", function(sha)
    if sha then ranma.copy(sha); ranma.notify("copied " .. sha:sub(1, 12)) end
  end },
}

local function commits_body(name, commits)
  rows = {}
  local out = { { "heading", name .. " · " .. ranma.get("ci.remote") .. "/" .. ranma.get("ci.branch"),
                  count = #commits } }
  local l = looks[name] and looks[name].look
  local now = os.time()
  for i, c in ipairs(commits) do
    -- Only the head can be running: the files know nothing of what runs.
    if i == 1 and l and l.head == c.sha then
      c.running, c.nightly_running = l.running, l.nightly_running
    end
    local v = core.commit_verdict(c)
    rows[c.sha] = { name = name, verdict = v }
    local facts = { "facts", { "sha", c.sha:sub(1, 12) } }
    if c.tier then facts[#facts + 1] = { "tier", c.tier.result .. (c.tier.run and (" · " .. c.tier.run) or "") } end
    if c.nightly then facts[#facts + 1] = { "nightly", c.nightly.result } end
    out[#out + 1] = {
      "row", id = c.sha,
      name = c.sha:sub(1, 7) .. "  " .. c.subject,
      note = core.ago(c.time and (now - c.time)),
      value = value_of(v),
      keys = commit_keys,
      detail = { { "text", c.subject, max = 3 }, facts },
    }
  end
  return out
end

local function status_of(name)
  local l = looks[name]
  local v = l and l.verdict
  if not v then return false end
  return { "head " .. v.word .. (v.lane and (" (" .. v.lane .. ")") or ""), v.role }
end

local function load_commits(name)
  local dir = dirs[name]
  if not dir then
    look(name)
    return screen and screen:set { body = { { "text", "Looking for a checkout of " .. name .. "…", role = "dim" } } }
  end
  ranma.spawn({ "sh", "-c", COMMITS, "sh", dir, ranma.get("ci.remote"), ranma.get("ci.branch"),
                tostring(ranma.get("ci.commits")), state_root() .. "/" .. name .. "-ci" }, {
    timeout = 20,
    on_exit = function(r)
      if not screen or view ~= "commits" or screen_repo ~= name then return end
      if r.code ~= 0 or r.error then
        return screen:set { body = { { "text", "Could not read " .. ranma.get("ci.remote") .. "/"
          .. ranma.get("ci.branch") .. " in " .. dir .. ": "
          .. ((r.stderr or ""):match("[^\n]+") or r.error or "git failed"), role = "urgent" } } }
      end
      local commits = core.parse_commits(r.stdout)
      screen:set { body = commits_body(name, commits), status = status_of(name),
                   count = #commits .. " commits", subtitle = tilde(dir), select = select_next }
      select_next = nil
    end,
  })
end

local repo_names = {}

local function repos_body()
  local out = { { "heading", "Repositories with a runner", count = #repo_names } }
  for _, name in ipairs(repo_names) do
    local l = looks[name]
    local v = l and l.verdict
    local why = l and l.look and l.look.none
    local value = v and value_of(v)
      or why == "nodir" and { "no checkout", "dim" }
      or why == "nohead" and { "no " .. ranma.get("ci.remote") .. "/" .. ranma.get("ci.branch"), "dim" }
      or { "…", "dim" }
    out[#out + 1] = {
      "row", id = name, name = name,
      note = dirs[name] and tilde(dirs[name]) or "",
      value = value,
      keys = { { "enter", "its commits", function(id)
        if id then screen_repo, view = id, "commits"; refresh_screen() end
      end } },
    }
  end
  return out
end

local function load_repos()
  ranma.spawn({ "sh", "-c", LIST, "sh", state_root() }, { timeout = 10, on_exit = function(r)
    if not screen or view ~= "repos" then return end
    repo_names = {}
    for n in (r.stdout or ""):gmatch("[^\n]+") do
      if allowed(n) then repo_names[#repo_names + 1] = n end
    end
    for _, n in ipairs(repo_names) do look_if_stale(n) end
    screen:set { body = repos_body(), count = #repo_names .. " repositories", status = false, subtitle = false }
  end })
end

-- Redraw what the screen shows. `name`: the repository whose look just
-- ended, when that is why.
refresh_screen = function(name)
  if not screen then return end
  if view == "repos" then
    return screen:set { body = repos_body() }
  end
  if name == nil or name == screen_repo then load_commits(screen_repo) end
end

local screen_keys = {
  { "a", "all repositories", function()
    view = "repos"
    screen:set { body = { { "text", "Reading…", role = "dim" } } }
    load_repos()
  end },
  { "r", "read again", function()
    if view == "repos" then
      for _, n in ipairs(repo_names) do look(n) end
    elseif screen_repo then
      look(screen_repo)
    end
  end },
}

-- The screen, on `repo` (default: the focused pane's) with `sha` selected.
open = function(repo, sha)
  local name = repo or focused_repo()
  if name and looks[name] and looks[name].look and looks[name].look.none then name = nil end
  select_next = sha
  screen_repo, view = name, name and "commits" or "repos"
  screen = ranma.screen {
    title = "ci", filter = "names", detail = 4, options = true,
    count = "", empty = "nothing to list",
    body = { { "text", "Reading…", role = "dim" } },
    keys = screen_keys,
    card = {
      { "enter", "the commit's run: its summary, or its log while it runs" },
      { "l", "the failed step's log" },
      { "c", "copy the commit's SHA" },
      { "a", "every repository with a runner; enter opens one" },
      { "r", "read the verdicts again" },
      { "o", "the ci plugin's options" },
    },
    on_close = function()
      screen, view, screen_repo = nil, nil, nil
      badge_panes()
    end,
  }
  if view == "commits" then
    look(name)
  else
    load_repos()
  end
  start()
end

-- Hooks ----------------------------------------------------------------------

ranma.on("module_shown", function(e) if e.name == "ci" then start() end end)
ranma.on("module_hidden", function(e)
  if e.name == "ci" and not screen then badge_panes() end
end)
ranma.on("cwd_change", function(e)
  local h = short(e.host)
  elsewhere[e.pane] = (h and h ~= "" and h ~= "localhost" and h ~= HOST) or nil
end)
ranma.on("pane_close", function(e) elsewhere[e.pane] = nil; badged[e.pane] = nil end)

ranma.command("ci", function() open() end, { desc = "the CI verdicts of origin/main" })
ranma.bind("shift+b", function() open() end, { desc = "ci verdicts", exit = true })
