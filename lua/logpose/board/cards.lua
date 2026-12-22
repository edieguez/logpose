--- How a card looks: highlight groups, glyph sets, project colours, and one card as box lines
--- (or one compact line).
local config = require("logpose.config")
local date = require("logpose.util.date")
local text = require("logpose.board.text")

local M = {}

--- Highlight group per project with a `color:` in its project page (set on refresh).
---@type table<string, string>
M.project_hl = {}

--- `a` mixed with `b` (0xRRGGBB colours): `amount` of `a`, the rest `b`.
---@param a integer
---@param b integer
---@param amount number
---@return integer
function M.mix(a, b, amount)
  local out = 0
  for _, shift in ipairs({ 65536, 256, 1 }) do
    local x, y = math.floor(a / shift) % 256, math.floor(b / shift) % 256
    out = out + math.floor(x * amount + y * (1 - amount) + 0.5) * shift
  end
  return out
end

--- A project's colour mixed with the background: for card borders, coloured but quieter than
--- the text. Without true colours, the project's colour itself.
---@param name string
---@return string
function M.project_border(name)
  local source = M.project_group(name)
  local group = "LogposeProjectBorder_" .. name:gsub("[^%w]", "_")
  local fg = vim.api.nvim_get_hl(0, { name = source, link = false }).fg
  if not (vim.o.termguicolors and fg) then
    vim.api.nvim_set_hl(0, group, { link = source })
    return group
  end
  local bg = vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg
    or (vim.o.background == "light" and 0xffffff or 0x000000)
  vim.api.nvim_set_hl(0, group, { fg = M.mix(fg, bg, 0.6) })
  return group
end

--- A project's colour: its page's `color:`, else an automatic one from the colour scheme.
---@param name string
---@return string
function M.project_group(name)
  return M.project_hl[name] or require("logpose.project").auto_hl(name) or "LogposeBoardProject"
end

--- Highlight groups, linked to standard groups so colour schemes style them; override any with
--- `vim.api.nvim_set_hl(0, "LogposeBoard…", {...})`.
M.HL = {
  LogposeBoardTitle = "Title",
  LogposeBoardHint = "Comment",
  LogposeBoardFocus = false, -- Normal's text colour, without its background (see below)
  LogposeBoardFocusTitle = { bold = true },
  LogposeBoardProject = "Identifier",
  LogposeBoardTag = false, -- a chip: text on a soft background (see below)
  LogposeBoardDue = "Comment",
  LogposeBoardOverdue = "DiagnosticError",
  LogposeBoardBlocked = "DiagnosticError",
  LogposeBoardEmpty = "Comment",
  LogposeBoardAge = "Comment",
  LogposeBoardStale = "DiagnosticWarn",
  LogposeBoardFaded = "Comment",
  LogposeBoardOverLimit = "DiagnosticError",
  LogposeBoardMore = "Comment",
  LogposeBoardFlash = "IncSearch",
  LogposeBoardMarked = "DiagnosticOk",
  LogposeBoardBorder = "Comment",
  LogposeBoardDoneBorder = "NonText",
  LogposeBoardDone = "Comment",
  LogposeBoardMeta = "Comment",
  LogposeBoardNotes = "Directory",
  LogposeBoardAssignee = "Special",
  LogposeBoardCancelled = false, -- the done colour, struck through (see below)
  LogposeBoardDueSoon = "DiagnosticWarn",
  LogposeBoardFocusBg = "CursorLine",
}
--- Column colours by position (a column's `hl` overrides): grey, blue, yellow, purple, green.
M.COLUMN_HL = { "Comment", "DiagnosticInfo", "DiagnosticWarn", "DiagnosticHint", "DiagnosticOk" }

--- Width of a folded column.
M.COLLAPSED_WIDTH = 5

function M.define_highlights()
  -- The focused card's border: the plain text colour (no column's colour), bold. Normal's
  -- background would hide the focused card's own.
  local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
  vim.api.nvim_set_hl(0, "LogposeBoardFocus", { fg = normal.fg, bold = true, default = true })
  -- Tags are chips: plain text on a background mixed a little toward the text colour, so they
  -- read clearly in any colour scheme without taking a colour of their own.
  if vim.o.termguicolors and normal.fg then
    local bg = normal.bg or (vim.o.background == "light" and 0xffffff or 0x000000)
    vim.api.nvim_set_hl(0, "LogposeBoardTag", { fg = normal.fg, bg = M.mix(normal.fg, bg, 0.22), default = true })
  else
    vim.api.nvim_set_hl(0, "LogposeBoardTag", { link = "Visual", default = true })
  end
  -- a cancelled card's title: as quiet as a done one, struck through
  local done_hl = vim.api.nvim_get_hl(0, { name = "Comment", link = false })
  vim.api.nvim_set_hl(
    0,
    "LogposeBoardCancelled",
    { fg = done_hl.fg, ctermfg = done_hl.ctermfg, strikethrough = true, default = true }
  )
  for name, link in pairs(M.HL) do
    if link then
      local spec = type(link) == "table" and vim.tbl_extend("force", { default = true }, link)
        or { link = link, default = true }
      vim.api.nvim_set_hl(0, name, spec)
    end
  end
  for i, col in ipairs(config.get().board.columns) do
    local link = col.hl or M.COLUMN_HL[(i - 1) % #M.COLUMN_HL + 1]
    vim.api.nvim_set_hl(0, "LogposeBoardColumn" .. i, { link = link, default = true })
  end
end

local UNICODE_BOX = {
  normal = { tl = "╭", tr = "╮", bl = "╰", br = "╯", h = "─", v = "│" },
  focus = { tl = "┏", tr = "┓", bl = "┗", br = "┛", h = "━", v = "┃" },
}

--- Glyph sets (`board.icons`): "unicode" works in any UTF-8 terminal, "nerd" needs a Nerd Font,
--- "ascii" works everywhere.
M.ICONS = {
  unicode = {
    project = "◆",
    notes = "✎",
    due = "◷",
    blocked = "⊘",
    column = "●",
    folded = "▸",
    up = "↑",
    down = "↓",
    focus = "▶",
    card = "•",
    marked = "✓",
    done = "✓",
    cancelled = "✗",
    edge = "┃",
    sep = " · ",
    empty = "· empty ·",
    box = UNICODE_BOX,
  },
  nerd = {
    project = "",
    notes = "",
    due = "",
    blocked = "",
    column = "",
    folded = "",
    up = "",
    down = "",
    focus = "",
    card = "•",
    marked = "✓",
    done = "✓",
    cancelled = "✗",
    edge = "┃",
    sep = " · ",
    empty = "· empty ·",
    box = UNICODE_BOX,
  },
  ascii = {
    project = "+",
    notes = "notes",
    due = "due",
    blocked = "!",
    column = "*",
    folded = ">",
    up = "^",
    down = "v",
    focus = ">",
    card = "-",
    marked = "x",
    done = "v",
    cancelled = "~",
    edge = "|",
    sep = "  ",
    empty = "- empty -",
    box = {
      normal = { tl = "+", tr = "+", bl = "+", br = "+", h = "-", v = "|" },
      focus = { tl = "#", tr = "#", bl = "#", br = "#", h = "=", v = "#" },
    },
  },
}

---@return table
function M.icons()
  return M.ICONS[config.get().board.icons] or M.ICONS.unicode
end

--- Days a card has been in its column (nil in Done).
---@param it logpose.Item
---@param today string
---@return integer?
function M.age(it, today)
  if require("logpose.taskfile").is_closed(it.status) or not it.since or not date.is_iso(it.since) then
    return nil
  end
  return math.max(0, date.diff_days(it.since, today))
end

--- When a task is scheduled, in words, with its time, and `↻` when it repeats.
---@param it logpose.Item
---@param today string
---@return string
function M.scheduled_text(it, today)
  return "scheduled "
    .. date.relative(it.scheduled, today)
    .. (it.scheduled_time and (" " .. it.scheduled_time) or "")
    .. (it["repeat"] and " ↻" or "")
end

--- When a task is due, in words (`date.due`), and its colour: overdue red, due today or
--- tomorrow yellow, later muted. Done tasks: nil.
---@param it logpose.Item
---@param today string
---@return string?, string?
function M.due_text(it, today)
  if not it.due or not date.is_iso(it.due) or require("logpose.taskfile").is_closed(it.status) then
    return nil
  end
  local text, urgency = date.due(it.due, today)
  if it.due_time then
    text = text .. " " .. it.due_time
  end
  local hl = urgency == "overdue" and "LogposeBoardOverdue"
    or urgency == "soon" and "LogposeBoardDueSoon"
    or "LogposeBoardDue"
  return text, hl
end

-- Who you are (`people.me`), worked out once per refresh (`M.refresh_me`): nil until then.
local me

--- Work out who you are again (the board calls it on each refresh).
function M.refresh_me()
  me = require("logpose.people").me() or false
end

--- Who does the task, when it isn't you: `@` and their first name (nil for yours, or nobody's).
---@param it logpose.Item
---@return string?
function M.assignee_text(it)
  if not it.assignee or require("logpose.people").is_mine(it.assignee, me) then
    return nil
  end
  local first = it.assignee:gsub("^@", ""):match("^[^%s]+") or it.assignee
  return "@" .. first
end

--- The card's state, which decides how it looks.
---@param it logpose.Item
---@param today string
---@return { done: boolean, cancelled: boolean, blocked: boolean, stale: boolean, idle?: integer }
function M.state(it, today)
  local taskfile = require("logpose.taskfile")
  -- `done`: closed, so it looks finished (dimmed); `cancelled` says how it closed
  local done = taskfile.is_closed(it.status)
  local cancelled = taskfile.is_cancelled(it.status)
  local age = M.age(it, today)
  local stale = not done and age ~= nil and age >= config.get().board.stale_days
  return {
    done = done,
    cancelled = cancelled,
    blocked = it.blocked ~= nil and not done,
    stale = stale,
    idle = stale and age or nil,
  }
end

--- The details under the title, quietly: project (with its colour mark), when it's due or
--- scheduled (`scheduled:`), how long it has sat untouched (only once that's worth noticing), who does
--- it (when it isn't you), how many notes are linked with it, tags. They're fitted by
--- importance, not cut at the end: dates always, then the assignee, then the notes count, then
--- the project (shortened if need be), then whole tags.
---@param it logpose.Item
---@param today string
---@param show_project boolean
---@param width? integer  cells available (default: no limit)
---@return logpose.Chunk[]
function M.details(it, today, show_project, width)
  local ic = M.icons()
  local st = M.state(it, today)
  local w = vim.fn.strdisplaywidth
  local sep_w = w(ic.sep)
  local room = width or math.huge
  local due, due_hl = M.due_text(it, today)
  local dates = {}
  if due then
    table.insert(dates, { due, due_hl })
  end
  if it.scheduled and date.is_iso(it.scheduled) and not require("logpose.taskfile").is_closed(it.status) then
    table.insert(dates, { M.scheduled_text(it, today), "LogposeBoardDue" })
  end
  if st.idle then
    table.insert(dates, { ("idle %dd"):format(st.idle), "LogposeBoardStale" })
  end
  local used = 0
  for i, d in ipairs(dates) do
    used = used + w(d[1]) + (i > 1 and sep_w or 0)
  end
  -- who does it, when it isn't you
  local who
  local assignee = M.assignee_text(it)
  if assignee then
    local aw = w(assignee) + (used > 0 and sep_w or 0)
    if used + aw <= room then
      who = { assignee, "LogposeBoardAssignee" }
      used = used + aw
    end
  end
  -- how many notes are linked with the task (`n` opens them): small, so it
  -- comes before the project, which is shortened to make room
  local notes
  local n = it.related and #it.related or 0
  if n > 0 then
    local chunk = ("%s %d"):format(ic.notes, n)
    local nw = w(chunk) + (used > 0 and 1 or 0) -- set apart by a space, like a chip
    if used + nw <= room then
      notes = { chunk, "LogposeBoardNotes" }
      used = used + nw
    end
  end
  -- the project, before the dates, in whatever room they leave
  local project
  if show_project and it.project then
    local mark = ic.project .. " "
    local avail = room - used - (used > 0 and sep_w or 0) - w(mark)
    local name = it.project
    if w(name) > avail then
      -- a stub like "th…" says nothing: below a few letters, the colour mark alone
      name = avail >= 6 and text.fit(name, avail):gsub("%s+$", "") or ""
    end
    local mark_hl = M.project_group(it.project)
    if name ~= "" then
      -- the project in its colour: which project a card belongs to is worth colour
      project = { { mark, mark_hl }, { name, mark_hl } }
      used = used + w(mark) + w(name) + (used > 0 and sep_w or 0)
    elseif room - used - (used > 0 and sep_w or 0) >= w(ic.project) then
      project = { { ic.project, mark_hl } }
      used = used + w(ic.project) + (used > 0 and sep_w or 0)
    end
  end
  -- tags last, only whole ones
  local tags = {}
  for _, t in ipairs(it.tags or {}) do
    if t ~= it.project then
      local chip = " #" .. t .. " "
      local tw = w(chip) + ((used > 0) and 1 or 0)
      if used + tw <= room then
        table.insert(tags, { chip, "LogposeBoardTag" })
        used = used + tw
      end
    end
  end
  local out = {}
  local function add(chunks, chip)
    if #out > 0 then
      -- a lone colour mark, or a tag chip, is set apart by a space, not a separator
      local plain = chip or (project and #project == 1 and #out == 1)
      table.insert(out, { plain and " " or ic.sep, "LogposeBoardMeta" })
    end
    vim.list_extend(out, chunks)
  end
  if project then
    add(project)
  end
  for _, d in ipairs(dates) do
    add({ d })
  end
  if who then
    add({ who })
  end
  if notes then
    add({ notes }, true)
  end
  for _, t in ipairs(tags) do
    add({ t }, true)
  end
  return out
end

---@class logpose.CardOpts
---@field col_hl string       the column's highlight group (borders, with `board.border = "column"`)
---@field focused? boolean
---@field compact? boolean    one line, no box
---@field marked? boolean
---@field show_project? boolean  false when the board shows one project, or rows per project

--- One card as box lines of `w` cells. Each line is a list of chunks.
---
--- Colour only where it means something: borders are neutral, the focused card has a heavy
--- border (and a background, from the view), a blocked card a red left edge and reason, a
--- marked card a check on its top border. Done cards are dimmed with a ✓, untouched ones faded.
---@param it logpose.Item
---@param w integer
---@param today string
---@param o logpose.CardOpts
---@return logpose.Chunk[][]
function M.card_lines(it, w, today, o)
  local ic = M.icons()
  if o.compact then
    return { M.compact_line(it, w, today, o) }
  end
  local st = M.state(it, today)
  local box = o.focused and ic.box.focus or ic.box.normal
  local style = config.get().board.border
  local border = o.focused and "LogposeBoardFocus"
    or (o.marked and "LogposeBoardMarked")
    or (style == "column" and (st.blocked and "LogposeBoardBlocked" or o.col_hl))
    or (st.done and "LogposeBoardDoneBorder")
    or (style == "project" and it.project and M.project_border(it.project))
    or "LogposeBoardBorder"
  -- a blocked card's left edge is red whatever else its border shows
  local left = st.blocked and { ic.edge .. " ", "LogposeBoardBlocked" } or { box.v .. " ", border }
  local inner = math.max(w - 4, 1)
  local out = {}
  local function row(chunks)
    local line = { left }
    vim.list_extend(line, text.fit_chunks(chunks, inner))
    table.insert(line, { " " .. box.v, border })
    table.insert(out, line)
  end
  if o.marked and w >= 8 then
    -- a check on the top border: ╭─ ✓ ───╮
    local chip = " " .. ic.marked .. " "
    local rest = math.max(w - 3 - vim.fn.strdisplaywidth(chip), 0)
    table.insert(out, {
      { box.tl .. box.h, border },
      { chip, "LogposeBoardMarked" },
      { string.rep(box.h, rest) .. box.tr, border },
    })
  else
    table.insert(out, { { box.tl .. string.rep(box.h, w - 2) .. box.tr, border } })
  end
  -- a cancelled title is struck through, focused or not (the border shows the focus)
  local title_hl = (st.cancelled and "LogposeBoardCancelled")
    or (o.focused and "LogposeBoardFocusTitle")
    or (st.done and "LogposeBoardDone")
    or ((st.stale and not st.blocked) and "LogposeBoardFaded")
    or nil
  local title = st.cancelled and (ic.cancelled .. " " .. it.text) or st.done and (ic.done .. " " .. it.text) or it.text
  for _, l in ipairs(text.wrap(title, inner, 2)) do
    row({ { l, title_hl } })
  end
  if st.cancelled then
    local why = "cancelled" .. (it.cancelled and it.cancelled ~= "yes" and (": " .. it.cancelled) or "")
    row({ { why, "LogposeBoardDone" } })
  end
  if st.blocked then
    row({ { ic.blocked .. " " .. (it.blocked == "yes" and "blocked" or it.blocked), "LogposeBoardBlocked" } })
  end
  local details = M.details(it, today, o.show_project ~= false, inner)
  if #details > 0 then
    row(details)
  end
  table.insert(out, { { box.bl .. string.rep(box.h, w - 2) .. box.br, border } })
  return out
end

--- A card on one line: a marker (▶ focused, ✓ marked, ⊘ blocked, ✓ done), the title, then
--- who does it (when it isn't you), when it's due and how long it has sat untouched, at the end.
---@param it logpose.Item
---@param w integer
---@param today string
---@param o logpose.CardOpts
---@return logpose.Chunk[]
function M.compact_line(it, w, today, o)
  local ic = M.icons()
  local st = M.state(it, today)
  local marker, marker_hl = ic.card, "LogposeBoardBorder"
  if st.done then
    marker, marker_hl = ic.done, "LogposeBoardDone"
  end
  if st.cancelled then
    marker = ic.cancelled
  end
  if st.blocked then
    marker, marker_hl = ic.blocked, "LogposeBoardBlocked"
  end
  if o.marked then
    marker, marker_hl = ic.marked, "LogposeBoardMarked"
  end
  if o.focused then
    marker, marker_hl = ic.focus, "LogposeBoardFocus"
  end
  local tail = {}
  local assignee = M.assignee_text(it)
  if assignee then
    table.insert(tail, { " " .. assignee, "LogposeBoardAssignee" })
  end
  local due, due_hl = M.due_text(it, today)
  if due then
    table.insert(tail, { " " .. due, due_hl })
  end
  if it.scheduled and date.is_iso(it.scheduled) and not require("logpose.taskfile").is_closed(it.status) then
    table.insert(tail, { " " .. M.scheduled_text(it, today), "LogposeBoardDue" })
  end
  if st.idle then
    table.insert(tail, { (" idle %dd"):format(st.idle), "LogposeBoardStale" })
  end
  local tail_w = 0
  for _, c in ipairs(tail) do
    tail_w = tail_w + vim.fn.strdisplaywidth(c[1])
  end
  local title_w = math.max(w - 2 - tail_w, 1)
  -- a cancelled title is struck through, focused or not (the border shows the focus)
  local title_hl = (st.cancelled and "LogposeBoardCancelled")
    or (o.focused and "LogposeBoardFocusTitle")
    or (st.done and "LogposeBoardDone")
    or ((st.stale and not st.blocked) and "LogposeBoardFaded")
    or nil
  local line = { { marker .. " ", marker_hl }, { text.fit(it.text, title_w), title_hl } }
  vim.list_extend(line, tail)
  return text.fit_chunks(line, w)
end

return M
