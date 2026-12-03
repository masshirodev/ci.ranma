-- ci.core against made-up answers: `lua tests/core.lua` from the checkout
-- (Lua 5.4, no ranma needed). Exits 1 on a failure.

package.path = "lua/?.lua;" .. package.path
local C = require("ci.core")

local failed = 0
local function eq(got, want, what)
  if got ~= want then
    failed = failed + 1
    print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
  end
end

-- parse_where: the repository a worktree belongs to.
local w = C.parse_where("/home/u/projects/kata\n/home/u/projects/kata/.git\n")
eq(w.name, "kata", "a checkout's name")
w = C.parse_where("/home/u/projects/worktrees/kumiko-x\n/home/u/projects/kumiko/.git\n")
eq(w.name, "kumiko", "a worktree is its repository")
eq(w.top, "/home/u/projects/worktrees/kumiko-x", "a worktree's top")
eq(C.parse_where("/srv/x\n/srv/repos/hansei.git\n").name, "hansei", "a bare repository's name")
eq(C.parse_where(""), nil, "outside a repository")

-- parse_look and verdict.
local SHA = ("a"):rep(40)
local l = C.parse_look("dir /p/kata\nhead " .. SHA .. "\ntier fail 20261202-x\nlast " .. SHA .. " fail\n")
local v = C.verdict(l)
eq(v.word, "fail", "the tier's fail")
eq(v.role, "urgent", "a fail is urgent")
eq(v.run, "20261202-x", "the tier's run")
eq(v.lane, nil, "a tier verdict has no lane")
eq(l.dir, "/p/kata", "the checkout read")

v = C.verdict(C.parse_look("head " .. SHA .. "\nrunning 20261203-y\nnightly pass /r/n\n"))
eq(v.word, "running", "a tier run of head beats the lane")
eq(v.run, "20261203-y", "the running run")

v = C.verdict(C.parse_look("head " .. SHA .. "\ntier pass r1\nrunning r2\n"))
eq(v.word, "pass", "a recorded verdict beats a run in progress")

v = C.verdict(C.parse_look("head " .. SHA .. "\nnightly undeployed /r/n\n"))
eq(v.word, "undeployed", "the lane's undeployed")
eq(v.lane, "nightly", "marked nightly")
eq(v.dir, "/r/n", "the lane's run folder")
eq(v.role, "urgent", "undeployed is urgent")

v = C.verdict(C.parse_look("head " .. SHA .. "\nnightly dry-run /r/n\n"))
eq(v.word, "untested", "a dry run is no verdict")

v = C.verdict(C.parse_look("head " .. SHA .. "\nnightly_running /r/m\nnightly fail /r/n\n"))
eq(v.word, "running", "a lane running beats its older row")
eq(v.dir, "/r/m", "the running lane's folder")

eq(C.verdict(C.parse_look("norunner\n")), nil, "no runner, no verdict")
eq(C.parse_look("norunner\n").none, "norunner", "why")
eq(C.verdict(C.parse_look("dir /p\nnohead\n")), nil, "no origin/main, no verdict")

v = C.verdict(C.parse_look("head " .. SHA .. "\ntier error r\n"))
eq(v.glyph, "✗", "an error is a cross")
v = C.verdict(C.parse_look("head " .. SHA .. "\ntier mystery r\n"))
eq(v.word, "mystery", "an unknown result is shown as written")
eq(v.role, "dim", "dim")

-- text and fill.
v = C.verdict(C.parse_look("head " .. SHA .. "\nnightly pass /r\n"))
eq(C.text("{glyph} {repo} {verdict}{lane}", "kumiko", v), "✓ kumiko pass (nightly)", "the default format")
eq(C.text("{repo}@{sha} {nope}", "kumiko", v), "kumiko@aaaaaaa {nope}", "sha, and an unknown name kept")

-- names.
eq(C.names(""), nil, "empty is every repository")
local n = C.names("kumiko, kata  wayfarer")
eq(n.kumiko and n.kata and n.wayfarer, true, "spaces and commas")
eq(n.hansei, nil, "only those")

-- parse_commits: later rows win.
local B = ("b"):rep(40)
local out = table.concat({
  "c\t" .. SHA .. "\t1700000100\tthe head",
  "c\t" .. B .. "\t1700000000\tbefore it",
  "t\t" .. B .. "\tfail\trun1",
  "t\t" .. B .. "\tpass\trun2",
  "n\t" .. SHA .. "\tpass\t/n/1",
  "", }, "\n")
local cs = C.parse_commits(out)
eq(#cs, 2, "two commits")
eq(cs[1].subject, "the head", "newest first")
eq(C.commit_verdict(cs[1]).word, "pass", "the head's lane pass")
eq(C.commit_verdict(cs[1]).lane, "nightly", "from the lane")
eq(C.commit_verdict(cs[2]).word, "pass", "a retried commit says what it says now")
eq(C.commit_verdict(cs[2]).run, "run2", "its newest run")
eq(C.parse_commits("c\t" .. SHA .. "\t1\ta\ttab in it")[1].subject, "a", "a subject is the fourth field")

-- ago and quote.
eq(C.ago(59), "59s", "seconds")
eq(C.ago(3600 * 5), "5h", "hours")
eq(C.ago(86400 * 3), "3d", "days")
eq(C.quote("it's"), "'it'\\''s'", "a quote in a word")

if failed > 0 then print(failed .. " failed"); os.exit(1) end
print("ok")
