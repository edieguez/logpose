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
      H.freeze(child, 2026, 10, 14)
    end,
    post_once = child.stop,
  },
})

local function p(rel)
  return root .. "/" .. rel
end

local function last_msg()
  local n = child.notifications()
  return n[#n].msg
end

T["undo and redo a rename-tag, as a stack"] = function()
  H.write(p("notes/a.md"), "# A\nabout #perf\n")
  H.write(p("notes/b.md"), "# B\n#perf and #ci\n")
  child.cmd("Logpose rename-tag! perf performance")
  H.contains(last_msg(), ":Logpose undo reverts it")
  child.cmd("Logpose rename-tag! ci build")
  H.contains(H.read(p("notes/b.md")), "#performance and #build")
  -- the last one first
  child.cmd("Logpose undo!")
  eq(H.read(p("notes/b.md")), "# B\n#performance and #ci\n")
  H.contains(last_msg(), "undid Rename #ci → #build")
  child.cmd("Logpose undo!")
  eq(H.read(p("notes/a.md")), "# A\nabout #perf\n")
  eq(H.read(p("notes/b.md")), "# B\n#perf and #ci\n")
  child.cmd("Logpose undo!")
  H.contains(last_msg(), "nothing to undo")
  -- redo, in order
  child.cmd("Logpose redo!")
  H.contains(H.read(p("notes/a.md")), "#performance")
  H.contains(H.read(p("notes/b.md")), "#performance and #ci")
  child.cmd("Logpose redo!")
  H.contains(H.read(p("notes/b.md")), "#performance and #build")
  child.cmd("Logpose redo!")
  H.contains(last_msg(), "nothing to redo")
end

T["a new change clears what could be redone"] = function()
  H.write(p("notes/a.md"), "# A\n#perf #ci\n")
  child.cmd("Logpose rename-tag! perf performance")
  child.cmd("Logpose undo!")
  child.cmd("Logpose rename-tag! ci build")
  child.cmd("Logpose redo!")
  H.contains(last_msg(), "nothing to redo")
end

T["a file edited since is left alone and named; the rest is undone"] = function()
  H.write(p("notes/a.md"), "# A\n#perf\n")
  H.write(p("notes/b.md"), "# B\n#perf\n")
  child.cmd("Logpose rename-tag! perf performance")
  H.write(p("notes/b.md"), "# B\nmy own edit\n")
  child.cmd("Logpose undo!")
  eq(H.read(p("notes/a.md")), "# A\n#perf\n")
  eq(H.read(p("notes/b.md")), "# B\nmy own edit\n")
  H.contains(last_msg(), "changed since, left as they are: notes/b.md")
end

T["undo puts archived tasks back, with the links to them"] = function()
  H.write(p("tasks/old.md"), '---\ntitle: "old"\nstatus: done\ndone: 2026-10-02\n---\n')
  H.write(p("daily/daily-2026-10-02.md"), "# d\n- [[tasks/old]]\n")
  child.cmd("Logpose archive!")
  eq(H.read(p("tasks/old.md")), nil)
  child.cmd("Logpose undo!")
  H.contains(H.read(p("tasks/old.md")), 'title: "old"')
  eq(H.read(p("tasks/archive/week-2026-09-28/old.md")), nil)
  eq(H.read(p("daily/daily-2026-10-02.md")), "# d\n- [[tasks/old]]\n")
end

T["undo of a note rename moves it back, and its buffer follows"] = function()
  H.write(p("notes/queue.md"), '---\ntitle: "Queue"\n---\n')
  H.write(p("notes/other.md"), "see [[notes/queue]]\n")
  child.cmd("edit " .. p("notes/queue.md"))
  child.cmd("Logpose rename Message queue")
  eq(child.api.nvim_buf_get_name(0), p("notes/message-queue.md"))
  child.cmd("Logpose undo!")
  eq(child.api.nvim_buf_get_name(0), p("notes/queue.md"))
  H.contains(H.read(p("notes/queue.md")), 'title: "Queue"')
  eq(H.read(p("notes/message-queue.md")), nil)
  eq(H.read(p("notes/other.md")), "see [[notes/queue]]\n")
end

T["undo of a project archive restores the page and its folder"] = function()
  H.write(p("projects/acme.md"), '---\ntitle: "Acme"\n---\n')
  H.write(p("projects/acme/spec.md"), "# spec\n")
  child.lua("require('logpose.project').set_archived(..., 'acme', true)", { root })
  eq(H.read(p("projects/acme.md")), nil)
  child.cmd("Logpose undo!")
  eq(H.read(p("projects/acme.md")), '---\ntitle: "Acme"\n---\n')
  eq(H.read(p("projects/acme/spec.md")), "# spec\n")
  H.contains(last_msg(), "undid Archive project acme")
end

T["without ! it shows what it will undo and asks"] = function()
  H.write(p("notes/a.md"), "# A\n#perf\n")
  child.cmd("Logpose rename-tag! perf performance")
  child.lua([[vim.ui.select = function(items, opts, cb)
    _G.prompt = opts.prompt
    _G.preview = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    cb("Cancel")
  end]])
  child.cmd("Logpose undo")
  eq(child.lua_get("_G.prompt"), "Undo Rename #perf → #performance?")
  H.contains(table.concat(child.lua_get("_G.preview"), "\n"), "restore notes/a.md")
  H.contains(H.read(p("notes/a.md")), "#performance") -- cancelled
end

return T
