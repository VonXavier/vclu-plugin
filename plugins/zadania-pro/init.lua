--[[
    Zadania Pro for vclu: the household's jobs with people and turns, points and history, priorities,
    notes, steps and notifications. Based on @vclu/zadania 1.0.0 (MIT). Needs no permissions.

    Its own page /d/zadania_pro_zadania is built by the plugin (plain controls). The drawn tiles
    (dzis, edytor, historia) and the notifications come from the module the wizard writes: a plugin
    cannot place its tiles on its own page (vclu 1.16) nor push to phones. With the tiles' page the
    plugin's own one is built only when the wizard's "page" setting asks for it.
]]

local plugin = Plugin:new("zadania-pro", {
    name = "Zadania Pro",
    version = "1.1.1",
    description = "Household jobs with people, turns, points, steps and notifications"
})
if type(plugin.widget) ~= "function" then
    error("@vonxavier/zadania-pro needs vclu 1.15 or newer", 0)
end

local MAX_LABEL = 80    -- characters
local MAX_TEXT = 300    -- characters read from a sentence
local MAX_TASKS = 200
local MAX_READY = 24    -- tiles of ready jobs
local TILES = 8         -- of them on one page
local EDIT_IDLE = 180   -- seconds without a touch after which the editor closes
local VIEW_IDLE = 90    -- and the list goes back to today: the view is one for every screen

-- Changed in place, never reassigned: gopher-lua can lose a reassigned upvalue after a pcall
local tasks = {}        -- { id, label, due, anchor, every, n, days, dom, part, time }
local finished = {}     -- { id, day, at, task, after }: done today, the task as it was and its next day
local state = { next = 1, edit = nil, editAt = 0, sure = nil,
    ownReady = false, tidy = false, tidyAt = 0, view = "dzis", page = 1, viewAt = 0, tilePage = 1,
    gone = nil, unclear = nil }
local ready = {}        -- { label, every, n, days, dom, onDay, part, time }: the tiles once changed on the phone
local listeners = {}
local people = {}       -- names, from plugin:setup
local notify = { atTime = true, changes = true, morning = "07:30", evening = "20:00" }
local history = {}      -- { fid, label, by, pts, day, at }: the last 90 days
local outbox = { added = {}, done = {} }    -- changes waiting for a notification
local sent = { day = 0, keys = {}, times = {} }
local page = { filter = "", off = false }    -- the person shown on the plugin's page; off: it is not built
local ext = {}          -- functions defined further down
local MAX_PEOPLE, MAX_STEPS, MAX_HISTORY, HISTORY_DAYS = 5, 6, 600, 90

local function clear(t)
    for i = #t, 1, -1 do t[i] = nil end
end

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

--------------------------------------------------------------------------------
-- Days: whole numbers since 1970-01-01, so summer time never moves a date
--------------------------------------------------------------------------------

local function dayOf(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local mp = (m + 9) % 12
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

local function civil(day)
    local z = day + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp < 10 and mp + 3 or mp - 9
    local y = yoe + era * 400
    if m <= 2 then y = y + 1 end
    return y, m, d
end

-- The house's day: os.date counts in the server's zone, often UTC
local function today()
    local t = datetime.now()
    return dayOf(t.year, t.month, t.day)
end

-- 1 Monday .. 7 Sunday (1970-01-01 was a Thursday)
local function weekday(day) return (day + 3) % 7 + 1 end
local function weekOf(day) return math.floor((day + 3) / 7) end

local function monthDays(y, m)
    local ny, nm = y, m + 1
    if nm > 12 then ny, nm = y + 1, 1 end
    return dayOf(ny, nm, 1) - dayOf(y, m, 1)
end

-- n months after day, on day-of-month dom (the month's last day when it is shorter)
local function addMonths(day, n, dom)
    local y, m, d = civil(day)
    local total = y * 12 + (m - 1) + n
    y, m = math.floor(total / 12), total % 12 + 1
    return dayOf(y, m, math.min(dom or d, monthDays(y, m)))
end

-- The first day after base that is weekday wd
local function nextWeekday(base, wd)
    return base + (wd - weekday(base) - 1) % 7 + 1
end

--------------------------------------------------------------------------------
-- Names of days, in Polish
--------------------------------------------------------------------------------

local WD_NAME = { "poniedziałek", "wtorek", "środa", "czwartek", "piątek", "sobota", "niedziela" }
local WD_ACC = { "poniedziałek", "wtorek", "środę", "czwartek", "piątek", "sobotę", "niedzielę" }
local WD_TITLE = { "Poniedziałek", "Wtorek", "Środa", "Czwartek", "Piątek", "Sobota", "Niedziela" }
local WD_SHORT = { "Pn", "Wt", "Śr", "Cz", "Pt", "So", "Nd" }
local MONTH_GEN = { "stycznia", "lutego", "marca", "kwietnia", "maja", "czerwca", "lipca", "sierpnia",
    "września", "października", "listopada", "grudnia" }

-- 1 sprawa, 2 sprawy, 5 spraw
local function plural(n, one, few, many)
    if n == 1 then return one end
    local d, h = n % 10, n % 100
    if d >= 2 and d <= 4 and (h < 12 or h > 14) then return few end
    return many
end

local function dayText(day)
    local diff = day - today()
    if diff == 0 then return "dziś" end
    if diff == 1 then return "jutro" end
    if diff == 2 then return "pojutrze" end
    if diff == -1 then return "od wczoraj" end
    if diff < 0 then return "od " .. -diff .. " dni" end
    if diff < 7 then return WD_NAME[weekday(day)] end
    local y, m, d = civil(day)
    local text = d .. " " .. MONTH_GEN[m]
    if y ~= civil(today()) then text = text .. " " .. y end
    return text
end

-- The same in a sentence: "w niedzielę", "we wtorek"
local function onDay(d) return (d == 2 and "we " or "w ") .. WD_ACC[d] end
local function dayWhen(day)
    local diff = day - today()
    if diff > 2 and diff < 7 then return onDay(weekday(day)) end
    return dayText(day)
end

local PART_TEXT = { rano = "rano", popoludniu = "po południu", wieczor = "wieczorem" }
local PART_ORDER = { rano = 8 * 60, popoludniu = 14 * 60, wieczor = 19 * 60 }

local function repeatText(t)
    local n = t.n or 1
    if t.every == "day" then
        return n == 1 and "codziennie" or ("co " .. n .. " dni")
    elseif t.every == "week" then
        local names = {}
        for i, d in ipairs(t.days) do names[i] = WD_ACC[d] end
        local list = table.concat(names, ", ", 1, math.max(1, #names - 1)) .. (#names > 1 and (" i " .. names[#names]) or "")
        if n == 1 then return #names == 7 and "codziennie" or ("co " .. list) end
        return "co " .. n .. " " .. plural(n, "tydzień", "tygodnie", "tygodni") .. ", " .. (t.days[1] == 2 and "we " or "w ") .. list
    elseif t.every == "month" then
        if n == 12 then return "co rok" end
        return n == 1 and "co miesiąc" or ("co " .. n .. " " .. plural(n, "miesiąc", "miesiące", "miesięcy"))
    end
end

local function hourText(t)
    if t.time then return t.time end
    return t.part and PART_TEXT[t.part] or nil
end

local function joined(...)
    local out = {}
    for i = 1, select("#", ...) do
        local p = select(i, ...)
        if p then out[#out + 1] = p end
    end
    return table.concat(out, " · ")
end

--------------------------------------------------------------------------------
-- Text: "podlać kwiaty co niedziela rano" -> what, when, how often
--------------------------------------------------------------------------------

local function cut(s, n)
    local chars = 0
    for i = 1, #s do
        local b = s:byte(i)
        if b < 128 or b >= 192 then
            chars = chars + 1
            if chars > n then return s:sub(1, i - 1) end
        end
    end
    return s
end

local function normalize(s, max)
    s = tostring(s or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return (cut(s, max or MAX_LABEL):gsub(" $", ""))
end

local FOLD = {
    ["ą"] = "a", ["ć"] = "c", ["ę"] = "e", ["ł"] = "l", ["ń"] = "n", ["ó"] = "o", ["ś"] = "s", ["ź"] = "z", ["ż"] = "z",
    ["Ą"] = "a", ["Ć"] = "c", ["Ę"] = "e", ["Ł"] = "l", ["Ń"] = "n", ["Ó"] = "o", ["Ś"] = "s", ["Ź"] = "z", ["Ż"] = "z",
}
local UPPER = { ["ą"] = "Ą", ["ć"] = "Ć", ["ę"] = "Ę", ["ł"] = "Ł", ["ń"] = "Ń", ["ó"] = "Ó", ["ś"] = "Ś", ["ź"] = "Ź", ["ż"] = "Ż" }

local function fold(s)
    return (tostring(s or ""):gsub("[\195\196\197][\128-\191]", FOLD):lower())
end

local function key(s) return fold(normalize(s)) end

local function capital(s)
    local two = s:sub(1, 2)
    if UPPER[two] then return UPPER[two] .. s:sub(3) end
    local b = s:byte(1)
    if b and b >= 97 and b <= 122 then return s:sub(1, 1):upper() .. s:sub(2) end
    return s -- upper() of half a letter breaks it in gopher-lua ("Śmieci")
end

-- Every form a day is said in; plural ones ("w piątki") repeat every week
local DAY_WORD = {
    poniedzialek = 1, poniedzialku = 1, wtorek = 2, wtorku = 2, sroda = 3, srode = 3, srody = 3,
    czwartek = 4, czwartku = 4, piatek = 5, piatku = 5, sobota = 6, sobote = 6, soboty = 6,
    niedziela = 7, niedziele = 7, niedzieli = 7, weekend = 6, weekendu = 6,
}
local DAYS_WORD = { poniedzialki = 1, wtorki = 2, srody = 3, czwartki = 4, piatki = 5, soboty = 6, weekendy = 6 }
local MONTH_WORD = {}
for i, m in ipairs(MONTH_GEN) do MONTH_WORD[fold(m)] = i end
for i, m in ipairs({ "styczen", "luty", "marzec", "kwiecien", "maj", "czerwiec", "lipiec", "sierpien", "wrzesien", "pazdziernik",
    "listopad", "grudzien" }) do MONTH_WORD[m] = i end -- "5 styczeń"
local NUMBER = { dwa = 2, dwie = 2, drugi = 2, druga = 2, trzy = 3, trzeci = 3, trzecia = 3, cztery = 4, piec = 5, szesc = 6, siedem = 7,
    osiem = 8, dziewiec = 9, dziesiec = 10 }
local UNIT = {
    dzien = "day", dni = "day", tydzien = "week", tygodnie = "week", tygodni = "week", tygodniu = "week",
    miesiac = "month", miesiace = "month", miesiecy = "month", miesiacu = "month", rok = "year", roku = "year", lata = "year", lat = "year",
    kwartal = "quarter", kwartale = "quarter", kwartaly = "quarter",
}
local UNIT_MONTHS = { quarter = 3, year = 12 }
local DAYTIME = { rano = "rano", ranek = "rano", ranka = "rano", wieczor = "wieczor", wieczora = "wieczor" }
-- After "2.5" these say it is an amount, not a date
local MEASURE = {}
for w in ("zl kg g dag l ml m mm cm km kw litra litry metra metry kilo cala"):gmatch("%S+") do MEASURE[w] = true end
local EACH = { co = true, kazdy = true, kazda = true, kazde = true, kazdego = true }
local IN = { w = true, we = true }
local NEXT = { przyszly = true, przyszla = true, nastepny = true, nastepna = true, przyszlym = true, nastepnym = true }
local THIS = { ten = true, te = true, najblizszy = true, najblizsza = true }
local BEFORE_DATE = { w = true, we = true, na = true, ["do"] = true, od = true, dnia = true }
local NEAR_DAY = { dzis = 0, dzisiaj = 0, jutro = 1, pojutrze = 2 }
-- After "o 15" these say it is an hour: "o 15 do babci", not "o 5 rzeczy"
local AFTER_HOUR = { ["do"] = true, w = true, we = true, na = true, z = true, ze = true, u = true, i = true, zeby = true }

local function clock(w)
    local h, m = w:match("^(%d%d?)[:%.](%d%d)$")
    if not h then h, m = w:match("^(%d%d?)$"), "0" end
    if not h then return nil end
    h, m = tonumber(h), tonumber(m)
    if h < 24 and m < 60 then return string.format("%02d:%02d", h, m) end
end

local function insertDay(days, d)
    for _, x in ipairs(days) do
        if x == d then return end
    end
    days[#days + 1] = d
    table.sort(days)
end

-- More days after the one before word j: "i piątek", ", środę", "i w piątek"; returns the next word's number
local function moreDays(w, raw, j, days)
    while true do
        local k = j
        if w[k] == "i" or w[k] == "oraz" then k = k + 1 elseif not raw[j - 1]:match(",$") then return j end
        if IN[w[k]] or EACH[w[k]] then k = k + 1 end
        local d = DAY_WORD[w[k] or ""] or DAYS_WORD[w[k] or ""]
        if not d then return j end
        insertDay(days, d)
        j = k + 1
    end
end

local function infinitive(word) return word ~= nil and word:match("ć[,%.!;]*$") ~= nil end

-- "10" or "10-go" as a day of the month
local function dayNumber(word)
    local d = tonumber((word or ""):match("^(%d%d?)$") or (word or ""):match("^(%d%d?)%-?go$") or "")
    if d and d >= 1 and d <= 31 then return d end
end

-- How much time from word j on: "3 miesiące", "tydzień", "pół roku": number, unit (day, week, month), words taken
local function amount(w, j)
    local a, b = w[j] or "", w[j + 1] or ""
    if a == "pol" and b == "roku" then return 6, "month", 2 end
    local n, unit, used = 1, UNIT[a], 1
    if not unit then n, unit, used = tonumber(a) or NUMBER[a], UNIT[b], 2 end
    if not (unit and n and n >= 1 and n <= 365 and n % 1 == 0) then return nil end
    if UNIT_MONTHS[unit] then return n * UNIT_MONTHS[unit], "month", used end
    return n, unit, used
end

-- The coming day of this month and number, nil when neither this year nor the next has it ahead
local function dateOf(m, d, year)
    local this = civil(today())
    for y = year or this, year or this + 1 do
        if m >= 1 and m <= 12 and d >= 1 and d <= monthDays(y, m) and dayOf(y, m, d) >= today() then return dayOf(y, m, d) end
    end
end

-- One phrase at word i: how many words it takes, 0 when none; r collects the meaning.
-- w: words folded, raw: as typed, near: the word before belonged to a phrase
local function phrase(w, raw, i, r, near)
    local a, b, c = w[i], w[i + 1] or "", w[i + 2] or ""
    local now = today()

    if a == "codziennie" then r.every, r.n = "day", 1 return 1 end
    if EACH[a] then
        if DAY_WORD[b] then
            r.every, r.n, r.days = "week", 1, r.days or {}
            insertDay(r.days, DAY_WORD[b])
            return moreDays(w, raw, i + 2, r.days) - i
        end
        if b == "dnia" then r.every, r.n = "day", 1 return 2 end
        if DAYTIME[b] then r.every, r.n, r.part = "day", 1, DAYTIME[b] return 2 end -- "co rano"
        local n, unit, used = amount(w, i + 1)
        if n then
            r.every, r.n = unit, n
            used = used + 1
            -- "co miesiąc 10. zapłacić", not "co miesiąc 2 książki"
            local j = i + used
            local dom = unit == "month" and dayNumber(w[j])
            if dom and (raw[j]:match("%.$") or w[j]:match("go$") or not w[j + 1] or infinitive(raw[j + 1])) then
                r.dom = dom
                used = used + 1
            end
            return used
        end
        n = tonumber(b) or NUMBER[b]
        if n and n >= 2 and n <= 52 and n % 1 == 0 and DAY_WORD[c] then -- "co drugi wtorek"
            r.every, r.n, r.days = "week", n, { DAY_WORD[c] }
            return moreDays(w, raw, i + 3, r.days) - i
        end
        return 0
    end
    if a == "raz" then -- "raz w tygodniu", "raz na 2 miesiące", "raz dziennie"
        if b == "dziennie" then r.every, r.n = "day", 1 return 2 end
        if b ~= "w" and b ~= "na" then return 0 end
        local n, unit, used = amount(w, i + 2)
        if not n then return 0 end
        r.every, r.n = unit, n
        return used + 2
    end
    if IN[a] and NEXT[b] then -- of the next week, Monday to Sunday
        local monday = 7 * (weekOf(now) + 1) - 3
        if DAY_WORD[c] then r.due = monday + DAY_WORD[c] - 1 return 3 end
        if c == "tygodniu" then r.due, r.monday = monday, monday return 3 end
        if c == "miesiacu" then r.due = addMonths(now, 1, 1) return 3 end
        return 0
    end
    if IN[a] and THIS[b] and DAY_WORD[c] then r.onDay = DAY_WORD[c] return 3 end
    if IN[a] and EACH[b] and b ~= "co" then -- "w każdą sobotę"
        local used = phrase(w, raw, i + 1, r, near)
        return used > 0 and used + 1 or 0
    end

    if NEAR_DAY[a] then r.due = now + NEAR_DAY[a] return 1 end
    if a == "rano" then r.part = "rano" return 1 end
    if a == "wieczorem" then r.part = "wieczor" return 1 end
    if a == "po" and b == "poludniu" then r.part = "popoludniu" return 2 end
    if a == "za" then
        local n, unit, used = amount(w, i + 1)
        if not n or UNIT[b] == "quarter" then return 0 end -- "zapłacić za kwartał"
        if unit == "day" then r.due = now + n
        elseif unit == "week" then r.due, r.weeks = now + 7 * n, n
        else r.due = addMonths(now, n) end
        return used + 1
    end
    if (a == "od" or a == "do") and b == "jutra" then r.due = now + 1 return 2 end
    if BEFORE_DATE[a] and (NEAR_DAY[b] or b:match("^%d")) then -- "na 24 grudnia", "do jutro"
        local used = phrase(w, raw, i + 1, r, near)
        return used > 0 and used + 1 or 0
    end
    if IN[a] and (DAYS_WORD[b] or DAY_WORD[b]) then
        local plural_ = DAYS_WORD[b] or raw[i + 1]:match("iedziele[,%.!;]*$") -- "niedziele", not "niedzielę"
        local days = { DAYS_WORD[b] or DAY_WORD[b] }
        local after = moreDays(w, raw, i + 2, days)
        if plural_ or #days > 1 then
            r.every, r.n, r.days = "week", r.every == "week" and r.n or 1, r.days or {}
            for _, d in ipairs(days) do insertDay(r.days, d) end
        else
            r.onDay = days[1]
        end
        return after - i
    end
    if (a == "do" or a == "na" and b ~= "weekend") and DAY_WORD[b] then
        r.onDay = DAY_WORD[b]
        return 2
    end
    if a == "o" and clock(b) then
        if b:find("[:%.]") or near or i == 1 or c == "" or AFTER_HOUR[c] or raw[i + 1]:match(",$")
            or infinitive(raw[i + 2]) or phrase(w, raw, i + 2, {}) > 0 then
            r.time = clock(b)
            local two = c == "i" and w[i + 3] or raw[i + 1]:match(",$") and c
            if two and clock(two) then r.unclear = "o " .. b .. " i " .. two end
            return 2
        end
        return 0
    end
    local dd, mm, yy = a:match("^(%d%d?)%.(%d%d)%.?(%d*)$") -- "15.01", "15.01.2027"
    if dd and (yy == "" or yy:match("^2%d%d%d$")) and not MEASURE[b] then
        mm = tonumber(mm)
        local due = dateOf(mm, tonumber(dd), tonumber(yy))
        -- after a day "15.10" is an hour, "15.01" is not
        local that = due and (r.due == due or r.onDay == weekday(due))
        local hour = (r.due or r.onDay) and yy == "" and clock(a) and (mm % 10 == 0 or mm % 5 == 0 and not that)
        if due and not hour then r.due = due return 1 end
    end
    if a:match("^%d%d?:%d%d$") and clock(a) then r.time = clock(a) return 1 end
    local d = dayNumber(a)
    if d and MONTH_WORD[b] then
        local said = c:match("^2%d%d%d$")
        local due = dateOf(MONTH_WORD[b], d, tonumber(said))
        if not due then return 0 end
        r.due = due
        if not said then return 2 end
        local e = w[i + 3]
        return (e == "roku" or e == "r") and 4 or 3
    end
    if d then -- "10 każdego miesiąca", "10. dnia każdego miesiąca"
        local j = b == "dnia" and i + 2 or i + 1
        if EACH[w[j] or ""] and (w[j + 1] == "miesiaca" or w[j + 1] == "miesiac") then
            r.every, r.n, r.dom = "month", 1, d
            return j + 2 - i
        end
    end
    return 0
end

-- How a spoken job begins: "przypomnij mi jutro, żeby...", "dodaj zadanie ..."
local function dropOpening(kept)
    local function first() return (fold(kept[1] or ""):gsub("[,%.!;:]+$", "")) end
    local function drop() table.remove(kept, 1) end
    if first() == "dodaj" and fold(kept[2] or ""):match("^zadani[ea]") then drop() drop() end
    if first() == "przypomnij" and #kept > 1 then
        drop()
        if first() == "mi" or first() == "nam" then drop() end
    end
    while #kept > 1 and (first() == "zeby" or kept[1] == "że" or kept[1] == "Że" or first() == "trzeba") do drop() end
end

-- Words about time that stayed in the name: the date was not understood
local function leftover(kept)
    for i, raw in ipairs(kept) do
        local w, before = fold(raw):gsub("[,%.!;]+$", ""), fold(kept[i - 1] or "")
        local days = DAY_WORD[w] or DAYS_WORD[w] or UNIT[w] == "week" or UNIT[w] == "month" or w == "miesiaca" or w == "dziennie"
        if days and before ~= "na" and before ~= "caly" then return before ~= "" and (kept[i - 1] .. " " .. raw) or raw end
        if MONTH_WORD[w] and before:match("^%d") or w == "roku" and NEXT[before]
            or UNIT[w] == "day" and (before == "kilka" or before == "pare") then return kept[i - 1] .. " " .. raw end
        if w:match("^godzin") and (before == "co" or fold(kept[i - 2] or "") == "co") then return "co … " .. raw end
        local d, m = w:match("^(%d%d?)%.(%d%d?)$")
        if not d then d, m = w:match("^(%d%d?)%.(%d%d?)%.2%d%d%d$") end
        if not d then d, m = w:match("^%d%d?%-(%d%d?)%.(%d%d?)$") end
        d, m = tonumber(d), tonumber(m)
        if d and d >= 1 and d <= 31 and m >= 1 and m <= 12 and not MEASURE[fold(kept[i + 1] or "")] then return raw end -- "31.04", "15.1"
        if w == "od" and (kept[i + 1] or ""):match("^%d") then return raw .. " " .. kept[i + 1] end
    end
end

local function parseWhen(text)
    local words, plain = {}, {}
    for raw in normalize(text, MAX_TEXT):gmatch("%S+") do
        words[#words + 1] = raw
        plain[#plain + 1] = (fold(raw):gsub("[,%.!;]+$", ""))
    end
    local r, kept = {}, {}
    local i, near, afterDay = 1, false, false
    while i <= #words do
        local had = { due = r.due, onDay = r.onDay, time = r.time, part = r.part, every = r.every }
        local used = phrase(plain, words, i, r, near)
        if used > 0 then
            for k, v in pairs(had) do -- said twice: "rano i wieczorem", "5 stycznia i 19 stycznia"
                if r[k] ~= v then r.unclear = r.unclear or table.concat(words, " ", i, i + used - 1) end
            end
            i, near = i + used, true
            afterDay = r.due ~= nil or r.onDay ~= nil
        elseif afterDay and (i == #words or plain[i]:find("%.")) and not r.time and clock(plain[i]) then
            r.time = clock(plain[i]) -- "jutro 15", "jutro 15.30 dentysta"
            i = i + 1
        else
            kept[#kept + 1] = words[i]
            i, near, afterDay = i + 1, false, false
        end
    end
    if r.onDay and r.due and r.every ~= "week" and not r.unclear then
        if r.weeks then -- "w sobotę za tydzień": a week after the coming one
            r.due, r.onDay = nextWeekday(today() - 1, r.onDay) + 7 * r.weeks, nil
        elseif r.monday then -- "w przyszłym tygodniu w piątek"
            r.due, r.onDay = r.monday + r.onDay - 1, nil
        elseif weekday(r.due) ~= r.onDay then
            local _, m, d = civil(r.due)
            r.unclear = onDay(r.onDay) .. ", " .. d .. " " .. MONTH_GEN[m]
        end
    end
    -- two times that do not agree: neither is taken
    if r.unclear then return { label = capital(normalize(text)), unclear = r.unclear } end
    dropOpening(kept)
    local label = normalize(table.concat(kept, " ")):gsub("[,;%s]+$", "")
    if label == "" then return { label = capital(normalize(text)) } end -- only a date: it is the name
    r.label = capital(label)
    r.unclear = leftover(kept)
    if r.time then
        local h, m = r.time:match("^(%d+):(%d+)$")
        h = tonumber(h)
        if h < 12 and (r.part == "popoludniu" or r.part == "wieczor") then r.time = clock((h + 12) .. ":" .. m) end -- "o 7 wieczorem"
        r.part = nil
    end
    return r
end

-- A name as typed -> the configured one: exact, else the only one sharing its start ("ani" for "Ania")
local function person(name)
    local k = fold(name)
    if k == "" then return nil end
    local hit, n = nil, 0
    for _, p in ipairs(people) do
        local have = fold(p)
        if have == k then return p end
        if #k >= 3 and math.abs(#have - #k) <= 1 and have:sub(1, #have - 1) == k:sub(1, #have - 1) then hit, n = p, n + 1 end
    end
    return n == 1 and hit or nil
end

-- Takes out "@Ania", "na zmianę", "3pkt", "ważne" and a closing "!"; the rest says what and when
local function extract(text)
    local m, kept, names = {}, {}, {}
    local words = {}
    for w in normalize(text, MAX_TEXT):gmatch("%S+") do words[#words + 1] = w end
    local i = 1
    while i <= #words do
        local w = words[i]
        local bare = fold(w):gsub("[,;%.!]+$", "")
        local at = w:match("^@(.-)[,;%.!]*$")
        local pts = bare:match("^([123])pkt$")
        if at and fold(at) == "nikt" then
            m.nobody = true
        elseif at and person(at) then
            names[#names + 1] = person(at)
            if w:match("!$") then m.imp = true end
        elseif at and #people > 0 then
            m.unknown = at
            kept[#kept + 1] = w
        elseif bare == "na" and fold(words[i + 1] or ""):gsub("[,;%.!]+$", "") == "zmiane" and #people > 1 then
            m.rotate = true
            i = i + 1
        elseif pts then
            m.pts = tonumber(pts)
        elseif bare == "wazne" or w:match("^!+$") then
            m.imp = true
        elseif bare == "zwykle" and i == #words then
            m.imp = false
        else
            if i == #words and w:match("!$") then
                m.imp = true
                w = w:gsub("!+$", "")
            end
            kept[#kept + 1] = w
        end
        i = i + 1
    end
    if m.rotate and #names < 2 then
        local first = names[1]
        local start = 1
        for j, p in ipairs(people) do
            if p == first then start = j end
        end
        names = {}
        for j = 0, #people - 1 do names[#names + 1] = people[(start - 1 + j) % #people + 1] end
    end
    if #names > 1 then
        m.who, m.rota = names[1], names
    else
        m.who = names[1]
    end
    return table.concat(kept, " "), m
end

local function parse(text)
    local rest, m = extract(text)
    if rest == "" then rest = normalize(text, MAX_TEXT) end
    local r = parseWhen(rest)
    r.who, r.rota, r.imp, r.pts, r.unknown, r.nobody = m.who, m.rota, m.imp, m.pts, m.unknown, m.nobody
    return r
end

--------------------------------------------------------------------------------
-- When a job is due
--------------------------------------------------------------------------------

local function hasDay(days, d)
    for _, x in ipairs(days or {}) do
        if x == d then return true end
    end
    return false
end

-- Sets the rule and the first day from what parse understood
local function schedule(t, r)
    local now = today()
    t.every, t.n, t.days, t.dom = r.every, r.every and r.n or nil, nil, nil
    if r.every == "week" then
        t.days = r.days or { r.onDay or weekday(r.due or now) }
    end
    if r.every == "week" then
        t.due = r.due or now -- "co sobotę od 1 stycznia": the first Saturday from then
        while not hasDay(t.days, weekday(t.due)) do t.due = t.due + 1 end
    elseif r.due then
        t.due = r.due
    elseif r.onDay then
        t.due = nextWeekday(now - 1, r.onDay)
    elseif r.every == "month" and r.dom then
        local y, m = civil(now)
        t.due = dayOf(y, m, math.min(r.dom, monthDays(y, m)))
        if t.due < now then t.due = addMonths(t.due, 1, r.dom) end
    elseif r.every == "month" then
        t.due = addMonths(now, r.n) -- "filtr co 3 miesiące": the first one in three months
    else
        t.due = now
    end
    if t.every == "month" then
        local _, _, d = civil(t.due)
        t.dom = not r.due and r.dom or d
    end
    t.anchor = t.due
    t.part, t.time = r.part, r.time
    t.who, t.rota, t.pts, t.imp = r.who, r.rota and copy(r.rota) or nil, r.pts, r.imp or nil
end

-- The next day of a repeating job done now; counted from its own day when done early
local function nextDue(t)
    local base = math.max(today(), t.due)
    if t.every == "day" then return base + t.n end
    if t.every == "week" then
        local day = base + 1
        for _ = 1, 7 * t.n + 7 do
            if hasDay(t.days, weekday(day)) and (weekOf(day) - weekOf(t.anchor)) % t.n == 0 then return day end
            day = day + 1
        end
        return base + 7 * t.n
    end
    local k = t.n
    local day = addMonths(t.anchor, k, t.dom)
    while day <= base do
        k = k + t.n
        day = addMonths(t.anchor, k, t.dom)
    end
    return day
end

--------------------------------------------------------------------------------
-- The tasks
--------------------------------------------------------------------------------

local function whole(v, lo, hi)
    v = tonumber(v)
    if v and v % 1 == 0 and v >= lo and v <= hi then return v end
end

-- A task read from the store, nil when it is not one
local function sane(it)
    if type(it) ~= "table" or it.id == nil or type(it.label) ~= "string" then return nil end
    local due = whole(it.due, 0, 100000)
    if not due then return nil end
    local t = { id = tostring(it.id), label = it.label, due = due, anchor = whole(it.anchor, 0, 100000) or due,
        part = PART_TEXT[it.part] and it.part or nil, time = type(it.time) == "string" and clock(it.time) or nil }
    local n = whole(it.n, 1, 4380)
    if it.every == "day" and n then
        t.every, t.n = "day", n
    elseif it.every == "week" and n and type(it.days) == "table" then
        t.days = {}
        for _, d in ipairs(it.days) do
            if whole(d, 1, 7) then insertDay(t.days, tonumber(d)) end
        end
        if #t.days > 0 then t.every, t.n = "week", n else t.days = nil end
    elseif it.every == "month" and n then
        local _, _, d = civil(t.anchor)
        t.every, t.n, t.dom = "month", n, whole(it.dom, 1, 31) or d
    end
    if type(it.who) == "string" and it.who ~= "" then t.who = it.who end
    if type(it.rota) == "table" then
        local rota = {}
        for _, p in ipairs(it.rota) do
            if type(p) == "string" then rota[#rota + 1] = p end
        end
        if #rota > 1 then t.rota = rota end
    end
    t.pts = whole(it.pts, 1, 3)
    t.imp = it.imp == true or nil
    if type(it.note) == "string" and it.note ~= "" then t.note = it.note end
    if type(it.steps) == "table" then
        local steps = {}
        for _, s in ipairs(it.steps) do
            if type(s) == "table" and type(s.t) == "string" and #steps < MAX_STEPS then
                steps[#steps + 1] = { t = s.t, done = s.done == true }
            end
        end
        if #steps > 0 then t.steps = steps end
    end
    return t
end

local function restore()
    clear(tasks)
    clear(finished)
    local saved = plugin:kvGet("tasks", {})
    for _, it in ipairs(type(saved) == "table" and saved or {}) do
        local t = sane(it)
        if t then tasks[#tasks + 1] = t end
    end
    local done = plugin:kvGet("finished", {})
    for _, f in ipairs(type(done) == "table" and done or {}) do
        local t = type(f) == "table" and sane(f.task)
        if t and f.id ~= nil and tonumber(f.day) then
            finished[#finished + 1] = { id = tostring(f.id), day = tonumber(f.day), at = tostring(f.at or ""), task = t,
                after = whole(f.after, 0, 100000), by = type(f.by) == "string" and f.by or nil }
        end
    end
    clear(ready)
    local own = plugin:kvGet("ready", nil)
    state.ownReady = type(own) == "table"
    for _, it in ipairs(state.ownReady and own or {}) do
        local t = type(it) == "table" and #ready < MAX_READY and sane({ id = 0, due = 0, label = it.label, every = it.every,
            n = it.n, days = it.days, part = it.part, time = it.time, who = it.who, rota = it.rota, pts = it.pts,
            imp = it.imp })
        if t then ready[#ready + 1] = { label = t.label, every = t.every, n = t.n, days = t.days, part = t.part, time = t.time,
            dom = whole(it.dom, 1, 31), onDay = whole(it.onDay, 1, 7), who = t.who, rota = t.rota, pts = t.pts,
            imp = t.imp } end
    end
    state.next = whole(plugin:kvGet("nextId", 1), 1, 2 ^ 50) or 1
    clear(history)
    local past = plugin:kvGet("history", {})
    for _, h in ipairs(type(past) == "table" and past or {}) do
        if type(h) == "table" and type(h.label) == "string" and tonumber(h.day) then
            history[#history + 1] = { fid = tostring(h.fid), label = h.label, day = tonumber(h.day), at = tostring(h.at or ""),
                by = type(h.by) == "string" and h.by or nil, pts = whole(h.pts, 1, 3) or 1 }
        end
    end
    local mem = plugin:kvGet("sent", nil)
    if type(mem) == "table" then
        sent.day, sent.morning, sent.evening = tonumber(mem.day) or 0, mem.morning, mem.evening
        sent.keys, sent.times = type(mem.keys) == "table" and mem.keys or {}, type(mem.times) == "table" and mem.times or {}
    else
        sent.day, sent.morning, sent.evening, sent.keys, sent.times = 0, nil, nil, {}, {}
    end
    clear(outbox.added)
    clear(outbox.done)
end

local function newId()
    local id = tostring(state.next)
    state.next = state.next + 1
    return id
end

-- Yesterday's done jobs go at midnight
local function prune()
    local now = today()
    for i = #finished, 1, -1 do
        if finished[i].day < now then table.remove(finished, i) end
    end
end

local function describe(t)
    return { id = t.id, label = t.label, day = t.due - today(), when = dayText(t.due),
        rule = repeatText(t), time = hourText(t), who = t.who, turns = t.rota and copy(t.rota) or nil,
        points = t.pts or 1, important = t.imp == true, note = t.note, steps = t.steps and copy(t.steps) or nil }
end

local function minutes(t)
    if t.time then
        local h, m = t.time:match("^(%d+):(%d+)$")
        return tonumber(h) * 60 + tonumber(m)
    end
    return t.part and PART_ORDER[t.part] or 0
end

-- The soonest first; due: other days to sort by, by id
local function sorted(due)
    local now, out = today(), {}
    due = due or {}
    for i, t in ipairs(tasks) do out[i] = t end
    table.sort(out, function(a, b)
        local da, db = math.max(due[a.id] or a.due, now), math.max(due[b.id] or b.due, now)
        if da ~= db then return da < db end
        if (a.imp == true) ~= (b.imp == true) then return a.imp == true end
        local ma, mb = minutes(a), minutes(b)
        if ma ~= mb then return ma < mb end
        return tonumber(a.id) < tonumber(b.id)
    end)
    return out
end

local function changed()
    prune()
    plugin:kvSet("tasks", copy(tasks))
    plugin:kvSet("finished", copy(finished))
    plugin:kvSet("nextId", state.next)
    plugin:kvSet("history", copy(history))
    if #listeners == 0 then return end
    local list = plugin:items()
    for _, cb in ipairs(listeners) do
        local ok, err = pcall(cb, list)
        if not ok then plugin:log("warn", "onChange: " .. tostring(err)) end
    end
end

local function byId(id)
    for i, t in ipairs(tasks) do
        if t.id == tostring(id) then return t, i end
    end
end

-- A job of this name; with due only one that would stand for the same job
local function byKey(k, due)
    for _, t in ipairs(tasks) do
        if key(t.label) == k and (not due or t.every or t.due == due) then return t end
    end
end

local function wordsOf(k)
    local out = {}
    for w in k:gmatch("%w+") do out[#out + 1] = w end
    return out
end

-- The same word in another form: "kwiaty" and "kwiatki", not "przegląd" and "przedszkole"
local function sameWord(a, b)
    if a == b then return true end
    local short, n = math.min(#a, #b), 0
    while n < short and a:byte(n + 1) == b:byte(n + 1) do n = n + 1 end
    return n >= 4 and n >= short - 3
end

-- Said in passing, not a part of the name
local FILLER = { juz = true, dzis = true, dzisiaj = true, wlasnie = true, zadanie = true, gotowe = true, dla = true }
local function verb(w) return w:match("l[ea]m$") or w:match("l[iy]smy$") or w:match("c$") end

-- The soonest job of this name: one-off ones may share it ("dentysta" twice)
local function soonest(k)
    local found, n = nil, 0
    for _, t in ipairs(tasks) do
        if key(t.label) == k then
            n = n + 1
            if not found or t.due < found.due then found = t end
        end
    end
    return found, n
end

-- "podlałem kwiaty" for "Podlej kwiaty": "yes" when everything but the verb is in the name,
-- "near" when only some words are ("podlałem ogród")
local function fits(k, label)
    local q, have = wordsOf(k), wordsOf(key(label))
    local any, object, all = false, false, true
    for i, w in ipairs(q) do
        local hit = false
        for j, h in ipairs(have) do
            if sameWord(w, h) then
                hit = true
                if #w >= 4 then any = true end
                if #w >= 3 and (j > 1 or #have == 1) then object = true end
            end
        end
        if not hit and #w >= 3 and not FILLER[w] and not (i == 1 and #q > 1 and verb(w)) then all = false end
    end
    return (all and object and "yes") or (any and "near") or nil
end

-- A task by what was said: the same name, else the only one starting with it, else the only one
-- with a word starting so, else (not when strict) the one named with another form of its words
local function find(text, strict)
    if type(text) ~= "string" or key(text) == "" then return nil, "podaj nazwę zadania" end
    local k = key(text)
    local exact, n = soonest(k)
    if exact and n > 1 and strict then
        return nil, "są " .. n .. " zadania „" .. exact.label .. "”: usuń właściwe na liście"
    end
    if exact then return exact end
    local starts, has, near = {}, {}, {}
    local plain = table.concat(wordsOf(k), " ")
    for _, t in ipairs(tasks) do
        local at = plain ~= "" and (" " .. table.concat(wordsOf(key(t.label)), " ")):find(" " .. plain, 1, true)
        if at == 1 then starts[#starts + 1] = t end
        if at then has[#has + 1] = t end
    end
    local hits = #starts > 0 and starts or has
    if #hits == 0 then
        for _, t in ipairs(tasks) do
            local how = fits(k, t.label)
            if how == "yes" and not strict then hits[#hits + 1] = t elseif how then near[#near + 1] = t end
        end
    end
    local one = #hits > 0
    for _, t in ipairs(hits) do one = one and key(t.label) == key(hits[1].label) end
    if one and (#hits == 1 or not strict) then return (soonest(key(hits[1].label))) end
    local names = {}
    for i, t in ipairs(#hits > 0 and hits or near) do
        if i <= 5 then names[i] = t.label end
    end
    if #hits == 0 then
        return nil, "nie ma zadania „" .. normalize(text) .. "”" .. (#names > 0 and (", podobne: " .. table.concat(names, ", ")) or "")
    end
    return nil, "„" .. normalize(text) .. "” pasuje do kilku: " .. table.concat(names, ", ")
end

local function openEditor(id)
    state.edit, state.editAt, state.sure = id, os.time(), nil
end

local function closeEditor()
    state.edit, state.sure = nil, nil
end

-- The task in the editor, nil when none; it closes by itself after a while
local function edited()
    if not state.edit then return nil end
    local t = byId(state.edit)
    if not t or os.time() - state.editAt > EDIT_IDLE then
        closeEditor()
        return nil
    end
    return t
end

local function said(t)
    local rule = repeatText(t)
    local when = dayWhen(t.due)
    local hour = hourText(t)
    if hour then when = when .. (t.time and " o " or " ") .. hour end
    return t.label .. ", " .. (rule and (rule .. ", najbliżej " .. when) or when)
        .. (t.who and (", " .. t.who .. (t.rota and " (na zmianę)" or "")) or "") .. (t.imp and ", ważne" or "")
end

local addNew

-- A text from a person: with a time in it that is not understood it is refused once, sent again it is a name
local function understood(text)
    local r = parse(text)
    if r.unknown then return nil, "Nie znam domownika „" .. r.unknown .. "”. Są: " .. table.concat(people, ", ") end
    local k = fold(normalize(text, MAX_TEXT))
    local again = state.unclear and state.unclear.k == k and os.time() - state.unclear.at < 300
    state.unclear = r.unclear and not again and { k = k, at = os.time() } or nil
    if state.unclear then
        return nil, "Nie rozumiem terminu „" .. r.unclear .. "”. Napisz np. „co sobotę”, „jutro o 15” albo „5 stycznia”. "
            .. "Jeśli to część nazwy, wyślij jeszcze raz"
    end
    return r
end

-- Shows the list where the job is: a new one is not lost on another page
local function showJob(t)
    state.view, state.page, state.viewAt = t.due <= today() and "dzis" or "pozniej", 1, os.time()
    state.showId = t.id
end

-- What was just deleted, for "Cofnij"
local function gone(kind, item, at)
    state.goneNo = (state.goneNo or 0) + 1
    state.gone = { no = state.goneNo, kind = kind, item = copy(item), index = at, at = os.time() }
end

--- Add a job from a text: "podlać kwiaty co niedziela", "dentysta jutro o 15", "filtr co 3 miesiące".
-- Without a day it is for today. A job of the same name is not added twice, except one-off ones on other days.
-- @return table { id, added, text } or nil, error
function plugin:add(text)
    if type(text) ~= "string" or normalize(text) == "" then return nil, "podaj, co trzeba zrobić" end
    local r = parse(text)
    return addNew(r.label, r)
end

-- A job named label, set as r (from parse or a tile)
function addNew(label, r)
    local new = { label = label }
    schedule(new, copy(r))
    local dated = not r.every and (r.due or r.onDay) -- "dentysta za tydzień" beside "dentysta 15 stycznia"
    for _, t in ipairs(tasks) do
        if key(t.label) == key(label) and (not dated or t.every or t.due == new.due) then
            return { id = t.id, added = false, text = "Już jest: " .. said(t) .. "." }
        end
    end
    if #tasks >= MAX_TASKS then return nil, "za dużo zadań (" .. MAX_TASKS .. ")" end
    local t = new
    t.id = newId()
    tasks[#tasks + 1] = t
    outbox.added[#outbox.added + 1] = { id = t.id, label = t.label, who = t.who }
    changed()
    return { id = t.id, added = true, text = "Dodano: " .. said(t) .. "." }
end

local function complete(t)
    local _, i = byId(t.id)
    prune()
    local f = { id = newId(), day = today(), at = datetime.now().time:sub(1, 5), task = copy(t), by = t.who }
    finished[#finished + 1] = f
    history[#history + 1] = { fid = f.id, label = t.label, by = f.by, pts = t.pts or 1, day = f.day, at = f.at }
    while #history > 0 and (#history > MAX_HISTORY or history[1].day < f.day - HISTORY_DAYS) do table.remove(history, 1) end
    outbox.done[#outbox.done + 1] = { fid = f.id, label = t.label, who = f.by }
    if t.rota then -- the next one's turn
        local at = 0
        for j, p in ipairs(t.rota) do
            if p == t.who then at = j end
        end
        t.who = t.rota[at % #t.rota + 1]
    end
    for _, s in ipairs(t.steps or {}) do s.done = false end
    if t.every then
        t.due = nextDue(t)
        t.anchor = t.due
        f.after = t.due
    else
        table.remove(tasks, i)
    end
    if state.edit == t.id then closeEditor() end
    changed()
end

-- A repeating job somebody did today, waiting for its next day
local function doneToday(t)
    if not t.every or t.due <= today() then return nil end
    for i = #finished, 1, -1 do
        local f = finished[i]
        if f.task.id == t.id and f.day == today() then return f end
    end
end

-- A deleted or done job back on the list
local function bring(item)
    local t = copy(item)
    if byId(t.id) then t.id = newId() end
    tasks[#tasks + 1] = t
end

--- Tick a job off, by name; a repeating one comes back on its next day, and is not done twice a day.
-- @return table { done, text } or nil, error
function plugin:done(text, by)
    local t, err = find(text)
    if not t then return nil, err end
    local who
    if type(by) == "string" and by ~= "" then
        who = person(by)
        if not who then return nil, "nie znam domownika „" .. by .. "”" end
    end
    if doneToday(t) then return { done = t.label, text = "Już zrobione: " .. t.label .. ". Następnym razem " .. dayWhen(t.due) .. "." } end
    complete(t)
    if who then ext.credit(finished[#finished].id, who) end
    return { done = t.label, text = "Zrobione: " .. t.label .. (t.every and (". Następnym razem " .. dayWhen(t.due)) or "") .. "." }
end

-- Takes back a job done today
local function undo(id)
    for i, f in ipairs(finished) do
        if f.id == tostring(id) then
            local t = byId(f.task.id)
            table.remove(finished, i)
            for j = #history, 1, -1 do
                if history[j].fid == f.id then table.remove(history, j) end
            end
            for j = #outbox.done, 1, -1 do
                if outbox.done[j].fid == f.id then table.remove(outbox.done, j) end
            end
            if t then
                -- done again since: that one now goes back to this one's day
                for _, g in ipairs(finished) do
                    if g.task.id == t.id and f.after and g.task.due == f.after then
                        g.task.due, g.task.anchor = f.task.due, f.task.anchor
                    end
                end
                if t.due == f.after then -- else changed since: it stays
                    t.due, t.anchor = f.task.due, f.task.anchor
                    t.who, t.steps = f.task.who, copy(f.task.steps)
                end
            else
                -- added again since: that one stands for it; one that was there before does not
                local same = byKey(key(f.task.label), f.task.due)
                if not same or tonumber(same.id) < tonumber(f.id) then bring(f.task) end
            end
            changed()
            return true
        end
    end
    return false
end

--- Put a job off: to a day said as in add ("jutro", "w sobotę", "za 3 dni"), tomorrow without one.
-- @return table { text } or nil, error
function plugin:postpone(text, to)
    local t, err = find(text)
    if not t then return nil, err end
    local r = {}
    if type(to) == "string" and normalize(to) ~= "" then
        r = parse("x " .. to)
        if DAY_WORD[fold(normalize(to))] then r = { onDay = DAY_WORD[fold(normalize(to))] } end
        if not r.onDay and r.days and #r.days == 1 then r.onDay = r.days[1] end -- "w niedziele" typed without ę
        if r.unclear or not (r.due or r.onDay) then return nil, "nie wiem, na kiedy: „" .. normalize(to) .. "”" end
    end
    t.due = r.due or (r.onDay and nextWeekday(today(), r.onDay)) or math.max(today(), t.due) + 1
    if r.part or r.time then t.part, t.time = r.part, r.time end
    changed()
    return { text = "Odłożone: " .. t.label .. ", " .. dayWhen(t.due) .. "." }
end

--- Remove a job for good, a repeating one with all its days.
-- Only by its name or a part of it, not by another form of its words.
-- @return table { removed, text } or nil, error
function plugin:remove(text)
    local t, err = find(text, true)
    if not t then return nil, err end
    local _, i = byId(t.id)
    table.remove(tasks, i)
    gone("job", t)
    changed()
    return { removed = t.label, text = "Usunięto: " .. t.label .. "." }
end

--- Every job, the soonest first: { id, label, day (0 today, 1 tomorrow, -1 yesterday), when, rule, time }
function plugin:items()
    local out = {}
    for i, t in ipairs(sorted()) do out[i] = describe(t) end
    return out
end

--- What is left for today, late jobs included: { items, count, text }
function plugin:pending(who)
    local now, list, names = today(), {}, {}
    who = who and person(who) or nil
    for _, t in ipairs(sorted()) do
        if t.due <= now and (not who or t.who == who or not t.who) then
            list[#list + 1] = describe(t)
            names[#names + 1] = t.label .. (hourText(t) and (" " .. (t.time and "o " or "") .. hourText(t)) or "")
                .. (t.who and (" (" .. t.who .. ")") or "")
        end
    end
    return { items = list, count = #list,
        text = #list == 0 and "Na dziś wszystko zrobione." or ("Na dziś (" .. #list .. "): " .. table.concat(names, ", ") .. ".") }
end

--- cb(items) after every change, items as from plugin:items(). Returns a function that unsubscribes.
function plugin:onChange(cb)
    if type(cb) ~= "function" then error("onChange(fn): fn is a function", 2) end
    listeners[#listeners + 1] = cb
    return function()
        for i, c in ipairs(listeners) do
            if c == cb then table.remove(listeners, i) return end
        end
    end
end

--- What the dashboard's text field sends: a new job, opened in the editor so what was understood
-- can be corrected.
-- @return string the toast, or false, error
function plugin:submit(text)
    if type(text) ~= "string" or normalize(text) == "" then return false, "Wpisz, co trzeba zrobić" end
    local r, err = understood(text)
    if r then r, err = addNew(r.label, r) end
    if not r then return false, err end
    openEditor(r.id)
    showJob(byId(r.id))
    return r.text
end

--- What the dashboard's name field sends: a new name for the job open in the editor. A field of its
-- own, so a job somebody else is adding never becomes a name.
-- @return string the toast, or false, error
function plugin:rename(text)
    if type(text) ~= "string" or normalize(text) == "" then return false, "Wpisz nową nazwę" end
    local t = edited()
    if not t then return false, "Najpierw dotknij zadania na liście" end
    local label = capital(normalize(text))
    local other = byKey(key(label))
    if other and other ~= t then return false, "Jest już zadanie „" .. other.label .. "”" end
    local old = t.label
    t.label = label
    openEditor(t.id)
    changed()
    return "„" .. old .. "” to teraz „" .. label .. "”"
end

--------------------------------------------------------------------------------
-- Actions for agents and voice (declared in plugin.json)
--------------------------------------------------------------------------------

plugin:action("add", function(p)
    if normalize(p.task) == "" then return nil, "podaj, co trzeba zrobić" end
    local r, err = understood(p.task)
    if not r then return nil, err end
    return addNew(r.label, r)
end)
plugin:action("done", function(p) return plugin:done(p.task, p.who) end)
plugin:action("postpone", function(p) return plugin:postpone(p.task, p.to) end)
plugin:action("remove", function(p) return plugin:remove(p.task) end)
plugin:action("list", function(p)
    if p and p.who and not person(p.who) then return nil, "nie znam domownika „" .. p.who .. "”" end
    local r = plugin:pending(p and p.who)
    r.later = {}
    for _, it in ipairs(plugin:items()) do
        if it.day > 0 and #r.later < 20 then r.later[#r.later + 1] = it end
    end
    return r
end)

--------------------------------------------------------------------------------
-- Drawing: theme tokens only, so light, dark and theme packs fit
--------------------------------------------------------------------------------

local W, PAD = 400, 14
local CHECK = "M-6 0.5 L-2 5 L6.5 -4.5"
local PENCIL = "M-6 6 L-5 2 L3 -6 L6 -3 L-2 5 Z M1 -4 L4 -1"

local function pick(name, when, a, b, tween)
    return Draw.bind(name, { map = { [when] = a, ["else"] = b }, tween = tween })
end

-- A pill sending action with arg, lit while variable name is when
local function chip(s, c)
    local ink, state_ = "$text", nil
    local g
    if c.name then
        ink = pick(c.name, c.when, "$onAccent", "$text", 150)
        state_ = pick(c.name, c.when, true, false)
    end
    g = s:group{ x = c.x, y = c.y, press = 0.94,
        tap = { action = c.action, arg = c.arg, label = c.label or c.text, state = state_, area = { 0, -3, c.w, c.h + 6 } } }
    g:rect{ w = c.w, h = c.h, r = c.h / 2, fill = c.fill or "$raised" }
    if c.name then g:rect{ w = c.w, h = c.h, r = c.h / 2, fill = pick(c.name, c.when, "$accent", "$accent/00", 150) } end
    g:text{ x = c.w / 2, y = c.h / 2, text = c.text, size = c.size or 13, weight = 600, fill = c.ink or ink, maxW = c.w - 10 }
end

-- A tap in the editor carries the job it was drawn for: another phone may have opened another one
local function forJob(value) return Draw.bind("id", { format = "%s:" .. value }) end

-- list = { { text, value, label }, ... } across the width
local function chips(s, y, h, list, c)
    local gap = 6
    local w = (W - 2 * PAD - gap * (#list - 1)) / #list
    for i, it in ipairs(list) do
        chip(s, { x = PAD + (i - 1) * (w + gap), y = y, w = w, h = h, text = it[1], arg = forJob(it[2]), label = it[3],
            action = c.action, name = c.names and c.names[i] or c.name, when = c.names and true or it[2], size = c.size })
    end
end

--------------------------------------------------------------------------------
-- zadania.dzis: today's jobs as cards, then what is done, then what comes
--------------------------------------------------------------------------------

-- "‹ 1 z 3 ›": the arrows send action with the variables prev and next, "" at the end
function ext.pager(s, y, action)
    local pager = s:group{ y = y, show = Draw.bind("paged") }
    for _, b in ipairs({ { PAD, "prev", "Poprzednia strona", "M4 -6 L-3 0 L4 6" }, { W - PAD - 90, "next", "Następna strona", "M-4 -6 L3 0 L-4 6" } }) do
        local g = pager:group{ x = b[1], press = 0.94, opacity = pick(b[2], "", 0.3, 1), tap = { action = action, arg = Draw.bind(b[2]),
            label = b[3], area = { 0, -4, 90, 38 } } }
        g:rect{ w = 90, h = 30, r = 15, fill = "$raised" }
        g:group{ x = 45, y = 15 }:path{ d = b[4], stroke = "$text", sw = 2.2, cap = "round" }
    end
    pager:text{ x = W / 2, y = 15, text = Draw.bind("pages"), size = 12.5, fill = "$text2" }
end

local ROW, TOP = 58, 112
local VIEWS = { "dzis", "pozniej", "stale" }

local function drawToday(s, o)
    local rows = o.rows
    if rows % 1 ~= 0 or rows < 2 or rows > 12 then error("rows is a whole number from 2 to 12", 0) end
    local H = TOP + rows * ROW + (o.pager and 42 or 6)
    s:size(W, H)

    s:text{ x = PAD, y = 25, text = Draw.bind("date"), size = 19, weight = 700, align = "left", maxW = 210 }
    local who = s:group{ x = W - 166, y = 11, press = 0.94, show = Draw.bind("folk"), tap = { action = "filter",
        arg = Draw.bind("fnext"), label = "Czyje zadania", area = { 0, -3, 96, 36 } } }
    who:rect{ w = 96, h = 28, r = 14, fill = "$raised" }
    who:text{ x = 48, y = 14, text = Draw.bind("filter"), size = 12, weight = 600, maxW = 86 }
    s:text{ x = PAD, y = 49, text = Draw.bind("sum"), size = 13, align = "left", maxW = 300,
        fill = pick("clear", true, "$ok", "$text2", 300) }
    -- how much of today is done
    local ring = s:group{ x = W - 38, y = 36 }
    ring:ellipse{ rx = 20, ry = 20, stroke = "$dim", sw = 5 }
    ring:ellipse{ rx = 20, ry = 20, arc = { 0, Draw.bind("part", { range = { 0, 1 }, to = { 0, 360 }, tween = 500 }) },
        stroke = pick("clear", true, "$ok", "$accent", 300), sw = 5, cap = "round", show = Draw.bind("any") }
    ring:text{ text = Draw.bind("left", { format = "%d" }), size = 15, weight = 700, show = pick("clear", true, false, true) }
    ring:path{ d = CHECK, stroke = "$ok", sw = 3, cap = "round", show = Draw.bind("clear") }

    -- nothing at all: a calm picture instead of an empty tile
    local none = s:group{ x = W / 2, y = TOP + rows * ROW / 2 - (rows < 3 and 24 or 14), show = Draw.bind("none") }
    none:group{ behave = { type = "pulse", scale = { 1, 1.08 }, period = 3 } }
        :ellipse{ rx = 34, ry = 34, fill = "$ok/22" }
    none:group{ scale = 2.2 }:path{ d = CHECK, stroke = "$ok", sw = 2.4, cap = "round" }
    none:text{ y = 56, size = 16, weight = 600, text = Draw.bind("view",
        { map = { pozniej = "Nic na później", stale = "Brak stałych obowiązków", ["else"] = "Nic do zrobienia" } }) }
    none:text{ y = 78, size = 12, fill = "$text2", text = pick("view", "stale", "Wpisz np. „wyprowadzić psa codziennie rano”",
        "Wpisz zadanie albo wybierz gotowe") }

    local tw = (W - 2 * PAD - 12) / 3
    for i, name in ipairs(VIEWS) do
        chip(s, { x = PAD + (i - 1) * (tw + 6), y = 70, w = tw, h = 32, action = "view", arg = name, text = Draw.bind("tab" .. i),
            name = "view", when = name })
    end

    for i = 1, rows do
        local k = "r" .. i .. "_"
        local g = s:group{ x = PAD, y = TOP + (i - 1) * ROW, show = Draw.bind(k .. "on") }
        local w = W - 2 * PAD
        g:rect{ w = w, h = ROW - 8, r = 13, fill = "$surface2", stroke = pick(k .. "sel", true, "$accent", "$border", 150), sw = 1 }
        g:rect{ w = w, h = ROW - 8, r = 13, fill = "$warn/18", show = pick(k .. "kind", "late", true, false) }
        g:rect{ x = 2, y = 12, w = 4, h = ROW - 32, r = 2, fill = "$danger", show = Draw.bind(k .. "imp") }
        -- the name: opens the editor
        g:group{ show = Draw.bind(k .. "open"), tap = { action = "edit", arg = Draw.bind(k .. "id"),
            label = Draw.bind(k .. "label", { format = "Zmień: %s" }), area = { 50, 0, w - 130, ROW - 8 } } }
        g:text{ x = 54, y = 18, text = Draw.bind(k .. "label"), size = 15, weight = 600, align = "left", maxW = w - 158,
            fill = pick(k .. "kind", "done", "$text2", "$text", 200) }
        g:text{ x = 54, y = 36, text = Draw.bind(k .. "sub"), size = 11.5, align = "left", maxW = w - 158,
            fill = pick(k .. "kind", "late", "$warn", "$text2") }
        -- a pencil says the name can be tapped: beside "Jutro", or in its place
        g:group{ x = w - 91, y = (ROW - 8) / 2, show = Draw.bind(k .. "pen1") }
            :path{ d = PENCIL, stroke = "$text2", sw = 1.6, cap = "round" }
        g:group{ x = w - 22, y = (ROW - 8) / 2, show = Draw.bind(k .. "pen2"), tap = { action = "edit", arg = Draw.bind(k .. "id"),
            label = Draw.bind(k .. "label", { format = "Zmień: %s" }), area = { -58, -25, 80, 50 } } }
            :path{ d = PENCIL, stroke = "$text2", sw = 1.6, cap = "round" }
        -- the circle: done, and back
        local c = g:group{ x = 26, y = (ROW - 8) / 2, press = 0.85, tap = { action = "toggle", arg = Draw.bind(k .. "arg"),
            label = Draw.bind(k .. "label", { format = "Zrobione: %s" }), state = pick(k .. "kind", "done", true, false),
            area = { -26, -25, 50, 50 } } }
        c:ellipse{ rx = 13, ry = 13, fill = pick(k .. "kind", "done", "$ok", "$ok/00", 250), sw = 2,
            stroke = Draw.bind(k .. "kind", { map = { done = "$ok", late = "$warn", later = "$text2/88", ["else"] = "$accent" }, tween = 250 }) }
        c:path{ d = CHECK, stroke = "$onAccent", sw = 2.6, cap = "round", show = pick(k .. "kind", "done", true, false) }
        -- today's and late jobs can wait until tomorrow
        local p = g:group{ x = w - 76, y = 10, press = 0.92, show = Draw.bind(k .. "wait"), tap = { action = "tomorrow",
            arg = Draw.bind(k .. "id"), label = Draw.bind(k .. "label", { format = "Odłóż na jutro: %s" }), area = { -2, -10, 78, ROW - 8 } } }
        p:rect{ w = 66, h = 30, r = 15, fill = "$raised" }
        p:text{ x = 28, y = 15, text = "Jutro", size = 12, weight = 600 }
        p:path{ d = "M51 11 L55 15 L51 19", stroke = "$text2", sw = 1.8, cap = "round" }
    end
    if o.pager then ext.pager(s, H - 38, "page") end
end

-- What the list shows now: the rows of the view, the later ones, how many stand, how many are left today, whose
function ext.viewRows()
    prune()
    local now, list = today(), sorted()
    if math.abs(os.time() - state.viewAt) > VIEW_IDLE then state.view, state.page = "dzis", 1 end
    local rows, later, fixed, left = {}, {}, {}, 0
    local byTask, place = {}, {}
    if math.abs(os.time() - state.viewAt) > VIEW_IDLE then state.who = nil end
    local who = state.who and person(state.who)
    for _, t in ipairs(list) do
        local late = t.due < now
        local row = { id = t.id, due = t.due, label = t.label, open = true, wait = t.due <= now, imp = t.imp,
            kind = late and "late" or t.due > now and "later" or "open",
            sub = joined(t.due ~= now and dayText(t.due) or nil, ext.detail(t)) }
        if who and t.who and t.who ~= who then
            row = nil
        elseif t.due <= now then
            left = left + 1
            rows[#rows + 1] = row
        else
            later[#later + 1] = row
        end
        if t.every and row then
            byTask[t.id] = copy(row)
            local f = doneToday(t) -- ticked here too, in its place: a second tap takes it back
            if f then
                byTask[t.id].kind, byTask[t.id].arg = "done", "f" .. f.id
                place[t.id] = f.task.due
            end
        end
    end
    for _, t in ipairs(sorted(place)) do
        if t.every then fixed[#fixed + 1] = byTask[t.id] end
    end
    for i = #finished, 1, -1 do
        local f = finished[i]
        if not who or f.by == who then
            rows[#rows + 1] = { id = "f" .. f.id, label = f.task.label, kind = "done", open = #people > 0,
                sub = joined("zrobione " .. f.at, #people > 0 and (f.by or "kto? dotknij") or nil) }
        end
    end
    if state.view == "pozniej" then rows = later elseif state.view == "stale" then rows = fixed end
    return rows, later, #fixed, left, who
end

-- A tile has one height, so the page places a few of them and shows the one of this size
local SIZES = { 2, 3, 4, 6 }

--- Rows of the list's tile that fits what it shows now: 2, 3, 4 or 6. For the visible of tiles of these sizes.
function plugin:listRows()
    local rows, later = ext.viewRows()
    local n = #rows + (state.view == "dzis" and #later or 0)
    for _, size in ipairs(SIZES) do
        if n <= size then return size end
    end
    return SIZES[#SIZES]
end

local function todayValues(o)
    local now = today()
    local _, m, d = civil(now)
    local rows, later, fixed, left, who = ext.viewRows()
    local view = state.view
    -- today with room left shows what comes
    for _, x in ipairs(later) do
        if view ~= "dzis" or #rows >= o.rows then break end
        rows[#rows + 1] = x
    end
    if state.showId then -- a job just added
        for i, x in ipairs(rows) do
            if x.id == state.showId then state.page = math.ceil(i / o.rows) end
        end
        state.showId = nil
    end
    local pages = math.max(1, math.ceil(#rows / o.rows))
    local page = math.min(state.page, pages)

    local total = left + #finished
    local at = 0
    for i, p in ipairs(people) do
        if p == who then at = i end
    end
    local v = {
        folk = #people > 0, filter = who or "Wszyscy", fnext = tostring((at + 1) % (#people + 1)),
        date = WD_TITLE[weekday(now)] .. ", " .. d .. " " .. MONTH_GEN[m],
        left = left, any = #finished > 0, clear = left == 0, none = #rows == 0,
        part = total > 0 and #finished / total or 0,
        sum = left == 0 and "Na dziś wszystko"
            or (plural(left, "Została ", "Zostały ", "Zostało ") .. left .. " " .. plural(left, "sprawa", "sprawy", "spraw")),
        view = view, paged = pages > 1, pages = page .. " z " .. pages,
        prev = page > 1 and (view .. ":" .. page - 1) or "", next = page < pages and (view .. ":" .. page + 1) or "",
        tab1 = "Dziś", tab2 = "Później" .. (#later > 0 and " · " .. #later or ""), tab3 = "Stałe" .. (fixed > 0 and " · " .. fixed or ""),
    }
    local e = edited()
    for i = 1, o.rows do
        local k, r = "r" .. i .. "_", rows[(page - 1) * o.rows + i]
        v[k .. "on"] = r ~= nil
        if r then
            v[k .. "id"], v[k .. "label"], v[k .. "kind"] = r.id, r.label, r.kind
            v[k .. "arg"] = r.arg or r.due and (r.id .. ":" .. r.due) or r.id
            v[k .. "sub"] = r.sub ~= "" and r.sub or "dziś"
            v[k .. "open"], v[k .. "wait"] = r.open == true, r.wait == true
            v[k .. "sel"] = e ~= nil and e.id == r.id
            v[k .. "imp"] = r.imp == true
            local pen = r.open == true and r.kind ~= "done"
            v[k .. "pen1"], v[k .. "pen2"] = pen and r.wait == true, pen and r.wait ~= true
        end
    end
    return v
end

plugin:widget("dzis", {
    options = { rows = { type = "number", default = 6 }, pager = { type = "bool", default = true } },
    draw = drawToday,
    values = todayValues,
    actions = {
        view = function(_, name)
            for _, x in ipairs(VIEWS) do
                if x == name then state.view, state.page, state.viewAt = name, 1, os.time() end
            end
        end,
        page = function(_, arg)
            local name, n = tostring(arg):match("^(%a+):(%d+)$")
            n = whole(n, 1, MAX_TASKS)
            if not n then return end
            for _, x in ipairs(VIEWS) do
                if x == name then state.view, state.page, state.viewAt = name, n, os.time() end
            end
        end,
        toggle = function(_, id)
            state.viewAt = os.time()
            local fin = type(id) == "string" and id:match("^f(%d+)$")
            if fin then
                undo(fin)
                return
            end
            -- the day seen on the screen: a second tap must not do the next one too
            local tid, due = tostring(id):match("^(%d+):(%d+)$")
            local t = byId(tid)
            if not t then return end -- gone meanwhile: the next poll shows it
            if t.every and t.due ~= tonumber(due) then
                if doneToday(t) then return end
                return "Termin się zmienił: " .. t.label .. ", " .. dayWhen(t.due)
            end
            if doneToday(t) then return "Już zrobione: " .. t.label .. ". Następnym razem " .. dayWhen(t.due) end
            complete(t)
        end,
        filter = function(_, i)
            state.viewAt, state.page = os.time(), 1
            state.who = people[tonumber(i) or 0]
        end,
        edit = function(_, id)
            state.viewAt = os.time()
            local fin = type(id) == "string" and id:match("^f(%d+)$")
            if fin then return ext.cycle(fin) end
            if byId(id) then openEditor(tostring(id)) end
        end,
        tomorrow = function(_, id)
            state.viewAt = os.time()
            local t = byId(id)
            if not t or t.due > today() then return end
            t.due = today() + 1
            changed()
        end,
    },
    strings = { en = {
        ["Nic do zrobienia"] = "Nothing to do",
        ["Wpisz zadanie albo wybierz gotowe"] = "Type a job or pick a ready one",
        ["Nic na później"] = "Nothing later", ["Brak stałych obowiązków"] = "No repeating jobs",
        ["Wpisz np. „wyprowadzić psa codziennie rano”"] = "Type e.g. \"wyprowadzić psa codziennie rano\"",
        ["Poprzednia strona"] = "Previous page", ["Następna strona"] = "Next page",
        ["Jutro"] = "Tomorrow", ["Czyje zadania"] = "Whose jobs",
        ["Zmień: %s"] = "Edit: %s",
        ["Zrobione: %s"] = "Done: %s",
        ["Odłóż na jutro: %s"] = "Put off to tomorrow: %s",
    } },
})

--------------------------------------------------------------------------------
-- zadania.edytor: ready jobs to tap; with a job open, blocks to set it
--------------------------------------------------------------------------------

local READY = { "Podlej kwiaty co niedziela", "Wystaw śmieci co środa wieczorem", "Odkurz co sobota",
    "Zmień pościel co 2 tygodnie", "Wstaw pranie", "Zrób zakupy", "Umyj łazienkę co sobota", "Wymień filtr co 3 miesiące" }

-- The tiles: the ones kept from the phone, until then the option's texts
local function tiles(o)
    if state.ownReady then return ready end
    state.texts = o.ready
    local out = {}
    for i, text in ipairs(o.ready) do
        local r = parse(text)
        out[i] = { label = r.label, every = r.every, n = r.n, days = r.days, part = r.part, time = r.time,
            dom = r.dom, onDay = r.onDay, who = r.who, rota = r.rota, pts = r.pts, imp = r.imp }
    end
    return out
end

local function keepTiles(list)
    local own = copy(list)
    clear(ready)
    for i, t in ipairs(own) do ready[i] = t end
    state.ownReady = true
    plugin:kvSet("ready", copy(ready))
end

--- What the dashboard's field under the ready jobs sends: a new tile, or a tile's new day, time and
-- repetition. No job is added.
-- @return string the toast, or false, error
function plugin:addReady(text)
    if type(text) ~= "string" or normalize(text) == "" then return false, "Wpisz zadanie" end
    local list = tiles({ ready = state.texts or READY })
    local r = parse(text)
    if r.unclear then
        local ok, err = understood(text)
        if not ok then return false, err end
    end
    if r.due then return false, "Gotowe zadanie nie ma jednej daty. Napisz np. „co sobotę” albo samą nazwę" end
    local at
    for i, q in ipairs(list) do
        if key(q.label) == key(r.label) then at = i end
    end
    if not at and #list >= MAX_READY then return false, "Jest już " .. MAX_READY .. " gotowych. Najpierw usuń któreś przez „Zmień”" end
    list[at or #list + 1] = { label = r.label, every = r.every, n = r.n, days = r.days, dom = r.dom, onDay = r.onDay,
        part = r.part, time = r.time, who = r.who, rota = r.rota, pts = r.pts, imp = r.imp }
    keepTiles(list)
    state.tidy, state.tilePage = false, math.ceil((at or #list) / TILES) -- the new tile is there to be tapped
    return (at and "Zmieniono w gotowych: " or "Dodano do gotowych: ") .. r.label
end

--- Whether a job is open in the editor: for the visible of the editor and the fields under it.
function plugin:editing()
    return edited() ~= nil
end

-- The tile of the same name as job t and whether it is set the same
local function tileOf(list, t)
    for i, q in ipairs(list) do
        if key(q.label) == key(t.label) then
            local same = q.every == t.every and (q.n or 1) == (t.n or 1) and q.part == t.part and q.time == t.time
                and table.concat(q.days or t.days or {}, ",") == table.concat(t.days or {}, ",")
            return i, same
        end
    end
end

local function tidying()
    if state.tidy and os.time() - state.tidyAt > EDIT_IDLE then state.tidy = false end
    return state.tidy
end

--- Whether the ready jobs are being changed, or there are none: for the visible of the field adding one.
function plugin:tidying()
    return tidying() or #tiles({ ready = state.texts or READY }) == 0
end

local PARTS = { all = true, zadanie = true, gotowe = true }

local function drawEditor(s, o)
    if #o.ready < 1 or #o.ready > MAX_READY then error("ready is a list of 1 to " .. MAX_READY .. " texts", 0) end
    for i, text in ipairs(o.ready) do
        if type(text) ~= "string" or normalize(text) == "" then error("ready[" .. i .. "] is a text, as typed in the field", 0) end
    end
    if not PARTS[o.part] then error("part is \"all\", \"zadanie\" or \"gotowe\"", 0) end
    s:size(W, o.part == "gotowe" and 330 or 380)
    if o.part ~= "zadanie" then ext.drawReady(s, o) end
    if o.part ~= "gotowe" then ext.drawJob(s) end
end

function ext.drawReady(s, o)
    -- a tile of its own shows the ready jobs also while a job is open in the editor
    local shown
    if o.part ~= "gotowe" then shown = pick("editing", true, false, true) end
    local idle = s:group{ show = shown }
    idle:text{ x = PAD, y = 24, text = "Gotowe zadania", size = 17, weight = 700, align = "left" }
    idle:text{ x = PAD, y = 45, show = pick("undo", "", true, false), text = pick("tidy", true, "Dotknij, żeby usunąć z gotowych", "Dotknij, żeby dodać"), size = 12,
        fill = pick("tidy", true, "$danger", "$text2"), align = "left" }
    chip(idle, { x = W - PAD - 84, y = 14, w = 84, h = 30, action = "tidy", arg = pick("tidy", true, "off", "on"), text = pick("tidy", true, "Koniec", "Zmień"),
        label = "Zmień gotowe zadania", name = "tidy", when = true, size = 12 })
    local back = idle:group{ x = PAD, y = 34, press = 0.96, show = pick("undo", "", false, true), tap = { action = "undo", arg = Draw.bind("undo"),
        label = Draw.bind("undone", { format = "Cofnij usunięcie: %s" }), area = { 0, 0, 200, 24 } } }
    back:text{ y = 12, text = Draw.bind("undone", { format = "Cofnij: %s" }), size = 13, weight = 600, fill = "$accent", align = "left", maxW = 200 }
    local turn = idle:group{ x = W - PAD - 84 - 74, y = 14, press = 0.94, show = Draw.bind("tiled"), tap = { action = "tiles",
        arg = Draw.bind("turn"), label = "Następne gotowe", area = { 0, -3, 66, 36 } } }
    turn:rect{ w = 66, h = 30, r = 15, fill = "$raised" }
    turn:text{ x = 26, y = 15, text = Draw.bind("tilepage"), size = 12, weight = 600 }
    turn:path{ d = "M49 10.5 L54 15 L49 19.5", stroke = "$text2", sw = 1.8, cap = "round" }
    idle:text{ x = W / 2, y = 180, text = "Wpisz gotowe zadanie w polu poniżej", size = 13, fill = "$text2",
        show = Draw.bind("noready") }
    local cw = (W - 2 * PAD - 8) / 2
    for i = 1, TILES do
        local k = "q" .. i .. "_"
        local g = idle:group{ x = PAD + ((i - 1) % 2) * (cw + 8), y = 64 + math.floor((i - 1) / 2) * 66, press = 0.96,
            show = Draw.bind(k .. "on"), tap = { action = "ready", arg = Draw.bind(k .. "arg"), label = Draw.bind(k .. "say"), area = { 0, 0, cw, 58 } } }
        g:rect{ w = cw, h = 58, r = 13, fill = "$surface2", stroke = pick("tidy", true, "$danger/88", "$border"), sw = 1 }
        g:text{ x = 14, y = 21, text = Draw.bind(k .. "label"), size = 14, weight = 600, align = "left", maxW = cw - 44 }
        g:text{ x = 14, y = 40, text = Draw.bind(k .. "sub"), size = 11, fill = "$text2", align = "left", maxW = cw - 44 }
        g:group{ x = cw - 19, y = 29, show = pick("tidy", true, false, true) }
            :path{ d = "M-6 0 H6 M0 -6 V6", stroke = "$accent", sw = 2.4, cap = "round" }
        g:group{ x = cw - 19, y = 29, show = Draw.bind("tidy") }
            :path{ d = "M-5 -5 L5 5 M5 -5 L-5 5", stroke = "$danger", sw = 2.4, cap = "round" }
    end
end

function ext.drawJob(s)
    local ed = s:group{ show = Draw.bind("editing") }
    local e = ed
    e:text{ x = PAD, y = 24, text = Draw.bind("label"), size = 18, weight = 700, align = "left", maxW = 244 }
    chip(e, { x = W - PAD - 116, y = 10, w = 116, h = 30, action = "keep", arg = Draw.bind("keep"), name = "kept", when = "same", size = 12,
        text = Draw.bind("kept", { map = { same = "W gotowych", other = "Zapisz zmianę", ["else"] = "Do gotowych" } }) })
    e:text{ x = PAD, y = 47, text = Draw.bind("sum"), size = 13, fill = "$accent", align = "left", maxW = W - 2 * PAD }

    local tw = (W - 2 * PAD - 12) / 3
    for i, tab in ipairs({ { "termin", "Termin" }, { "kto", "Osoba i punkty" }, { "kroki", "Kroki" } }) do
        chip(ed, { x = PAD + (i - 1) * (tw + 6), y = 58, w = tw, h = 28, action = "tab", arg = tab[1], text = tab[2],
            name = "tab", when = tab[1], size = 12 })
    end
    local function title(y, text)
        e:text{ x = PAD, y = y, text = text, size = 10.5, weight = 600, fill = "$text2", align = "left" }
    end

    e = ed:group{ show = pick("tab", "termin", true, false) }
    title(104, "KIEDY")
    chips(e, 114, 32, { { "Dziś", "today" }, { "Jutro", "tomorrow" }, { "Weekend", "weekend" }, { "Za tydzień", "week" } },
        { action = "when", name = "when" })
    title(162, "POWTARZAJ")
    chips(e, 172, 32, { { "Raz", "once" }, { "Codziennie", "day" }, { "Co tydzień", "week" }, { "Co miesiąc", "month" } },
        { action = "rep", name = "rep" })
    title(220, "DZIEŃ")
    local days = {}
    for i = 1, 7 do days[i] = { WD_SHORT[i], i, WD_TITLE[i] } end
    chips(e, 230, 32, days, { action = "day", names = { "d1", "d2", "d3", "d4", "d5", "d6", "d7" } })
    title(278, "PORA")
    chips(e, 288, 32, { { "Dowolna", "any" }, { "Rano", "rano" }, { "Po południu", "popoludniu" }, { "Wieczór", "wieczor" } },
        { action = "hour", name = "hour" })

    e = ed:group{ show = pick("tab", "kto", true, false) }
    title(104, "KTO")
    for i = 0, MAX_PEOPLE do
        local g = e:group{ show = Draw.bind("p" .. i .. "on") }
        chip(g, { x = PAD + (i % 3) * (tw + 6), y = 114 + math.floor(i / 3) * 38, w = tw, h = 32, action = "who",
            arg = forJob(tostring(i)), text = Draw.bind("p" .. i), label = "Wybierz osobę", name = "who" .. i, when = true })
    end
    local turns = e:group{ show = Draw.bind("turnsok") }
    chip(turns, { x = PAD, y = 192, w = W - 2 * PAD, h = 30, action = "turns", arg = forJob("flip"),
        text = Draw.bind("turnstext"), label = "Na zmianę", name = "turns", when = true, size = 12 })
    title(240, "PUNKTY")
    chips(e, 250, 30, { { "1", "1" }, { "2", "2" }, { "3", "3" } }, { action = "pts", name = "pts" })
    title(294, "PRIORYTET")
    chips(e, 302, 28, { { "Zwykłe", "no" }, { "Ważne", "yes" } }, { action = "imp", name = "imp" })

    e = ed:group{ show = pick("tab", "kroki", true, false) }
    e:text{ x = PAD, y = 108, text = Draw.bind("note"), size = 13, align = "left", maxW = W - 2 * PAD }
    e:text{ x = W / 2, y = 190, text = "Wpisz notatkę lub kroki po średniku w polu poniżej", size = 12, fill = "$text2",
        show = Draw.bind("nosteps"), maxW = W - 2 * PAD }
    for i = 1, MAX_STEPS do
        local k = "s" .. i .. "_"
        local g = e:group{ x = PAD, y = 126 + (i - 1) * 33, press = 0.97, show = Draw.bind(k .. "on"), tap = { action = "step",
            arg = forJob(tostring(i)), label = Draw.bind(k .. "t", { format = "Krok: %s" }), area = { 0, 0, W - 2 * PAD, 30 } } }
        g:rect{ w = W - 2 * PAD, h = 29, r = 10, fill = "$surface2" }
        g:ellipse{ cx = 17, cy = 14.5, rx = 8, ry = 8, stroke = "$accent", sw = 2, fill = pick(k .. "done", true, "$ok", "$ok/00") }
        g:text{ x = 34, y = 14.5, text = Draw.bind(k .. "t"), size = 13, align = "left", maxW = W - 2 * PAD - 44 }
    end

    chip(ed, { x = PAD, y = 340, w = 183, h = 32, action = "remove", arg = Draw.bind("rm"), label = "Usuń zadanie", text = pick("sure", true, "Na pewno?", "Usuń"),
        fill = "$danger/22", ink = "$danger" })
    chip(ed, { x = PAD + 189, y = 340, w = 183, h = 32, action = "close", arg = forJob("close"), text = "Gotowe", fill = "$accent", ink = "$onAccent" })
end

local function editorValues(o)
    local t = edited()
    if o.part == "gotowe" then t = nil end
    local list = tiles(o)
    if not t then
        local pages = math.max(1, math.ceil(#list / TILES))
        local page = math.min(state.tilePage, pages)
        local g = state.gone
        if g and os.time() - g.at > EDIT_IDLE then g = nil end
        local v = { editing = false, tidy = tidying(), noready = #list == 0, tiled = pages > 1, turn = page % pages + 1,
            tilepage = page .. "/" .. pages, undo = g and tostring(g.no) or "", undone = g and g.item.label or "" }
        for n = 1, TILES do
            local i = (page - 1) * TILES + n
            local k, q = "q" .. n .. "_", list[i]
            v[k .. "on"] = q ~= nil
            if q then
                local rule = repeatText({ every = q.every, n = q.n, days = q.days or { 1 } }) or "raz"
                if q.every == "week" and not q.days then rule = rule:gsub(",.*$", "") end -- its day is the day of the tap
                v[k .. "label"], v[k .. "sub"] = q.label, joined(rule, hourText(q))
                v[k .. "arg"] = (v.tidy and "del:" or "add:") .. i .. ":" .. q.label
                v[k .. "say"] = (v.tidy and "Usuń z gotowych: " or "Dodaj: ") .. q.label
            end
        end
        return v
    end
    local at, same = tileOf(list, t)
    local diff = t.due - today()
    local v = { editing = true, id = t.id, label = t.label, sure = state.sure == t.id,
        kept = at and (same and "same" or "other") or "no" }
    v.keep, v.rm = t.id .. ":" .. v.kept, t.id .. (v.sure and ":yes" or ":ask")
    v.sum = joined(dayText(t.due), hourText(t), repeatText(t))
    v.when = (diff <= 0 and "today") or (diff == 1 and "tomorrow") or (diff == 7 and "week")
        or (diff < 7 and weekday(t.due) == 6 and "weekend") or ""
    v.rep = (not t.every and "once") or (t.n == 1 and t.every) or ""
    for i = 1, 7 do
        if t.every == "week" then v["d" .. i] = hasDay(t.days, i) else v["d" .. i] = weekday(t.due) == i end
    end
    v.hour = (t.time and "") or t.part or "any"
    v.tab = state.tab or "termin"
    for i = 0, MAX_PEOPLE do
        v["p" .. i .. "on"] = i == 0 or people[i] ~= nil
        v["p" .. i] = i == 0 and "Nikt" or people[i] or ""
        v["who" .. i] = (i == 0 and t.who == nil) or (i > 0 and t.who == people[i] and t.who ~= nil)
    end
    v.turnsok, v.turns = #people > 1, t.rota ~= nil
    v.turnstext = t.rota and ("Na zmianę: " .. table.concat(t.rota, " → ")) or "Na zmianę (wszyscy po kolei)"
    v.pts, v.imp = tostring(t.pts or 1), t.imp and "yes" or "no"
    v.note, v.nosteps = t.note or "", not t.steps and not t.note
    for i = 1, MAX_STEPS do
        local st = t.steps and t.steps[i]
        v["s" .. i .. "_on"], v["s" .. i .. "_t"], v["s" .. i .. "_done"] = st ~= nil, st and st.t or "", st ~= nil and st.done
    end
    return v
end

local GONE = "Tego zadania już nie ma"

-- The job a tap was drawn for, open in the editor from now on, and the tap's value
local function tapped(arg)
    local id, value = tostring(arg):match("^(%d+):(.+)$")
    local t = byId(id)
    if not t then return nil end
    local sure = state.sure
    openEditor(t.id)
    return t, value, sure == t.id
end

-- A change of a job to one of values; one that keeps its days does not move the rhythm
local function edit(values, fn, keepsDays)
    local allowed = {}
    for _, v in ipairs(values) do allowed[v] = true end
    return function(_, arg)
        local t, value = tapped(arg)
        if not t then return GONE end
        if not allowed[value] then return end
        fn(t, value)
        if not keepsDays then
            if t.every == "month" then
                local _, _, d = civil(t.due)
                t.dom = d
            end
            t.anchor = t.due
        end
        changed()
    end
end

plugin:widget("edytor", {
    options = { ready = { type = "list", default = READY }, part = { type = "string", default = "all" } },
    draw = drawEditor,
    values = editorValues,
    actions = {
        -- "add:2:Odkurz" or "del:2:Odkurz": what the screen showed, whatever the others switched since
        ready = function(o, arg)
            local mode, i, label = tostring(arg):match("^(%a+):(%d+):(.*)$")
            local list = tiles(o)
            i = tonumber(i)
            if i and not (list[i] and list[i].label == label) then
                i = nil
                for j, q in ipairs(list) do
                    if q.label == label then i = j end
                end
            end
            local q = i and list[i]
            if not q then return end
            if mode == "del" then
                table.remove(list, i)
                keepTiles(list)
                gone("tile", q, i)
                state.tidyAt = os.time()
                return "Usunięto z gotowych: " .. label
            end
            local t, err = addNew(q.label, q)
            if not t then return err end
            openEditor(t.id)
            showJob(byId(t.id))
            return t.text
        end,
        tiles = function(_, page)
            state.tilePage = whole(page, 1, MAX_READY) or 1
        end,
        undo = function(o, no)
            local g = state.gone
            if not g or tostring(g.no) ~= tostring(no) then return end
            state.gone = nil
            if g.kind == "job" then
                if byKey(key(g.item.label), g.item.due) or #tasks >= MAX_TASKS then return end
                bring(g.item)
                changed()
                return "Przywrócono: " .. g.item.label
            end
            local list = tiles(o)
            for _, q in ipairs(list) do
                if key(q.label) == key(g.item.label) then return end
            end
            if #list >= MAX_READY then return end
            table.insert(list, math.min(g.index, #list + 1), copy(g.item))
            keepTiles(list)
            return "Przywrócono: " .. g.item.label
        end,
        tidy = function(_, to)
            state.tidy, state.tidyAt = to == "on", os.time()
        end,
        -- the job as a tile: added, changed to how it is set now, or taken off when the screen said "same"
        keep = function(o, arg)
            local t, kept = tapped(arg)
            if not t then return GONE end
            local list = tiles(o)
            local at = tileOf(list, t)
            if kept == "same" then
                if not at then return end
                table.remove(list, at)
                keepTiles(list)
                return "Usunięto z gotowych"
            end
            if not at and #list >= MAX_READY then return "Jest już " .. MAX_READY .. " gotowych. Najpierw usuń któreś przez „Zmień”" end
            list[at or #list + 1] = { label = t.label, every = t.every, n = t.n, days = t.days, part = t.part, time = t.time,
                who = t.who, rota = t.rota and copy(t.rota), pts = t.pts, imp = t.imp }
            keepTiles(list)
            return at and "Zmieniono w gotowych" or "Dodano do gotowych"
        end,
        when = edit({ "today", "tomorrow", "weekend", "week" }, function(t, w)
            local now = today()
            t.due = (w == "tomorrow" and now + 1) or (w == "weekend" and nextWeekday(now - 1, 6)) or (w == "week" and now + 7) or now
            if t.every == "week" and #t.days == 1 then t.days = { weekday(t.due) } end
        end),
        rep = edit({ "once", "day", "week", "month" }, function(t, r)
            t.every, t.n, t.days, t.dom = nil, nil, nil, nil
            if r == "once" then return end
            t.every, t.n = r, 1
            if r == "week" then t.days = { weekday(t.due) } end
        end),
        -- with a weekly job days are switched on and off, otherwise the next such day is picked
        day = edit({ "1", "2", "3", "4", "5", "6", "7" }, function(t, d)
            d = tonumber(d)
            if t.every ~= "week" then
                t.due = nextWeekday(today() - 1, d)
                return
            end
            local days = {}
            for _, x in ipairs(t.days) do
                if x ~= d then days[#days + 1] = x end
            end
            if #days == #t.days then insertDay(days, d) end
            if #days == 0 then return end -- the last one stays
            t.days = days
            t.due = today()
            while not hasDay(days, weekday(t.due)) do t.due = t.due + 1 end
        end),
        hour = edit({ "any", "rano", "popoludniu", "wieczor" }, function(t, h)
            t.part, t.time = PART_TEXT[h] and h or nil, nil
        end, true),
        remove = function(_, arg)
            local t, value, sure = tapped(arg)
            if not t then return end
            if value ~= "yes" or not sure then
                state.sure = t.id
                return
            end
            local _, i = byId(t.id)
            table.remove(tasks, i)
            gone("job", t)
            closeEditor()
            changed()
            return "Usunięto: " .. t.label
        end,
        tab = function(_, name)
            if name == "termin" or name == "kto" or name == "kroki" then state.tab = name end
            if state.edit then state.editAt = os.time() end
        end,
        who = function(_, arg)
            local t, i = tapped(arg)
            if not t then return GONE end
            i = tonumber(i)
            if i ~= 0 and not people[i or -1] then return end
            t.who, t.rota = people[i], nil
            changed()
        end,
        turns = function(_, arg)
            local t = tapped(arg)
            if not t then return GONE end
            if t.rota then
                t.rota = nil
            elseif #people > 1 then
                local _, m = extract("na zmianę" .. (t.who and (" @" .. t.who) or ""))
                t.who, t.rota = m.who, m.rota
            end
            changed()
        end,
        pts = edit({ "1", "2", "3" }, function(t, n) t.pts = tonumber(n) end, true),
        imp = edit({ "yes", "no" }, function(t, x) t.imp = x == "yes" or nil end, true),
        step = function(_, arg)
            local t, i = tapped(arg)
            if not t then return GONE end
            local st = t.steps and t.steps[tonumber(i)]
            if not st then return end
            st.done = not st.done
            changed()
        end,
        close = function(_, arg)
            if state.edit == tostring(arg):match("^(%d+):") then closeEditor() end
        end,
    },
    strings = { en = {
        ["Gotowe zadania"] = "Ready jobs", ["Dotknij, żeby usunąć z gotowych"] = "Tap to take off", ["Zmień"] = "Change", ["Koniec"] = "Finish",
        ["Zmień gotowe zadania"] = "Change the ready jobs", ["Wpisz gotowe zadanie w polu poniżej"] = "Type a ready job in the field below",
        ["Cofnij: %s"] = "Undo: %s", ["Cofnij usunięcie: %s"] = "Undo deleting: %s", ["Następne gotowe"] = "More ready jobs",
        ["Do gotowych"] = "Keep ready", ["W gotowych"] = "Kept ready", ["Zapisz zmianę"] = "Save change", ["Dotknij, żeby dodać"] = "Tap to add",
        ["KIEDY"] = "WHEN", ["Dziś"] = "Today", ["Jutro"] = "Tomorrow", ["Weekend"] = "Weekend", ["Za tydzień"] = "In a week",
        ["POWTARZAJ"] = "REPEAT", ["Raz"] = "Once", ["Codziennie"] = "Daily", ["Co tydzień"] = "Weekly", ["Co miesiąc"] = "Monthly",
        ["DZIEŃ"] = "DAY", ["Pn"] = "Mo", ["Wt"] = "Tu", ["Śr"] = "We", ["Cz"] = "Th", ["Pt"] = "Fr", ["So"] = "Sa", ["Nd"] = "Su",
        ["Poniedziałek"] = "Monday", ["Wtorek"] = "Tuesday", ["Środa"] = "Wednesday", ["Czwartek"] = "Thursday",
        ["Piątek"] = "Friday", ["Sobota"] = "Saturday", ["Niedziela"] = "Sunday",
        ["PORA"] = "TIME", ["Dowolna"] = "Any", ["Rano"] = "Morning", ["Po południu"] = "Afternoon", ["Wieczór"] = "Evening",
        ["Usuń"] = "Delete", ["Usuń zadanie"] = "Delete the job", ["Na pewno?"] = "Sure?", ["Gotowe"] = "Done",
    } },
})

--------------------------------------------------------------------------------
-- People, credit, ranking, notes
--------------------------------------------------------------------------------

function ext.detail(t)
    local left, all = 0, #(t.steps or {})
    for _, s in ipairs(t.steps or {}) do
        if s.done then left = left + 1 end
    end
    local text = joined(t.imp and "ważne" or nil, t.who, hourText(t), repeatText(t), (t.pts or 1) > 1 and (t.pts .. " pkt") or nil,
        all > 0 and (left .. "/" .. all .. " kroków") or nil, t.note and "notatka" or nil)
    return text ~= "" and text or nil
end

-- Who did a job that is already ticked off
function ext.credit(fid, name)
    for _, f in ipairs(finished) do
        if f.id == fid then f.by = name end
    end
    for _, h in ipairs(history) do
        if h.fid == fid then h.by = name end
    end
    for _, d in ipairs(outbox.done) do
        if d.fid == fid then d.who = name end
    end
    changed()
end

function ext.cycle(fid)
    for _, f in ipairs(finished) do
        if f.id == fid then
            local at = 0
            for i, p in ipairs(people) do
                if p == f.by then at = i end
            end
            ext.credit(fid, people[(at + 1) % (#people + 1)])
            return
        end
    end
end

--- Points and jobs done by each person, this week (Monday to Sunday) or this month ("month").
-- @return table { { name, points, jobs }, ... } the best first
function plugin:ranking(period)
    local now = today()
    local y, m = civil(now)
    local by, out = {}, {}
    local function row(name)
        if not by[name] then
            by[name] = { name = name, points = 0, jobs = 0 }
            out[#out + 1] = by[name]
        end
        return by[name]
    end
    for _, p in ipairs(people) do row(p) end
    for _, h in ipairs(history) do
        local in_
        if period == "month" then
            local hy, hm = civil(h.day)
            in_ = hy == y and hm == m
        else
            in_ = weekOf(h.day) == weekOf(now)
        end
        if in_ and h.by then
            local r = row(h.by)
            r.points, r.jobs = r.points + h.pts, r.jobs + 1
        end
    end
    table.sort(out, function(a, b)
        if a.points ~= b.points then return a.points > b.points end
        return a.name < b.name
    end)
    return out
end

--- The done jobs, the newest first: { label, by, points, when, at }
function plugin:history(limit)
    local out = {}
    for i = #history, math.max(1, #history - (limit or 20) + 1), -1 do
        local h = history[i]
        out[#out + 1] = { label = h.label, by = h.by, points = h.pts, at = h.at,
            when = h.day == today() and "dziś" or h.day == today() - 1 and "wczoraj" or dayText(h.day) }
    end
    return out
end

local function stats(r)
    return r.points .. " pkt · " .. r.jobs .. " " .. plural(r.jobs, "zadanie", "zadania", "zadań")
end

--- A note, or with ";" a list of steps, for a job; "-" takes both off.
function plugin:note(name, text)
    local t, err = find(name)
    if not t then return nil, err end
    return ext.note(t, text)
end

function ext.note(t, text)
    text = normalize(text, MAX_TEXT)
    if text == "" then return nil, "wpisz notatkę albo kroki po średniku" end
    if text == "-" then
        t.note, t.steps = nil, nil
    elseif text:find(";") then
        local steps = {}
        for part in text:gmatch("[^;]+") do
            local s = normalize(part)
            if s ~= "" then steps[#steps + 1] = { t = s, done = false } end
        end
        if #steps > MAX_STEPS then return nil, "najwyżej " .. MAX_STEPS .. " kroków" end
        t.steps = #steps > 0 and steps or nil
    else
        t.note = text
    end
    changed()
    return { text = "Zapisane: " .. t.label .. "." }
end

--- Change a job: any of a day, repetition, time, "@Ania", "@nikt", "na zmianę", "ważne", "zwykłe", "2pkt".
-- Words that are none of these become the new name.
function plugin:change(name, text)
    local t, err = find(name)
    if not t then return nil, err end
    return ext.change(t, text)
end

-- keepName: words that are no day, person or priority are refused instead of becoming the name
function ext.change(t, text, keepName)
    if normalize(text) == "" then return nil, "napisz, co zmienić" end
    local rest, m = extract(text)
    if m.unknown then return nil, "nie znam domownika „" .. m.unknown .. "”" end
    local label
    if rest ~= "" then
        local r = parseWhen("qqq " .. rest)
        if r.unclear then return nil, "nie rozumiem: „" .. r.unclear .. "”" end
        local words = normalize((fold(r.label) == "qqq" and "" or r.label:gsub("^[Qq]qq ", "")), MAX_LABEL)
        if keepName and words ~= "" then return nil, "nie rozumiem: „" .. words .. "”. Napisz np. „co 2 tygodnie” albo „24 grudnia o 15”" end
        if r.every or r.due or r.onDay then
            local keep = { who = t.who, rota = t.rota, pts = t.pts, imp = t.imp }
            schedule(t, r)
            t.who, t.rota, t.pts, t.imp = keep.who, keep.rota, keep.pts, keep.imp
        elseif r.part or r.time then
            t.part, t.time = r.part, r.time
        end
        if words ~= "" then label = capital(words) end
    end
    if label then
        local other = byKey(key(label))
        if other and other ~= t then return nil, "jest już zadanie „" .. other.label .. "”" end
        t.label = label
    end
    if m.nobody then t.who, t.rota = nil, nil end
    if m.who then t.who, t.rota = m.who, m.rota and copy(m.rota) or nil end
    if m.pts then t.pts = m.pts end
    if m.imp ~= nil then t.imp = m.imp or nil end
    changed()
    return { text = "Zmienione: " .. said(t) .. "." }
end

--------------------------------------------------------------------------------
-- Setup and notifications: the module sends what notifications() returns
--------------------------------------------------------------------------------

local function hhmm(s)
    local h, m = tostring(s or ""):match("^%s*(%d%d?):(%d%d)%s*$")
    h, m = tonumber(h), tonumber(m)
    if h and h < 24 and m < 60 then return h * 60 + m end
end

--- people = { "Ania", "Tomek" } or "Ania, Tomek"; morning, evening = "07:30" ("" = off); atTime, changes = boolean
function plugin:setup(o)
    o = o or {}
    if o.people then
        local list = o.people
        if type(list) == "string" then
            list = {}
            for p in o.people:gmatch("[^,;]+") do list[#list + 1] = p end
        end
        clear(people)
        for _, p in ipairs(list) do
            local name = capital(normalize(p, 20))
            if name ~= "" and fold(name) ~= "nikt" and not name:find(" ") and #people < MAX_PEOPLE then people[#people + 1] = name end
        end
    end
    for _, k in ipairs({ "morning", "evening" }) do
        if o[k] ~= nil then notify[k] = o[k] end
    end
    for _, k in ipairs({ "atTime", "changes" }) do
        if o[k] ~= nil then notify[k] = o[k] == true end
    end
    page.filter = ""
    ext.build()
end

local function listed(list)
    local out = {}
    for i, x in ipairs(list) do
        if i <= 5 then out[#out + 1] = x.label .. (x.who and (" (" .. x.who .. ")") or "") end
    end
    if #list > 5 then out[#out + 1] = "i jeszcze " .. (#list - 5) end
    return table.concat(out, ", ")
end

--- What is due to be said now: { { title, body, tag, who? }, ... }. Each is returned once.
-- Call it about every 30 s. The cloud takes 5 a minute and 30 an hour; this stays under it.
function plugin:notifications()
    local now, out, dirty = today(), {}, false
    local clock_ = hhmm(datetime.now().time:sub(1, 5))
    if sent.day ~= now then
        sent.day, sent.morning, sent.evening, sent.keys = now, nil, nil, {}
        dirty = true
    end
    for i = #sent.times, 1, -1 do
        if os.time() - sent.times[i] >= 3600 then table.remove(sent.times, i) end
    end
    local function room() return #out < 4 and #sent.times < 25 end
    local function push(m)
        out[#out + 1] = m
        sent.times[#sent.times + 1] = os.time()
        dirty = true
    end

    for _, slot in ipairs({ { "morning", "Zadania na dziś" }, { "evening", "Jeszcze do zrobienia" } }) do
        local at = hhmm(notify[slot[1]])
        if at and clock_ >= at and clock_ < at + 120 and not sent[slot[1]] and room() then
            sent[slot[1]], dirty = true, true
            local r = plugin:pending()
            if r.count > 0 then
                push({ title = slot[2] .. " (" .. r.count .. ")", body = listed(r.items), tag = "zadania-" .. slot[1] })
            end
        end
    end

    if notify.atTime then
        for _, t in ipairs(sorted()) do
            if t.due == now and (t.time or t.part) then
                local at = minutes(t)
                local k = t.id .. ":" .. at
                if clock_ >= at and clock_ < at + 60 and not sent.keys[k] and room() then
                    sent.keys[k] = true
                    push({ title = (t.imp and "Ważne: " or "Zadanie: ") .. t.label,
                        body = joined(t.who, hourText(t)), tag = "zadanie-" .. t.id, who = t.who })
                end
            end
        end
    end

    if not notify.changes then
        clear(outbox.added)
        clear(outbox.done)
    elseif (#outbox.added > 0 or #outbox.done > 0) and os.time() - (state.toldAt or 0) >= 180 and room() then
        local body = {}
        if #outbox.added > 0 then body[#body + 1] = "Dodano: " .. listed(outbox.added) .. "." end
        if #outbox.done > 0 then body[#body + 1] = "Zrobione: " .. listed(outbox.done) .. "." end
        push({ title = "Zadania", body = table.concat(body, " "), tag = "zadania-zmiany" })
        state.toldAt = os.time()
        clear(outbox.added)
        clear(outbox.done)
    end
    if dirty then plugin:kvSet("sent", copy(sent)) end
    return out
end

--------------------------------------------------------------------------------
-- zadania-pro.historia: ranking and what was done
--------------------------------------------------------------------------------

local RANK, LAST, PAST = 5, 4, 40 -- people, done jobs on a page, done jobs in all

plugin:widget("historia", {
    draw = function(s)
        -- as high as the household needs; the module that places the tile has called setup before
        local rank = math.max(2, math.min(RANK, #people))
        local top = 48 + rank * 34
        s:size(W, top + 30 + LAST * 34 + 38)
        local tw = (W - 2 * PAD - 6) / 2
        for i, x in ipairs({ { "week", "Ten tydzień" }, { "month", "Ten miesiąc" } }) do
            chip(s, { x = PAD + (i - 1) * (tw + 6), y = 10, w = tw, h = 30, action = "period", arg = x[1], text = x[2],
                name = "period", when = x[1] })
        end
        s:text{ x = W / 2, y = 82, text = "Dodaj domowników w kreatorze wtyczki", size = 13, fill = "$text2",
            show = Draw.bind("nobody") }
        for i = 1, rank do
            local k = "n" .. i .. "_"
            local g = s:group{ x = PAD, y = 48 + (i - 1) * 34, show = Draw.bind(k .. "on") }
            g:rect{ w = W - 2 * PAD, h = 30, r = 10, fill = "$surface2" }
            g:text{ x = 12, y = 15, text = Draw.bind(k .. "name"), size = 14, weight = 600, align = "left", maxW = 180 }
            g:text{ x = W - 2 * PAD - 12, y = 15, text = Draw.bind(k .. "stats"), size = 12, fill = "$accent", align = "right" }
        end
        s:text{ x = PAD, y = top + 14, text = "OSTATNIO", size = 10.5, weight = 600, fill = "$text2", align = "left" }
        for i = 1, LAST do
            local k = "h" .. i .. "_"
            local g = s:group{ x = PAD, y = top + 28 + (i - 1) * 34, show = Draw.bind(k .. "on") }
            g:text{ y = 8, text = Draw.bind(k .. "label"), size = 13, align = "left", maxW = W - 2 * PAD }
            g:text{ y = 23, text = Draw.bind(k .. "sub"), size = 11, fill = "$text2", align = "left", maxW = W - 2 * PAD }
        end
        s:text{ x = PAD, y = top + 38, text = "Jeszcze nic", size = 13, fill = "$text2", align = "left", show = Draw.bind("empty") }
        ext.pager(s, top + 30 + LAST * 34, "past")
    end,
    values = function()
        local period = state.period or "week"
        local ranking, past = plugin:ranking(period), plugin:history(PAST)
        local pages = math.max(1, math.ceil(#past / LAST))
        if math.abs(os.time() - (state.pastAt or 0)) > VIEW_IDLE then state.pastPage = 1 end
        local at = math.min(state.pastPage or 1, pages)
        local v = { period = period, nobody = #ranking == 0, empty = #past == 0, paged = pages > 1, pages = at .. " z " .. pages,
            prev = at > 1 and tostring(at - 1) or "", next = at < pages and tostring(at + 1) or "" }
        for i = 1, RANK do
            local r = ranking[i]
            v["n" .. i .. "_on"] = r ~= nil
            v["n" .. i .. "_name"] = r and (i .. ". " .. r.name) or ""
            v["n" .. i .. "_stats"] = r and stats(r) or ""
        end
        for i = 1, LAST do
            local h = past[(at - 1) * LAST + i]
            v["h" .. i .. "_on"] = h ~= nil
            v["h" .. i .. "_label"] = h and h.label or ""
            v["h" .. i .. "_sub"] = h and joined(h.when .. " " .. h.at, h.by) or ""
        end
        return v
    end,
    actions = {
        period = function(_, name)
            if name == "week" or name == "month" then state.period = name end
        end,
        past = function(_, n)
            n = whole(n, 1, PAST)
            if n then state.pastPage, state.pastAt = n, os.time() end
        end,
    },
    strings = { en = { ["Ten tydzień"] = "This week", ["Ten miesiąc"] = "This month", ["OSTATNIO"] = "LATELY",
        ["Jeszcze nic"] = "Nothing yet", ["Poprzednia strona"] = "Previous page", ["Następna strona"] = "Next page",
        ["Dodaj domowników w kreatorze wtyczki"] = "Add the household in the plugin's wizard" } },
})

--------------------------------------------------------------------------------
-- The plugin's own page: plain controls, there as soon as the plugin runs
--------------------------------------------------------------------------------

-- "kwiaty > co sobotę" -> the job and the change
local function split2(text)
    local a, b = tostring(text or ""):match("^(.-)%s*>%s*(.+)$")
    if a and normalize(a) ~= "" then return a, b end
end

local function mine(t, name)
    local who = person(name or page.filter)
    return not who or not t.who or t.who == who
end

local function pageItems(later)
    local now, out = today(), {}
    for _, t in ipairs(sorted()) do
        if mine(t) and (t.due > now) == later and #out < 60 then
            out[#out + 1] = { id = t.id .. ":" .. t.due, label = (t.imp and "❗ " or "") .. t.label, done = false,
                note = joined(t.due ~= now and dayText(t.due) or nil, ext.detail(t), t.note) }
        end
    end
    if not later then
        prune()
        for i = #finished, 1, -1 do
            local f = finished[i]
            out[#out + 1] = { id = "f" .. f.id, label = f.task.label, done = true,
                note = joined("zrobione " .. f.at, f.by) }
        end
    end
    return out
end

local function pageToggle(id, done)
    local fin = tostring(id):match("^f(%d+)$")
    if fin then
        if not done then undo(fin) end
        return
    end
    local tid, due = tostring(id):match("^(%d+):(%d+)$")
    local t = byId(tid)
    if done and t and t.due == tonumber(due) and not doneToday(t) then complete(t) end
end

local function pageDelete(id)
    local t = byId(tostring(id):match("^(%d+):"))
    if not t then return end
    local _, i = byId(t.id)
    table.remove(tasks, i)
    gone("job", t)
    changed()
end

local function stepItems(who)
    local out = {}
    for _, t in ipairs(sorted()) do
        for i, s in ipairs(t.steps or {}) do
            if t.due <= today() and mine(t, who) then
                out[#out + 1] = { id = t.id .. ":" .. i, label = s.t, done = s.done, note = t.label }
            end
        end
    end
    return out
end

local function answer(r, err)
    if not r then return false, err end
    return r.text
end

local function nameless()
    prune()
    for i = #finished, 1, -1 do
        if not finished[i].by then return finished[i] end
    end
end

function ext.build()
    if page.off or type(plugin.dashboard) ~= "function" then return end
    local b = plugin:dashboard("zadania"):icon("check2-square"):auth("session"):poll(4)
    b:section("Dziś", "check2-square")
    if #people > 0 then
        local options = { { value = "", label = "Wszyscy" } }
        for _, p in ipairs(people) do options[#options + 1] = { value = p, label = p } end
        b:select("czyje", "Czyje zadania", "person", options, function() return page.filter end,
            function(v) page.filter = v end)
    end
    b:list("dzis", "Na dziś", function() return pageItems(false) end, {
            placeholder = "podlać kwiaty co niedziela" .. (people[1] and " @" .. people[1] or ""),
            empty = "Na dziś wszystko zrobione",
            onToggle = pageToggle,
            onDelete = pageDelete,
            onAdd = function(text)
                local ok, err = plugin:submit(text)
                if not ok then return false, err end
                return ok
            end,
        })
    if #people > 0 then
        local options = { { value = "", label = "wybierz" } }
        for _, p in ipairs(people) do options[#options + 1] = { value = p, label = p } end
        b:select("kto", "Kto zrobił ostatnie bez imienia?", "person-check", options, function() return "" end,
            function(v)
                local f = nameless()
                if f and person(v) then ext.credit(f.id, person(v)) end
            end, { visible = function() return nameless() ~= nil end })
    end
    b:section("Kroki na dziś", "list-check", { visible = function() return #stepItems() > 0 end })
        :list("kroki", "Kroki", stepItems, {
            onToggle = function(id, done) plugin:toggleStep(id, done) end,
        })
    b:section("Później", "calendar-week")
        :list("pozniej", "Później", function() return pageItems(true) end,
            { empty = "Nic na później", onToggle = pageToggle, onDelete = pageDelete })
    b:section("Zmień zadanie", "pencil")
        :input("zmien", "Termin, osoba, nazwa", "pencil", function(text)
            local name, what = split2(text)
            if not name then return false, "wpisz: zadanie > zmiana, np. kwiaty > co sobotę ważne" end
            return answer(plugin:change(name, what))
        end, { placeholder = "kwiaty > co sobotę ważne 2pkt" })
        :input("opis", "Notatka lub kroki", "card-text", function(text)
            local name, what = split2(text)
            if not name then return false, "wpisz: zadanie > krok; krok; krok" end
            return answer(plugin:note(name, what))
        end, { placeholder = "zakupy > mleko; chleb; masło" })
    b:section("Ranking i historia", "trophy")
    for _, x in ipairs({ { "week", "Ten tydzień" }, { "month", "Ten miesiąc" } }) do
        b:list("ranking_" .. x[1], x[2], function()
            local out = {}
            for i, r in ipairs(plugin:ranking(x[1])) do out[i] = { id = r.name, label = i .. ". " .. r.name, note = stats(r) } end
            return out
        end, { empty = "Domowników dodasz w kreatorze wtyczki" })
    end
    b:list("historia", "Ostatnio zrobione", function()
        local out = {}
        for i, h in ipairs(plugin:history(15)) do
            out[i] = { id = i, label = h.label, note = joined(h.when .. " " .. h.at, h.by) }
        end
        return out
    end, { empty = "Jeszcze nic" })
    b:build()
end

--------------------------------------------------------------------------------
-- Wizard: the module with the household, the tiles page and the notifications
--------------------------------------------------------------------------------

local function q(s) return string.format("%q", tostring(s or "")) end

plugin:moduleCode(function(cfg)
    cfg = cfg or {}
    local names = {}
    for p in tostring(cfg.people or ""):gmatch("[^,;]+") do
        local name = normalize(p, 20)
        if name ~= "" then names[#names + 1] = q(name) end
    end
    local out = {
        "local zadania = Plugin.getPlugin(" .. q("@vonxavier/zadania-pro") .. ")",
        "if not zadania then",
        '    Logger:getShared():warn("[Zadania Pro] wtyczka nie jest wczytana (Plugins -> Installed)")',
        "else",
        "    zadania:setup{",
        "        people = { " .. table.concat(names, ", ") .. " },",
        "        morning = " .. q(cfg.morning or "07:30") .. ",   -- poranne podsumowanie, \"\" = wyłączone",
        "        evening = " .. q(cfg.evening or "20:00") .. ",   -- wieczorem o niezrobionych",
        "        atTime = " .. tostring(cfg.atTime ~= false) .. ",",
        "        changes = " .. tostring(cfg.changes ~= false) .. ",",
        "    }",
    }
    local function add(text) out[#out + 1] = text end
    if cfg.app ~= false then
        add('    zadania:action("*"):remote()               -- głos w aplikacji vclu')
        if cfg.tiles == false or cfg.page then
            add('    zadania:dashboard("zadania"):remote()      -- strona wtyczki w aplikacji')
        end
    end
    if cfg.tiles ~= false then
        add([==[

    -- Strona z kafelkami: /d/zadaniapro
    local edycja = function() return zadania:editing() end
    Dashboard.new("zadaniapro"):name("Zadania Pro"):icon("check2-square"):auth("session"):poll(2)@@REMOTE@@
      -- dotknięte zadanie otwiera się na samej górze
      :section("Zmień zadanie", "pencil", { visible = edycja })
        :widget("zadania-pro.edytor", "edytor", "Termin, osoba, kroki", { part = "zadanie" }, { icon = "pencil", visible = edycja })
        :input("termin", "Inny termin", "calendar-week", function(text) return zadania:changeEdited(text) end,
            { placeholder = "co 2 tygodnie w piątek o 15", visible = edycja })
        :input("opis", "Notatka lub kroki (po średniku)", "card-text", function(text) return zadania:describeEdited(text) end,
            { placeholder = "mleko; chleb; masło", visible = edycja })
        :input("nazwa", "Nowa nazwa", "pencil", function(text) return zadania:rename(text) end, { visible = edycja })
      :section("Dziś", "check2-square")
        :input("nowe", "Co trzeba zrobić?", "plus-lg", function(text) return zadania:submit(text) end,
            { placeholder = "podlać kwiaty co niedziela" })
@@LISTS@@
      :section("Kroki na dziś", "list-check", { visible = function() return #zadania:steps() > 0 end })
        :list("kroki", "Kroki", function() return zadania:steps() end,
            { onToggle = function(id, done) zadania:toggleStep(id, done) end })
      :section("Szybkie dodawanie", "lightning")
        :widget("zadania-pro.edytor", "gotowe", "Najczęstsze", { part = "gotowe" }, { icon = "lightning" })
        :input("nowe_gotowe", "Nowe gotowe zadanie", "plus-lg", function(text) return zadania:addReady(text) end,
            { placeholder = "wyprowadzić psa codziennie rano", visible = function() return zadania:tidying() end })
      :section("Ranking i historia", "trophy")
        :widget("zadania-pro.historia", "historia", "Punkty", {}, { icon = "trophy" })
    :build()]==])
        local lists = { "        -- jedna lista w kilku wysokościach: widać tę, która pasuje do liczby zadań" }
        for _, n in ipairs(SIZES) do
            lists[#lists + 1] = '        :widget("zadania-pro.dzis", "dzis' .. n .. '", "Lista zadań", { rows = ' .. n
                .. (n < SIZES[#SIZES] and ", pager = false" or "") .. ' },\n            { icon = "list-check", visible = function() return zadania:listRows() == '
                .. n .. " end })"
        end
        out[#out] = out[#out]:gsub("@@REMOTE@@", cfg.app ~= false and ":remote()" or ""):gsub("@@LISTS@@", (table.concat(lists, "\n")))
    end
    add([==[

    -- Powiadomienia: wtyczka nie może wysłać push sama, Cloud.notify jest tylko w modułach
    if not Cloud or not Cloud.notify then
        Logger:getShared():warn("[Zadania Pro] brak Cloud (vclu niesparowane z chmurą?), powiadomienia wyłączone")
    else
        -- zadanie z osobą idzie tylko do niej, gdy nazywa się tak samo w aplikacji i udostępnia obecność
        local function odbiorca(name)
            if name and Cloud.presence then
                for _, p in ipairs(Cloud.presence()) do
                    if p.name == name then return { p.user } end
                end
            end
            return "all"
        end
        setInterval(function()
            for _, m in ipairs(zadania:notifications()) do
                local _, err = Cloud.notify{ title = m.title, body = m.body ~= "" and m.body or m.title,
                    tag = m.tag, to = odbiorca(m.who), open = "@@OPEN@@" }
                if err then Logger:getShared():warn("[Zadania Pro] Cloud.notify: " .. tostring(err)) end
            end
        end, 30000)
    end]==])
    out[#out] = out[#out]:gsub("@@OPEN@@", cfg.tiles ~= false and "zadaniapro" or "zadania_pro_zadania")
    add("end")
    return table.concat(out, "\n")
end)

--- The note or steps of the job open in the editor, from the tiles page's field
function plugin:describeEdited(text)
    local t = edited()
    if not t then return false, "Najpierw dotknij zadania na liście" end
    local r, err = ext.note(t, text)
    if not r then return false, err end
    state.tab = "kroki"
    openEditor(t.id)
    return r.text
end

--- A day, time, repetition or person typed for the job open in the editor: what its buttons do not have
function plugin:changeEdited(text)
    local t = edited()
    if not t then return false, "Najpierw dotknij zadania na liście" end
    local r, err = ext.change(t, text, true)
    if not r then return false, err end
    openEditor(t.id)
    showJob(t)
    return r.text
end

--- Today's steps for a list widget, of the person chosen on the list's tile
function plugin:steps()
    return stepItems(state.who or "")
end

function plugin:toggleStep(id, done)
    local tid, i = tostring(id):match("^(%d+):(%d+)$")
    local t = byId(tid)
    local s = t and t.steps and t.steps[tonumber(i)]
    if not s then return end
    s.done = done == true
    changed()
end

plugin:onInit(function(cfg)
    -- "page" is false only once the 1.1 wizard has written its module: an older one still opens the page
    page.off = type(cfg) == "table" and cfg.page == false and cfg.tiles ~= false
    restore() -- plugins start before modules/init.lua sets the house's zone: nothing here asks for the day
    ext.build()
    plugin:log("info", #tasks .. " tasks")
end)

plugin:onCleanup(function()
    clear(listeners)
end)

return plugin
