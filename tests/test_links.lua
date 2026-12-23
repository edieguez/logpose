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
      child.lua(("require('logpose').setup({ root = %q, picker = 'select' })"):format(root))
      H.freeze(child, 2026, 10, 14)
    end,
    post_once = child.stop,
  },
})

local function select_picks(...)
  child.lua(("_G.picks = %s"):format(vim.inspect({ ... })))
  child.lua([[
    _G.offered = {}
    vim.ui.select = function(items, opts, cb)
      local labels = vim.tbl_map(opts.format_item or tostring, items)
      table.insert(_G.offered, { prompt = opts.prompt, labels = labels })
      local want = table.remove(_G.picks, 1)
      for i, label in ipairs(labels) do
        if want and label:find(want, 1, true) then return cb(items[i]) end
      end
      cb(nil)
    end
  ]])
end

T["links_in"] = function()
  local links = child.lua_get([=[vim.tbl_map(function(l) return { l.target, l.style } end,
    require('logpose.index').links_in("see [[projects/acme|Acme]] and [[acme#goals]], [doc](../notes/x.md) "
      .. '[web](https://x.y) [a](<my note.md>) [t](y.md "Title") [p](my%20note.md) [h](#here)'))]=])
  eq(links, {
    { "projects/acme", "wiki" },
    { "acme", "wiki" },
    { "../notes/x.md", "markdown" },
    { "my note.md", "markdown" },
    { "y.md", "markdown" },
    { "my note.md", "markdown" },
  })
end

--- `:Logpose note {title}` for a new note opens the form: save it.
local function new_note(title)
  child.cmd("Logpose note " .. title)
  eq(child.bo.filetype, "logpose-edit")
  child.cmd("stopinsert")
  child.type_keys("<C-s>")
end

T[":Logpose note creates a topic note"] = function()
  new_note("Queue design")
  local path = root .. "/notes/queue-design.md"
  eq(child.api.nvim_buf_get_name(0), path)
  -- the title lives in the frontmatter only (an H1 too would break MD025)
  eq(
    H.read(path),
    '---\ntitle: "Queue design"\ntags: []\ncreated: 2026-10-14T10:30\nmodified: 2026-10-14T10:30\n---\n\n'
  )
  eq(child.api.nvim_win_get_cursor(0), { 7, 0 })
  child.cmd("Logpose project acme")
  new_note("Retry policy")
  H.contains(H.read(root .. "/notes/retry-policy.md"), "project: acme\n")
  H.write(path, "# mine\n")
  child.cmd("Logpose note Queue design")
  eq(H.read(path), "# mine\n")
end

T[":Logpose note: titles with the same slug get their own files"] = function()
  new_note("C++ tips")
  new_note("C# tips")
  eq(child.api.nvim_buf_get_name(0), root .. "/notes/c-tips-2.md")
  H.contains(H.read(root .. "/notes/c-tips.md"), 'title: "C++ tips"')
  H.contains(H.read(root .. "/notes/c-tips-2.md"), 'title: "C# tips"')
  child.cmd("Logpose note C# tips")
  eq(child.api.nvim_buf_get_name(0), root .. "/notes/c-tips-2.md")
  new_note("会议记录")
  H.contains(H.read(root .. "/notes/note.md"), 'title: "会议记录"')
end

T[":Logpose note without a title opens the new-note form"] = function()
  child.cmd("Logpose note")
  eq(child.bo.filetype, "logpose-edit")
end

T[":Logpose project-page"] = function()
  -- a new page: the form, with the name filled in; saving creates it
  child.cmd("Logpose project-page Acme API")
  eq(child.bo.filetype, "logpose-edit")
  eq(child.api.nvim_buf_get_lines(0, 0, 1, false), { "Acme API" })
  local path = root .. "/projects/acme-api.md"
  eq(vim.fn.filereadable(path), 0) -- nothing until saved
  child.cmd("stopinsert")
  child.type_keys("<C-s>")
  eq(child.api.nvim_buf_get_name(0), path)
  H.contains(
    H.read(path),
    '---\ntitle: "Acme API"\ntype: project\nproject: acme-api\ntags: []\ncreated: 2026-10-14T10:30\nmodified: 2026-10-14T10:30\n---\n## Overview\n\n## Goals\n\n## Links\n'
  )
  -- an existing page opens right away
  child.cmd("enew")
  child.cmd("Logpose project-page acme-api")
  eq(child.api.nvim_buf_get_name(0), path)
  -- without a name: the active project's
  child.cmd("Logpose project thesis")
  child.cmd("Logpose project-page")
  eq(child.bo.filetype, "logpose-edit")
  eq(child.api.nvim_buf_get_lines(0, 0, 1, false), { "thesis" })
end

T["the new-project-page form writes the description, stakeholders and repo folders"] = function()
  child.cmd("Logpose project-page Acme")
  child.api.nvim_buf_set_lines(0, 1, 4, false, { "Payments API", "Ana, Bob", "~/work/acme" })
  child.cmd("stopinsert")
  child.type_keys("<C-s>")
  H.contains(
    H.read(root .. "/projects/acme.md"),
    'title: "Acme"\ntype: project\nproject: acme\ndescription: Payments API\n'
      .. "stakeholders: [Ana, Bob]\npaths: [~/work/acme]\ntags: []"
  )
end

T["gx on a wiki link to a missing note opens the form that creates it"] = function()
  local daily = root .. "/daily/daily-2026-10-14.md"
  H.write(daily, "# day\n[[queue-design|Queue design]] [[projects/acme]] [[people/bob-smith]] [[ideas/x]]\n")
  local function gx(col)
    child.cmd("stopinsert") -- a form starts in insert mode
    child.cmd("edit! " .. vim.fn.fnameescape(daily))
    child.bo.filetype = "markdown"
    child.api.nvim_win_set_cursor(0, { 2, col })
    child.type_keys("gx")
    return child.bo.filetype, child.api.nvim_buf_get_lines(0, 0, 1, false)[1]
  end
  eq({ gx(3) }, { "logpose-edit", "Queue design" })
  child.cmd("stopinsert")
  child.type_keys("<C-s>") -- the note it makes is the one the link points to
  eq(child.api.nvim_buf_get_name(0), root .. "/notes/queue-design.md")
  eq({ gx(36) }, { "logpose-edit", "acme" })
  child.cmd("close")
  eq({ gx(56) }, { "logpose-edit", "Bob Smith" })
  child.cmd("close")
  -- a folder logpose doesn't make notes in: only the warning
  eq({ gx(78) }, { "markdown", "# day" })
  H.contains(child.notifications()[#child.notifications()].msg, "no note at [[ideas/x]]")
end

T["backlinks and outgoing links"] = function()
  H.write(root .. "/projects/acme.md", '---\ntitle: "Acme"\ntype: project\n---\n# Acme\nSee [[notes/missing]]\n')
  H.write(root .. "/daily/daily-2026-10-14.md", "# day\n- talked about [[projects/acme|Acme]]\n")
  H.write(root .. "/meetings/2026-10-13 - retro.md", "# Retro\nSee [the project](../projects/acme.md)\n")
  H.write(root .. "/INBOX.md", "# INBOX\n- [ ] update [[acme]] page\n")
  child.cmd("edit " .. root .. "/projects/acme.md")
  select_picks("Retro")
  child.cmd("Logpose backlinks")
  local labels = child.lua_get("_G.offered")[1].labels
  table.sort(labels)
  eq(labels, {
    "INBOX: - [ ] update [[acme]] page",
    "Retro: See [the project](../projects/acme.md)",
    "day: - talked about [[projects/acme|Acme]]",
  })
  eq(vim.fs.basename(child.api.nvim_buf_get_name(0)), "2026-10-13 - retro.md")
  eq(child.api.nvim_win_get_cursor(0)[1], 2)

  child.cmd("edit " .. root .. "/projects/acme.md")
  select_picks()
  child.cmd("Logpose links")
  eq(child.lua_get("_G.offered")[1].labels, { "notes/missing  (missing)" })
end

T["no backlinks says so"] = function()
  H.write(root .. "/notes/alone.md", "# alone\n")
  child.cmd("edit " .. root .. "/notes/alone.md")
  child.cmd("Logpose backlinks")
  H.contains(child.notifications()[1].msg, "no backlinks")
end

T["[[ completion items replace the typed prefix with a link"] = function()
  H.write(root .. "/notes/queue-design.md", '---\ntitle: "Queue design"\n---\n# Queue design\n')
  H.write(root .. "/projects/acme.md", '---\ntitle: "Acme"\n---\n# Acme\n')
  local source = root .. "/daily/daily-2026-10-14.md"
  local items = child.lua_get(("require('logpose.links').complete_items('see [[qu', 9, 3, %q)"):format(source))
  eq(#items, 2)
  local q = vim.tbl_filter(function(i)
    return i.label == "Queue design"
  end, items)[1]
  eq(q.textEdit, {
    newText = "[[notes/queue-design|Queue design]]",
    range = { start = { line = 3, character = 4 }, ["end"] = { line = 3, character = 9 } },
  })
  eq(child.lua_get("require('logpose.links').complete_items('no link here', 12, 0, '')"), {})
  child.lua(("require('logpose').setup({ root = %q, link_style = 'markdown' })"):format(root))
  items = child.lua_get(("require('logpose.links').complete_items('[[', 2, 0, %q)"):format(source))
  local md = vim.tbl_filter(function(i)
    return i.label == "Acme"
  end, items)[1]
  eq(md.textEdit.newText, "[Acme](../projects/acme.md)")
end

T["nvim-cmp and blink.cmp sources"] = function()
  H.write(root .. "/notes/x.md", "# X\n")
  child.lua([[package.loaded["cmp"] = { register_source = function(name, src) _G.registered = { name, src } end }]])
  child.lua(("require('logpose').setup({ root = %q })"):format(root))
  eq(child.lua_get("_G.registered[1]"), "logpose")
  child.cmd("edit " .. root .. "/daily/daily-2026-10-14.md")
  child.bo.filetype = "markdown"
  eq(child.lua_get("_G.registered[2]:is_available()"), true)
  child.lua(
    [[_G.registered[2]:complete({ context = { cursor = { row = 1, col = 3 }, cursor_line = "[[", bufnr = 0 } }, function(r) _G.cmp_result = r end)]]
  )
  eq(child.lua_get("_G.cmp_result.items[1].label"), "X")
  child.lua([[
    local blink = require("logpose.completion.blink").new()
    _G.blink_enabled = blink:enabled()
    blink:get_completions({ cursor = { 1, 2 }, line = "[[", bufnr = 0 }, function(r) _G.blink_result = r end)
  ]])
  eq(child.lua_get("_G.blink_enabled"), true)
  eq(child.lua_get("_G.blink_result.items[1].label"), "X")
end

T["find topics lists notes and project pages"] = function()
  H.write(root .. "/notes/x.md", '---\ntitle: "X"\n---\n# X\n')
  H.write(root .. "/projects/acme.md", '---\ntitle: "Acme"\n---\n# Acme\n')
  H.write(root .. "/daily/daily-2026-10-14.md", "# day\n")
  select_picks()
  child.cmd("Logpose find topics")
  local labels = child.lua_get("_G.offered")[1].labels
  table.sort(labels)
  eq(labels, { "----------  project  Acme", "----------  topic  X" })
end

return T
