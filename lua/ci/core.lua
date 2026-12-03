-- ci.core: what ci.ranma reads, without ranma. Parsing the shell's answers
-- and turning a look into a verdict live here so `lua tests/core.lua` can
-- check them on any Lua 5.4; plugin/ci.lua does the asking.

local M = {}

-- `git rev-parse --show-toplevel --path-format=absolute --git-common-dir`:
-- the worktree's top, and the repository it belongs to. The repository's
-- name is the folder holding its .git (a worktree in
-- ~/projects/worktrees/kumiko-x is still kumiko), or a bare one's folder
-- without .git.
function M.parse_where(out)
  local top, common = (out or ""):match("^([^\n]+)\n([^\n]+)")
  if not top then return nil end
  local name
  if common:match("/%.git/?$") then
    name = common:gsub("/%.git/?$", ""):match("([^/]+)$")
  else
    name = common:gsub("/$", ""):match("([^/]+)$")
    name = name and name:gsub("%.git$", "")
  end
  if not name or name == "" then return nil end
  return { top = top, common = common, name = name }
end

-- The look script's lines (plugin/ci.lua, LOOK):
--   dir <checkout>              the checkout it read
--   head <sha>                  <remote>/<branch> there
--   tier <result> <run id>      tested.tsv's last row for head
--   running <run id>            a tier run of head in progress
--   nightly <result> <run dir>  nightly-lanes.tsv's last row for head
--   nightly_running <run dir>   a nightly lane of head in progress
--   last <sha> <result>         tested.tsv's last row, any commit
--   norunner / nohead / nodir   why there is nothing to say
function M.parse_look(out)
  local l = {}
  for line in (out or ""):gmatch("[^\n]+") do
    local k, rest = line:match("^(%S+)%s*(.*)$")
    if k == "dir" then l.dir = rest
    elseif k == "head" then l.head = rest
    elseif k == "tier" then
      local r, id = rest:match("^(%S+)%s*(%S*)")
      l.tier = { result = r, run = id ~= "" and id or nil }
    elseif k == "running" then l.running = rest ~= "" and rest or true
    elseif k == "nightly" then
      local r, dir = rest:match("^(%S+)%s*(.*)$")
      l.nightly = { result = r, dir = dir ~= "" and dir or nil }
    elseif k == "nightly_running" then l.nightly_running = rest ~= "" and rest or true
    elseif k == "last" then
      local sha, r = rest:match("^(%S+)%s+(%S+)")
      if sha then l.last = { sha = sha, result = r } end
    elseif k == "norunner" or k == "nohead" or k == "nodir" then
      l.none = k
    end
  end
  return l
end

-- A result word as the bar says it: the glyph carries it without colour.
local WORDS = {
  pass = { "pass", "✓", "normal" },
  fail = { "fail", "✗", "urgent" },
  error = { "error", "✗", "urgent" },
  undeployed = { "undeployed", "✗", "urgent" },
  wait = { "waiting", "…", "accent" },
  running = { "running", "●", "accent" },
  untested = { "untested", "○", "dim" },
}

function M.word(result)
  local w = WORDS[result]
  if w then return { word = w[1], glyph = w[2], role = w[3] } end
  return { word = result or "?", glyph = "?", role = "dim" }
end

-- What to say about head. The whole tier, where it judged head, is the
-- verdict; a tier run of head is next; then Kumiko's nightly lane (a fast
-- gate it runs on every head instead of the tier, since 2026-11-06); else
-- untested. A lane's dry run is no verdict.
function M.verdict(l)
  if not l or not l.head then return nil end
  local v
  if l.tier then
    v = M.word(l.tier.result)
    v.run = l.tier.run
  elseif l.running then
    v = M.word("running")
    v.run = type(l.running) == "string" and l.running or nil
  elseif l.nightly_running then
    v = M.word("running")
    v.lane = "nightly"
    v.dir = type(l.nightly_running) == "string" and l.nightly_running or nil
  elseif l.nightly and l.nightly.result ~= "dry-run" then
    v = M.word(l.nightly.result)
    v.lane = "nightly"
    v.dir = l.nightly.dir
  else
    v = M.word("untested")
  end
  v.head = l.head
  return v
end

-- `{name}` replaced from vars; an unknown name stays as written.
function M.fill(format, vars)
  return (format:gsub("{(%w+)}", function(k)
    local v = vars[k]
    return v ~= nil and tostring(v) or nil
  end))
end

-- The bar's text for a verdict.
function M.text(format, repo, v)
  return M.fill(format, {
    repo = repo, verdict = v.word, glyph = v.glyph,
    lane = v.lane and (" (" .. v.lane .. ")") or "",
    sha = (v.head or ""):sub(1, 7),
  })
end

-- "kumiko, kata wayfarer" -> { kumiko = true, ... }; nil for "" (every one).
function M.names(s)
  local set, any = {}, false
  for n in (s or ""):gmatch("[^%s,]+") do set[n] = true; any = true end
  return any and set or nil
end

-- The commits script's lines (plugin/ci.lua, COMMITS):
--   c TAB sha TAB unix time TAB subject   newest first
--   t TAB sha TAB result TAB run id       tested.tsv, in file order
--   n TAB sha TAB result TAB run dir      nightly-lanes.tsv, in file order
-- Later rows win: a commit tested twice says what it says now.
function M.parse_commits(out)
  local commits, tier, lane = {}, {}, {}
  for line in (out or ""):gmatch("[^\n]+") do
    local f = {}
    for field in (line .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = field end
    if f[1] == "c" and f[2] then
      commits[#commits + 1] = { sha = f[2], time = tonumber(f[3]), subject = f[4] or "" }
    elseif f[1] == "t" and f[2] then
      tier[f[2]] = { result = f[3], run = f[4] ~= "" and f[4] or nil }
    elseif f[1] == "n" and f[2] then
      lane[f[2]] = { result = f[3], dir = f[4] ~= "" and f[4] or nil }
    end
  end
  for _, c in ipairs(commits) do
    c.tier, c.nightly = tier[c.sha], lane[c.sha]
  end
  return commits
end

-- A commit's verdict on the screen, from what the files say of it; head's
-- running state comes from the look.
function M.commit_verdict(c)
  return M.verdict { head = c.sha, tier = c.tier, nightly = c.nightly,
                     running = c.running, nightly_running = c.nightly_running }
end

function M.ago(secs)
  if not secs or secs < 0 then return "" end
  if secs < 60 then return secs .. "s" end
  if secs < 3600 then return (secs // 60) .. "m" end
  if secs < 86400 then return (secs // 3600) .. "h" end
  return (secs // 86400) .. "d"
end

-- A word for the shell, in single quotes.
function M.quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

return M
