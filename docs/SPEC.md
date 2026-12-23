# Spec & plan: `logpose.nvim` — a journal plugin for Scrum/Kanban work in Neovim

> **Handoff note.** This is the implementation spec for `logpose.nvim`. Naming is settled:
> repo `logpose.nvim`, Lua module `logpose` (`require("logpose").setup{}`), user command
> `:Logpose`, `<Plug>(logpose-…)` mappings, `:checkhealth logpose`. It supersedes the earlier
> `journal.nvim` and `cadence.nvim` drafts.
> Work is split into **features in priority order**. Implement and test one feature at a time;
> each feature lists its scope, design, acceptance criteria, and tests. Do not start a feature
> before its dependencies pass their tests.
>
> Settled decisions: **pure Lua**, **Neovim ≥ 0.10**. This spec is the source of truth for
> behaviour; the scripts that inspired it are not part of the project.

---

## 1. Context

The plugin started from three personal helper scripts for a markdown journal: create a daily
note, create a meeting note, and archive past weeks of `INBOX.md`/`DONE.md` into weekly files.
Those scripts are not shared; their behaviour is captured in F1 and F2 below.

The owner is a software developer working in Scrum/Kanban with a daily standup and many other
meetings (planning, refinement, review, retro, 1:1s, ad-hoc), across several projects. The plugin
turns those actions into editor commands and adds the meeting- and sprint-oriented workflow
around them: typed meeting notes, projects, action-item tracking, standup prep, Kanban
capture/done, sprint-aware archives and reports.

## 2. Feature roadmap

| #  | Feature                          | Priority  | Depends on | Replaces / adds                     |
|----|----------------------------------|-----------|------------|-------------------------------------|
| F0 | Foundation                       | Core      | —          | scaffold, config, root, tests, CI   |
| F1 | Daily & meeting notes            | Core      | F0         | new                                 |
| F1.5 | Onboarding (`init`, first run) | Core      | F1         | new                                 |
| F1.6 | Projects                       | Core      | F1.5       | new                                 |
| F2 | Archive                          | Core      | F0         | new                                 |
| F2.1 | Sprint archiving               | Core      | F2         | new (moved up from F7)              |
| F3 | Kanban flow (capture / done)     | High      | F0         | new                                 |
| F4 | Search: index, tags, projects, pickers | High | F1.6, F3 | new                            |
| F5 | Action items & meeting series    | High      | F4         | new                                 |
| O1 | Sections & relative dates      | High      | F4         | new                                 |
| O2 | Inbox triage                   | High      | F3, O1     | new                                 |
| O3 | People                         | High      | F4, F5     | new                                 |
| O4 | Topic notes & backlinks        | Medium    | F4         | new                                 |
| O5 | Saved views                    | Medium    | F4         | new                                 |
| O6 | Maintenance: rename, index cache | Low     | F4         | new                                 |
| F6 | Standup prep                     | Medium    | F1         | new                                 |
| F7 | Reports                          | Medium    | F2.1, F5   | new                                 |
| F8 | Ticket references                | Low       | F0, F4*    | new                                 |

\* soft dependency: works with the `vim.ui.select` fallback, better with F4.

**Milestones**
- **M1 (F0–F2.1): Core journal.** Onboarding, projects, daily and meeting notes, and weekly or
  sprint archiving.
- **M2 (F3–F5): Daily driver.** Capture, complete, find, and follow up on meeting action items.
- **M2.5 (O1–O6): Organize & retrieve.** Capturing is half the job; this milestone covers the
  other half: processing the INBOX, section- and person-aware retrieval, evergreen notes and
  links, saved views, and keeping tags/projects tidy.
- **M3 (F6–F8): Scrum layer.** Standup prefill, period reports with a review section, ticket links.
  (F6 shipped before M2.5; F7 and F8 followed it.) Done as of 1.0.0.
- **Last: T1 local usage telemetry**, once there are features to measure. Done in 1.1.0.
- **B1 Kanban board & task files**, from the first week of real use (1.3.0).

**Releases.** Annotated tags in `MAJOR.MINOR.PATCH` form (no `v` prefix): each completed feature
bumps the minor version, and fixes bump the patch. Versions stayed 0.x until M3 was done: 1.0.0 is
F8, the feature that completed it. Every release is listed in §7.

---

## 3. Conventions used across features

**Command surface.** One user command with subcommands and completion:
`:Logpose <subcommand> [args]`. Every subcommand also gets a `<Plug>(logpose-…)` mapping.
No keymaps are set by default; suggested ones go in the README.

**Dates.** ISO `YYYY-MM-DD` strings everywhere; compare them lexicographically. All date
arithmetic goes through `util/date.lua`, anchored at **12:00 local time** to avoid DST bugs.

**Tasks, notes and to-dos** (1.21.0; the words every command, screen, search and doc uses).
- A **task** is a task file in `tasks/` (B1): frontmatter with `status`, `project`,
  `assignee`, `stakeholders`, `tags`, `due`, `blocked`…, shown on the board. Done tasks of past periods move to
  `tasks/archive/<period>/`.
- A **note** is what you write: daily notes, meeting notes, topic notes, project pages.
- A **to-do** is a checkbox `- [ ] text` / `- [x] text` inside a note (or a task file's
  checklist). Optional inline metadata, parsed from F5 on: `@owner`, `due:YYYY-MM-DD`. Meeting
  to-dos are action items. `:Logpose promote` turns a to-do into a task.
- In the index (`index.lua`) these are item kinds `note`, `task`, `todo` (plus `line`, tagged or
  retrievable lines); `file_type` says where the file sits (daily, meeting, topic, project,
  task, other) and `index.is_file(it)` is true for notes and tasks.

**Journal files** (default layout, relative to the journal root; every path is configurable via
`dirs`, so an existing journal keeps its own layout in config).
- Daily notes: `daily/daily-YYYY-MM-DD.md`.
- Meeting notes: `meetings/<project>/YYYY-MM-DD - <slug>.md`.
- Topic notes: `notes/<slug>.md`; project pages: `projects/<project>.md`.
- Tasks: `tasks/<slug>.md`, archived ones in `tasks/archive/<period>/`.

**Links.** `config.link_style = "wiki"` (default, `[[meetings/2026-10-14 - retro|Retro]]`) or
`"markdown"` (`[Retro](<../meetings/2026-10-14 - retro.md>)` — angle brackets because of spaces).
All link generation goes through `link.lua`.

**Writes.** Every file write goes through `util/fs.lua`: write to a temp file in the same
directory, then `vim.uv.fs_rename`. Before writing a file that is open in a buffer, check
`vim.bo[buf].modified`; if modified, abort with an error naming the file. After writing, reload
clean open buffers (`:checktime` on that buffer).

---

## 4. Plugin layout

```
plugin/logpose.lua          -- registers :Logpose (works without setup(); config resolved lazily)
lua/logpose/
  init.lua                  -- setup(opts)
  config.lua                -- defaults, merge, validation, root resolution
  commands.lua              -- subcommand dispatcher + completion
  health.lua                -- :checkhealth logpose
  template.lua              -- template lookup + variable rendering + {cursor}
  link.lua                  -- wiki/markdown link generation
  markdown.lua              -- section parse/render helpers (shared by archive, tasks, standup)
  util/date.lua             -- today, now, parse_iso, add_days, monday_of, workday math
  util/text.lua             -- slugify (with transliteration), trim
  util/fs.lua               -- join, mkdir_p, read_lines, atomic write, buffer safety
  notes/daily.lua           -- F1
  notes/meeting.lua         -- F1 (+ F5 series hooks)
  archive.lua               -- F2
  tasks.lua                 -- F3
  index.lua                 -- F4 journal index (notes, tasks, tagged lines)
  query.lua                 -- F4 filter language (project:, #tag, type:, open/done …)
  search.lua                -- F4 :Logpose find / grep
  picker/init.lua           -- F4 adapter (pick items, grep)
  picker/{snacks,fzf_lua,telescope,select}.lua
  actions.lua               -- F5
  standup.lua               -- F6
  period.lua                -- F2.1 (week/sprint periods)
  report.lua                -- F7
  tickets.lua               -- F8
templates/                  -- default templates shipped with the plugin
  daily.md  meeting.md  planning.md  refinement.md  review.md  retro.md  1on1.md
doc/logpose.txt
examples/                   -- sample configs: logpose.lua (every option), logpose.local.lua (per computer)
tests/                      -- mini.test specs + fixtures
.github/workflows/ci.yml
Makefile                    -- `make test`, `make lint`
```

---

## F0 — Foundation (Core)

**Goal.** A loadable, configurable, testable skeleton. No user-facing note features yet.

**Scope**
1. Repo scaffold per §4, README stub, `doc/logpose.txt` stub, MIT license (owner's call).
2. `config.lua` defaults:
   ```lua
   {
     root = nil,                 -- absolute path; overrides the root saved by :Logpose init
     root_markers = { ".logpose" },  -- generic defaults since F1.5 (were C1's journal/… layout)
     dirs = {
       daily = "daily",                   meetings = "meetings",
       inbox = "INBOX.md",                done = "DONE.md",
       journal_entries = "journal-entries",
       done_entries = "done-entries",
       templates = "templates",           -- user overrides; falls back to plugin templates/
       reports = "reports",
     },
     affixes = { daily = "daily-", week = "week-", done_week = "done-week-" },
     link_style = "wiki",
     workdays = { 1, 2, 3, 4, 5 },        -- ISO weekday numbers, Mon=1
     picker = "auto",                     -- added in F0 so health can report it; used by F4
   }
   ```
   Feature-specific keys are added by their features. Unknown keys → warning, not error.
   Invalid values → error. Lists (`workdays`, `root_markers`) are replaced, not merged.
3. **Root resolution** (in order): configured `root` (expand `~`) → `vim.fs.root(current buffer,
   root_markers)` → `vim.fs.root(cwd, root_markers)` → the root saved by `:Logpose init` (F1.5)
   → error "logpose: journal root not found; run :Logpose init or set `root` in setup()". A bare `journal/` directory is **not** a marker (too many false
   positives). The configured path comes first because the owner is usually editing a *work*
   repo when a meeting starts.
4. `util/date.lua`: `today()`, `now_hhmm()`, `parse_iso(s)`, `add_days(iso, n)`,
   `weekday(iso)` (ISO, Mon=1), `monday_of(iso)`, `is_workday(iso)`,
   `prev_workday(iso)`, `next_workday(iso)`.
5. `util/text.lua`: `trim`, `slugify` — transliterate Latin accents first (á→a, é→e, í→i, ó→o,
   ú→u, ü→u, ñ→n, plus uppercase), then lowercase, `[^a-z0-9]+` → `-`, strip leading/trailing `-`.
   Empty result → caller supplies a fallback.
6. `util/fs.lua`: atomic write and buffer-safety rules from §3.
7. `commands.lua`: dispatcher with subcommand completion; unknown subcommand → error listing
   valid ones.
8. `health.lua`: reports Neovim version, resolved root (and how it was resolved), whether each
   configured dir exists, which picker backend is detected.
9. Test harness: **mini.test** run headless (`make test`), with a temp-dir journal fixture helper.
   CI matrix: Neovim 0.10.4 (minimum supported), stable and nightly, on Ubuntu. Tests run with
   `TZ=America/New_York` so date math crosses real DST changes.

**Acceptance criteria**
- `:checkhealth logpose` runs and reports the root, from both inside and outside the journal repo.
- `:Logpose <Tab>` completes subcommands (empty list for now is fine).
- `make test` passes locally and in CI.

**Tests**
- `monday_of`: every weekday of a week maps to that Monday; Sunday maps to the previous Monday;
  year boundary (2026-01-01 → 2025-12-29); a DST-change week.
- `prev_workday`/`next_workday` across a weekend.
- `slugify`: `"Reunión de planeación"` → `"reunion-de-planeacion"`; `"  Sprint 42 — Retro!! "` →
  `"sprint-42-retro"`; `"¿?"` → `""`.
- Root resolution order, using temp dirs with and without markers.
- Atomic write: content correct, no temp file left behind; aborts on a modified buffer.

---

## F1 — Daily & meeting notes (Core)

**Goal.** Create-or-open daily and meeting notes, cursor ready, from any buffer. Replaces the
two note scripts.

### F1.1 Templates (`template.lua`)
- Lookup order: `<root>/<dirs.templates>/<name>.md` → plugin `templates/<name>.md`.
- Variables: `{date}`, `{time}`, `{weekday}` (e.g. "Wednesday"), `{iso_week}`, `{title}`,
  `{type}`, `{attendees}`, `{series}`, `{previous}`, `{sprint}` (empty unless a sprint anchor is configured, F2.1).
- Render with a **function replacement**: `tpl:gsub("{([%w_]+)}", function(k) ... end)`. Never
  pass user text as a `gsub` replacement string — a `%` in a title would break it. Unknown
  variables are left untouched.
- `{cursor}` marks where the cursor lands; it is removed from the written file. If absent, the
  cursor goes to the last line.

### F1.2 Daily note (`:Logpose daily [date|prev|next|today]`)
- Default date is today. `prev`/`next` are relative to the **current buffer's** daily note date if
  it is one, else today, and use workday math.
- Path `<dirs.daily>/daily-<date>.md`. Missing → render `daily` template and write. Always open
  (`:edit`) and place the cursor.
- Default `templates/daily.md`:
  ```markdown
  # {date} daily notes

  ## Yesterday

  ## Today
  {cursor}

  ## Blockers

  ## Meetings

  ## Notes
  ```
  The daily note doubles as personal standup prep (F6 fills in "Yesterday"). There is therefore
  no `standup` meeting type by default; add one through config if team-level standup notes are
  wanted.

### F1.3 Meeting note (`:Logpose meeting [type] [date]`)
- Config:
  ```lua
  meeting_types = {
    planning   = { label = "Sprint planning", template = "planning",   title = "Sprint planning" },
    refinement = { label = "Refinement",      template = "refinement", title = "Refinement" },
    review     = { label = "Sprint review",   template = "review",     title = "Sprint review" },
    retro      = { label = "Retrospective",   template = "retro",      title = "Retro" },
    ["1on1"]   = { label = "1:1",             template = "1on1",       prompt = "Person: ",
                   title = "1:1 {input}" },
    adhoc      = { label = "Ad-hoc",          template = "meeting",    prompt = "Meeting title: " },
  },
  meeting_filename = "{date} - {slug}",   -- may include {time}, e.g. "{date} {time} - {slug}"
  ```
- Flow: no type argument → `vim.ui.select` over type labels. A type with `prompt` →
  `vim.ui.input`; a type with a fixed `title` → no prompt (one keystroke to a planning note).
  **All creation logic runs inside the async callbacks.** Empty/nil input → `vim.notify` and abort.
- Slug from the final title; empty slug → `type` name as fallback.
- **Existing-note rules:**
  - Format without `{time}`: path exists → open it, never overwrite.
  - Format with `{time}`: if a note with the same date and slug exists, `vim.ui.select`
    "Open existing" / "Create new"; otherwise create.
- Written notes start with frontmatter, then the template body:
  ```markdown
  ---
  type: retro
  date: 2026-10-14
  title: Retro
  attendees: []
  series: retro
  ---
  ```
  (`series` is filled in now so F5 can use it: the type name for fixed-title types; for types
  with a prompt, `<type>-<slug of the input>`, e.g. `1on1-ana`, `adhoc-reunion-con-qa`.)
- Types are ordered by an `order` field in the picker; set a type to `false` to remove it; a type
  without `template` uses `meeting`. Wiki links are relative to `link_base` (default `""`, the root).
- Default `templates/meeting.md`: `# {date} - {title} meeting notes`, then `## Notes`
  (cursor here — notes come first during a meeting), `## Decisions`, `## Action items` (`- [ ] `). Type templates add their own sections:
  - planning: Sprint goal / Committed items / Risks / Action items
  - refinement: Items discussed / Estimates / Open questions / Action items
  - review: Demoed / Feedback / Action items
  - retro: Went well / To improve / Action items
  - 1on1: Topics / Feedback / Follow-ups (as `- [ ]` tasks)

### F1.4 Link into the daily note
After creating a meeting note, add a link to it under `## Meetings` in that date's daily note.
Create the daily note (from its template, without opening it) if missing; create the heading if
missing; skip if the link is already present. If the daily note is open with unsaved changes, add
the link to the buffer (left unsaved) instead of refusing.

**Acceptance criteria**
- From a buffer in an unrelated repo, `:Logpose daily` creates and opens today's note with the
  cursor under `## Today`; running it again opens the same note.
- `:Logpose daily prev` on a Monday opens Friday's note.
- `:Logpose meeting planning` creates `<today> - sprint-planning.md` with no prompt, frontmatter
  present, cursor in the template; today's daily note links to it.
- `:Logpose meeting adhoc` with title `Reunión con QA` → filename `<today> - reunion-con-qa.md`,
  content keeps `Reunión con QA`.
- Same type and title on the same day opens the existing note (default filename format).
- A user template in `journal/templates/retro.md` overrides the shipped one.

**Tests**
- Template rendering: all variables, a title containing `%` and `{`, `{cursor}` removal and position.
- Filename generation with and without `{time}`; empty-slug fallback.
- Daily link insertion: heading missing, heading present, link already present (idempotent).
- Daily header `# {date} daily notes`; meeting header `# {date} - {title} meeting notes`;
  filename `{date} - {slug}.md` (accented titles transliterated).

---

## F1.5 — Onboarding (Core)

**Goal.** A new user gets a working journal without editing their config.

**Design** (`onboard.lua`, `state.lua`)
- `state.lua`: JSON in `stdpath("data")/logpose/state.json`; `get(key)`, `set(key, value)`.
- `:Logpose init [dir]` — no argument → `vim.ui.input` (prompt "Journal directory: ", default:
  the saved root or `~/journal`, `completion = "dir"`). Then:
  - a file → error; missing or empty directory → create it with `dirs.daily`, `dirs.meetings`,
    `INBOX.md` (`# INBOX`), `DONE.md` (`# DONE`); existing non-empty directory → nothing scaffolded;
  - write the first `root_markers` entry if missing (never `.git`);
  - save the root to state; notify; warn if `setup({ root })` points elsewhere (it wins).
- Root resolution gains a last step: the saved root (ignored if the directory is gone).
- `config.with_root(fn)`: commands that need a root (`daily`, `meeting`, and every later feature)
  call it. No root → the first-run prompt ("No journal found. Create one at: "), then continue
  the original command with the new root. Cancel → warning naming `:Logpose init`. A configured
  but missing `root` is an error, never a prompt. Validate arguments (e.g. meeting type) before
  prompting.
- Health reports "saved by :Logpose init" as a root source and suggests `:Logpose init` when no
  root is found.
- Generic defaults (§3): paths relative to the root, `.logpose` marker, `link_base = ""`.

**Acceptance criteria**
- In a fresh Neovim with no config, `:Logpose daily` asks for a directory, creates the journal,
  and opens today's note in it; afterwards commands work from any buffer.
- `:Logpose init ~/existing-notes` only adds `.logpose`; existing files are untouched.
- Tests never touch the real `stdpath("data")` (each child gets its own `XDG_DATA_HOME`).

**Tests**
- Scaffold vs existing directory, spaces and `~` in paths, file instead of directory, custom
  `dirs`/markers, prompt defaults and cancel, saved-root precedence, first run from `daily` and
  `meeting`, configured-but-missing root, directory completion.

---

## F1.6 — Projects (Core)

**Goal.** Work on several unrelated projects in **one** journal: one daily note and standup
across everything, but meetings, tasks and reports can be kept apart and filtered per project.

**Design** (`project.lua`)
- Config:
  ```lua
  projects = {
    detect = true,      -- use the git repo of the current buffer/cwd as the project
    paths = {},         -- { ["~/work/acme-api"] = "acme", ["~/school/thesis"] = "thesis" }
  },
  meeting_subdir = "{project}",  -- meetings/<project>/…; "" keeps everything in meetings/
  ```
- **Active project** (first match wins): set with `:Logpose project <name>` (kept in state until
  changed or cleared) → longest `projects.paths` prefix of the current buffer/cwd → the git repo
  name (slugified) of the current buffer/cwd, unless that repo is the journal itself → none.
- `:Logpose project [name|none]`: set or clear; no argument → pick from known projects or type
  a new one. Completion lists known projects. **Known projects** (1.9.0): the pinned one,
  `projects.paths`, project pages (`projects/*.md`), subdirectories of `meetings/`, and the
  `project:` of any note or task; archived projects are left out (search still lists them).
- Switching (or archiving, renaming) fires `User LogposeProjectChanged`; an open board
  re-resolves its project and redraws, and the statusline cache is cleared.
- **Project pages are the registry** (1.10.0): `projects/<name>.md` frontmatter holds `title`
  (display name), `description`, `paths` (repo folders: detection checks them after
  `projects.paths` and before the git repo, source `page`), `color` (hex or highlight group,
  used for the project's cards and lanes on the board), `archived` and `merged_into`.
- **Switcher** (`:Logpose project` without a name, `P` on the board, 1.10.0): the picker
  lists the active project, then recently switched-to ones (`recent_projects` in state), then
  the rest by activity; each item previews the project's details (below). "+ New project…"
  creates a page and switches; "Auto-detect" unpins.
- Switching to a project (manager `<CR>`, `:Logpose project <name>`) shows its board
  unless `projects.open_board = false` or the current buffer is already a board, which follows
  the switch itself (1.11.0). Unpinning doesn't open it.
- **Project manager** (`:Logpose projects`, `projects/`: `summary`, `manager`; the switcher was
  removed in 1.18.0; 1.9.0, reworked in 1.10.0): one
  row per project with open tasks (and how many are in the start column), overdue, due soon
  (3 days), blocked, meetings, notes, and the newest change as "3d ago"; most recently active
  first; no change for `review.stale_days` fades the row. `<Tab>` expands a project in place:
  description, name, repo folders, in-progress, blocked (with reasons), due, last meeting and
  recent notes; `<CR>` on those lines opens them. Keys: `<CR>` pin, `c` unpin, `b` board, `n`
  page, `t` open tasks, `f` notes, `a` add (name, then repo folder, suggested from the
  previous window's repo), `p` link a repo folder, `R` rename, `M` merge, `D` archive, `U`
  restore, `A` show archived, `r` refresh, `q` close, `?` help.
- **Frontmatter editor** (`:Logpose edit`, 1.12.0, reworked in 1.13.0; `e` on the board and in
  the project manager). `edit/fields.lua` is the model: fields per note type (plus keys the note
  has), `check(kind, key, text)` returning a normalised value, an error message or a note (never
  throwing, so the form checks as you type), `collect` (all fields → values, errors, notes,
  changes) and `effects` (what saving does, one line each). `edit/form.lua` is the window: the
  buffer holds one value per line; field names are inline virtual text (`right_gravity = false`),
  hints/errors/notes are end-of-line virtual text, and the summary, managed keys (`created
  modified started done series order merged_into archived`) and the key help are virtual lines
  below. Invisible marks (one per field line) tell which field a line was after `dd`, a paste or
  `J`; `repair` restores one line per field (a deleted line clears its field, extra lines join the
  field above) joined to the change with `:undojoin`. Insert `<CR>`/`<Tab>` move between fields,
  `<C-a>`/`<C-x>` cycle fixed sets and step dates, normal `<CR>` picks with `vim.ui.select`.
  Completion as you type uses the built-in popup (completion plugins are turned off in that
  buffer). `edit/save.lua` writes plain fields with `fs.update_lines`, a task's
  `status`/`project`/`blocked` through `taskfile.set_*` (logged), and moves a meeting to its new
  project's folder (`series`, links via `maintenance.rewrite_links`, the daily `- project:` label,
  the emptied folder). A project page's `project` is refused (rename with `R`).
- **Consolidation** (1.18.0): one way to word dates (`util/date`: `due` for due dates
  everywhere they're shown, `relative`, `short`, one `MONTHS` table), one frontmatter writer
  (`frontmatter.lua`: `quote`, `render`, `line`, `read`, `set` with `false` to remove and an
  optional key order; used by task files, project pages, meeting and topic notes and the edit
  form). Retired: `:Logpose triage` (the board, and in INBOX mode the inbox triage queue),
  `:Logpose move` (the edit form and `m`), the project switcher (`:Logpose project` without a
  name and `P` open the manager; switching shows the existing board via `board.show`, keeping
  its filter, marks and folds) and the `<leader>jw` key.
- **New-task form** (1.19.0): `:Logpose capture` without text and `a` on the board open
  `fields.load_new` (title, status, project, tags, due, blocked, `context`) seeded with the
  column / detected project / lane. The title's emptiness isn't an error until save
  (`give the task a title`); `fields.new_effects` describes the task to be created; `save.create`
  makes it with `taskfile.create` (context as the body, `set_blocked` after) and announces a
  project only when it's new. The form then reloads as an edit of the created file. On the
  board the creation and each later save are separate undo steps.
- **Linked notes** (1.20.0): `links.related(root, items)` maps each task file to the notes linked
  with it both ways (non-task notes linking to it; non-task notes it links to), resolving only
  links whose target name matches a task file (or that leave a task), newest first. `collect`
  stores it as `it.related`; `cards.details` adds `✎ N` (`LogposeBoardNotes`) after the project,
  before the project (which is shortened for it) and set apart by a space; `n` (`actions.notes`) opens one directly or several in the picker.
  The index records each note's `mtime`; today's "Recently edited" lists the five newest
  daily, meeting, topic and other notes (not tasks or project pages) edited within seven days, excluding
  today's daily note, with `date.ago`. The edit form notes attendees not yet in the journal
  (`new: Maria`).
- **Card design** (1.15.0, `board/cards.lua`): colour only where it means something. Borders use
  `LogposeBoardBorder` (`board.border = "column"` restores column colours); the focused card has
  a heavy border in Normal's foreground plus `LogposeBoardFocusBg` (CursorLine) under its rows,
  drawn by the view at a low priority so other colours stay on top. `cards.state` decides the
  look: done (dimmed title with ✓, `LogposeBoardDoneBorder`), blocked (red left edge `┃` and
  reason; never faded), stale (faded title, `idle Nd` in `LogposeBoardStale`; only once past
  `board.stale_days`). `cards.details` fits the details line by importance, not by cutting
  the end: the due text (`cards.due_text`: `overdue Nd`, `due today`/`due tomorrow`, the weekday
  within a week, else `due D Mon`) and idle time always; then the project (shortened, or only
  its colour mark below six cells; left off on a one-project board and in rows per project);
  then whole tags. Projects without a `color:` get one automatically (1.15.1,
  `project.palette`/`auto_hl`): highlight groups every scheme defines, minus greys (low
  chroma) and hues within 20° of one already kept or of the board's meaning colours (error, warn,
  ok); handed out as a set over the journal's projects (hash slot, else the next free one) so they
  differ while there are enough colours. The board window turns `cursorline` off. `board.border`: "column" (the
  default again since 1.17.0, after trying the others in use), "project" (`cards.project_border`
  mixes the project's colour 60/40 with Normal's background; otherwise the colour itself) or
  "neutral". Tags are chips (1.17.0): ` #tag ` in `LogposeBoardTag`, Normal's foreground on a
  background mixed 22% toward it (`Visual` without true colours), set apart by a space.
- **Bulk edits** (1.13.0): `v` marks cards on the board (`b.marked`, by file; pruned to visible
  cards on render; `V`/`<Esc>` clear). `H` `L` `1`–`9` `x` `b` `m` `e` act on every marked card as
  one undo step (`actions.targets`, `with_card`). `e` with marks, or `:'<,'>Logpose edit` in a
  quickfix list, opens `fields.load_bulk`: shared values filled in, differing ones empty (= keep);
  `none` clears project/due/blocked; `tags` takes `+a -b` (per-task add/remove) or a list
  (replace). `save.bulk` applies per task, skipping tasks that already hold the value.
- **Capture picks the project** (1.13.0): `taskfile.take_project` reads `+name` /
  `project:name` (`+none` = none; `+` must start a word and be followed by a letter) in capture,
  the board's `a`, promote and migrate. `due:` goes through `date.resolve_due` (also weekday
  names). The prompt and the confirmation name the project and why (`tasks.describe_project`:
  pinned, projects.paths, its folder, this repo, this board, this row); `tasks.last` and `:Logpose
  edit last` reopen the last capture. With rows per project, `a` uses the row under the cursor
  (`view.lane_at_cursor`, from `b.lane_rows`). `tasks.complete_text` completes `+`, `#`, `due:`
  for the command line and (`complete_input`, customlist) for `vim.ui.input` prompts.
- **Moving tasks** (1.10.0): `m` on the board (undoable) and the edit form's `project` set
  `project:` and log `project: old → new` (`:Logpose move` was removed in 1.18.0).
- **Merging** (`M`, `:Logpose merge-project old new`, 1.10.0): the rename plan with `merge`:
  meeting files move into the existing folder one by one (a name clash aborts), the emptied
  folder is removed, links and series follow; if both projects have pages the old page stays
  with `archived: true` and `merged_into: new`. Renaming onto an existing project is refused
  with a pointer to merge.
- **Archiving** sets `archived: true` in the project page (created if missing). Notes and tasks
  stay in place and searchable; the project leaves completion, the project picker and the
  all-projects board, and is unpinned if it was pinned. A board scoped to it still shows it.
- Meeting notes (F1): saved under `meetings/<project>/` when a project is active; frontmatter
  gains `project: acme`; `{project}` template variable; the series key is project-scoped
  (`acme/retro`) so recurring meetings never mix across projects. The daily-note link is
  prefixed with the project: `- acme: [[meetings/acme/2026-10-14 - retro|Retro]]`.
- `require("logpose").project()` returns the active project (for statuslines).
- Later features use it: F3 capture tags items `#acme`; F4 search, F5 actions and F7 reports
  default to "all", with a `project` argument (`current` = active project).
- Health shows the active project and how it was chosen.
- Project names are slugs (`Acme API` → `acme-api`); `auto` (`detect`, `clear`) unpins and
  detects again. `none` (1.28.0) means no project: `state.project = false`, `resolve` returns
  `nil, "none"` and detects nothing; `:Logpose meeting <type>` then opens the new-meeting form
  (type filled in) so the project is picked per note.
- The daily-link duplicate check matches the exact link target, so `retro` in two projects (or
  `retro` vs `retro-2`) are distinct links.

**Acceptance criteria**
- Inside `~/work/acme-api`, `:Logpose meeting retro` creates `meetings/acme-api/<date> - retro.md`
  with `project: acme-api`; the daily note links it under `## Meetings` with the project prefix.
- `:Logpose project thesis` overrides detection until `:Logpose project auto`.
- With no project (e.g. editing the journal itself), notes go to `meetings/` as in F1.

**Tests**
- Resolution order (explicit, paths prefix, git, journal repo excluded, none); slugified names;
  subdir and frontmatter; project-scoped series; `meeting_subdir = ""`; completion.

---

## F2 — Archive (Core)

> **Superseded in 1.21.0.** INBOX.md, DONE.md and their section archives are gone;
> `:Logpose archive` now moves done task files of past periods to `tasks/archive/<period>/`
> (see C1). The design below is history.

**Goal.** Move `## YYYY-MM-DD` sections from past weeks out of `INBOX.md`/`DONE.md` into one
archive file per week, with a preview + confirm step and safe writes.

**Design** (`archive.lua`, using `markdown.lua`)
- `markdown.lua` parses a file into blocks: preamble (before the first `## `), date sections
  (`## YYYY-MM-DD` + body) and other `## ` sections. `parse → render` is lossless.
- Grouping goes through a **period function** — `period.of(iso) -> { key, start, finish, label }`
  — Monday weeks by default; F2.1 adds configurable weeks and sprints. Periods are compared by
  start date, never by key.
- Jobs: `inbox → journal_entries/<affixes.week><key>.md`, `done → done_entries/<affixes.done_week><key>.md`.
  Date sections in the current (or a future) period stay; preamble and non-date sections stay.
- New archive files start with `archive.journal_title` / `archive.done_title`
  (`# Journal: {period_label}`, `# Done: {period_label}`; `{period}` is the key).
- Merging into an archive file: a new date is inserted in date order (`section_order`: "auto"
  follows the file, then the source, else oldest first); an existing date gets the moved body
  appended — unless every line is already there (so re-running after an interrupted archive
  never duplicates).
- `:Logpose archive` → build a plan in memory → show it in a scratch split (`logpose://archive-preview`,
  `q` closes) listing, per source, destination file (new/merge) and section dates →
  `vim.ui.select { "Archive", "Cancel" }`. On confirm, re-plan (files may have changed) and
  execute. `:Logpose archive!` (or `:Logpose! archive`) skips the preview.
- Execute: check buffer safety for **every** file first (all-or-nothing), write the archive files,
  then rewrite `INBOX.md`/`DONE.md` without the moved sections (no trailing blank lines left).
  Atomic writes; clean open buffers reload.
- Nothing to archive (or no INBOX/DONE) → notify and stop; no files touched.

**Acceptance criteria**
- Past-week sections end up in the right weekly files, current-week sections stay.
- A second run reports nothing to archive.
- With `INBOX.md` open and modified, the archive aborts and names the file; nothing is written.

**Tests (fixtures inline in `tests/test_archive.lua`)**
- Single and multiple weeks, DONE.md, merge into an existing week file (new and same-date
  sections), newest-first files and forced `section_order`, year boundary, preamble and non-date
  sections kept, trailing blank lines, everything archived, nothing to archive, missing files,
  second run, interrupted run, unsaved buffer, buffer reload, preview content, cancel, custom
  dirs/affixes/titles.
- Unit: `parse → render` round-trip is lossless; block classification; order detection.

**Milestone M1** after F2.

---

## F2.1 — Sprint archiving (Core)

**Goal.** Archive by the team's sprints (two weeks, Thursday to Wednesday) instead of Monday weeks.

**Design** (`period.lua`)
- Config:
  ```lua
  period = {
    kind = "week",           -- or "sprint"
    week_start = 1,          -- ISO weekday weeks start on; 4 = Thursday
    sprint = {
      anchor = nil,          -- start date of any one sprint; required for kind = "sprint"
      length_days = 14,
      first_number = 1,      -- number of the sprint starting on `anchor`
      name = "sprint-{n}",
    },
  },
  affixes = { sprint = "", done_sprint = "done-" },  -- sprint-42.md / done-sprint-42.md
  ```
- `period.of(iso)`: weeks start on `week_start`; sprints are counted in fixed steps of
  `length_days` from `anchor`, forward and backward (`n = first_number + floor(days / length)`).
  Label: `week of 2026-10-08` or `sprint-42 (2026-10-01 – 2026-10-14)`.
- The archive groups by period and compares start dates (so `sprint-9` is older than
  `sprint-10`). Sprint files use `affixes.sprint`/`affixes.done_sprint` + the sprint name.
  Switching kinds never rewrites existing archive files.
- `{sprint}` in templates is the sprint name whenever an anchor is set (any `kind`).
- Health shows the period kind and the current period. Validation: `kind`, `week_start` 1–7,
  ISO `anchor` (required for sprints), positive `length_days`, integer `first_number`.

**Acceptance criteria**
- With a Thursday anchor and 14 days, dates Thursday…the second Wednesday share one sprint file.
- `{sprint}` and archive filenames match the configured calendar.

**Tests**
- Periods: anchor sprint, forward/backward, year boundary, DST, every day of a year lands in a
  sprint starting on the anchor weekday, name format; Monday and Thursday weeks.
- Archive: sprint files (INBOX and DONE), sprint 9 vs 10, preview label, Thursday weeks.
- Config validation; `{sprint}` in templates; health.

---

## F3 — Kanban flow: capture & done (High)

> **Superseded.** Capture makes task files since B1, and since 1.21.0 there is no INBOX mode:
> `done` finishes the task file you're in, `check` toggles to-dos (see C1). History below.

**Goal.** Get items into INBOX and move finished ones to DONE without leaving the current buffer.

**Design** (`tasks.lua`)
- `:Logpose capture [text]` — no text → `vim.ui.input`. Appends `- [ ] text` under today's
  `## <today>` section in `INBOX.md` (file and section created if missing; sections placed per
  `section_order`, shared with the archive). With an active project (F1.6) the item gets
  ` #project` unless the text already has it. An exact duplicate in today's section is skipped.
- `:Logpose done` (current line, a `:range`, or visual mode via `<Plug>(logpose-done)`):
  - In `INBOX.md`: remove the task line(s), add them as `- [x] …` under today's section in `DONE.md`.
  - In any other journal file (meeting, daily…): check it off in place and add
    `- [x] text ([[link|note]])` to DONE. Already-checked items are reported, not re-logged.
  - Non-task lines are skipped with a notice; `DONE.md` itself and files outside the journal are refused.
- Writes to INBOX/DONE follow the §3 rules (an unsaved INBOX/DONE buffer gets the edit in the
  buffer instead). Edits to the *current* buffer go through the buffer API so `u` undoes them,
  then the buffer is saved — unless it already had unsaved edits, which are never saved for you.

**Acceptance criteria**
- `:Logpose capture Fix flaky test` from a work repo adds the task under today in INBOX, tagged.
- `:Logpose done` on an INBOX task moves it to DONE under today; `u` in INBOX restores the line.
- `:Logpose done` on an action item in a meeting note checks it and logs it in DONE with a link.

**Tests**
- Task parsing; capture: new file/section, existing section, newest/oldest-first, project tag,
  prompt/cancel, duplicate, unsaved and clean INBOX buffers.
- Done: INBOX move, undo, range and visual `<Plug>` with non-task lines, meeting note link,
  already checked, buffer with prior unsaved edits, newest-first DONE, refusals, nothing to do.

---

## F4 — Search: index, tags, projects, pickers (High)

**Goal.** Find notes, tasks, tags and projects quickly, with whichever picker is installed
(snacks.picker is LazyVim's default; fzf-lua and Telescope also supported). Search behaviour
lives in logpose, so every picker shows the same results.

**Design**
- **Index** (`index.lua`): scans every `*.md` under the root (skipping dot-dirs and
  `dirs.templates`) into plain items; F5 and F7 reuse it.
  - Note item per file: `kind = "note"`, `file`, `lnum = 1`, `text` (frontmatter `title`, else
    the first `# ` heading, else the filename), `date` (frontmatter `date`, else a date in the
    filename), `note_type` (`daily`, `meeting`, `inbox`, `done`, `archive`, `other`, by location),
    `type` (meeting type from frontmatter), `project` (frontmatter), `tags`.
  - Task item per `- [ ]` / `- [x]` line: `kind = "task"`, `checked`, `text`, `lnum`, `date` (the
    enclosing `## YYYY-MM-DD` section, else the note's date), the note's `project` and
    `note_type`, inline `tags`.
  - Line item per other line with an inline tag: `kind = "line"`.
  - Tags: inline `#word` (letters, digits, `_`, `-`, `/`; not pure numbers; must start a word, so
    headings and URLs fragments don't count) plus frontmatter `tags:` (`[a, b]` or `a, b`).
    Compared case-insensitively. A note's tags include its frontmatter tags and inline tags.
- **Query** (`query.lua`): `:Logpose find` arguments after the scope are filters, all ANDed:
  `project:acme` (matches the item's project **or** a `#acme` tag), `#perf` / `tag:perf`,
  `type:retro`, `open` / `done` (tasks), `since:YYYY-MM-DD`, `until:YYYY-MM-DD`; other words
  must all appear in the text (case-insensitive).
- **Picker adapter** (`picker/`): `pick(items, { prompt, on_choice })` with `display`, `file`,
  `lnum` per item (file preview where supported), and `grep({ cwd, text })`.
  Backend: `config.picker = "auto"` (snacks → fzf_lua → telescope → select) or forced.
  `select` uses `vim.ui.select`; its grep fills the quickfix list via `:vimgrep`.
  Default action opens the file at the line.
- **Commands** (`search.lua`):
  - `:Logpose find [scope] [filters…]` — scope `notes` (default), `daily`, `meetings`, `archives`,
    `tasks`, `tags`, `projects`.
  - `tags` lists every tag with its count; choosing one lists everything carrying it.
  - `projects` lists projects (index + F1.6 known projects); choosing one lists its notes and tasks.
  - Notes sort newest first; tasks too, open before done.
  - `:Logpose grep [text]` — the backend's live grep in the journal (prompt when empty for `select`).
  - Completion: scopes, then `project:<known>`, `#<known tag>`, `type:<meeting type>`, `open`, `done`.

**Acceptance criteria**
- `:Logpose find meetings project:acme` lists only acme meetings, newest first, in any backend.
- `:Logpose find tasks open #perf` lists open tasks tagged `#perf` across INBOX and notes.
- `:Logpose find tags` → choose `#perf` → its tasks, lines and notes.

**Tests**
- Index: note metadata (frontmatter, heading, filename date, location type), tasks with section
  dates, tags (inline, frontmatter, exclusions, case), skipped dirs.
- Query parsing and matching for every filter.
- Picker: backend detection; each backend's call shape and confirm action with stub modules;
  `select` end to end; grep fallbacks.
- Commands: scopes, filters, tags → items, projects → items, sorting, completion.

---

## F5 — Action items & meeting series (High)

**Goal.** Action items from meetings don't get lost, and each recurring meeting starts from the
previous one.

### F5.1 Action items (`actions.lua`, on the F4 index)
- `:Logpose actions [open|mine|overdue|all] [filters…]` — tasks from meeting notes (plus daily
  notes with `actions.include_daily = true`); same filters as `:Logpose find`.
- Inline metadata: `@owner` (start of a word, so e-mail addresses don't count) and
  `due:YYYY-MM-DD`. `me = "@emmanuel"` defines `mine`; unassigned items count as mine unless
  `actions.unassigned_mine = false`. `overdue` = open with `due` before today.
- Output: quickfix list (default; title `logpose actions: <mode> <filters>`) or the picker
  (`actions.output = "picker"`). Order: open first, soonest due, then oldest meeting. Overdue
  items are flagged.
- Empty `- [ ]` placeholders from templates aren't tasks (index-wide).
- Completing an item works with F3's `:Logpose done` from the opened buffer.

### F5.2 Meeting series (in `notes/meeting.lua`)
- On creation, the previous note is the most recent earlier meeting with the same `series`
  (frontmatter; project-scoped since F1.6). If found:
  - `Previous: [[…|<title> <date>]]` is inserted right after the title heading (since 1.41.0:
    `previous:`/`next:` in the frontmatter, C21);
  - with `series.carry_over` (default), a `## Carried over` section follows with the previous
    note's open tasks, each `- [ ] text (from [[…|<date>]])`; an older `(from …)` is replaced,
    so an item carried several times keeps one, current, origin;
  - with `series.mark_carried` (default), those tasks become `- [>] …` (migrated) in the previous
    note, so `actions` and search don't list them twice. An unsaved previous note is edited in
    its buffer.
- Later: completion of past titles/people in the meeting prompt.

**Acceptance criteria**
- With retros containing open items, `:Logpose actions` lists them in quickfix with correct
  lines; `overdue` filters by due date.
- A second `1on1` with the same person links the previous one and carries its open follow-ups;
  a 1:1 with a different person, or the same title in another project, does not.

**Tests**
- Metadata parsing; modes, `me`/unassigned, filters, include_daily, picker output, ordering,
  empty result, completion.
- Series: link + carried section + cursor, `[>]` marking and no double listing, other person,
  other project, carried twice, latest earlier note only, both options off, unsaved previous
  note, markdown links.

---

## F6 — Standup prep (Medium)

**Goal.** The daily note arrives with "Yesterday" already written and unfinished work carried.

**Design** (`standup.lua`, hooked into daily-note creation only — never modifies an existing note)
- Previous note = the most recent existing daily note before the new date (weekends, vacations).
- From its `## Today` section:
  - checked tasks → `## Yesterday` as plain bullets (`- text`); other non-empty lines (notes,
    plain bullets) are copied as they are; `- [>]` lines are skipped;
  - open tasks → the new `## Today` (`standup.carry_forward`, default on), and with
    `standup.mark_carried` (default) they become `- [>]` in the previous note so they're
    tracked once; empty placeholders are ignored.
- `standup.include_done = true` also lists that day's `DONE.md` entries under Yesterday
  (without duplicating lines already there).
- Items go right after each heading; the cursor stays on the empty line after the carried tasks.
- Section names configurable: `standup.sections = { yesterday, today, blockers }`.
- `:Logpose standup [date]` opens a read-only scratch buffer (`logpose://standup/<date>`, `q`
  closes) with Yesterday / Today / Blockers of that day's note (unsaved edits included). With
  `standup.group_by_project` (default) items tagged with a known project are grouped under
  `### <project>`, the rest under `### other`; empty sections show `- (none)`.

**Acceptance criteria**
- Monday's new note gets Friday's done items in "Yesterday" and open tasks in "Today".
- An existing daily note is never modified by re-running `:Logpose daily`.

**Tests**
- Prefill content and cursor, `[>]` marking and single listing, each option off, include_done,
  no previous note, existing note untouched, custom section names.
- Standup view: grouping, flat output, unsaved edits, missing note.

---

## M2.5 — Organize & retrieve

Design rule for the whole milestone: structure lives in the plain markdown (frontmatter, tags,
headings, `[[links]]`, `@mentions`) and the index reads it; no hidden database.

## O1 — Sections & relative dates (High)

**Goal.** Ask for "decisions on acme this sprint" or "blockers last week" directly.

**Design**
- Index (F4): every task/line item records `section` — the nearest `## ` heading above it
  (lowercased; date headings are not sections). Tagged-line items stay; additionally, every
  non-empty line under a **retrievable section** becomes a `line` item even without tags.
  Retrievable sections: `retrieval.sections = { "decisions", "blockers", "risks", "open questions" }`.
- Query (F4): `section:decisions` (substring, case-insensitive) and scopes `find decisions`,
  `find blockers` (shorthand for `section:<name>` over lines and tasks).
- Relative dates in every date filter and wherever a date is accepted:
  `today`, `yesterday`, `-7d` / `+3d`, `-2w`; period filters `week:current|-1|+1` and
  `sprint:current|-1|<n>` (expands to that period's start..finish via F2.1; `sprint:<n>` needs a
  sprint anchor).
- Display shows the section for lines: `Decision text  · Retro › Decisions`.

**Acceptance criteria**
- `:Logpose find decisions project:acme sprint:current` lists decisions from acme meetings in
  the current sprint, newest first.
- `:Logpose actions overdue since:-14d` works.

**Tests**
- Section tracking (nested headings, date headings, frontmatter), retrievable sections without
  tags, relative date parsing (each form, invalid forms), week/sprint expansion incl. no anchor.

*Implementation notes:* `### ` sub-headings stay in their `## ` section; `section:` accepts
dashes for spaces (`section:open-questions`).

## O2 — Inbox triage (High)

> **Removed** in 1.18.0 (triage) and 1.21.0 (INBOX). History below.

**Goal.** Process INBOX item by item instead of letting it grow.

**Design** (`triage.lua`)
- `:Logpose triage [filters]` walks open INBOX tasks, oldest first. For each, a picker/select
  of actions (one keypress where the backend allows):
  - `project` — add `#project` (known projects + new);
  - `tag` — add tags; `due` — add `due:` (relative dates from O1 accepted); `owner` — add `@owner`;
  - `move` — move the line into a note (pick a meeting/topic/project note; appended under
    `## Action items`, or `## Notes` if missing) and remove it from INBOX;
  - `done` — as F3; `someday` — move under `## Someday` in INBOX (created if missing);
    `drop` — delete the line (asks once per session to confirm drops);
  - `skip`, `quit`.
- Edits use the buffer API when INBOX is open (undoable), otherwise safe writes (§3).
- Ends with a summary: processed / moved / done / dropped / remaining.

**Acceptance criteria**
- Triaging three items (project, move, drop) leaves INBOX and the target note as expected;
  `u` in an open INBOX buffer restores the last change.

**Tests**
- Each action, oldest-first order, filters, someday creation, quit midway, unsaved INBOX buffer.

## O3 — People (High)

**Goal.** "Everything involving Ana": 1:1s, meetings she attended, items she owns, mentions.

**Design** (`people.lua`, index additions)
- Index: notes get `people` from frontmatter `attendees:` and, for prompted types like `1on1`,
  the prompt answer (stored as frontmatter `with: Ana` from now on); tasks/lines get people from
  `@mentions`. People are slugs (`ana`, `bob-smith`); display keeps the original spelling.
- Query: `person:ana` / `@ana` filter matches any of the above.
- `:Logpose find people` lists people with counts → choose one → their notes, tasks and lines,
  open action items first.
- Meeting creation: `attendees` prompt for types with `ask_attendees = true` (comma-separated,
  completion from known people); `1on1` fills `attendees: [Ana]` automatically.
- Meeting prompts complete past inputs (people for 1:1s, titles for ad-hoc) via
  `customlist` completion (the F5.2 leftover).

**Acceptance criteria**
- After a 1:1 with Ana, a retro she attended and a task `@ana`, `:Logpose find people` → Ana
  lists all three.

**Tests**
- People extraction (attendees, with:, mentions), slugging, filter, people scope, attendee
  prompt and completion.

## O4 — Topic notes & backlinks (Medium)

**Goal.** A home for knowledge that isn't tied to a day: project pages, how-tos, decision
records, and the links between notes.

**Design** (`notes/topic.lua`, `links.lua`)
- `dirs.notes = "notes"`, `dirs.projects = "projects"`.
- `:Logpose note [title]` opens `notes/<slug>.md` (frontmatter `title`, `created`,
  `project` when active, `tags: []`; template `note`). `:Logpose project-page [name]` opens
  `projects/<name>.md` (template `project`: overview, links, decisions) — the hub for a project.
- Creating something missing (1.49.0) always goes through its pre-filled form, so nothing is
  written until `<C-s>`: `note <title>` (topic form), `project-page <name>` (project form: title,
  description, stakeholders, paths), `person <name>` and `gx` on a name (person form), and `gx`
  on a wiki link to a missing note whose name logpose can create (`projects/<slug>`,
  `people/<slug>`, or `<slug>` / `notes/<slug>` when the title's slug is the link's name).
  `daily` and `meeting <type>` still create right away.
- Index learns links: `[[target|label]]` and relative markdown links → `links` on each note.
- `:Logpose backlinks` (current note) lists notes and lines linking to it; `:Logpose links`
  lists outgoing links.
- Completion source for `[[` (blink.cmp and nvim-cmp adapters; optional, auto-registered when
  available) offering note titles → inserts a wiki or markdown link per `link_style`.

**Acceptance criteria**
- From a project page, `:Logpose backlinks` lists the meetings and daily notes that link to it.

**Tests**
- Link parsing (wiki with/without label, markdown, relative paths), backlink resolution,
  note/project-page creation, completion source items.

## O5 — Saved views (Medium)

**Design**
- `views = { acme = "tasks open project:acme", decisions = "decisions sprint:current" }`.
- `:Logpose view [name]` runs `:Logpose find <view>` (no name → pick a view). Views can be
  used as `<Plug>`-style keymaps: `<cmd>Logpose view acme<cr>`.

**Tests**
- Expansion, unknown view, completion.

## O6 — Maintenance (Low)

**Design**
- `:Logpose rename-tag old new` and `:Logpose rename-project old new` (tags, frontmatter
  `project:`, meeting subfolder) with a preview + confirm like the archive; never touches
  unsaved buffers.
- Index cache keyed by file path + mtime + size, kept in memory per session; invalidated on
  `BufWritePost` inside the journal.

**Tests**
- Renames across inline tags, frontmatter, folders; preview/cancel; cache hit/miss/invalidation.

---

## F7 — Reports (Medium)

**Goal.** Summaries per week or sprint (periods from F2.1) for reviews, retros and status updates.

**Design** (`report.lua`)
- `:Logpose report [week|sprint] [offset]` (default: the configured period kind; offset `0` =
  current, `-1` = previous) opens a markdown scratch buffer with:
  - DONE items in the period (from `DONE.md` and the period's done archive), grouped by date;
  - meetings held in the period (title + link), grouped by type and project;
  - open action items created in the period (reusing F5).
  `:Logpose report! …` also writes it to `<dirs.reports>/<period key>.md`.
- Optional `project` argument limits the report to one project (F1.6).
- **Review section** (M2.5): decisions made in the period (O1); open tasks older than
  `review.stale_days` (14); INBOX items older than a period; captures without a project; overdue
  actions per project and person (O3).

**Acceptance criteria**
- `:Logpose report sprint -1` summarises the previous sprint correctly on fixture data, including
  the review section.

**Tests**
- Report assembly on fixtures for weeks and sprints, offsets, project filter.

---

## F8 — Ticket references (Low)

**Goal.** Ticket IDs in notes are links.

**Design** (`tickets.lua`)
- Config: `tickets = { pattern = "%u+%-%d+", url = "https://<org>.atlassian.net/browse/{id}" }`
  (disabled if `url` is nil).
- In journal buffers only (buffer-local, via `FileType markdown` + root check): `gx` on a ticket
  ID opens the URL with `vim.ui.open`; otherwise falls through to default `gx`.
  Since 1.23.1 `gx` is mapped in every journal note, ticket URL or not: a link under the cursor
  (`links.at`: `[[target|label]]` anywhere on it, `[label](path)` / `[label](<path>)` to a file)
  resolved by `links.follow` opens the note (an unresolved wiki link warns); anything else calls
  the `gx` mapping the buffer had before (captured at attach: a markdown plugin's or Neovim's),
  or `vim.ui.open(<cfile>)`. `<cfile>` alone stopped at the space in
  `[[meetings/acme/2026-10-14 - retro|Retro]]`.
  Since 1.23.3 the mapping is set in a `vim.schedule` after `FileType`, so it wraps a markdown
  plugin's buffer-local `gx` whichever loads first; with such a plugin (`maparg().buffer == 1`)
  logpose takes only wiki links and tickets and runs the plugin's mapping (expr or not) for the
  rest, so its anchors (`file.md#heading`), footnotes and URLs keep working. Checked against
  markwright.nvim in both setup orders.
- `:Logpose ticket [ID]` (default: ID under cursor) greps the journal for it via F4.
- Optional highlight group `LogposeTicket`.

**Acceptance criteria**
- `gx` on `PROJ-123` opens the configured URL; `gx` on a normal URL still works.
- `:Logpose ticket PROJ-123` lists every note mentioning it.

**Tests**
- Pattern extraction at cursor positions (start, middle, end of ID, adjacent punctuation).
- Mapping is not set outside the journal root.

---

## T1 — Local usage telemetry (Low, last)

**Goal.** Know which features are actually used, to decide what to polish, simplify or drop.
Strictly local: nothing ever leaves the machine.

**Design** (`telemetry.lua`)
- On by default (opt-out with `telemetry = { enabled = false }`): the data is local to the
  current user and never leaves the machine. Documented in the README and health. (Opt-in
  until 1.9.0.)
- Recorded per event: subcommand (and scope/mode for `find`, `actions`, `report`), date, and
  whether it succeeded. No note content, paths, titles, tags or arguments beyond the
  scope/mode keyword.
- Storage: `stdpath("data")/logpose/usage.json` — counts per command per day, kept for
  `telemetry.retention_days` (180), written at most once per minute and on `VimLeavePre`.
- `:Logpose stats [days]` shows a scratch buffer: commands by use count, trend (last 7 vs
  previous 7 days), never-used commands, and per-scope breakdowns. `:Logpose stats!` resets.
- Health reports whether telemetry is on and where the file is.

**Acceptance criteria**
- After using `daily` 3× and `find tasks` 2×, `:Logpose stats` shows those counts; with
  telemetry off nothing is written.

**Tests**
- Recording, privacy (no args/paths stored), retention pruning, throttled writes, stats view,
  reset, disabled mode.

---

## B1 — Kanban board & task files (High)

**Goal.** Fix the problems found in real use: open work was invisible (nothing opened INBOX),
finishing a task depended on cursor position, and a one-line checkbox can't hold the context
a real task has. Tasks become files and the board becomes the place you see and move them.

**Task files** (`taskfile.lua`)
- One file per task: `tasks/<slug>.md` (`dirs.tasks`; `-2`, `-3`… on collisions), from the
  `task` template. Frontmatter, in this order: `title`, `status`, `project`, `tags`, `due`,
  `blocked` (empty, or the reason), `created`, `started`, `done`, `order` (optional).
  The body is free markdown (context, links, checklists) ending in a `## Log` section.
- Status is a board column key. Moving a task updates `status`, sets `started` the first time
  it reaches `board.start` and `done` when it reaches `board.done` (cleared if it leaves),
  and appends `- YYYY-MM-DD HH:MM: TODO → In progress` to `## Log`. Blocking appends
  `blocked: <reason>` / `unblocked`. Writes follow §3 (an unsaved buffer gets the edit).
- `tasks.mode = "files"` (default) or `"inbox"` (the F3/O2 INBOX/DONE flow, unchanged).

**Board** (`board/`: `text`, `cards`, `collect`, `view`, `history`, `actions`, `keys`, and
`init`, which opens boards and re-exports the parts; split in 1.11.1): `:Logpose board [filters]`
- A scratch buffer (`filetype=logpose-board`) in the current window. Default columns:
  Backlog · TODO · In progress · Follow-up · Done (`board.columns`, a list of `{ key, label }`).
  Columns sit side by side; when a column would be narrower than `board.min_column_width`
  (24) they stack vertically.
- Cards show the title (up to two lines), a `⛔ <reason>` line when blocked, and
  `project · #tags · due MM-DD` (overdue due dates highlighted). Order in a column: `order`,
  then due date, then created. Done shows tasks finished in the current period
  (`board.done_window = "period"`, or a number of days). Archived tasks never show.
- Scope: the active project's tasks (project field or `#project` tag); all tasks when there
  is none. Filters use the `find` language (`#perf`, `due` via `until:`, `@ana`…).
- Keys: `h`/`l` column, `j`/`k` card (the cursor and mouse also select);
  `H`/`L` (or `<`/`>`) move the card one column; `1`–`9` move it to that column; `x` done;
  `b` block/unblock (asks for a reason); `J`/`K` reorder within the column; `a` add a card to
  the focused column; `<CR>` open the task file (coming back re-renders the board);
  `/` filter, `p` project/all, `r` refresh, `q` close, `?` help, `D` delete (asks first).
  Cards are boxes (heavy border when focused), columns coloured via `LogposeBoardColumnN`
  highlight groups, no trailing whitespace on any line. Moves are counted in usage
  stats as `board move`/`board done`/`board block`.

**Commands in files mode**
- `capture [text]` creates a task in `tasks.capture_status` (Backlog) with the active project;
  `capture!` also opens it to add context.
- `done`: in a task file, moves it to Done; on a checkbox elsewhere, checks it off in place.
  (In INBOX.md it still moves the line to DONE.md.)
- `triage` opens the board on the Backlog column.
- `:Logpose migrate[!]` turns open INBOX tasks into task files (Backlog; `due:` → `due`,
  `#tags` → `tags`, a tag naming a known project → `project`, the section date → `created`;
  `## Someday` items get tag `someday`) and removes them from INBOX. Preview first; `!` skips
  it. DONE.md stays as history.
- `:Logpose promote` on a checkbox line (meeting, daily, any note) creates a task file in
  `tasks.promote_status` (Backlog since 1.23.2) with the note's project and a `From:` link, and turns the line
  into a link to it.

**Everything else reads task files**
- Index: files under `dirs.tasks` are notes of type `task` with `status`, `blocked`, `due`,
  `created`, `done_date`. `find tasks` lists them with checkbox tasks; new filters
  `status:<key>` and `blocked`; `open`/`done` work on them.
- Standup adds a **Board** part: done on the previous workday, in progress now, blocked
  (under Blockers).
- Report: tasks done in the period go under Done; the review lists blocked tasks and tasks in
  progress since before `review.stale_days`.
- Archive also moves done tasks from earlier periods into `tasks/archive/<period>/`.
- Health shows the task count per column.

**Acceptance criteria**
- `:Logpose capture fix flaky test` from a work repo creates a Backlog task for that project;
  `:Logpose board` shows it; `L` twice puts it In progress with `started` set and a log line;
  `x` moves it to Done; the next day's standup lists it under Yesterday.
- `b` with "waiting on ana" marks the card ⛔ and puts it under Blockers in the standup.
- `:Logpose migrate` turns three INBOX items into task files and empties those lines.

**Tests**
- Task file creation (slugs, collisions, template, frontmatter), status moves (timestamps,
  log, unsaved buffer), block/unblock, reorder.
- Board: layout side by side and stacked, focus by keys and cursor, moves, add, filter,
  scope toggle, done window, re-render on return, help.
- capture/done/triage in both modes, migrate (fields, Someday, preview, `!`), promote.
- Index fields and `status:`/`blocked` filters; standup Board part; report sections;
  archive of done tasks; health.

---

## C1 — Tasks, notes and to-dos kept apart (1.21.0)

**Goal.** "Task" meant three things (task files, checkboxes in notes, INBOX.md lines), so search,
commands and screens mixed them. Keep one word per thing, everywhere.

**Design**
- Index kinds `note`, `task`, `todo`, `line` (was `note` for tasks, `task` for checkboxes);
  `note_type` renamed `file_type`; `index.is_file`. Notes and tasks both carry `links`, `mtime`,
  `fm_tags`; `links.all`, `[[` completion (tasks marked `task ·`) and `links.related` read both.
- `todos.lua`: `parse` (was `tasks.parse_task`), `check` / `:Logpose check` (toggles the to-dos
  on a line or range: checks them, or unchecks when all are checked; API edits, so `u` undoes),
  `promote` (moved from the removed `migrate.lua`).
- `:Logpose done` only moves the task file you're in to Done; elsewhere it errors and points at
  `check`.
- Search scopes: `notes` (notes only), `tasks` (live task files), `todos` (checkboxes);
  `archives` removed. `open`/`done` apply to tasks (status) and to-dos (checked); `status:` and
  `blocked` to tasks.
- Today: a `## Tasks` part (in progress, blocked, due soon) and a `## Notes` part (meetings
  today, to-dos left in today's note, overdue action items, recently edited).
- Projects screen: `o` lists the project's open to-dos beside `t` (tasks) and `f` (notes).
- Keymap preset grouped as notes, tasks and to-dos (`x` checks a to-do, `X` finishes a task,
  `o` open to-dos); the edit form's title names what it edits (`Edit task · …`).
- Removed: INBOX.md, DONE.md, `tasks.mode`, `:Logpose migrate`, section archives
  (`dirs.inbox/done/journal_entries/done_entries`, `affixes.done_*`, `archive.*_title`,
  `section_order`, `standup.include_done`) and the markdown section-document helpers.
  `:Logpose archive` moves done tasks only. Reports list "Done tasks" and "Open to-dos older
  than N days".

## C2 — Notes screen (1.22.0)

**Goal.** Tasks have the board; notes had only search. Give notes a screen to browse.

**Design** (`notes/browse.lua`, `:Logpose notes [filters]`)
- `collect(root, { project, filter })`: `kind == "note"` items in scope (the project by
  `project:` or a `#project` tag, so tagged daily notes count) matching the find filters, newest
  first by date (or mtime when undated), each with its open to-do count and the number of tasks
  linked with it (`links.related`, inverted).
- `build(state, entries, width)`: `# Notes · <project title | all projects>`, a filter line,
  then sections by type (Meetings, Topic notes, Daily notes, Project pages, Other notes) or by
  project (`g`; "No project" last; rows prefixed with the meeting type or file type). Rows:
  date, title (a daily note's weekday), `☐ N to-dos`, `→ N tasks`, `◆ project` (all-projects
  view grouped by type). The title column fits the longest title shown (12–48 cells). Sections
  show `M.SHOWN` (8) rows and a `… N more` row; headings fold.
- Keys: `<CR>` (open / fold / show more), `e` (edit form, re-rendering on save), `/` (filter
  prompt with find-filter completion), `p` (this project / all), `g`, `z`, `n`, `d`, `b`, `r`,
  `q`, `?`. Re-renders on `BufEnter`, keeping the cursor on the same note.
- Default scope is the active project (`project.resolve`); the projects screen's `f` opens it
  for that project. Keymap preset: `<leader>jl`. Highlights `LogposeNotes*`.

## C3 — New-note forms (1.23.0)

**Goal.** Set a note's frontmatter (tags above all) while creating it, as the new-task form does
for tasks.

**Design**
- `fields.load_new_note(root, kind, defaults)`: `meeting` (`type`, `title`, `date`, `project`,
  `attendees`, `tags`; first type, today, the active project) or `topic` (`title`, `project`,
  `tags`). `model.new` with a non-task kind.
- A new meeting's `title` follows its type (`meeting.title_for(key, field)`): empty → the type's
  title; another text → replaces it (series unchanged); for a type with a `prompt` it's the
  answer (`input`: a 1:1's person, an ad-hoc title) and can't be empty. `fields.meeting_title`
  sets the hint (`r.hints.title`, which the form prefers over `HINTS`), the note (`→ 1:1 Ana`)
  and `r.meeting`. Title candidates: people for person types, past titles of the type otherwise.
  Type candidates follow `meeting.types()` order.
- Preview (`new_effects(model, r, ctx)`): for a meeting, `fields.build_meeting` runs
  `meeting.build` (cached in the form's ctx by its inputs) to say the path, the daily-note link,
  and what the series carries over (`carry over N open to-dos from <title> (<date>)`, or `link
  the previous …`); an existing file → `open the existing …`. Topic: the path, project, tags.
- `meeting.build(..., extra)`: `extra.title` overrides the title (and slug), `extra.tags` adds
  `tags:`. `meeting.write(root, note, no_open)` (was the local `write_and_open`). `topic.note`
  takes `{ project, tags, open }` and returns `path, cursor, existed`; `topic.note_path`.
- Saving (`save.create_note`) creates the note without opening it; the form then closes itself
  and opens the note at the template's cursor. A note that exists is opened untouched.
- Entry points: `:Logpose meeting` without a type (a date-only argument prefills `date`),
  `:Logpose note` without a title, the notes screen's `a` (by section), `n`, `m`
  (`edit.open_new_note`). The edit form for existing meetings gains `tags`.

## C4 — Promotion, both ways (1.24.0)

**Goal.** "Promote" moves things up a level, and both ends link to each other: a to-do becomes a
task, a task's write-up becomes a note.

**Design**
- To-do → task (`todos.promote`): unchanged task creation (`From: [[note]]` in its body), but the
  to-do keeps its text and gains an indented `→ [[task|task]]` line under it (it used to be
  replaced by the link; a line of its own keeps long items within markdownlint's limit), so an
  action item keeps its `@owner` and `due:` and stays in `:Logpose actions`. A to-do inside a
  task file can be promoted too.
- Task → note (`notes/from_task.lua`): `:Logpose promote` in a task file not on a to-do (or with a
  range), `N` on the board (`actions.to_note`). `M.rows(lines, l1, l2)`: the body rows without
  the `## Log` and `## Notes` sections and `From:` lines, blank ends trimmed. The new-note form
  (`load_new_note(root, "topic", { from_task = info })`, titled "Note from task") adds a
  `content` field (`copy` | `move`, a CHOICES field). Preview: create or add to the note, `copy|move
  the task's write-up (N lines; ## Log left out)` or `the N selected lines`, `link the note and
  the task to each other`. `M.apply`: the note gets `From: [[task]]` + the write-up (a new note
  via `topic.note(..., { body })`, an existing one at its end); the task gets `- [[note]]` under
  `## Notes` (created before `## Log`), and with `move` loses the write-up rows (recomputed from
  its current lines). The board's `✎` count picks the note up through `links.related`.

## C5 — People suggestions (1.25.0)

**Goal.** Suggest the right person while typing attendees, wherever that happens.

**Design** (`people.lua`, `completion/init.lua`)
- `people.known(root)`: the index's people (count, and involvement per project) merged with the
  list file `people.md` (replaced by people pages in C6).
- `people.match(people, query, project)`: `plain()` (lowercase, Latin accents stripped) on both
  sides; rank 1 the name or handle starts with it, 2 a word of the name does, 3 it's inside;
  then the project's people (by involvement there), then overall involvement. Used by the edit
  form (attendees, `with`, a person-type meeting's title; items carry `equal = 1` and the menu is
  re-asked on `TextChangedP`, so Vim doesn't narrow it by prefix), the `customlist` prompts
  (`LogposeCompletePeople`, without names already typed) and the note sources.
- `completion.items(line, col, row, bufnr)` for blink.cmp / nvim-cmp: `[[` → link items (now
  notes and tasks); in the frontmatter, an `attendees:` line (after `[` or a comma, names already
  there left out, quoted for YAML when needed) or a `with:` line → people; `@partial` after a
  space or punctuation → `@slug`. The note's `project:` ranks. `filterText` adds the plain
  spelling so the plugins' own fuzzy filters match without accents. Triggers `[`, `@`, `,`; the
  cmp keyword pattern also takes `@handle` and words.

## C6 — People pages (1.26.0)

**Goal.** A compendium of the people you work with: a page per person (name, role, how to reach
them, your notes about them) that the rest of logpose knows about, so completion, filters and
`gx` treat "Ana", `@ana` and "Ana López" as one person.

**Design** (`people/init.lua`, `people/screen.lua`, `people/rename.lua`)
- Storage: `people/<slug>.md` (`dirs.people`). Frontmatter `name`, `aliases` (list), `role`,
  `projects` (list) and one key per way to reach them; the body is free notes (no heading: the page's title is `name`). The
  index gives these files `file_type = "person"`, `kind = "person"`, the title from `name` and the
  raw frontmatter as `fields`. `people.md` (`people.file`) is gone.
- Ways to reach people are configured, not hard-coded: `people.contacts = { key = { label, show,
  open, order } }`. `show` and `open` are templates over `{value}` (`@{value}`,
  `mailto:{value}`, `slack://user?team=T0&id={value}`). The default is `email` only; Slack,
  Teams, Matrix, a phone… are a config entry, so moving to another chat app is a config change.
  Keys may not clash with the page's own keys. A page's keys not in the config still show (by
  key) and are kept.
- `people.known(root)`: pages first (each with `slugs`: file stem, name and alias slugs), then the
  index's people merged into a page when any slug matches; counts and per-project involvement
  from the index (a page's `projects` count too). `people.find` resolves any name, alias or
  handle; `people.expand(slug)` gives every slug of that person, so `person:`/`@` filters match
  all of them. `people.match` (C5) also ranks aliases.
- Forms: `edit` on a person page shows name, aliases, role, projects and every configured
  contact; the new-person form (`kind = "person"`) creates the page (`people.create`) and opens it
  below the frontmatter. Email is checked for an `@`.
- `:Logpose people [filter]` (`<leader>ju`): people with a page (role, contacts as shown, `met`
  latest meeting, open to-dos owned, projects), most recently met first; then "In your notes, no
  page yet". `<Tab>` expands meetings, open to-dos, tasks and notes involving them (`<CR>` opens
  one); `<CR>` opens the page (or the form to add one), `e` edit, `a` add, `m` 1:1 (the first
  person-type meeting type), `y` copy / `o` open a contact (`vim.ui.select` when several), `R`
  rename, `/` filter (name, alias, role, project), `p` this project / everyone.
- `:Logpose person [handle]`: their page, or the form to add one. Completion offers handles.
- `gx` on an `@mention` or a name on an `attendees:`/`with:` line opens the person's page when
  there is one; otherwise the usual `gx`.
- `:Logpose find people` shows display names with role, first contact and how much involves them
  (with filters, only people involved in the matches); a page-only person opens their page.
- `:Logpose rename-person[!] handle New Name` (or `R`; without a new name it asks): the page moves
  to the new slug (links follow, via `maintenance.rewrite_links`), its `name` changes and the old
  name joins `aliases`; attendees/`with:` entries and `@mentions` that used the old name or
  handle are rewritten (other aliases are left alone: they still resolve). Same preview/confirm as
  `rename-tag` (`maintenance.confirm_and_apply`).

**Possible future work** (not planned yet)
- ~~Carry a person's open "## Next 1:1" items into the next 1:1's agenda~~ (done in 1.33.0, C11).
- Merge two people (`M` on the screen): fold one page into another, combining aliases, contacts
  and notes, and rewrite references like a rename.

**Tests** (`test_people.lua`, `test_people_screen.lua`)
- Pages and aliases merge with mentions; filters expand aliases; the form creates a page with
  contacts; the screen's sections, details, filter, project toggle, copy/open contacts, 1:1;
  `:Logpose person`; `gx` on a mention and an attendee; rename moves the page and rewrites
  attendees, `with:`, mentions and links.

## C7 — To-dos and their tasks in step (1.27.0)

**Goal.** A to-do made into a task (`:Logpose promote`) and the task finish and reopen together,
so an action item doesn't stay open after its task is done.

**Design** (`sync.lua`, `todos.linked`)
- The tie is the `→ [[task]]` line under the to-do (indented under it, before the next item at its
  level). `todos.linked(lines)` finds them; the index stores it on the to-do (`task_link`,
  `task_link_text`).
- Task → to-dos: `taskfile.set_status` (board moves, `:Logpose done`, the form) calls
  `sync.set_todos(root, task, done)` when the status goes in or out of Done. It finds the notes
  with linked to-dos from the index (plus buffers with unsaved changes), resolves only those
  links, and checks or unchecks with `fs.update_lines(…, { raw = true })`: no `modified:` bump,
  and a modified buffer is edited instead of the file.
- To-do → task: `:Logpose check` passes the rows it changed to `sync.todos_changed`. Checked: a
  task at or past `board.start` moves to Done; one before it asks (`vim.ui.select`); "leave it"
  is remembered for the session (`sync.declined`). Unchecked: the task goes back to the column
  before Done, from its `## Log` (`X → Done`), else `board.start`.
- Hand edits: a `BufWritePre` autocmd compares the buffer with the file on disk. A task file whose
  status crossed Done, and linked to-dos whose box changed, are synced after the save. Re-syncing
  what is already in step does nothing, so there are no loops.
- Board undo/redo: after restoring task files, tasks whose Done-ness changed re-sync their
  to-dos (the notes aren't part of the undo snapshot).
- Safety net: `index.build` counts an open linked to-do as checked (`done_by_task`) when its task
  is done, for edits made outside Neovim.
- Carrying over (meeting series, standup Today) copies the `→` line with the to-do, so the new
  copy stays tied; the old one becomes `[>]` and is no longer a to-do.

**Tests** (`test_sync.lua`): done/reopen from `:Logpose done`, the board with undo/redo, `check`
both ways with the column from the log, asking for unstarted tasks, hand edits saved, unsaved
buffers, the index safety net, carrying over.

## C8 — Filter language and lists (1.29.0)

**Goal.** Meetings, notes and people browsed like tasks are on the board: grouped, filtered by
anything in their frontmatter (with `and`, `or`, `not`), and changed by moving them.

**Design: the filter language** (`query.lua`)
- `parse(args, today, lenient)` tokenizes the joined arguments (`(`, `)`, `"quoted text"`) and
  builds an expression: `or` of `and`s of factors; a factor is `not`/`!`, a leading `-`
  (not before a digit, so `-7d` stays a word), `( … )`, or a filter. `and` is implicit (or
  written `and`/`&`); `or`/`|`. Lenient mode skips invalid or half-typed filters and unbalanced
  parentheses; strict mode raises.
- Filters: the old ones (project, tags, `type:`, open/done, since/until, week/sprint, section,
  person/`@`, status, blocked, words) plus any frontmatter field `key:value` (contains, case and
  accents ignored; lists match any element), `key>=v` `>` `<=` `<` (dates and numbers), ranges
  `key:a..b`, `key:*`/`has:key`/`no:key`. Date fields (`date`, `due`, `done`, `created`,
  `started`, `modified`) and date-looking values compare as days; a month or year means its
  whole span (`date<=2026-10` includes the 31st). `attendees:`/`with:` match a person by any of
  their names (`people.expand`) or part of one. `type:` also matches the kind of note
  (`daily`, `meeting`, `topic`, `project`, `task`, `person`).
- Items carry `fields` (the file's frontmatter; a to-do or line, its note's), so fields work in
  every scope. `q` is `{ expr }`; `match`, `filter`.

**Design: lists** (`lists/init.lua`, views `lists/meetings.lua`, `lists/notes.lua`,
`lists/people.lua`; `lists/common.lua` for shared pieces)
- One engine renders a view: entries (`collect`), filtered by project scope and the filter,
  sorted (`sorts`), grouped (`groupings[i].of(e)` → groups; an entry may be in several),
  group headings with every row (1.30.2: no "… N more" rows to expand), `<Tab>` details,
  folding.
- Moving (`m`, `<`, `>`) calls the grouping's `move(s, e, from, to)`, which writes the note
  through `edit.save.note` (a meeting's project moves its file and fixes links; tags and
  `projects` lists swap `from` for `to`). Groupings without `move` (week, month, series, last
  met, page, type of note) refuse with a message. `targets` lists where to go, `ask` adds
  "new…".
- Meetings: by week (default), type, project, series. Notes: topic notes and project pages
  (archived projects' pages left out); daily notes / meetings only when the filter names
  `type:daily` / `type:meeting`; by type, project, tag, month; the date shown is `date:`, else
  `created:`, else the file's time. People: `people.known` entries with a synthesized item
  (text = name, role, aliases; tags = projects; people = slugs; date = last met; fields = the
  page's), by page, project, role, last met; keys `1`, `y`, `o`, `R`.
- They replace the notes screen (`notes/browse.lua`) and the people screen
  (`people/screen.lua`); `K` (peek) moved to `util/peek.lua`, shared with the board.

**Tests** (`test_query.lua`, `test_lists.lua`, `test_lists_people.lua`): the language (or, not,
parentheses, fields, people, dates, ranges, lenient parsing), each list's rows, details,
groupings, filters and moves, projects screen `f`.

## C9 — Discoverable filters, polished lists (1.30.0)

**Goal.** The filter language can be learned while using it, and the lists read at a glance.

**Design**
- `filter/init.lua`: `complete(token, root)` → `{ word, abbr, menu }` for the word being typed:
  filter names with a description (and the frontmatter keys in use), then values by key:
  projects, tags, people (by any part of the name, inserted as handles), meeting types and kinds
  of notes, board columns, sections, field names (`has:`/`no:`), dates with what they mean today
  (`today`, `-7d`, this month, a range), or a field's values in the journal, most used first. A
  leading `-` is kept. `CHEATSHEET` / `cheatsheet_lines()` for help windows. `:Logpose find`
  completion uses it for values.
- `filter/bar.lua`: a one-line window under the list or board (a split since 1.34.0, see C12).
  `on_change` re-applies the filter as you type (deferred 40 ms) and returns a count shown on the
  lower edge with the ignored words (lenient `query.parse`'s skipped) and, when empty, examples.
  Our own popup (`vim.fn.complete`, `completeopt=menuone,noinsert,noselect` while open; blink and
  nvim-cmp off in the buffer), re-asked on every change, not re-offered after `<Esc>` closes it
  until the text changes; `<Tab>`, `<CR>` (accept a selected item, else keep the filter), `<Esc>`
  (close the menu, else restore), `<F1>` (cheat sheet). Leaving the window keeps the filter.
- `util/help.lua`: help floats (`open`, `keys(rows)`, `with_filters`) for the lists, the board and
  the projects screen, replacing notifications.
- Lists: the title, scope, filter and "N meetings · by week · newest first · ? help" move to the
  winbar (like the board); groups are `▾ Label  N` (`▸` folded); dates in words (Today,
  Yesterday, Wed 14 Oct); details drawn as a tree (`├`, `└`); empty results say what to do;
  `<BS>` clears the filter (board too).

**Tests**: completion items (`test_lists.lua`), the bar (live list, menu, count, ignored words,
`<Esc>` restores, `<BS>` clears), help windows, the board's bar.

## C10 — The standup on the today screen (1.32.0)

**Goal.** One place for the start of the day, and a standup that needs no upkeep: the old
standup read Yesterday/Today/Blockers sections the daily note had to keep filled in (most notes
stayed empty), lost blockers overnight and ignored meetings and work that didn't reach Done.

**Design**
- `standup.collect(root, iso)`: Yesterday covers `prev_workday(iso)`..`iso - 1`: tasks with
  status moves in their `## Log` in that range (first from → last to; created ones "new · X";
  moves that end where they started are dropped; done tasks without a log by `done:`), meetings
  dated then, checked to-dos in daily notes dated then (not those checked because their task
  is done). Today: tasks in the start column or due on or before `iso`, today's meetings, open
  to-dos of today's daily note (or, before it exists, the previous note's, which it will carry).
  Blockers: blocked tasks (reason), lines under `## Blockers` in that same note. Items carry a
  project (a daily note's line: its first #tag that names a project), sorted by project.
- `standup.markdown(s)` (grouped by project unless `standup.group_by_project = false`),
  `standup.copy`. `:Logpose standup` opens the today screen on `## Standup`; `!` copies;
  a date shows that day's in a scratch split.
- Today screen: `## Standup` (Yesterday · since …, Today, Blockers), then `## Coming up` (due in
  1–3 days, overdue action items, recently edited). `y` copies the standup.
- Daily notes: template `# {date} daily notes` + `## Notes`. A new note gets the previous note's
  open to-dos from any section (with their `→ [[task]]` lines) under `## To-dos`, marked `[>]`
  there, and its `## Blockers` lines (`daily.carry_over`, `daily.mark_carried`). Opening a new
  note puts the cursor a blank line below the last heading; saved untouched, those blank lines
  are dropped.

**Tests** (`test_standup.lua`): the collected standup (logs, meetings, to-dos, due, blockers,
Monday → Friday), the today screen and copying, `:Logpose standup` forms, carrying to-dos and
blockers, options.

## C11 — Next 1:1 items; screens share their plumbing (1.33.0)

**Next 1:1** (`people/agenda.lua`)
- A person's page may have `## Next 1:1`; its non-blank lines are items (`find`, `items`).
  `add(page, text)` appends `- text` (kept as written when it's already a list item), creating
  the section at the end of the page when missing. The people list shows
  `✎ N for the next 1:1` and the items in `<Tab>` details; `n` asks for one.
- `meeting.build`: for a type with `person` and a `with:` that resolves to a page with items,
  the items go into the body under `## Topics` or `## Agenda` (or a new `## Agenda` after the
  title), the cursor shifting below them; `note.agenda = { page, items, name }`.
  `meeting.write` then removes those lines from the page (only lines still there, so edits
  made meanwhile survive) and says how many came along. The form and `:Logpose meeting 1on1`
  both go through `build`/`write`.

**Screens** (`util/screen.lua`)
- `draw(buf, ns, lines)`: chunks → text (trailing spaces dropped), locked and unmodified, with
  highlights clipped to the text. Used by the lists, the projects screen, today and help windows.
- `links(map)`: default highlight links (lists, the edit form).
- `leave(buf, win?)`: back to the buffer you came from, or an empty one (lists, projects, today,
  the board).

**Tests**: `n` adds (twice, a ready-made list item kept as is), the row counts them, a 1:1 takes
them under `## Topics` and empties the page; a template without Topics gets `## Agenda`.

## C12 — Lists across the window; the filter bar below (1.34.0)

**Goal.** Rows use the width a wide screen gives them without getting lost, and filtering never
hides the results.

**Lists as tables** (`lists/init.lua`)
- A view gives `columns` (`{ key, max?, min?, flex?, hl? }`) and `cells(e, ctx)` → `{ [key] =
  string | chunks }` instead of `row`. `M.widths(columns, cells, avail)`: each column as wide as
  its longest cell (up to `max`; empty columns dropped); room left over goes to the `flex`
  columns (title, name), so the rest sit at the right edge; short of room, `flex` columns shrink
  to `min` (12), then columns go from the right, then flex shrinks further (6). Gap 3.
- Content width = `min(window - 1, lists.max_width)` (160); a wider window centres it (`s.margin`
  spaces before every line; cursor columns follow). Re-laid out on `VimResized`/`WinResized`.
- Meetings: day · type · title (flex) · attendees · activity (`☐ open · → tasks`) · project.
  Notes: day · title (flex) · activity · project · tags. People: name (flex) · role · reach ·
  met · activity (open, next 1:1, mentions, same as) · projects.
- Banding: every other entry row in a group (`lists.bands`, default on) gets `LogposeBand`
  across the content width. `screen.draw` takes `line.band = { hl, from, width }`: a highlight
  from byte `from` to the text's end, then inline virtual spaces to `width`, so the buffer text
  is unchanged. `screen.band_hl()` works out `LogposeBand` from `Normal` (5% towards the
  foreground; `CursorColumn` without colours), recomputed on `ColorScheme` unless you or your
  scheme set it. The cursorline wins over the band.

**The filter bar below** (`filter/bar.lua`)
- `nvim_open_win(buf, true, { split = "below", win = parent, height = 1 })`, `winfixheight`; the
  prompt is the `statuscolumn` (`Filter people › `), the status (count, ignored words, hints)
  right-aligned virtual text (`M.status[win]` for tests). `pumheight` 10 while open, so the
  menu (opening upwards) covers only the bottom of the list.
- The menu opens by itself on an empty bar (on `InsertEnter`) and while a word is typed; between
  words it stays shut (`<Tab>` opens it). `TextChangedI` on entering Insert mode (nothing typed)
  is ignored.

**Tests**: rows as cells (`cells()` helper in `test_lists.lua`), banding on alternate rows, a
260-column window centred and capped, a 50-column one keeps the name; the bar is a split below
the list with its top in view, no menu between words, `<Tab>` opens it, closing leaves one window.

## C13 — Completion in notes with no setup (1.35.0)

**Goal.** `@` in a journal note offers your people whatever completion setup you have, with
nothing to configure.

**Design** (`completion/init.lua`)
- `setup_autocmd()` (from `plugin/logpose.lua`): on `FileType markdown`, `attach(buf)` for notes
  inside the journal (`fs.inside`, once per buffer). On the buffer's first `InsertEnter`, scheduled
  (after plugins that load on InsertEnter have set up):
  - blink.cmp loaded (with `add_source_provider` / `add_filetype_source`, 1.4+): add the
    `logpose` provider unless `sources.providers.logpose` exists, and add it for markdown
    unless `sources.default` or `sources.per_filetype.markdown` lists it. Once per session.
  - nvim-cmp loaded: register the source and `cmp.setup.buffer` with the current sources plus
    `{ name = "logpose" }`, unless they have it.
  - neither: Neovim's menu. `TextChangedI` → `items()` → `vim.fn.complete(start + 1, words)`
    (`word` = the inserted text, `abbr` the name, `menu` the description); `completeopt` is
    `menuone,noinsert,noselect` while in Insert mode in that buffer and restored on
    `InsertLeave`. Skipped if a completion plugin loads later.
- Items are unchanged (`items(line, col, row, bufnr)`).

**Tests** (`test_people.lua`): `@lop` opens Neovim's menu with `@ana-lopez` / `Ana López` and
inserts it, `completeopt` restored; a stand-in blink.cmp gets the provider and the markdown source
once, not outside the journal; a config that has them is left alone; a stand-in nvim-cmp gets the
buffer source. Checked by hand against blink.cmp 1.10.2.

## C14 — New meetings start as Ad-hoc (1.36.0)

`default_meeting_type = "adhoc"` (config): the type the new-meeting form starts on.
`meeting.default_type()` returns it when it's an enabled type, else the first by `order`. A type
given (`:Logpose meeting retro`, `a` in a list grouped by type) still wins.
**Tests**: the form starts on `adhoc`; another value is used; an unknown one falls back to the
first type.

## C15 — Dialogs keep the focus (1.36.1)

`util/modal.lua`: `guard(win)` pushes a dialog window on a stack (popped on its `WinClosed`).
One `WinEnter` autocmd: when a dialog is open and a non-floating window gets the focus, the focus
goes back (scheduled, if it's still elsewhere) to the newest dialog. Floating windows are left
alone (pickers, completion docs, another dialog). Guarded: the edit form, peek, help windows.
`form.show` with a form already open focuses that one, warns and returns its window.
**Tests** (`test_edit.lua`): `nvim_set_current_win(board)` and `<C-w>w` come back to the form; a
second `edit.open` leaves one form; a float takes the focus; after `q` the windows are free; peek
and help do the same.

## C16 — Project docs (1.37.0)

**Goal.** A personal wiki that lasts: lasting knowledge in `notes/`, linked to projects; what
only makes sense inside one project (decisions, specs, runbooks) in that project's folder,
`projects/<project>/`, next to its page (kept as `projects/<project>.md` for Obsidian).

**Design**
- `doc_types` (config, like `meeting_types`): `decision` (`statuses` proposed, accepted,
  superseded, rejected), `spec`, `runbook`, `doc`; templates `decision.md`, `spec.md`,
  `runbook.md`, `doc.md` (markdownlint-clean).
- `index.file_type`: a file directly in `projects/` (or `projects/archive/`) is a page
  (`project`); anything deeper is a `doc`. `index.doc_project(path)`: the folder's name (under
  `archive/` too); a doc's `project` falls back to it.
- `notes/doc.lua`: `types`, `spec`, `default_type`, `dir`, `path` (`<slug>-2.md`… when taken),
  `create(root, { type, title, project, tags, status })` (frontmatter `title`, `type`,
  `project`, `status` when the type has statuses, `tags`, timestamps), `move(root, path, to)`
  (frontmatter, every link via `maintenance.link_pair`/`rewrite_links`, the emptied folder
  removed), `command` (`:Logpose doc [type] [title]`, the form), `complete`.
- Form (`kind = "doc"`): new fields `type, title, project, status, tags`; editing `title, type,
  status, project, tags`. `fields.doc_checks`: a project is needed; `status` must be one of the
  type's (a new one: empty means the first, as a hint). Candidates: doc types; statuses of the
  type typed. Effects: "create projects/acme/x.md, a decision of acme"; "move the doc to
  projects/billing/, fixing N links to it". `save.note` moves a doc whose project changed.
- Notes list: docs grouped by type (`doc:<type>`, "Decisions", order after topic notes; a
  type's `plural` overrides), the status in the activity column; `a` under a doc type opens the
  doc form; `m` to No project refused. `notes`/`topics` search scopes include docs.
- `maintenance.plan_project`: `plan_folder` for both the meeting folder (files) and the docs
  folder (files and folders); merging moves the contents and removes the emptied folder.
- `fs.reload` and the moves keep `v:errmsg` as it was (a markdown ftplugin's silenced unmapping on
  reload set E31, which a mapping's caller sees as an error).
- Keymap `<leader>jD`.

**Tests** (`test_docs.lua`): the form (first type, project needed, status hint, preview, file and
frontmatter, cursor in Context); type and status checks, a type without statuses; the index
(page vs doc, project from the folder, `type:decision`); moving to another project (file, link,
empty folder gone, no project refused); the notes list (groups and order, status, `a`, `m`);
rename and merge move the folder and its contents.

## C17 — Project pages as hubs (1.38.0)

**Goal.** The project page is where browsing a project starts, in Neovim, Obsidian or GitHub.

**Design** (`projects/hub.lua`)
- `lines(root, project, page, items)`: nested list items, links written from the page
  (`link.make`, `link_style`): `- Decisions` (doc types in order, labels pluralised; unknown types
  by key) with `  - [[…|Title]] · status`; `- Notes`: topic notes with the project, and topic
  notes with a link resolving to the page; `- Meetings (N)`: the latest `MEETINGS` (3) with their
  date. Docs under `projects/archive/` are left out. nil when there's nothing.
- `with_section(lines, section)`: replaces what's between `<!-- logpose:hub -->` and
  `<!-- /logpose:hub -->`, or appends `## In this project` and the block at the end.
- `update(root, project, items?)` → "updated" | "same" | "busy" (the page has unsaved
  changes) | "nothing" (nothing to list, no section yet; "- Nothing yet" keeps an existing one) |
  "no page". Written with `raw` (no `modified:` bump) and only when it differs.
- `update_all(root)`: every project with a page. `schedule()`: `index.clear_cache` (every
  logpose change, and `BufWritePost` of any note) restarts a 300 ms timer; it fires
  `update_all` when `projects.hub` is on, with our own writes not rescheduling.
- `:Logpose hub [project]` (the page or doc you're in, else the active project) and
  `:Logpose hub!`.
- `lint-output.lua` runs `:Logpose hub!` so the section is markdownlint-checked.

**Tests** (`test_hub.lua`): the exact section (docs by type and status, notes with the project
or linking to the page, the latest 3 meetings of 4), `modified:` kept, a second run leaves the
file alone; the section replaced in place with text after it kept; a new doc shows up on its own;
a page with unsaved changes waits until saved; nothing to list: no section; `hub = false`.

## C18 — Links in the notes list; docs become lasting notes (1.39.0)

- Notes list `<Tab>` (`details(e, s)`): after the to-dos and tasks, `← Title  linked from
  path` (each linking note once, opening at the link) and `→ Title  links to path` (each target
  once; an unresolved one `→ raw  missing`, opening at the link).
- `doc.promote(root, path)`: `relocate` (shared with `doc.move`: frontmatter changes, a body
  transform, every link via `link_pair`/`rewrite_links`, the emptied folder removed) to
  `topic.note_path(title)`, with `project`, `type`, `status` removed and
  `Started in <link to the project page>.` as the first body line (so the hub keeps listing it:
  a topic note linking to the page). `promote_ask(root, path, bang, done)` asks with
  `vim.ui.select` unless `bang`.
- `:Logpose promote[!]` in a doc (not on a to-do) promotes it (refused with unsaved changes);
  `P` in the notes list on a doc, the cursor following it.

**Tests** (`test_docs.lua`): promote moves it, buffer follows, frontmatter, the `Started in`
line, a link elsewhere fixed, the message; `<Tab>` shows linked-from, links-to and a missing
link; `P` moves it and keeps the cursor on it.

## C19 — Archived projects move to projects/archive/ (1.40.0)

- `project.set_archived` sets or removes the flag, then `move_archive(root, name, archived)`:
  the page (`projects/<name>.md` ↔ `projects/archive/<name>.md`) and the docs folder move, every
  link to either rewritten (`link_pair` for the file and the folder); restoring the last one
  removes the empty `archive/`.
- `project.pages` reads `projects/archive/` too (`archived` and `in_archive` set; a page outside
  wins); `page_path(root, name)`. `topic.project_page`, `doc.dir` (an archived project's docs go in
  its archived folder), `doc.promote`, `maintenance.plan_project` (an archived project renamed
  stays in the archive) and the hub use them. The hub of an archived project isn't touched
  ("archived").
- `index.in_project_archive(path)`: the notes list and `links.candidates` leave archived pages
  and docs out; search and filters still find them; `index.file_type` and `doc_project` already
  understand `archive/`.

**Tests**: `test_docs.lua` (archive and restore: files, links, index, notes list, completion,
filters, `doc.dir`, `project_page`; renaming an archived project), `test_projects.lua` (`D`/`U`).

## C20 — Fixes from a code review (1.40.1)

- **Archive never replaces a file.** `archive.plan` also lists `conflicts`: archive paths that two
  tasks would share (the same name in different folders under `tasks/`) or that exist already.
  `:Logpose archive` reports them before the preview and `execute` refuses them, so nothing
  moves. A move that still fails says how many tasks were archived, and the index hears of them.
  **Tests** (`test_archive.lua`): the same name in two folders, a file already in the archive, a
  failed move, the conflict reported before the preview.
- **Promote never leaves a task behind.** `todos.promote` refuses in a buffer that can't change
  (`'modifiable'` off) before it makes the task, and takes the task back (deletes the file) if
  the `→ [[task]]` line still can't be added. **Tests** (`test_taskfile.lua`): a
  `nomodifiable` note; a failing `nvim_buf_set_lines`.
- **No completion in code blocks.** `completion.items` offers nothing on a row inside a fenced
  code block (`markdown.code_rows`), so `@decorator` and `[[` in code don't open the menu. The
  rows are only scanned when there is something to offer. **Tests** (`test_people.lua`): `@` and
  `[[` in a fence offer nothing; after it they do.
- **A `due:` that isn't a date is reported.** `taskfile.from_text` returns the `due:` words it
  couldn't read (they stay in the title, as before) and `taskfile.due_warning` words the warning;
  `:Logpose capture` and `:Logpose promote` show it after their message. **Tests**
  (`test_taskfile.lua`): `from_text`, `due_warning`, capture and promote with `due:tomorow`.
- **The board's block prompt says Enter gives no reason** (`Blocked by (Enter for no reason): `);
  an empty reason still blocks (`blocked: yes`, shown as "blocked"). **Tests** (`test_board.lua`).
- **`:checkhealth` says more.** An error when the journal root can't be written to
  (`uv.fs_access(root, "W")`), and the journal's size: notes and tasks, and how long a fresh
  `index.build` took (`index.forget_build()` first). **Tests** (`test_health.lua`).
- **CI jobs time out** after 10 minutes (`timeout-minutes`), so a stuck child Neovim can't hang a
  run.

## C21 — Daily notes that keep to their day; previous/next links (1.41.0)

**Goal.** Daily notes and meeting series read as a chain you can follow, and making or visiting a
note never moves work out of the day it belongs to. Before, any new daily note carried over from
the note before it: peeking at tomorrow (`next`), planning a meeting for a later day or stepping
back over a day off made a note that took today's open to-dos (or copied blockers into a day
nobody worked).

- **Only today's note carries over.** `daily.ensure` carries (and marks `[>]`) only when the note
  is for `date.today()`; a note for another day starts from the template. **Tests**
  (`test_standup.lua`): tomorrow's and an earlier day's notes carry nothing; today's still does.
- **`prev`/`next` move between the notes there are** (`daily.dates`), plus today's, from the
  note in the current buffer (or today): days without a note are skipped and no note is made but
  today's; past either end it says so. `workdays` no longer plays a part. Supersedes F1.2's
  workday stepping. **Tests** (`test_daily.lua`): Monday → Friday's note, stepping over gaps,
  `next` reaching today, both ends, from a buffer that isn't a daily note.
- **A meeting on a later day doesn't make that day's daily note.** `meeting.link_in_daily` skips
  a missing note dated after today; `daily.ensure` links the day's meetings (from the index)
  under `## Meetings`, after the carried sections, so a note made later still lists them
  (`meeting.daily_item` builds the line for both). The form's preview says "…, once that's
  made". **Tests** (`test_meeting.lua`, `test_new_note.lua`, `test_standup.lua`).
- **Carrying leaves code alone and keeps nesting.** `daily.open_todos` skips fenced code
  (`markdown.code_rows`) and indents a carried to-do two spaces per carried to-do it sat in (one
  under a to-do that stays behind moves up a level); `daily.blockers` ignores headings in code and
  carries a code block under `## Blockers` whole. **Tests** (`test_standup.lua`).
- **Previous/next links, in the frontmatter** (`notes/chain.lua`): `previous:` and `next:` hold
  links (quoted: `"[[daily/daily-2026-10-13|Tue 2026-10-13]]"`, labels `Ddd YYYY-MM-DD`), after
  `series` and before the timestamps (`chain.ORDER`; `frontmatter.set` now orders the keys of a
  new frontmatter by rank too). `daily.ensure` links the notes around the new one
  (`chain.daily_neighbours`) and points them at it (`chain.link_neighbours`: a raw update, so
  `modified:` stays; an unsaved note is changed in its buffer). The index counts the two keys'
  links (backlinks, `:Logpose links`); `gx` follows them. `daily.links = false` turns them off.
  **Tests** (`test_daily.lua`, `test_frontmatter.lua`, `test_standup.lua`).
- **Series link both ways, in the frontmatter.** `meeting.build` puts `previous:`/`next:` after
  `series:` (`meeting.next`: the earliest later note of the series, for a note made after the
  fact) instead of the `Previous:` line; the body only gets `## Carried over`. `meeting.write`
  points the notes around it at it. The form's preview says "link the previous …" / "link the
  next …". `series.links = false` turns them off. **Tests** (`test_series.lua`,
  `test_new_note.lua`).
- **`:Logpose relink[!]`** (`chain.plan`, `chain.command`): every daily note (by date) and every
  dated meeting of a series (by date, then file), against the links it should have; changes go
  through `maintenance.confirm_and_apply` (preview, `!`, unsaved buffers refuse), written raw
  (`logpose.Change.raw`: `modified:` stays). A series note's old `Previous: [[…]]` body line
  (`chain.old_previous_row`) is dropped with the blank line after it. A stale link (a deleted
  note) is re-pointed or removed. Honours `daily.links` / `series.links`. **Tests**
  (`test_relink.lua`).

## C22 — Fixes (1.41.1)

- **Screens keep your file settings out.** `screen.window(buf, win, extra)` gives a screen's window
  `screen.WINDOW_OPTIONS` (no line numbers, sign, fold or status column, colour or cursor column,
  list characters or spell checking), local to the screen's buffer (`:setlocal`), and again in any
  window that starts showing it (`BufWinEnter`). The board's options build on it; the lists, today,
  projects, help windows, the edit form, the filter bar and previews (`ui.scratch`) use it. The
  lists set `wrap` and `cursorline` for the whole window, so a note opened from a list kept them.
  **Tests** (`test_screen_windows.lua`).
- **A journal reached through a symlink.** Neovim (0.12) names a buffer by its real path, so a
  journal set up through a symlink saw its notes as outside it. `fs.in_root(path, root)` writes a
  buffer's path from the root when it's inside (a plain prefix first, real paths when that fails)
  so it matches the index, links and `file_type`; `fs.canonical` resolves a missing file's folder.
  Used wherever a buffer's path comes in: `edit` (and its quickfix rows), `done`, `promote`,
  `check`, saving a task (`sync`), backlinks and links, `[[` completion, `gx` and `hub`. Project
  detection compares real paths when the paths as written don't match, both for "inside the
  journal" and for `projects.paths` and pages' `paths:`. **Tests** (`test_symlinks.lua`,
  `test_fs.lua`).

## C23 — Links survive every move (1.41.2)

Moving a note broke markdown links: they're relative to the note they're in, and
`maintenance.rewrite_links` matched them by their journal path after any `../`, so it missed links
to a note in the same folder or a parent's (a doc's `../acme.md`), and nothing rewrote the links in
the note that moved. Wiki links lost two cases too: renaming or merging a project left the
meetings' `previous:`/`next:` links (frontmatter) stale, and `:Logpose archive` updated no links.

- `rewrite_links(line, pairs, file)`: wiki links as before; each markdown link is resolved from
  `file`'s folder (`..` handled by hand, the same on Neovim 0.10), followed through the moves
  (`maintenance.moved_path`: a moved file, or anything under a moved folder) and written again
  relative to where `file` ends up. Notes moving together keep the links between them; the
  label, `#anchor`, title and `<…>` or `%20` are kept; URLs, headings and absolute paths are left
  alone; image links follow too. `link_pair` gives the absolute paths (`abs`) and can take the
  journal's files, so archiving many tasks walks the journal once.
- Every caller passes the file: project rename and merge (`plan_project`, which now rewrites
  frontmatter links too), archiving and restoring a project, moving a meeting (`move_meeting`) and
  a doc (`doc.move`, `doc.promote`: their own lines, before the promoted doc gets its "Started in"
  link), renaming a person.
- `:Logpose archive`: links to the tasks it moves, and the tasks' own, are rewritten before
  anything moves (a rerun after a failed move finds them pointing at the archive already); a note
  with unsaved changes stops it first. The message says how many notes were updated.

**Tests** (`test_moves.lua`): a journal whose notes link every way a move affects (same folder,
a parent's, across, frontmatter previous/next, a task's `From:`), each link labelled with its
target's title; after each of eight moves, in both link styles, every link must lead by its path to
the note its label names. A unit test covers the link forms. On the old code, every markdown case
failed, and the wiki ones for project rename, merge and `:Logpose archive`.

## C24 — The status in the daily note (1.42.0)

**Goal.** One place for the daily status: the daily note. The standup lived on the today screen,
worked out each time and gone once copied: nothing to edit, nothing kept, and a second place to
look besides the note you write in all day. Supersedes C10's standup and F6.

**Design** (`notes/status.lua`, `notes/daily.lua`)

- Today's daily note has `## Yesterday`, `## Today` and `## Blockers` (with `## To-dos` and
  `## Meetings` as before). A heading the template already has is filled where it is; a missing
  one goes after the title (Yesterday, then Today) or, for Blockers, after To-dos.
- **Generated lines** read `- project: <link> — note`: a link to a task, a meeting or (for a
  checked to-do) the daily note it was checked in, labelled with its title or text, then ` — `
  and what happened. Plain bullets, never checkboxes (they'd count as to-dos); a to-do's
  `#tags`, `@` and links are taken out of its text. The link is the line's identity: logpose
  rewrites the line, the rest of the section (your lines, the sub-bullets under a line) is yours.
- **Yesterday** (`prev_workday(iso)`..`iso - 1`): task moves from their `## Log` (or `done:`),
  meetings, to-dos checked in daily notes (not those made into tasks: the task speaks for them).
  Filled when the note is made, for any day up to today. `refresh!` rebuilds it: lines for what
  happened are rewritten or added, generated lines for what didn't are dropped.
- **Today** (today's note only): tasks in the start column, due by today, or done today
  (`→ Done`). On refresh every task line takes the task's current state, new ones are added and
  none are removed (a line you delete comes back while it's still true).
- **Blockers** (today's note only): blocked tasks with their reason. Your lines are carried over
  to the next note as before; generated ones aren't (they're worked out again). On refresh, the
  line of a task no longer blocked goes, unless you wrote under it.
- **Refresh**: on opening today's note (`daily.status.refresh = "open"`, or `"manual"`) and
  with `:Logpose daily refresh[!]`. A raw update (`modified:` stays), written only when the text
  changes; an unsaved note is changed in its buffer (`u` undoes it). In a past note only
  `refresh!` does something (Yesterday): Today and Blockers follow the board as it is now.
- **`:Logpose daily copy`** copies the status as written in the note: Yesterday, Today (with
  the open to-dos of `## To-dos`) and Blockers, links as their labels, sub-bullets kept,
  grouped by project unless `daily.status.group_by_project = false`.
- `:Logpose standup` is gone; the today screen keeps "Coming up" and `y` copies the status.
  `daily.status.enabled = false` leaves the three sections out.

**Tests** (`test_status.lua`): collecting (logs, meetings, to-dos, due, done today, blockers,
Monday → Friday, to-dos made into tasks), a new note's sections and order, template headings,
refresh (your lines and sub-bullets kept, states updated, deleted lines back, resolved
blockers dropped, unsaved buffers, past notes), carry-over skipping generated blockers,
copying (grouped, flat).

## C25 — Assignees and stakeholders on tasks (1.43.0)

**Goal.** Say who does a task and who cares about it. Tasks had no owner: every task was
implicitly yours, so a teammate's task you track looked like your own work, and the people
waiting on a task were only in its text. Action items already have an owner (`@owner`); tasks
get the same, plus the people to keep informed.

**Words.** The **assignee** does the work (one person). **Stakeholders** care about the outcome:
who asked for it, who to keep informed or ask for approval (a list). Meetings keep `attendees`
and `with:`; topic notes get neither.

**Design** (`taskfile.lua`, `index.lua`, `query.lua`, `edit/`, `board/`)

- Storage: task frontmatter `assignee: Ana López` (a name, like `with:`) and
  `stakeholders: [Bob, Carla]` (a list, like `attendees`). Names resolve through `people.find` /
  `people.expand`, so "Ana", `@ana` and "Ana López" are one person. `taskfile.KEYS` gains both
  after `project`, written only when set; existing files need no migration (`set_field`, and the
  form's save, add a missing key in order). `logpose.Task` and the index's task items gain
  `assignee` and `stakeholders`. `people.FIELDS` lists the keys naming people (attendees, `with`,
  assignee, stakeholders) for the index, filters, completion, `gx` and rename.
- Mine (`people.is_mine`): a task is yours when its assignee is `me` (any of your names) or it
  has none (`tasks.unassigned_mine = true`, the same rule as `actions.unassigned_mine`). New tasks
  are unassigned, so a journal kept alone sees no change.
- Index: a task's `people` include its assignee and stakeholders, so `@ana` / `person:ana` find
  tasks for either reason.
- Filters: `assignee` and `stakeholders` join `PEOPLE_FIELDS` (any of the person's names, or part
  of one). `assignee:me` and the word `mine` match your tasks (as above); `unassigned` matches
  tasks without an assignee. All three match tasks only. The filter bar and `find` complete them.
- Writes: `taskfile.set_assignee(path, name?)` logs the change like a project move
  (`assignee: none → ana`); `create` takes `assignee` and `stakeholders`.
- Capture (`taskfile.take_people`, `tasks.take_people`): a bare `@name` in the text is the
  assignee and leaves the title (the last one wins, like `+project`; `@none` means unassigned).
  `for:name` adds a stakeholder (repeatable). A space left before punctuation goes (`ask @ana,
  then` → `ask, then`). Names are written as `people.canonical` gives them: a known person's
  page name, else as typed. Inline mentions in captured text are therefore assignments; write
  the name without `@` to keep it as text. `<Tab>` completes `@handle` and `for:handle` (handles
  starting with what's typed, as the command line filters by prefix), and `@none`.
- Promote: the to-do's first `@owner` becomes the assignee and leaves the title; other
  `@mentions` stay in it. A `for:name` there adds a stakeholder, as in capture.
- Edit form: tasks get `assignee` (one person) and `stakeholders` (`a, b`), with the attendees'
  people suggestions and `new: Maria`; bulk edit gets `assignee`.
- Board: a card's details show `@` and the assignee's first name (`@Ana`, `LogposeBoardAssignee`)
  when it isn't you, after the dates (your and unassigned cards look as before; compact cards
  too). `A` assigns the card (or the marked cards, one undo step; `tasks.choose_assignee`): "Me
  (name)" when `me` is set, everyone known (the project's people first), "Someone new…" (asked,
  with people completion) and "Nobody" when there's an assignee. Stakeholders show in peek
  (`K`), not on cards.
- People: `rename-person` rewrites `assignee` and `stakeholders` entries; completion in notes
  and `gx` work on those frontmatter lines as on `attendees:`/`with:`.

**Acceptance criteria** (on the real journal)

- `:Logpose capture fix flaky test @ana for:bob` creates a task assigned to Ana with Bob as
  stakeholder; its card shows `@ana`; `:Logpose board mine` hides it, `assignee:"Ana López"`
  shows it, `@bob` finds it.
- `A` → "Me" on that card logs `assignee: Ana López → <me>` and the `@Ana` goes from the card.
- Promoting `- [ ] Share results @ana due:fri` makes a task assigned to Ana titled "Share results".

**Tests** (`test_taskfile.lua`, `test_query.lua`, `test_board.lua`, `test_edit.lua`,
`test_people.lua`, `test_lists_people.lua`): fields, key order and the log line; parsing (a list
or a comma string); capture (`@`, `@none`, last wins, `for:`, completion); promote; filters
(`assignee:`, `stakeholders:`, aliases, `mine`, `unassigned`, `me` unset,
`unassigned_mine = false`); cards and `A` (marked cards, undo, someone new); form fields,
suggestions, bulk `none`; completion in a task note; `gx`; rename rewriting both fields. The
task form grows from six fields to eight, so tests that address fields by row moved.

## C26 — Assignees and stakeholders everywhere else (1.44.0)

**Goal.** The rest of logpose takes C25's people into account: your status is about your work,
and the people you meet see what's theirs and what they're waiting on.

**Design** (`notes/status.lua`, `lists/people.lua`, `people/agenda.lua`, `projects/`, `report.lua`)

- Daily status (`notes/status.lua`): Yesterday, Today and Blockers take only your tasks
  (`people.is_mine`, C25) when `daily.status.only_mine = true` (default); meetings and to-dos are
  unaffected. A Today line already written for a task that's now someone else's stays (Today
  never drops lines); its Blockers line goes, like a resolved blocker's.
- People list (`lists/people.lua`): `involvement` sorts open, unarchived tasks into `assigned`
  and `stakeholder` (the rest stay mentions). Rows show `▣ N assigned` (the board's task glyph;
  `☐` is for to-dos); `<Tab>` details gain `▣ assigned: Title · Column` and
  `◆ stakeholder: Title · Column` lines (five of each), which `<CR>` opens.
- 1:1s (`people/agenda.lua`, from `meeting.build` when the type has a person): `## Updates` after
  the title, before `## Topics`/`## Agenda`, with `- <link> — what` lines: the person's open
  assigned tasks with their column (and `, blocked: reason`), then the tasks they're a
  stakeholder in that moved since the last 1:1 with them (`last_one_on_one`: the latest meeting
  with them as `with:`, any project; moves from `status.moves`, now public, first column → last).
  Before a first 1:1 only the assigned tasks. No section when both are empty.
- Projects: project pages get `stakeholders:` (`project.pages` reads them; edit form field after
  `description`); the projects screen's details show `stakeholders: Bob, Carla`; the hub's first
  line is `- Stakeholders: …`, linking those with a page. They rank first in that project's people
  suggestions with no extra code: the page's frontmatter people count toward its project in
  `people.known`, as a person page's `projects` do.
- Project docs: `stakeholders` in the doc form (every doc type), written by `doc.create` after
  `status`.
- Report (`report.lua`): already took filters, so `:Logpose report sprint stakeholders:bob` is a
  stakeholder update. The review's blocked and lingering tasks are grouped under `#### You` and
  `#### <assignee>` when any of them is someone else's; otherwise the list is as before.
- `scripts/lint-output.lua` covers the new output: project stakeholders in the hub, a 1:1 with
  `## Updates` (made through `meeting.build`, as `:Logpose meeting 1on1` opens the form), the
  review by assignee.

**Not planned:** board rows per assignee, assignee counts in the statusline, notifications.

**Tests** (`test_status.lua`, `test_lists_people.lua`, `test_hub.lua`, `test_projects.lua`,
`test_edit.lua`, `test_docs.lua`, `test_report.lua`): status with and without `only_mine`; people
rows and details; `## Updates` (since the last 1:1, only assigned tasks at the first, none when
empty); project stakeholders in the form, the projects screen, the hub and suggestions; the doc
form; report filters and the review by assignee (and without groups when it's all yours).

## C27 — A new title renames the file (1.45.0)

**Goal.** A note's file name came from its first title and never changed: retitling a meeting or a
topic note in the form left `2026-11-20 - sync.md` behind, and nothing renamed notes. Now the file
can follow the title, with every link to it.

**Design** (`notes/rename.lua`)

- `target(root, path, kind, old, new)`: where the note goes, or nil when the name stays (same slug,
  or a kind that keeps its name). Topic notes, project docs and other notes: `<slug>.md` in the
  same folder. Meetings: the old title's slug in the file name is replaced (a `-2` after it goes
  too), so the date and `{time}` stay; when the old slug isn't there, the name is made again from
  `meeting_filename` (date from `date:`, time from `created:`). People: `people.page_path`. A
  name already taken gets `-2`, `-3`… (the note itself counts as free). Tasks, daily notes and
  project pages keep their names (`KEEPS` says why).
- `plan` (nothing written): the note's `title:`, its own markdown links (relative to where it'll
  be), the links to it in every file (`maintenance.link_pair`/`rewrite_links`: wiki, short
  `[[name]]`, markdown), the move. A meeting whose type has a `prompt` and isn't a person type (an
  ad-hoc one: its title made its series) starts a new series, `[project/]type-<slug>`, and loses
  its `previous:`/`next:`; `apply` then relinks the old and the new series with
  `chain.plan(root, { series = … })` (only those series, no daily notes). A retro's series is its
  type, a 1:1's its person: unchanged.
- People: `rename-person`'s plan, with `opts.was` (the name before the form wrote the new one):
  that's the name replaced everywhere and kept as an alias.
- The edit form: a new `title` (a person's `name`) on a single note adds `then ask to rename the
  file to …` to the summary; after saving, `offer` asks with `vim.ui.select` ("Rename the file to
  …" / "Keep the file name"). Saving never waits on the answer; yes renames, notifies
  (`renamed to …, fixing links in N notes`) and the form edits the note where it is now.
- `:Logpose rename [title]` (asks, starting from the current title) and `R` on the notes and
  meetings lists rename without asking twice. The same file name: only the title changes. A note
  with unsaved changes stops it.

**Tests** (`test_rename.lua`): the form asks, yes renames and fixes wiki, short and markdown links,
the form and the note's buffer follow; keep; a title with the same file name and other fields ask
nothing; `-2`; the command asks with the current title, and only retitles when the name stays;
tasks, daily notes, project pages and unsaved notes refused; an ad-hoc meeting keeps date and time,
starts a series, the old one is relinked; a retro keeps its series; `R` on both lists; a person
through the form.

## C28 — Cancelled tasks (1.46.0)

**Goal.** A task you drop should close without counting as done. Until now the only way out was
Done (a false "finished" in the status, reports and project counts) or deleting the file (its
history and the links to it gone).

**Design** (`taskfile.lua`, `board/`, `tasks.lua`, `query.lua`, `edit/`, `archive.lua`)

- Storage: `status: cancelled` and `cancelled: <reason>` (`yes` when none was given), as
  `blocked:` holds its reason. `cancelled` is a status outside the columns
  (`board.cancelled = "cancelled"`; config checks it isn't a column key), so it works with any
  `board.columns`. `taskfile.label` names it "Cancelled". When it was cancelled comes from the
  `## Log` line, like `since` for any column (`taskfile.parse`).
- `taskfile.set_cancelled(path, reason?)`: `status` and `cancelled` set, `blocked` and `done`
  cleared, `started` kept, `order` dropped, logged `In progress → Cancelled` then, with a reason,
  `cancelled: <reason>` (as blocking logs `blocked: <reason>`; the move line stays a plain move,
  so `since` and the status's Yesterday read it). Again on a cancelled task: only the reason
  (`false`: none, back to `yes`). `cancelled` is written only when set and removed when cleared.
  `set_status(path, "cancelled")` cancels; moving a cancelled task to a column reopens it:
  `cancelled` removed, logged `Cancelled → TODO`. `reopen_column(path)`: the column the log says
  it left (not Done), else the capture column.
- `taskfile.is_closed(status)`: Done or cancelled; `is_cancelled(status)`. Every check of "is it
  still open" uses `is_closed` (the board's Done window, card age and due dates, statusline,
  today, the projects screen, the people list's assigned and stakeholder tasks, 1:1 updates'
  assigned tasks, the report's review, the daily status's Today and Blockers, `find`'s open
  first); checks of "was it finished" stay on Done (the report's Done tasks, `done:`, the to-do
  sync, the projects screen's done count, which leaves cancelled tasks out, archived ones too).
- Board: `X` cancels the focused or marked cards, asking why (`vim.ui.input`; Enter: no reason,
  `<Esc>`: nothing happens), as one undo step; when every target is cancelled, `X` reopens them
  into the columns they left. Cancelled cards show in the Done column, after the done ones, while
  the day they were cancelled (`since`, from the log) is within `board.done_window`: dimmed, a
  `✗` before the title, the title struck through even when focused (`LogposeBoardCancelled`,
  Comment's colour with `strikethrough`), the reason on its own line, no due date or idle age. `H`
  and `L` count a cancelled card as in Done, so `H` reopens it into the column before Done; `gm`
  too.
- `:Logpose cancel [reason]` in a task file (like `:Logpose done`); `<Plug>(logpose-cancel)`.
- The edit form: `status` offers Cancelled after the columns (`<CR>`, `<C-a>`/`<C-x>`) and takes
  `cancelled` or `Cancelled`; a new task refuses it ("a new task starts in a column"). The summary
  says `cancel it: closed, not done (logged)`. Once cancelled, the form shows the `cancelled` field
  (the reason); saving it goes through `set_cancelled` (empty: no reason). Bulk edit too.
- Filters: `cancelled`; `status:cancelled`; `open` and `done` leave cancelled tasks out.
- Archive: cancelled tasks go with done ones, dated by when they were cancelled.

- `scripts/lint-output.lua` cancels a task with a reason (its log is linted; the script's later
  archive files it away).

**Tests** (`test_cancel.lua`): storage, log, reason changes, reopening and `reopen_column`,
`is_closed`, no `cancelled` key on new tasks; `X` (reason, none, marked, `<Esc>`, undo and redo,
reopen), the card's place, look and strike-through; `H` out of Done; the Done window; the command;
the form's status, summary, reason, a new task refused; filters; Today, Blockers, statusline,
projects' counts; archive; the config check.

## C30 — Templates that feed search and reports (1.59.0)

**Goal.** Each shipped template's sections are the ones logpose searches, reports or acts on.

**Design** (`templates/`)

- Retrievable sections where decisions and risks are made: `## Decisions` in `retro` and `review`,
  `## Risks` in `project` and `spec`.
- `planning` starts with `## Capacity`; `meeting` (ad-hoc) with `## Agenda`; `project` adds
  `## Goals`; `spec` adds `## Non-goals` and `## Rollout`; `runbook` ends with `## Escalation`;
  `task` adds `## Done when` before `## Log`.
- `1on1`'s `## Follow-ups` is `## Action items`, as in every other meeting.
- `daily` is titled `# {weekday} {date}` (was `# {date} daily notes`).
- No guidance comments in the body: they'd stay in every note, its search results and reports.

## C29 — Cancelled tasks everywhere else (1.47.0)

**Goal.** What reads a task's history tells a cancelled task from a finished one.

**Design** (`sync.lua`, `todos.lua`, `taskfile.lua`, `board/history.lua`, `report.lua`, `index.lua`)

- A to-do made into a task: `sync.mark_for(status)` is the box its to-dos should have (`x` done,
  `-` cancelled, ` ` otherwise), and `sync.set_marks(root, task, mark)` sets it in every note
  (`set_todos(done)` is now `set_marks` with `x` or ` `). Every place that synced on "in or out
  of Done" compares marks instead: `taskfile.set_status` (reopening a cancelled task: `- [ ]`;
  finishing it: `- [x]`), `set_cancelled` (newly cancelled: `- [-]`), the board's undo and redo,
  and a task file saved by hand. A `- [-]` line is no longer a to-do (like `- [>]`): not an open
  action item, not done; `todos.linked` still reads it (`mark = "-"`), and `sync.todos_of` also
  looks in notes that link to the task by name, since the index has no to-do there. A note with
  unsaved changes is edited in its buffer; `modified:` stays. The message says `marked [-]
  (cancelled) its to-do in …`.
- Daily status: Yesterday lists `TODO → Cancelled` from the log (the move line C28 writes); a
  cancelled task is never in Today or Blockers (C28's `is_closed`).
- Report: `## Cancelled tasks (N)` after Done: one list, oldest first, `- <day> <title>: <reason>
  (<link>)  @project` (day headings would repeat Done's, which markdownlint refuses). A cancelled
  task's index date is the day it was cancelled (`since`), so the period and `since:`/`until:`
  filters take it then; filters apply (`stakeholders:bob`).
- 1:1 `## Updates`: a stakeholder's task cancelled since the last 1:1 shows `TODO → Cancelled`
  (the log's moves, as for any move).

**Tests** (`test_cancel.lua`): the to-do both ways across two notes (cancel, reopen, done, then
cancelled; no longer in actions; an unsaved buffer), the board's undo and redo; Yesterday, Today
and Blockers; the report section and a filter; `## Updates`.

## 5. Command reference (final state)

| Command                                   | Feature |
|-------------------------------------------|---------|
| `:Logpose init [dir]`                     | F1.5 |
| `:Logpose project [name\|none]`           | F1.6 |
| `:Logpose daily [date\|prev\|next\|today]` | F1 |
| `:Logpose meeting [type] [date]`          | F1, F5 |
| `:Logpose archive[!]`                     | F2.1, C1 |
| `:Logpose capture [text]`                 | B1 |
| `:Logpose done`                           | C1 |
| `:Logpose check` (normal / visual)        | C1 |
| `:Logpose find [notes\|daily\|meetings\|topics\|tasks\|todos\|tags\|projects] [filters]` | F4, C1 |
| `:Logpose grep [text]`                    | F4 |
| `:Logpose actions [open\|mine\|overdue\|all] [filters]` | F5 |
| `:Logpose daily refresh[!]` / `copy`      | C24 |
| `:Logpose report[!] [week\|sprint] [offset]` | F7 |
| `:Logpose ticket [ID]`                    | F8 |
| `:Logpose find decisions\|blockers\|people …` | O1, O3 |
| `:Logpose note [title]` / `project-page [name]` | O4 |
| `:Logpose doc [type] [title]`             | C16 |
| `:Logpose hub[!] [project]`               | C17 |
| `:Logpose backlinks` / `links`            | O4 |
| `:Logpose view [name]`                    | O5 |
| `:Logpose rename-tag` / `rename-project`  | O6 |
| `:Logpose stats[!] [days]`                | T1 |
| `:Logpose board [filters]`                | B1 |
| `:Logpose promote`                        | B1, C1 |
| `:Logpose today`, `edit`, `projects`      | later minors |
| `:Logpose notes [filters]`                | C2, C8 |
| `:Logpose meetings [filters]`             | C8 |
| `:Logpose people [filter]`, `person [handle]`, `rename-person` | C6 |
| `:Logpose relink[!]`                      | C21 |
| `:Logpose rename [title]`                 | C27 |
| `:Logpose cancel [reason]`                | C28 |

## 6. Definition of done (every feature)

- Acceptance criteria demonstrated manually in the real journal repo.
- Listed tests written and passing in CI (0.10, stable, nightly).
- `doc/logpose.txt` and README updated (commands, config keys, `<Plug>` mappings).
- A new or changed option is in `examples/logpose.lua`, at its default and explained
  (`test_examples.lua` fails otherwise).
- `:checkhealth logpose` covers any new requirement the feature introduces.
- Templates and every note logpose generates pass markdownlint's default rules (`make lint-md`,
  run in CI): titles live in the frontmatter only, and writes that create or restructure a note
  go through `markdown.tidy` (blank lines around headings, lists, tables, fences; no blank runs;
  no trailing spaces). User text is never reflowed; only reports wrap their own long items.
- No behaviour change to earlier features unless the spec says so.
- `make lint` passes (StyLua, and `scripts/check-globals.lua`: no global assignments).

### Performance

Measured with `scripts/bench/` on generated journals (2 years ≈ 1,900 files; 5 years ≈ 4,600).
Targets for a 2-year journal, with caches warm: anything that runs while typing (statusline,
completion, resolving the project) under 30 ms; a board action under 100 ms; a screen (today,
projects, standup) under 100 ms. The first command of a session builds the index (≈0.4 s at 2
years).

- **Index**: files are parsed once and cached by mtime (ns) and size; an entry is only trusted
  once it was cached two seconds after the file's mtime (git's "racily clean" rule), so writes
  don't flush the cache: `index.clear_cache()` only bumps `generation`. Within one event-loop
  tick, later builds reuse the last one while `generation` is unchanged (`fs.write_file` and
  saving a markdown buffer bump it), so a command builds the index once.
- **Task files**: `taskfile.list` caches parsed tasks the same way and doesn't walk
  `tasks/archive/` unless archived tasks are asked for (the statusline, the board's refresh and
  its undo snapshots all list tasks).
- 2-year journal, before → after 1.11.2 (warm): board move 730 → 57 ms, undo 530 → 62 ms,
  board refresh 125 → 35 ms, statusline refresh 80 → 4 ms, standup 97 → 42 ms, today 85 → 50 ms.

## 7. Release notes

Every release, newest first. Its notes are in its annotated tag, named `v<version>` (renamed
from `<version>` on 2026-12-22): `git tag -n` lists them a line each, and `git show v<version>`
shows the rest.

**Renumbered on 2026-11-21.** The plan was 1.0.0 once M3 was done, but releases stayed 0.x
after F8 completed it. 1.0.0 to 1.41.1 were tagged 0.17.0 to 0.58.1 until then (1.N.P was
0.(N+17).P), so older commits and notes use those numbers; *Was* gives the old one, and so does
the last line of each tag's notes.

| Version | Date | What | Was |
|---|---|---|---|
| 1.60.0 | 2026-12-22 | leaving a note drops its template's sections left empty (`templates.prune_empty`) |  |
| 1.59.0 | 2026-12-22 | templates that feed search and reports; 1:1 action items; daily titled by weekday |  |
| 1.58.0 | 2026-12-22 | errors say what to do next: typos get a guess, a way out is offered; dates in words in `daily`, `meeting`, `report` |  |
| 1.57.0 | 2026-12-22 | the journal is read in the background after startup (`index.warm`) |  |
| 1.56.0 | 2026-12-22 | journal problems in `:checkhealth`; `:Logpose doctor` |  |
| 1.55.0 | 2026-12-22 | WIP limits warn (`board.over_limit = "ask"` asks); none by default |  |
| 1.54.0 | 2026-12-22 | dates in words, times and repeats, as Todoist reads them; date filters in words |  |
| 1.53.0 | 2026-12-22 | `:Logpose undo` and `redo` for changes to many files |  |
| 1.52.0 | 2026-12-22 | the filter bar and `find` correct mistyped fields |  |
| 1.51.0 | 2026-12-22 | a Here group in the `:Logpose` menu; a first day in the quick start |  |
| 1.50.0 | 2026-12-22 | `<leader>jx` checks off the to-do or finishes the task; messages say what changed |  |
| 1.49.0 | 2026-12-22 | anything missing opens its form first, `gx` on a missing link too |  |
| 1.48.1 | 2026-12-22 | `gx` on someone new fills in the project; Create/Cancel |  |
| 1.48.0 | 2026-12-22 | `scheduled:` dates; `gx` on someone without a page |  |
| 1.47.1 | 2026-11-27 | malformed cancelled tasks stay cancelled; cards say why |  |
| 1.47.0 | 2026-11-27 | cancelled tasks in to-dos (`- [-]`), the status, reports and 1:1s |  |
| 1.46.0 | 2026-11-27 | cancelled tasks: `X` on the board, `:Logpose cancel`; closed, not done |  |
| 1.45.0 | 2026-11-27 | a new title renames the file: the form asks; `:Logpose rename`, `R` on the lists |  |
| 1.44.1 | 2026-11-27 | a person typed in the form stays as typed (the menu put a stale name in its place) |  |
| 1.44.0 | 2026-11-27 | assignees and stakeholders in the status, people, 1:1s, projects and reports |  |
| 1.43.0 | 2026-11-27 | assignees and stakeholders on tasks |  |
| 1.42.0 | 2026-11-25 | the status in the daily note; `:Logpose standup` removed |  |
| 1.41.2 | 2026-11-21 | links survive every move; sample configs; settings for each computer |  |
| 1.41.1 | 2026-11-21 | screens keep to themselves; symlinked journals | 0.58.1 |
| 1.41.0 | 2026-11-20 | daily notes keep to their day; previous/next links | 0.58.0 |
| 1.40.1 | 2026-11-20 | fixes from a code review | 0.57.1 |
| 1.40.0 | 2026-11-09 | archived projects move to projects/archive/ | 0.57.0 |
| 1.39.0 | 2026-11-09 | links in the notes list, docs promoted to lasting notes | 0.56.0 |
| 1.38.0 | 2026-11-09 | project pages as hubs | 0.55.0 |
| 1.37.0 | 2026-11-09 | project docs | 0.54.0 |
| 1.36.1 | 2026-10-31 | dialogs keep the focus | 0.53.1 |
| 1.36.0 | 2026-10-30 | new meetings start as Ad-hoc | 0.53.0 |
| 1.35.0 | 2026-10-30 | completion in notes with no setup | 0.52.0 |
| 1.34.0 | 2026-10-30 | lists as tables across the window, banded rows, the filter bar below | 0.51.0 |
| 1.33.0 | 2026-10-23 | Next 1:1 items; screens share their drawing | 0.50.0 |
| 1.32.0 | 2026-10-23 | the standup on the today screen; daily notes as scratchpads | 0.49.0 |
| 1.31.0 | 2026-10-23 | counts work on the board and the lists | 0.48.0 |
| 1.30.2 | 2026-10-23 | every entry listed | 0.47.2 |
| 1.30.1 | 2026-10-22 | add people one after another | 0.47.1 |
| 1.30.0 | 2026-10-21 | filter bar, help windows, lists polish | 0.47.0 |
| 1.29.0 | 2026-10-21 | filter language with or/not/fields; meetings, notes and people lists | 0.46.0 |
| 1.28.0 | 2026-10-21 | "no project" mode | 0.45.0 |
| 1.27.0 | 2026-10-21 | to-dos and their tasks in step | 0.44.0 |
| 1.26.1 | 2026-10-21 | screens open beside plugin side windows | 0.43.1 |
| 1.26.0 | 2026-10-21 | people pages and the people screen | 0.43.0 |
| 1.25.0 | 2026-10-21 | people: a list, forgiving matching, completion in notes | 0.42.0 |
| 1.24.0 | 2026-10-21 | notes from tasks; promoted to-dos keep their text | 0.41.0 |
| 1.23.3 | 2026-10-21 | gx works alongside a markdown plugin's | 0.40.3 |
| 1.23.2 | 2026-10-21 | promoted to-dos start in Backlog | 0.40.2 |
| 1.23.1 | 2026-10-21 | gx follows note links | 0.40.1 |
| 1.23.0 | 2026-10-20 | new-note forms | 0.40.0 |
| 1.22.0 | 2026-10-19 | notes screen | 0.39.0 |
| 1.21.0 | 2026-10-19 | tasks, notes and to-dos kept apart; INBOX, DONE and migrate removed | 0.38.0 |
| 1.20.0 | 2026-10-19 | linked notes on cards, recently edited notes on today | 0.37.0 |
| 1.19.0 | 2026-10-19 | new-task form | 0.36.0 |
| 1.18.0 | 2026-10-18 | shared date wording and frontmatter writer; triage, move and the switcher removed | 0.35.0 |
| 1.17.0 | 2026-10-18 | column-coloured borders by default again, tags as chips | 0.34.0 |
| 1.16.0 | 2026-10-18 | borders tinted with the project's colour | 0.33.0 |
| 1.15.1 | 2026-10-18 | automatic project colours, no cursorline on the board | 0.32.1 |
| 1.15.0 | 2026-10-18 | card redesign | 0.32.0 |
| 1.14.0 | 2026-10-18 | the edit form stays open after saving | 0.31.0 |
| 1.13.2 | 2026-10-18 | `<CR>` accepts from the menu, nvim-cmp off in the form | 0.30.2 |
| 1.13.1 | 2026-10-18 | completion menu closes after a choice | 0.30.1 |
| 1.13.0 | 2026-10-18 | capture picks the project, form rework, bulk edits | 0.30.0 |
| 1.12.0 | 2026-10-18 | frontmatter editor | 0.29.0 |
| 1.11.2 | 2026-10-18 | caching for big journals | 0.28.2 |
| 1.11.1 | 2026-10-18 | board and projects split into modules, tests 40× faster | 0.28.1 |
| 1.11.0 | 2026-10-18 | switching opens the board | 0.28.0 |
| 1.10.0 | 2026-10-18 | project switcher, project pages as registry, moving tasks between projects, merging projects | 0.27.0 |
| 1.9.0 | 2026-10-18 | project manager, project completion and board-follows-project fixes | 0.26.0 |
| 1.8.1 | 2026-10-17 | docs rewrite | 0.25.1 |
| 1.8.0 | 2026-10-17 | today, keymaps preset, titled notifications, board extras | 0.25.0 |
| 1.7.0 | 2026-10-17 | command menu, statusline, board undo | 0.24.0 |
| 1.6.1 | 2026-10-16 | board resize fixes | 0.23.1 |
| 1.6.0 | 2026-10-16 | peek, scrolling columns, WIP limits and age | 0.23.0 |
| 1.5.0 | 2026-10-16 | timestamps, board look and delete | 0.22.0 |
| 1.4.0 | 2026-10-16 | markdownlint-clean notes | 0.21.0 |
| 1.3.0 | 2026-10-15 | B1: Kanban board and task files | 0.20.0 |
| 1.2.0 | 2026-10-15 | live search and previews | 0.19.0 |
| 1.1.1 | 2026-10-15 | snacks preview fix | 0.18.1 |
| 1.1.0 | 2026-10-15 | T1: local usage stats | 0.18.0 |
| 1.0.0 | 2026-10-15 | F8: ticket links (M3 complete) | 0.17.0 |
| 0.16.0 | 2026-10-15 | F7: reports |  |
| 0.15.0 | 2026-10-15 | O6: renames and index cache (M2.5 complete) |  |
| 0.14.0 | 2026-10-15 | O5: saved views |  |
| 0.13.0 | 2026-10-15 | O4: topic notes and backlinks |  |
| 0.12.0 | 2026-10-15 | O3: people |  |
| 0.11.0 | 2026-10-15 | O2: inbox triage |  |
| 0.10.0 | 2026-10-15 | O1: sections and relative dates |  |
| 0.9.0 | 2026-10-15 | F6: standup prep |  |
| 0.8.0 | 2026-10-15 | F5: action items and meeting series (M2 complete) |  |
| 0.7.0 | 2026-10-15 | F4: search |  |
| 0.6.0 | 2026-10-15 | F3: capture and done |  |
| 0.5.0 | 2026-10-15 | F2.1: sprint archiving |  |
| 0.4.0 | 2026-10-15 | F2: archive (M1 complete) |  |
| 0.3.0 | 2026-10-15 | F1.6: projects |  |
| 0.2.0 | 2026-10-15 | F1.5: onboarding |  |
| 0.1.0 | 2026-10-15 | F0+F1: foundation, daily and meeting notes |  |

Breaking changes so far:
- 1.42.0: `:Logpose standup` and the `standup` option are gone: the status (Yesterday, Today,
  Blockers) is written into today's daily note and refreshed when you open it;
  `:Logpose daily copy` copies it (`daily.status.group_by_project` replaces
  `standup.group_by_project`). The today screen no longer shows a standup.
- 1.41.0: `:Logpose daily prev`/`next` go to the daily note before or after (the notes there are,
  and today's) instead of stepping by workdays, so they never make a note but today's; only
  today's note carries over open to-dos and blockers. A series links its meetings with
  `previous:`/`next:` in the frontmatter instead of a `Previous:` line in the body; run
  `:Logpose relink` once to move old ones and link older notes.
- 1.32.0: the standup is computed (task logs, meetings, checked to-dos) and shown on the today
  screen; daily notes are scratchpads (`## Notes`; carried to-dos under `## To-dos`, blockers
  under `## Blockers`); `standup.sections`, `standup.carry_forward` and `standup.mark_carried`
  are gone (`daily = { carry_over, mark_carried }` replaces the last two).
- 1.31.0: counts work everywhere (`3j`, `2L`, `2>`), so digits are no longer keys: on the
  board `{N}gm` moves a card to column N (was `1`–`9`); on the people list `t` starts a 1:1 (was
  `1`); on the projects screen `x` means no project (was `0`).
- 1.29.0: the notes screen became the notes list (topic notes and project pages; meetings have
  `:Logpose meetings`, daily notes need `type:daily`); on the people list `1` starts a 1:1 (`m`
  moves); highlight groups `LogposeNotes*`/`LogposePeople*` became `LogposeList*`.
- 1.28.0: `:Logpose project none` means no project (nothing detected, picked per note);
  `:Logpose project auto` is what `none` used to do (unpin and detect).
- 1.26.0: `people.md` and `people.file` are gone: people live in `people/<slug>.md` pages;
  `people = { contacts = … }` configures how to reach them.
- 1.21.0: INBOX.md and DONE.md are gone, with their section archives, `tasks.mode`,
  `:Logpose migrate` and the options for them (C1 lists them): tasks are files in `tasks/`, and
  `:Logpose archive` moves done tasks only.
- 1.18.0: `:Logpose triage`, `:Logpose move` and the project switcher were removed.
- 1.9.0: local usage stats are on by default; `telemetry = { enabled = false }` turns them off.
- 1.8.0: the board's title line moved into the window's top bar (winbar).
- 1.7.0: `:Logpose` without a subcommand opens the command menu (it used to print usage).
- 1.6.0: board reordering moved from `J`/`K` to `<C-j>`/`<C-k>`; `K` peeks at a card.
- 1.5.0: new notes (daily ones too) start with `created:`/`modified:` frontmatter; task
  `created:` is a date-time.
- 1.4.0: new meeting notes, topic notes, project pages and tasks have no `# Title` heading
  (the frontmatter title is the heading); templates have no `- [ ] ` placeholder lines.
- 1.2.0: `:Logpose find` is live by default with a picker plugin (the filters move into the
  prompt); `search = { live = false }` restores fixed results.
- 0.2.0: default paths are relative to the journal root and the marker is `.logpose`.
