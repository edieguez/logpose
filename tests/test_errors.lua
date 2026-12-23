local H = dofile("tests/helpers.lua")
local eq = H.eq

local child = H.new_child()
local root

local function setup(extra)
  child.lua(("require('logpose').setup(vim.tbl_extend('force', { root = %q }, %s))"):format(root, extra or "{}"))
end

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.setup()
      root = H.journal()
      child.cmd("cd " .. H.tmpdir())
      setup()
      H.freeze(child, 2026, 10, 14) -- a Wednesday
    end,
    post_once = child.stop,
  },
})

local function p(rel)
  return root .. "/" .. rel
end

local function last_msg()
  local n = child.notifications()
  return n[#n] and n[#n].msg or ""
end

--- vim.ui.select picks `choice` and remembers what it offered.
local function answer(choice)
  child.lua(([[vim.ui.select = function(items, opts, cb)
    _G.offered = { prompt = opts.prompt, items = items }
    cb(%q)
  end]]):format(choice))
end

local function offered()
  return child.lua_get("_G.offered")
end

T["A: a name with a typo says what was meant"] = function()
  child.cmd("Logpose meeting retor")
  H.contains(last_msg(), "unknown meeting type \"retor\": did you mean retro?")
  setup("{ views = { acme = 'tasks project:acme' } }")
  child.cmd("Logpose view acm")
  H.contains(last_msg(), "did you mean acme?")
  H.write(p("people/ana-lopez.md"), '---\nname: "Ana López"\naliases: [Ana]\n---\n')
  child.cmd("Logpose rename-person anna Ana García")
  H.contains(last_msg(), "nobody called \"anna\": did you mean Ana López?")
  local err = child.lua_get(([[select(2, pcall(require('logpose.taskfile').set_status, %q, 'in-progres'))]]):format(
    p("tasks/x.md")
  ))
  H.contains(tostring(err), "did you mean in-progress?")
  -- nothing close: no guess
  child.cmd("Logpose meeting zzzz")
  eq(last_msg():find("did you mean", 1, true), nil)
end

T["B: unsaved changes: save and continue"] = function()
  H.write(p("notes/a.md"), "# A\n#perf\n")
  child.cmd("edit " .. p("notes/a.md"))
  child.api.nvim_buf_set_lines(0, 2, 2, false, { "more #perf" })
  answer("Save and continue")
  child.cmd("Logpose rename-tag! perf performance")
  H.contains(offered().prompt, "notes/a.md has unsaved changes")
  eq(offered().items, { "Save and continue", "Cancel" })
  eq(H.read(p("notes/a.md")), "# A\n#performance\nmore #performance\n") -- saved, then renamed
  -- Cancel: nothing changes
  child.api.nvim_buf_set_lines(0, 3, 3, false, { "#performance again" })
  answer("Cancel")
  child.cmd("Logpose rename-tag! performance perf")
  H.contains(H.read(p("notes/a.md")), "#performance")
  eq(child.bo.modified, true)
end

T["B: unsaved changes in the note to rename: save and continue"] = function()
  H.write(p("notes/queue.md"), '---\ntitle: "Queue"\n---\n')
  child.cmd("edit " .. p("notes/queue.md"))
  child.api.nvim_buf_set_lines(0, -1, -1, false, { "draft" })
  answer("Save and continue")
  child.cmd("Logpose rename Message queue")
  eq(child.api.nvim_buf_get_name(0), p("notes/message-queue.md"))
  H.contains(H.read(p("notes/message-queue.md")), "draft")
end

T["B: no daily note: create it"] = function()
  child.cmd("edit " .. p("daily/daily-2026-10-10.md")) -- not written yet
  answer("Create it")
  child.cmd("Logpose daily copy")
  H.contains(offered().prompt, "no daily note for Sat 10 Oct")
  eq(vim.fn.filereadable(p("daily/daily-2026-10-10.md")), 1)
  H.contains(last_msg(), "status copied")
end

T["B: a missing template: start one"] = function()
  setup("{ meeting_types = { standup = { template = 'standup', label = 'Standup' } } }")
  answer("Create templates/standup.md")
  child.cmd("Logpose meeting standup")
  H.contains(offered().prompt, 'template "standup" not found')
  eq(child.api.nvim_buf_get_name(0), p("templates/standup.md"))
  eq(vim.fn.filereadable(p("templates/standup.md")), 1)
end

T["B: nothing captured yet says how to capture"] = function()
  child.cmd("Logpose edit last")
  H.contains(last_msg(), ":Logpose capture")
end

T["C: daily, meeting and report take dates in words"] = function()
  child.cmd("Logpose daily last fri")
  eq(vim.fs.basename(child.api.nvim_buf_get_name(0)), "daily-2026-10-09.md")
  child.cmd("Logpose daily yesterday")
  eq(vim.fs.basename(child.api.nvim_buf_get_name(0)), "daily-2026-10-13.md")
  child.cmd("Logpose meeting retro next mon")
  eq(vim.fs.basename(child.api.nvim_buf_get_name(0)), "2026-10-19 - retro.md")
  eq(
    child.lua_get("require('logpose.period').resolve('week', 'last-fri', '2026-10-14').start"),
    "2026-10-05"
  )
  child.cmd("Logpose daily someday")
  H.contains(last_msg(), "last fri")
end

return T
