--- Dates and repeats in words, as Todoist reads them (English): `tomorrow 5pm`, `fri`,
--- `next fri`, `in 3 days`, `dec 25`, `end of month`, `eos`, `every monday`, `every 2 weeks`.
--- A date without a year, or a weekday, is the next one (today included). `parse` reads a whole
--- phrase; `extract` takes one from the end of a task's text; `range` is a span for filters.
local date = require("logpose.util.date")

local M = {}

local UNITS = {
  d = "day",
  day = "day",
  days = "day",
  w = "week",
  wk = "week",
  wks = "week",
  week = "week",
  weeks = "week",
  m = "month",
  mo = "month",
  month = "month",
  months = "month",
  y = "year",
  yr = "year",
  year = "year",
  years = "year",
}

local MONTHS = {
  jan = 1,
  january = 1,
  feb = 2,
  february = 2,
  mar = 3,
  march = 3,
  apr = 4,
  april = 4,
  may = 5,
  jun = 6,
  june = 6,
  jul = 7,
  july = 7,
  aug = 8,
  august = 8,
  sep = 9,
  sept = 9,
  september = 9,
  oct = 10,
  october = 10,
  nov = 11,
  november = 11,
  dec = 12,
  december = 12,
}

local ABBREVIATIONS = { tues = 2, weds = 3, thur = 4, thurs = 4 }

--- ISO weekday (Mon = 1) of a weekday name: in full, or its first three letters (`thurs` too).
---@param w? string
---@return integer?
local function weekday_of(w)
  if not w then
    return nil
  end
  w = w:gsub("s$", "") == "monday" and "monday" or w -- "mondays"
  for i, name in ipairs(date.WEEKDAYS) do
    if w == name or w == name .. "s" or w == name:sub(1, 3) then
      return i
    end
  end
  return ABBREVIATIONS[w]
end

--- 1st, 2nd, 3rd, 4th, 11th, 21st…
---@param n integer
---@return string
local function ordinal(n)
  local suffix = "th"
  if n % 100 < 11 or n % 100 > 13 then
    suffix = ({ "st", "nd", "rd" })[n % 10] or "th"
  end
  return n .. suffix
end

---@return integer[]
local function workdays()
  local ok, cfg = pcall(function()
    return require("logpose.config").get().workdays
  end)
  return ok and cfg or { 1, 2, 3, 4, 5 }
end

---@param y integer
---@param m integer
---@return integer
local function days_in(y, m)
  return tonumber(os.date("%d", os.time({ year = y, month = m + 1, day = 0, hour = 12 }))) --[[@as integer]]
end

---@param y integer
---@param m integer
---@param d integer
---@return string
local function iso(y, m, d)
  while m > 12 do
    y, m = y + 1, m - 12
  end
  while m < 1 do
    y, m = y - 1, m + 12
  end
  return ("%04d-%02d-%02d"):format(y, m, math.min(d, days_in(y, m)))
end

--- `n` months after `from` (the same day, or the month's last when it has fewer days).
---@param from string
---@param n integer
---@return string
function M.add_months(from, n)
  local y, m, d = date.parse_iso(from)
  return iso(y, m + n, d)
end

---@param from string
---@param n integer
---@param unit string
---@return string
local function add(from, n, unit)
  if unit == "day" then
    return date.add_days(from, n)
  elseif unit == "week" then
    return date.add_days(from, 7 * n)
  elseif unit == "month" then
    return M.add_months(from, n)
  end
  return M.add_months(from, 12 * n)
end

--- The next date on weekday `wd` from `today` (today included).
local function next_weekday(today, wd)
  return date.add_days(today, (wd - date.weekday(today)) % 7)
end

--- The current period (week or sprint) containing `today`.
local function period(today)
  local ok, p = pcall(function()
    return require("logpose.period").of(today)
  end)
  return ok and p or require("logpose.period").week_of(today, 1)
end

--- A time of day: `5pm`, `5:30pm`, `5 pm`, `17:00`, `noon`, `midnight`. Returns "HH:MM" and how
--- many words it took.
---@param w string[]
---@param i integer
---@return string?, integer?
local function time_at(w, i)
  local a = w[i]
  if not a then
    return nil
  end
  if a == "noon" or a == "midday" then
    return "12:00", 1
  elseif a == "midnight" then
    return "00:00", 1
  end
  local h, mi, ap = a:match("^(%d%d?):?(%d?%d?)([ap]m?)$")
  if not h and w[i + 1] and (w[i + 1] == "am" or w[i + 1] == "pm") then
    h, mi = a:match("^(%d%d?):?(%d?%d?)$")
    ap = h and w[i + 1]
  end
  if h and ap then
    local hh, mm = tonumber(h), tonumber(mi ~= "" and mi or "0")
    if hh < 1 or hh > 12 or mm > 59 or (mi ~= "" and #mi ~= 2) then
      return nil
    end
    hh = (hh % 12) + (ap:sub(1, 1) == "p" and 12 or 0)
    return ("%02d:%02d"):format(hh, mm), a:match("[ap]m?$") and 1 or 2
  end
  h, mi = a:match("^(%d%d?):(%d%d)$")
  if h and tonumber(h) < 24 and tonumber(mi) < 60 then
    return ("%02d:%02d"):format(tonumber(h), tonumber(mi)), 1
  end
  return nil
end

--- A day: returns the ISO date and how many words it took.
---@param w string[]
---@param i integer
---@param today string
---@return string?, integer?
local function day_at(w, i, today)
  local a, b, c = w[i], w[i + 1], w[i + 2]
  if not a then
    return nil
  end
  local y, m = date.parse_iso(today)
  local r = date.resolve(a, today)
  if r then
    return r, 1
  end
  local sign, n, u = a:match("^([+-])(%d+)(%a+)$")
  if sign and UNITS[u] then
    return add(today, tonumber(n) * (sign == "-" and -1 or 1), UNITS[u]), 1
  end
  if a == "tmr" or a == "tmrw" then
    return date.add_days(today, 1), 1
  end
  local wd = weekday_of(a)
  if wd then
    return next_weekday(today, wd), 1
  end
  if (a == "this" or a == "next" or a == "last") and b then
    wd = weekday_of(b)
    if wd and a == "this" then
      return next_weekday(today, wd), 2
    elseif wd and a == "next" then
      return date.add_days(date.monday_of(today), 7 + wd - 1), 2
    elseif wd then
      local back = (date.weekday(today) - wd) % 7
      return date.add_days(today, back == 0 and -7 or -back), 2
    end
    local step = a == "next" and 1 or a == "last" and -1 or 0
    if b == "week" then
      return date.add_days(date.monday_of(today), 7 * step), 2
    elseif b == "month" then
      return iso(y, m + step, 1), 2
    elseif b == "year" then
      return iso(y + step, 1, 1), 2
    elseif b == "sprint" then
      local p = period(today)
      if step > 0 then
        return date.add_days(p.finish, 1), 2
      end
      return step == 0 and p.start or period(date.add_days(p.start, -1)).start, 2
    end
  end
  -- in 3 days, 3 days, in a week, 2w
  local j = i
  if a == "in" then
    j = i + 1
  end
  local num, unit
  if w[j] then
    num, unit = w[j]:match("^(%d+)(%a+)$")
  end
  if num and UNITS[unit] then
    return add(today, tonumber(num), UNITS[unit]), j - i + 1
  end
  num = w[j] and (w[j]:match("^%d+$") or ((w[j] == "a" or w[j] == "an") and "1"))
  if num and w[j + 1] and UNITS[w[j + 1]] and (#w[j + 1] > 1) then
    if j == i and not w[j]:match("^%d+$") then
      return nil -- "a week" needs "in"
    end
    return add(today, tonumber(num), UNITS[w[j + 1]]), j - i + 2
  end
  -- end of week / month / year / sprint, eow, eom, eoy, eos
  local ends = { eow = "week", eom = "month", eoy = "year", eos = "sprint" }
  local what, took = ends[a], 1
  if a == "end" and b == "of" and c then
    what, took = c, 3
  elseif a == "end" and b and b ~= "of" then
    what, took = b, 2
  end
  if what == "week" then
    local fri = date.add_days(date.monday_of(today), 4)
    return fri >= today and fri or date.add_days(fri, 7), took
  elseif what == "month" then
    return iso(y, m, 31), took
  elseif what == "year" then
    return iso(y, 12, 31), took
  elseif what == "sprint" then
    return period(today).finish, took
  end
  if a == "mid" and (b == "month" or b == "of" and c == "month") then
    local d = iso(y, m, 15)
    return d >= today and d or iso(y, m + 1, 15), b == "of" and 3 or 2
  end
  -- dec 25, december 25th, 25 dec, 25th of december, with a year
  local mon, day, used = MONTHS[a], b and tonumber((b:gsub("(%d)[snrt][tdh]$", "%1"))), 2
  if not (mon and day) then
    day = tonumber((a:gsub("(%d)[snrt][tdh]$", "%1")))
    local name = b == "of" and c or b
    mon, used = name and MONTHS[name], b == "of" and 3 or 2
    if not mon then
      day = nil
    end
  end
  if mon and day and day >= 1 and day <= days_in(y, mon) + (mon == 2 and 1 or 0) then
    local year = w[i + used] and w[i + used]:match("^%d%d%d%d$")
    if year then
      return iso(tonumber(year) --[[@as integer]], mon, day), used + 1
    end
    local d = iso(y, mon, day)
    return d >= today and d or iso(y + 1, mon, day), used
  end
  -- the 15th
  if a == "the" and b then
    day = tonumber(b:match("^(%d%d?)[snrt][tdh]$") or "")
    if day and day >= 1 and day <= 31 then
      local d = iso(y, m, day)
      return d >= today and d or iso(y, m + 1, day), 2
    end
  end
  return nil
end

--- Read a whole phrase as a day, and maybe a time: `tomorrow 5pm`, `next fri at 9am`, `5pm`
--- (today), `2026-10-16T17:00`. Words may be joined by dashes (`next-fri`). Nil when it isn't one.
---@param text string
---@param today? string
---@return { date: string, time?: string }?
function M.parse(text, today)
  if type(text) ~= "string" then
    return nil
  end
  today = today or date.today()
  local s = vim.trim(text:lower())
  local d, t = s:match("^(%d%d%d%d%-%d%d%-%d%d)[t ](%d%d:%d%d)$")
  if d and date.is_iso(d) then
    return { date = d, time = t }
  end
  local function read(str)
    local w = vim.split(str, "%s+", { trimempty = true })
    if #w == 0 then
      return nil
    end
    local i, day, time = 1, nil, nil
    local n
    day, n = day_at(w, i, today)
    if day then
      i = i + n
    end
    if w[i] == "at" or w[i] == "@" then
      i = i + 1
    end
    time, n = time_at(w, i)
    if time then
      i = i + n
      if not day then
        -- 5pm tomorrow
        day, n = day_at(w, i, today)
        i = i + (n or 0)
      end
    end
    if i <= #w or not (day or time) then
      return nil
    end
    return { date = day or today, time = time }
  end
  local r = read(s)
  if not r and s:find("%a%-") and not s:match("^[+-]") then
    r = read((s:gsub("(%w)%-(%w)", "%1 %2"):gsub("(%w)%-(%w)", "%1 %2")))
  end
  return r
end

--- A span of days for filters: `next 7 days`, `this week`, `next month`, `last week`; or one
--- day (`parse`). Nil when it isn't one.
---@param text string
---@param today? string
---@return string? first, string? last
function M.range(text, today)
  today = today or date.today()
  local s = vim.trim(text:lower()):gsub("(%a)%-(%w)", "%1 %2"):gsub("(%d)%-(%a)", "%1 %2")
  local a, n, unit = s:match("^(%a+) (%d+) (%a+)$")
  if (a == "next" or a == "last" or a == "past") and UNITS[unit] then
    local other = add(today, tonumber(n) * (a == "next" and 1 or -1), UNITS[unit])
    if a == "next" then
      return today, other
    end
    return other, today
  end
  local which, span = s:match("^(%a+) (%a+)$")
  local step = ({ this = 0, next = 1, last = -1 })[which or ""]
  if step and (span == "week" or span == "month" or span == "year" or span == "sprint") then
    local y, m = date.parse_iso(today)
    if span == "week" then
      local ok, ws = pcall(function()
        return require("logpose.config").get().period.week_start
      end)
      local start = date.add_days(date.week_start_of(today, ok and ws or 1), 7 * step)
      return start, date.add_days(start, 6)
    elseif span == "month" then
      return iso(y, m + step, 1), iso(y, m + step, 31)
    elseif span == "year" then
      return iso(y + step, 1, 1), iso(y + step, 12, 31)
    end
    local p = period(today)
    if step > 0 then
      p = period(date.add_days(p.finish, 1))
    elseif step < 0 then
      p = period(date.add_days(p.start, -1))
    end
    return p.start, p.finish
  end
  local r = M.parse(text, today)
  if r then
    return r.date, r.date
  end
  return nil
end

---@class logpose.Repeat
---@field unit "day"|"week"|"month"|"year"
---@field n integer         every n units
---@field days? integer[]   weekdays (Mon = 1), for weekly ones
---@field workdays? boolean every workday
---@field mday? integer|"last"  day of the month
---@field time? string

--- Read a repeat: `every day`, `every 2 weeks`, `every other week`, `every monday`,
--- `every mon, wed`, `every weekday`, `every 15th`, `every last day`, `every month`, `daily`,
--- `weekly`, `monthly`, `yearly`, with a time (`every monday 9am`). Nil when it isn't one.
---@param text string
---@return logpose.Repeat?
function M.parse_repeat(text)
  if type(text) ~= "string" then
    return nil
  end
  local s = vim.trim(text:lower()):gsub(",", " "):gsub("%s+and%s+", " ")
  local w = vim.split(s, "%s+", { trimempty = true })
  local adverbs = { daily = "day", weekly = "week", monthly = "month", yearly = "year", annually = "year" }
  local rule
  local i = 2
  if adverbs[w[1]] then
    rule = { unit = adverbs[w[1]], n = 1 }
  elseif w[1] == "every" or w[1] == "each" then
    local a = w[2]
    local n = 1
    if a == "other" then
      n, i = 2, 3
    elseif a and a:match("^%d+$") then
      n, i = tonumber(a), 3
    end
    local b = w[i]
    if not b then
      return nil
    end
    if b == "weekday" or b == "workday" or b == "weekdays" or b == "workdays" then
      rule, i = { unit = "day", n = 1, workdays = true }, i + 1
    elseif UNITS[b] and #b > 1 then
      rule, i = { unit = UNITS[b], n = n }, i + 1
    elseif b == "last" and w[i + 1] == "day" then
      rule, i = { unit = "month", n = n, mday = "last" }, i + 2
    elseif b:match("^%d%d?[snrt][tdh]$") then
      local d = tonumber(b:match("^%d+"))
      if d < 1 or d > 31 then
        return nil
      end
      rule, i = { unit = "month", n = n, mday = d }, i + 1
    else
      local days = {}
      while w[i] and weekday_of(w[i]) do
        table.insert(days, weekday_of(w[i]))
        i = i + 1
      end
      if #days == 0 then
        return nil
      end
      table.sort(days)
      rule = { unit = "week", n = n, days = days }
    end
  else
    return nil
  end
  if w[i] == "at" then
    i = i + 1
  end
  local time, took = time_at(w, i)
  if time then
    rule.time, i = time, i + took
  end
  if i <= #w then
    return nil
  end
  return rule
end

--- The first date of a repeat from `today` on (today included).
---@param rule logpose.Repeat
---@param today? string
---@return string
function M.first(rule, today)
  today = today or date.today()
  if not (rule.workdays or rule.days or rule.mday) then
    return today -- every day, week, month: from today
  end
  return M.next(rule, date.add_days(today, -1), date.add_days(today, -1))
end

--- The date after `from` a repeat falls on, and after `today` too (a repeat that fell behind
--- skips the dates already past).
---@param rule logpose.Repeat
---@param from string
---@param today? string
---@return string
function M.next(rule, from, today)
  today = today or date.today()
  local function step(d)
    if rule.workdays then
      return date.next_workday(d, workdays())
    elseif rule.days then
      -- the next listed weekday this week; else the first one, `n` weeks on
      local wd = date.weekday(d)
      for _, x in ipairs(rule.days) do
        if x > wd then
          return date.add_days(d, x - wd)
        end
      end
      return date.add_days(date.monday_of(d), 7 * rule.n + rule.days[1] - 1)
    elseif rule.mday then
      local y, m = date.parse_iso(d)
      local function on(mm)
        return rule.mday == "last" and iso(y, mm, 31) or iso(y, mm, rule.mday --[[@as integer]])
      end
      local this = on(m)
      if this > d then
        return this
      end
      return on(m + rule.n)
    end
    return add(d, rule.n, rule.unit)
  end
  local d = step(from)
  for _ = 1, 1000 do
    if d > today then
      break
    end
    d = step(d)
  end
  return d
end

--- Words of a repeat, for messages: "every Mon, Wed", "every 2 weeks", "every 15th".
---@param rule logpose.Repeat
---@return string
function M.describe(rule)
  local out
  if rule.workdays then
    out = "every weekday"
  elseif rule.days then
    out = (rule.n == 2 and "every other " or rule.n > 2 and ("every %d weeks on "):format(rule.n) or "every ")
      .. table.concat(
        vim.tbl_map(function(x)
          return date.WEEKDAYS[x]:sub(1, 1):upper() .. date.WEEKDAYS[x]:sub(2, 3)
        end, rule.days),
        ", "
      )
  elseif rule.mday then
    local nth = rule.mday == "last" and "last day" or ordinal(rule.mday --[[@as integer]])
    out = rule.n > 1 and ("every %d months on the %s"):format(rule.n, nth) or ("every " .. nth)
  else
    out = rule.n == 1 and ("every " .. rule.unit) or ("every %d %ss"):format(rule.n, rule.unit)
  end
  return out .. (rule.time and (" at " .. rule.time) or "")
end

---@class logpose.WhenFound
---@field due? string
---@field due_time? string
---@field scheduled? string
---@field scheduled_time? string
---@field repeat? string  the repeat as written
---@field taken string[]  the words taken

--- Take a date (or a repeat) off the end of a task's text, as Todoist's quick add does:
--- `Pay rent tomorrow 5pm` (scheduled), `Ship it by fri` (due), `Standup every weekday 9am`
--- (a repeat; scheduled on its first day). Up to two: `Pay rent by the 5th every month`. Only
--- the end of the text is read, so `the friday deploy` stays a title.
---@param s string
---@param today? string
---@return string rest, logpose.WhenFound found
function M.extract(s, today)
  today = today or date.today()
  local out = { taken = {} }
  local words = vim.split(vim.trim(s), "%s+", { trimempty = true })
  for _ = 1, 2 do
    local found
    for k = math.min(#words - 1, 8), 1, -1 do
      local first = #words - k + 1
      local phrase = table.concat(words, " ", first)
      local lead = words[first]:lower()
      if (lead == "every" or lead == "each") and not out["repeat"] then
        local rule = M.parse_repeat(phrase)
        if rule then
          out["repeat"], out.repeat_rule = phrase, rule
          found = first
        end
      elseif (lead == "by" or lead == "due" or lead == "before") and not out.due and k > 1 then
        local r = M.parse(table.concat(words, " ", first + 1), today)
        if r then
          out.due, out.due_time = r.date, r.time
          found = first
        end
      elseif not out.scheduled then
        local on = (lead == "on" or lead == "at") and k > 1
        local r = M.parse(table.concat(words, " ", on and first + 1 or first), today)
        if r then
          out.scheduled, out.scheduled_time = r.date, r.time
          found = first
        end
      end
      if found then
        table.insert(out.taken, 1, phrase)
        for _ = first, #words do
          table.remove(words)
        end
        break
      end
    end
    if not found then
      break
    end
  end
  if out.repeat_rule then
    out.scheduled_time = out.scheduled_time or out.repeat_rule.time
    if not out.scheduled then
      out.scheduled = M.first(out.repeat_rule, today) -- the day it repeats from
    end
  end
  out.repeat_rule = nil
  return table.concat(words, " "), out
end

return M
