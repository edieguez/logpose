local H = dofile("tests/helpers.lua")
local eq = H.eq

local child = H.new_child()
local root

local LIMITED = [[{ root = %q, board = { columns = {
  { key = "backlog", label = "Backlog" },
  { key = "todo", label = "TODO" },
  { key = "in-progress", label = "In progress", limit = 1 },
  { key = "follow-up", label = "Follow-up" },
  { key = "done", label = "Done" },
} } }]]

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.setup()
      root = H.journal()
      child.cmd("cd " .. H.tmpdir())
      child.lua(("require('logpose').setup(%s)"):format(LIMITED:format(root)))
      H.freeze(child, 2026, 10, 14)
    end,
    post_once = child.stop,
  },
})

local function p(rel)
  return root .. "/" .. rel
end

--- A journal with one of each problem.
local function problems()
  H.write(p("notes/ok.md"), '---\ntitle: "OK"\n---\nsee [[notes/ok]]\n')
  H.write(p("daily/daily-2026-10-14.md"), "# d\n\nsee [[notes/queu]]\n- [ ] ship\n  → [[tasks/gone]]\n")
  H.write(p("tasks/bad-status.md"), '---\ntitle: "Bad status"\nstatus: doing\n---\n')
  H.write(p("notes/unclosed.md"), '---\ntitle: "Unclosed"\nno end here\n')
  H.write(p("tasks/bad-date.md"), '---\ntitle: "Bad date"\nstatus: todo\ndue: 2026-13-01\n---\n')
  H.write(p("tasks/bad-repeat.md"), '---\ntitle: "Bad repeat"\nstatus: todo\nrepeat: every blue moon\n---\n')
  H.write(p("people/ana-lopez.md"), '---\nname: "Ana López"\naliases: [Ana]\n---\n')
  H.write(p("people/ana-ruiz.md"), '---\nname: "Ana Ruiz"\naliases: [Ana]\n---\n')
  H.write(p("tasks/w1.md"), '---\ntitle: "W1"\nstatus: in-progress\n---\n')
  H.write(p("tasks/w2.md"), '---\ntitle: "W2"\nstatus: in-progress\n---\n')
end

T["findings: one per problem, each with where and what to do"] = function()
  problems()
  local found = child.lua_get(("require('logpose.doctor').findings(%q)"):format(root))
  local by = {}
  for _, f in ipairs(found) do
    by[f.check] = by[f.check] or {}
    table.insert(by[f.check], f)
  end
  local function one(check)
    eq({ check, #(by[check] or {}) }, { check, 1 })
    return by[check][1]
  end
  local f = one("broken links")
  eq({ f.file, f.lnum, f.severity }, { p("daily/daily-2026-10-14.md"), 3, "info" })
  H.contains(f.text, "[[notes/queu]] points nowhere")
  H.contains(f.fix, "gx")
  f = one("orphan task links")
  eq({ f.lnum, f.severity }, { 5, "warn" })
  H.contains(f.text, "[[tasks/gone]]")
  f = one("task files")
  eq({ f.file, f.severity }, { p("tasks/bad-status.md"), "warn" })
  H.contains(f.text, "status: doing isn't a board column")
  f = one("frontmatter")
  eq(f.file, p("notes/unclosed.md"))
  H.contains(f.text, "no closing ---")
  f = one("dates")
  H.contains(f.text, "due: 2026-13-01 isn't a date")
  f = one("repeats")
  H.contains(f.text, "repeat: every blue moon")
  f = one("people")
  H.contains(f.text, "ana")
  H.contains(f.text, "Ana López")
  H.contains(f.text, "Ana Ruiz")
  f = one("WIP limits")
  eq(f.severity, "info")
  H.contains(f.text, "In progress is over its limit (2/1)")
end

T["a clean journal has none"] = function()
  H.write(p("notes/ok.md"), '---\ntitle: "OK"\n---\nsee [[notes/ok]]\n')
  eq(child.lua_get(("require('logpose.doctor').findings(%q)"):format(root)), {})
end

T[":Logpose doctor fills the quickfix list"] = function()
  problems()
  child.cmd("Logpose doctor")
  local qf = child.lua_get([[vim.tbl_map(function(e)
    return { vim.fn.bufname(e.bufnr):match('[^/]+$'), e.lnum, e.type, e.text }
  end, vim.fn.getqflist())]])
  eq(#qf, 8)
  local broken
  for _, e in ipairs(qf) do
    if e[4]:find("notes/queu", 1, true) then
      broken = e
    end
  end
  eq({ broken[1], broken[2], broken[3] }, { "daily-2026-10-14.md", 3, "I" })
  H.contains(broken[4], "→ gx")
  eq(child.lua_get("vim.fn.getqflist({ title = 1 }).title"), "logpose doctor: 8 findings")
  -- nothing to find: says so, and leaves the list alone
  child.lua(("require('logpose').setup({ root = %q })"):format(H.journal()))
  child.cmd("Logpose doctor")
  H.contains(child.notifications()[#child.notifications()].msg, "no problems found")
end

T[":checkhealth logpose lists them"] = function()
  problems()
  child.cmd("checkhealth logpose")
  local text = table.concat(child.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  H.contains(text, "logpose: journal problems")
  H.contains(text, "status: doing isn't a board column")
  H.contains(text, ":Logpose doctor")
end

return T
