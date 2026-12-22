local H = dofile("tests/helpers.lua")
local eq = H.eq

local child = H.new_child()
local root

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.setup()
      root = H.journal()
      child.cmd("cd " .. H.tmpdir())
      child.lua(("require('logpose').setup({ root = %q })"):format(root))
      H.freeze(child, 2026, 10, 14) -- a Wednesday
    end,
    post_once = child.stop,
  },
})

local function parse(s)
  return child.lua_get(("require('logpose.util.when').parse(%q, '2026-10-14')"):format(s))
end

T["parse: days and times, as Todoist reads them"] = function()
  local cases = {
    ["today"] = { date = "2026-10-14" },
    ["tomorrow 5pm"] = { date = "2026-10-15", time = "17:00" },
    ["tmr at 9:30am"] = { date = "2026-10-15", time = "09:30" },
    ["5pm tomorrow"] = { date = "2026-10-15", time = "17:00" },
    ["noon"] = { date = "2026-10-14", time = "12:00" },
    ["17:45"] = { date = "2026-10-14", time = "17:45" },
    ["fri"] = { date = "2026-10-16" },
    ["wed"] = { date = "2026-10-14" }, -- today included
    ["friday"] = { date = "2026-10-16" },
    ["next fri"] = { date = "2026-10-23" },
    ["last fri"] = { date = "2026-10-09" },
    ["in 3 days"] = { date = "2026-10-17" },
    ["in a week"] = { date = "2026-10-21" },
    ["2 weeks"] = { date = "2026-10-28" },
    ["3d"] = { date = "2026-10-17" },
    ["+1m"] = { date = "2026-11-14" },
    ["next week"] = { date = "2026-10-19" },
    ["next month"] = { date = "2026-11-01" },
    ["eow"] = { date = "2026-10-16" },
    ["end of month"] = { date = "2026-10-31" },
    ["eom"] = { date = "2026-10-31" },
    ["eoy"] = { date = "2026-12-31" },
    ["eos"] = { date = "2026-10-18" }, -- weeks: the week's last day
    ["mid month"] = { date = "2026-10-15" },
    ["dec 25"] = { date = "2026-12-25" },
    ["25th of december"] = { date = "2026-12-25" },
    ["jan 3"] = { date = "2027-01-03" }, -- past this year: next year's
    ["mar 4 2028"] = { date = "2028-03-04" },
    ["the 15th"] = { date = "2026-10-15" },
    ["the 1st"] = { date = "2026-11-01" },
    ["next-fri"] = { date = "2026-10-23" }, -- dashes for spaces
    ["in-3-days"] = { date = "2026-10-17" },
    ["2026-10-20T09:00"] = { date = "2026-10-20", time = "09:00" },
  }
  for s, want in pairs(cases) do
    eq({ s, parse(s) }, { s, want })
  end
  for _, s in ipairs({ "may", "42", "3/4", "tom", "a week", "the friday deploy", "13pm", "" }) do
    eq({ s, parse(s) }, { s, vim.NIL })
  end
end

T["repeats: the rule, its first day and the next"] = function()
  local function r(s)
    return child.lua_get(([[(function()
      local w = require('logpose.util.when')
      local rule = w.parse_repeat(%q)
      if not rule then return false end
      local first = w.first(rule, '2026-10-14')
      return { w.describe(rule), first, w.next(rule, first, first) }
    end)()]]):format(s))
  end
  eq(r("every monday"), { "every Mon", "2026-10-19", "2026-10-26" })
  eq(r("every mon and wed"), { "every Mon, Wed", "2026-10-14", "2026-10-19" })
  eq(r("every other friday"), { "every other Fri", "2026-10-16", "2026-10-30" })
  eq(r("every 2 weeks"), { "every 2 weeks", "2026-10-14", "2026-10-28" })
  eq(r("every weekday at 9am"), { "every weekday at 09:00", "2026-10-14", "2026-10-15" })
  eq(r("every 15th"), { "every 15th", "2026-10-15", "2026-11-15" })
  eq(r("every 31st"), { "every 31st", "2026-10-31", "2026-11-30" })
  eq(r("every last day"), { "every last day", "2026-10-31", "2026-11-30" })
  eq(r("daily"), { "every day", "2026-10-14", "2026-10-15" })
  eq(r("every month"), { "every month", "2026-10-14", "2026-11-14" })
  eq(r("every year"), { "every year", "2026-10-14", "2027-10-14" })
  eq(r("every"), false)
  eq(r("every blue moon"), false)
  -- a repeat that fell behind skips the dates already past
  eq(
    child.lua_get(
      "require('logpose.util.when').next(require('logpose.util.when').parse_repeat('every day'), "
        .. "'2026-10-01', '2026-10-14')"
    ),
    "2026-10-15"
  )
end

T["extract takes a date or a repeat off the end of a task's text"] = function()
  local function x(s)
    return child.lua_get(("{ require('logpose.util.when').extract(%q, '2026-10-14') }"):format(s))
  end
  eq(x("Pay rent tomorrow 5pm"), {
    "Pay rent",
    { scheduled = "2026-10-15", scheduled_time = "17:00", taken = { "tomorrow 5pm" } },
  })
  eq(x("Ship it by fri"), { "Ship it", { due = "2026-10-16", taken = { "by fri" } } })
  eq(x("Call Ana on next fri"), { "Call Ana", { scheduled = "2026-10-23", taken = { "on next fri" } } })
  eq(x("Standup every weekday 9am"), {
    "Standup",
    {
      ["repeat"] = "every weekday 9am",
      scheduled = "2026-10-14",
      scheduled_time = "09:00",
      taken = { "every weekday 9am" },
    },
  })
  eq(x("Pay rent by the 5th every month"), {
    "Pay rent",
    {
      due = "2026-11-05",
      ["repeat"] = "every month",
      scheduled = "2026-10-14",
      taken = { "by the 5th", "every month" },
    },
  })
  -- only the end is read; a date alone isn't a title
  eq(x("Review the friday deploy"), { "Review the friday deploy", { taken = {} } })
  eq(x("tomorrow"), { "tomorrow", { taken = {} } })
  eq(x("Fix PR 42"), { "Fix PR 42", { taken = {} } })
end

T["range: spans for filters"] = function()
  local function rg(s)
    return child.lua_get(("{ require('logpose.util.when').range(%q, '2026-10-14') }"):format(s))
  end
  eq(rg("next 7 days"), { "2026-10-14", "2026-10-21" })
  eq(rg("last-30-days"), { "2026-09-14", "2026-10-14" })
  eq(rg("this week"), { "2026-10-12", "2026-10-18" })
  eq(rg("next week"), { "2026-10-19", "2026-10-25" })
  eq(rg("last month"), { "2026-09-01", "2026-09-30" })
  eq(rg("fri"), { "2026-10-16", "2026-10-16" })
  eq(rg("nope"), {})
end

T["tasks"] = MiniTest.new_set()

local function last_msg()
  local n = child.notifications()
  return n[#n].msg
end

T["tasks"]["capture reads a date, a time and a repeat at the end"] = function()
  child.cmd("Logpose capture Pay rent tomorrow 5pm")
  H.contains(H.read(root .. "/tasks/pay-rent.md"), "scheduled: 2026-10-15T17:00")
  H.contains(last_msg(), "scheduled Thu 15 Oct 17:00")
  child.cmd("Logpose capture Ship it by fri")
  H.contains(H.read(root .. "/tasks/ship-it.md"), "due: 2026-10-16\n")
  child.cmd("Logpose capture Standup every weekday 9am")
  local standup = H.read(root .. "/tasks/standup.md")
  H.contains(standup, "scheduled: 2026-10-14T09:00\nrepeat: every weekday 9am\n")
  H.contains(last_msg(), "repeats every weekday at 09:00")
  child.cmd("Logpose capture Plan due:next-fri-5pm")
  H.contains(H.read(root .. "/tasks/plan.md"), "due: 2026-10-23T17:00")
  child.cmd("Logpose capture Review the friday deploy")
  H.contains(H.read(root .. "/tasks/review-the-friday-deploy.md"), "scheduled:\n")
end

T["tasks"]["done on a repeating task makes the next one"] = function()
  child.cmd("Logpose capture Standup every weekday 9am by fri")
  local path = root .. "/tasks/standup.md"
  child.cmd("edit " .. path)
  child.cmd("Logpose done")
  H.contains(H.read(path), "status: done")
  local nxt = H.read(root .. "/tasks/standup-2.md")
  H.contains(nxt, 'title: "Standup"')
  H.contains(nxt, "status: backlog")
  H.contains(nxt, "repeat: every weekday 9am")
  H.contains(nxt, "scheduled: 2026-10-15T09:00") -- the next weekday
  H.contains(nxt, "due: 2026-10-17") -- moved as far
  H.contains(nxt, "[[tasks/standup|the one before]]")
  H.contains(table.concat(vim.tbl_map(function(n)
    return n.msg
  end, child.notifications()), "\n"), "repeats every weekday at 09:00: next Thu 15 Oct")
  -- back out of Done and done again: no second copy
  child.cmd("Logpose done")
  eq(H.read(root .. "/tasks/standup-3.md"), nil)
end

T["tasks"]["the form reads dates in words, with a time, and checks the repeat"] = function()
  local r = child.lua_get([[(function(root)
    local f = require('logpose.edit.fields')
    local ctx = f.context(root)
    local due = { f.check('task', 'due', 'tomorrow 5pm', ctx) }
    local sched = { f.check('task', 'scheduled', 'next fri', ctx) }
    local rep = { f.check('task', 'repeat', 'every monday', ctx) }
    local bad = { f.check('task', 'repeat', 'every blue moon', ctx) }
    return { due, sched, rep, bad }
  end)(...)]], { root })
  eq(r[1][1], "2026-10-15T17:00")
  H.contains(r[1][3], "Thu 15 Oct 17:00")
  eq(r[2][1], "2026-10-23")
  eq(r[3][1], "every monday")
  H.contains(r[3][3], "next Mon 19 Oct")
  H.contains(r[4][2], "not a repeat")
end

T["tasks"]["filters: overdue, recurring, and dates in words"] = function()
  local function task(name, extra)
    H.write(root .. "/tasks/" .. name .. ".md", ('---\ntitle: "%s"\nstatus: todo\n%s---\n'):format(name, extra))
  end
  task("late", "due: 2026-10-10\n")
  task("soon", "due: 2026-10-16T17:00\n")
  task("later", "due: 2026-11-30\n")
  task("weekly", "scheduled: 2026-10-19\nrepeat: every monday\n")
  task("someday", "")
  local function titles(filter)
    local out = child.lua_get(([[vim.tbl_map(function(it) return it.title end,
      require('logpose.query').filter(
        vim.tbl_filter(function(it) return it.kind == 'task' end, require('logpose.index').build(...)),
        require('logpose.query').parse(require('logpose.query').split(%q))))]]):format(filter), { root })
    table.sort(out)
    return out
  end
  eq(titles("overdue"), { "late" })
  eq(titles("recurring"), { "weekly" })
  eq(titles('due:"next 7 days"'), { "soon" })
  eq(titles("due:next-7-days"), { "soon" })
  eq(titles("scheduled:next-week"), { "weekly" })
  eq(titles("due<eom"), { "late", "soon" })
  eq(titles("no-date"), { "someday" })
end

T["tasks"]["cards show the time, and a repeat"] = function()
  local cards = "require('logpose.board.cards')"
  eq(
    child.lua_get(cards .. ".due_text({ due = '2026-10-15', due_time = '17:00', status = 'todo' }, '2026-10-14')"),
    "due tomorrow 17:00"
  )
  eq(
    child.lua_get(
      cards .. [[.scheduled_text({ scheduled = '2026-10-19', scheduled_time = '09:00', ['repeat'] = 'every monday' },
        '2026-10-14')]]
    ),
    "scheduled in 5 days 09:00 ↻"
  )
end

return T
