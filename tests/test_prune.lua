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
      H.freeze(child, 2026, 10, 14)
    end,
    post_once = child.stop,
  },
})

--- A retro note, with `body` after its frontmatter.
local function retro(body)
  local path = root .. "/meetings/2026-10-14 - retro.md"
  H.write(path, '---\ntype: retro\ndate: 2026-10-14\ntitle: "Retro"\n---\n' .. body)
  return path
end

local function close(path)
  child.cmd("edit " .. vim.fn.fnameescape(path))
  child.cmd("enew")
  child.cmd("bwipeout " .. vim.fn.fnameescape(path))
  child.lua("vim.wait(100, function() return false end)")
end

T["leaving a note drops the template's sections still empty"] = function()
  local path = retro(
    "## Went well\n\n- shipping\n\n## To improve\n\n## Decisions\n\n## My own\n\n## Action items\n\n- [ ] fix CI\n"
  )
  close(path)
  eq(
    H.read(path),
    '---\ntype: retro\ndate: 2026-10-14\ntitle: "Retro"\n---\n## Went well\n\n- shipping\n\n## My own\n\n'
      .. "## Action items\n\n- [ ] fix CI\n"
  )
end

T["a note nothing was written in keeps every section"] = function()
  local body = "## Went well\n\n## To improve\n\n## Decisions\n\n## Action items\n"
  local path = retro(body)
  close(path)
  H.contains(H.read(path), body)
end

T["unsaved changes, daily notes and templates.prune_empty = false are left alone"] = function()
  local path = retro("## Went well\n\n- a\n\n## To improve\n")
  child.cmd("edit " .. vim.fn.fnameescape(path))
  child.api.nvim_buf_set_lines(0, -1, -1, false, { "" })
  child.cmd("set hidden")
  child.cmd("enew")
  child.lua("vim.wait(100, function() return false end)")
  H.contains(H.read(path), "## To improve")
  child.cmd("bwipeout! " .. vim.fn.fnameescape(path))

  local daily = root .. "/daily/daily-2026-10-13.md"
  H.write(daily, "# Tuesday 2026-10-13\n\n## Notes\n\n## Yesterday\n\n- x\n")
  close(daily)
  H.contains(H.read(daily), "## Notes")

  setup("{ templates = { prune_empty = false } }")
  path = retro("## Went well\n\n- a\n\n## To improve\n")
  close(path)
  H.contains(H.read(path), "## To improve")
end

T["a task's empty sections go, its log stays"] = function()
  local path = root .. "/tasks/x.md"
  H.write(path, '---\ntitle: "X"\nstatus: todo\n---\n## Context\n\nwhy\n\n## Done when\n\n## Log\n\n- created\n')
  close(path)
  eq(H.read(path), '---\ntitle: "X"\nstatus: todo\n---\n## Context\n\nwhy\n\n## Log\n\n- created\n')
end

return T
