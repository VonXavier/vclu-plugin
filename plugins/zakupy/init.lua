--[[
    Lista zakupów for vclu: shopping lists on a dashboard, for voice and agents, kept in the
    plugin's KV store. Needs no permissions.

    Several lists (e.g. one per shop), each with its own editable name. The first list is the
    default one: calls that name no list use it. Dashboard /d/zakupy_lista, declared in
    plugin.json, behind login. Who else opens it (no login, a PIN, the vclu app, roles) and its
    name are the user's: the wizard's Dashboards step writes
    Plugin.getPlugin("@vonxavier/zakupy"):dashboardAccess("lista", {...}) to modules/plugins/vonxavier__zakupy.lua.
    Actions for agents and voice: add, remove, edit, done, list, clear_done, clear_all, lists,
    create_list, rename_list, delete_list.

    Notifications: a plugin has no way to push to phones (Cloud.notify is for modules, not for the
    plugin sandbox) nor to call another plugin, so it announces new items with onAdded and a short
    module of the user's sends them to the vclu app with Cloud.notify. onAdded can merge a burst
    of items into one event (the cloud allows 5 notifications a minute). The dashboard marks fresh
    items itself.

    The drawn page /d/zakupy (tiles lista, edytor, czeste; vclu 1.15) also comes from that module: a
    plugin cannot place its tiles on its own page. With it the plugin's page is built only when the
    wizard's "page" setting asks for it.

        local zakupy = Plugin.getPlugin("@vonxavier/zakupy")
        zakupy:add("mleko, 2 chleby i masło", "Biedronka")
        local off = zakupy:onAdded(function(ev) Cloud.notify("Zakupy", ev.text) end, { delay = 30 })
        for _, it in ipairs(zakupy:items()) do Logger:info(it.list .. ": " .. it.label) end
]]

local plugin = Plugin:new("zakupy", {
    name = "Lista zakupów",
    version = "1.6.1",
    description = "Shopping lists: dashboard, voice and agent actions, new-item events"
})
-- vclu 1.12 does not read "requires" in plugin.json: say what is missing instead of failing later
if type(plugin.has) ~= "function" then
    error("@vonxavier/zakupy needs vclu 1.13 or newer", 0)
end

local MAX_LABEL = 100    -- characters
local MAX_ITEMS = 200     -- per list
local MAX_QTY = 99
local MAX_OFTEN = 80     -- products remembered for the suggestions
local MAX_LISTS = 10
local MAX_LIST_NAME = 40  -- characters
local DEFAULT_LIST = "Zakupy"
local MENU_SECONDS = 300   -- an open ⋮ menu closes by itself after 5 minutes
local FRESH_SECONDS = 3600  -- an item added within the last hour is "new" on the dashboard

-- Changed in place, never reassigned: gopher-lua can lose a reassigned upvalue after a pcall
local lists = {}        -- { id, name }, in the order they were created; the first is the default
local items = {}        -- { id, listId, label, done, qty, addedAt }, in the order they were added
local ids = { next = 1, nextList = 1 }
local ui = { slot = nil, timer = nil }   -- the list whose ⋮ menu is open on the dashboard (shared by everyone who has it open)
local often = {}        -- { listId, label, n, hidden }: how many times each product was added, for the suggestions
local listeners = {}    -- onChange
local doneListeners = {} -- onCompleted
local complete = {}       -- listId -> true while every item on the list is bought
local addListeners = {} -- onAdded: { cb, delay (s), buckets, active }

-- plugin:setTimeout: DEVELOPMENT.md and upstream plugins call it as (ms, fn), but the vclu 1.13
-- runtime takes (fn, ms) and raises on (ms, fn). Try the documented order; when the runtime
-- refuses it, use (fn, ms) from then on. A table, not a reassigned upvalue (see above).
local timerOrder = { fnFirst = false }
local function after(ms, fn)
    if not timerOrder.fnFirst then
        local ok, id = pcall(plugin.setTimeout, plugin, ms, fn)
        if ok then return id end
        timerOrder.fnFirst = true
    end
    return plugin:setTimeout(fn, ms)
end

local function clear(t)
    for i = #t, 1, -1 do t[i] = nil end
end

--------------------------------------------------------------------------------
-- Text: labels, keys for matching, quantities, several items in one string
--------------------------------------------------------------------------------

-- Cut to n characters without splitting a UTF-8 sequence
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

-- Case and Polish diacritics do not matter when matching: "Masło" is "maslo"
local function key(s)
    return (normalize(s):gsub("[\195\196\197][\128-\191]", FOLD):lower())
end

-- After a number these make it part of the name: "2 kg ziemniaków" is one item
local UNITS = { g = true, dag = true, dkg = true, kg = true, kilo = true, l = true, ml = true,
    litr = true, litry = true, litra = true, litrow = true, procent = true }

-- "2 mleka", "2x mleko", "mleko x2", "mleko ×2" -> label, qty; anything else is qty 1
local function parseQty(text)
    local n, rest = text:match("^(%d+)%s*[xX]%s+(.+)$")
    if not n then n, rest = text:match("^(%d+)%s*\195\151%s*(.+)$") end
    if not n then
        n, rest = text:match("^(%d+)%s+(.+)$")
        if n and UNITS[key(rest:match("^([^%s%.]+)") or "")] then n = nil end
    end
    if not n then
        rest, n = text:match("^(.-)%s+[xX]%s*(%d+)$")
        if not n then rest, n = text:match("^(.-)%s*\195\151%s*(%d+)$") end
    end
    n = tonumber(n)
    if not n or n < 1 or n > MAX_QTY or normalize(rest) == "" then return text, 1, false end
    return normalize(rest), n, true
end

-- "mleko, chleb i masło" -> { "mleko", "chleb", "masło" }; "mleko 3,2%" stays one
local function split(text)
    local s = tostring(text or ""):gsub("(%d),(%d)", "%1\1%2")
    s = (" " .. s .. " "):gsub("%s+[iI]%s+", ","):gsub("%s+[oO]raz%s+", ","):gsub("[;\n]", ",")
    local parts = {}
    for raw in s:gmatch("[^,]+") do
        local part = normalize((raw:gsub("\1", ",")))
        if part ~= "" then parts[#parts + 1] = part end
    end
    return parts
end

--------------------------------------------------------------------------------
-- Lists and items: state, saving
--------------------------------------------------------------------------------

local function restore()
    clear(lists)
    clear(items)
    local savedLists = plugin:kvGet("lists", {})
    if type(savedLists) ~= "table" then savedLists = {} end
    local maxId = 0
    for _, l in ipairs(savedLists) do
        if type(l) == "table" and l.id ~= nil and type(l.name) == "string" then
            lists[#lists + 1] = { id = tostring(l.id), name = l.name }
            maxId = math.max(maxId, math.floor(tonumber(l.id) or 0))
        end
    end
    -- 1.0.0 kept one list with no "lists" at all: its items go to the first list
    if #lists == 0 then
        lists[1] = { id = "1", name = DEFAULT_LIST }
        maxId = 1
    end
    local known = {}
    for _, l in ipairs(lists) do known[l.id] = true end

    local saved = plugin:kvGet("items", {})
    if type(saved) ~= "table" then saved = {} end
    for _, it in ipairs(saved) do
        if type(it) == "table" and it.id ~= nil and type(it.label) == "string" then
            local listId = it.listId ~= nil and tostring(it.listId) or nil
            items[#items + 1] = {
                id = tostring(it.id), listId = known[listId] and listId or lists[1].id, label = it.label,
                done = it.done == true, qty = math.floor(tonumber(it.qty) or 1), addedAt = tonumber(it.addedAt) or 0,
            }
        end
    end
    clear(often)
    local savedOften = plugin:kvGet("often", {})
    for _, u in ipairs(type(savedOften) == "table" and savedOften or {}) do
        if type(u) == "table" and type(u.label) == "string" and known[tostring(u.listId)] then
            often[#often + 1] = { listId = tostring(u.listId), label = u.label, n = tonumber(u.n) or 1, hidden = u.hidden == true or nil }
        end
    end
    ids.next = math.floor(tonumber(plugin:kvGet("nextId", 1)) or 1)
    ids.nextList = math.max(math.floor(tonumber(plugin:kvGet("nextListId", 1)) or 1), maxId + 1)
end

local function listName(listId)
    for _, l in ipairs(lists) do
        if l.id == listId then return l.name end
    end
end

local function copy(it)
    return { id = it.id, listId = it.listId, list = listName(it.listId), label = it.label, done = it.done,
        qty = it.qty, addedAt = it.addedAt }
end

local function snapshot()
    local out = {}
    for i, it in ipairs(items) do out[i] = copy(it) end
    return out
end

local function save()
    local savedLists, savedItems = {}, {}
    for i, l in ipairs(lists) do savedLists[i] = { id = l.id, name = l.name } end
    for i, it in ipairs(items) do
        savedItems[i] = { id = it.id, listId = it.listId, label = it.label, done = it.done, qty = it.qty,
            addedAt = it.addedAt }
    end
    plugin:kvSet("lists", savedLists)
    plugin:kvSet("items", savedItems)
    plugin:kvSet("nextId", ids.next)
    plugin:kvSet("nextListId", ids.nextList)
end

local syncDashboard   -- defined below, once the dashboard is

-- A list is complete when it has items and all of them are bought
local function isComplete(listId)
    local total, open = 0, 0
    for _, it in ipairs(items) do
        if it.listId == listId then
            total = total + 1
            if not it.done then open = open + 1 end
        end
    end
    return total > 0 and open == 0, total
end

-- Tells onCompleted when a list has just become complete by ticking an item; every other change
-- (an item added, removed, the list emptied) only updates what is known, so it never fires.
local function checkComplete(listId, ticked)
    for _, l in ipairs(lists) do
        if listId == nil or l.id == listId then
            local now, total = isComplete(l.id)
            if ticked and now and not complete[l.id] then
                local text = "Wszystko kupione"
                if #lists > 1 then text = text .. " („" .. l.name .. "”)" end
                text = text .. ": " .. total .. (total == 1 and " pozycja." or " pozycji.")
                for _, cb in ipairs(doneListeners) do
                    local ok, err = pcall(cb, { list = { id = l.id, name = l.name }, total = total, text = text })
                    if not ok then plugin:log("warn", "onCompleted: " .. tostring(err)) end
                end
            end
            complete[l.id] = now or nil
        end
    end
end

-- listId: the list that changed, nil when more than one did; ticked: an item was marked bought
local function changed(listId, ticked)
    save()
    syncDashboard()
    checkComplete(listId, ticked)
    local list = snapshot()
    for _, cb in ipairs(listeners) do
        local ok, err = pcall(cb, list, listId)
        if not ok then plugin:log("warn", "onChange: " .. tostring(err)) end
    end
end

local newsText   -- defined below, once tag() exists

local function deliver(cb, ev)
    local mine = { list = { id = ev.list.id, name = ev.list.name }, added = {}, restored = {}, increased = {},
        text = ev.text, source = ev.source }
    for _, field in ipairs({ "added", "restored", "increased" }) do
        for i, label in ipairs(ev[field]) do mine[field][i] = label end
    end
    local ok, err = pcall(cb, mine)
    if not ok then plugin:log("warn", "onAdded: " .. tostring(err)) end
end

local function append(dst, src)
    for _, label in ipairs(src) do
        local known = false
        for _, have in ipairs(dst) do
            if have == label then known = true break end
        end
        if not known then dst[#dst + 1] = label end
    end
end

-- A listener with a delay gets one event per list for everything added during the delay; the
-- first item starts the clock. The cloud lets a home send only 5 notifications a minute.
local function flush(rec, listId)
    local b = rec.buckets[listId]
    rec.buckets[listId] = nil
    if not b or not rec.active then return end
    deliver(rec.cb, { list = { id = listId, name = listName(listId) or "?" }, added = b.added,
        restored = b.restored, increased = b.increased,
        text = newsText(listId, b.added, b.restored, b.increased), source = b.source })
end

local function announce(ev)
    for _, rec in ipairs(addListeners) do
        if rec.delay > 0 then
            local b = rec.buckets[ev.list.id]
            if not b then
                b = { added = {}, restored = {}, increased = {}, source = ev.source }
                rec.buckets[ev.list.id] = b
                local listId = ev.list.id
                after(rec.delay * 1000, function() flush(rec, listId) end)
            elseif b.source ~= ev.source then
                b.source = "mixed"
            end
            append(b.added, ev.added)
            append(b.restored, ev.restored)
            append(b.increased, ev.increased)
        else
            deliver(rec.cb, ev)
        end
    end
end

local function multi()
    return #lists > 1
end

-- " („Biedronka”)" once there is more than one list, so a sentence says which one
local function tag(listId)
    if not multi() then return "" end
    return " („" .. (listName(listId) or "?") .. "”)"
end

local function inScope(listId)
    local out = {}
    for _, it in ipairs(items) do
        if listId == nil or it.listId == listId then out[#out + 1] = it end
    end
    return out
end

local function byKey(k, listId)
    for _, it in ipairs(items) do
        if it.listId == listId and key(it.label) == k then return it end
    end
end

local function show(it)
    if it.qty > 1 then return it.label .. " ×" .. it.qty end
    return it.label
end

local function names(list)
    local out = {}
    for i, it in ipairs(list) do out[i] = type(it) == "table" and show(it) or it end
    return table.concat(out, ", ")
end

-- Like names(), each item followed by its list once there is more than one
local function namesWithList(list, plain)
    local out = {}
    for i, it in ipairs(list) do out[i] = (plain and it.label or show(it)) .. tag(it.listId) end
    return table.concat(out, ", ")
end

local function pendingIn(listId)
    local out = {}
    for _, it in ipairs(inScope(listId)) do
        if not it.done then out[#out + 1] = it end
    end
    return out
end

-- The parts that are not nil, joined: sentence(a, nil, b)
local function sentence(...)
    local out = {}
    for i = 1, select("#", ...) do
        local p = select(i, ...)
        if p then out[#out + 1] = p end
    end
    return table.concat(out, " ")
end

function newsText(listId, added, restored, increased)
    local t = tag(listId)
    local text = sentence(
        #added > 0 and ("Dodano" .. t .. ": " .. names(added) .. ".") or nil,
        #restored > 0 and ("Z powrotem na liście" .. t .. ": " .. names(restored) .. ".") or nil,
        #increased > 0 and ("Więcej" .. t .. ": " .. names(increased) .. ".") or nil
    )
    return text
end

--------------------------------------------------------------------------------
-- Finding a list or an item by what the user said
--------------------------------------------------------------------------------

local function blank(ref)
    return ref == nil or (type(ref) == "string" and normalize(ref) == "")
end

-- A list by name (case and diacritics aside), by id, else the only one whose name starts with
-- it. No name at all is the default list, the first.
local function findList(ref)
    if blank(ref) then return lists[1] end
    if type(ref) == "number" then ref = tostring(ref) end
    if type(ref) ~= "string" then return nil, "podaj nazwę listy" end
    local k = key(ref)
    for _, l in ipairs(lists) do
        if key(l.name) == k then return l end
    end
    for _, l in ipairs(lists) do
        if l.id == normalize(ref) then return l end
    end
    local hits = {}
    for _, l in ipairs(lists) do
        if key(l.name):sub(1, #k) == k then hits[#hits + 1] = l end
    end
    if #hits == 1 then return hits[1] end
    if #hits > 1 then
        local out = {}
        for i, l in ipairs(hits) do out[i] = l.name end
        return nil, "„" .. ref .. "” pasuje do kilku list: " .. table.concat(out, ", ")
    end
    return nil, "nie ma listy „" .. ref .. "”"
end

-- No list named is every list: true, nil; a list named: true, its id; a wrong name: false, why
local function scopeId(ref)
    if blank(ref) then return true, nil end
    local l, err = findList(ref)
    if not l then return false, err end
    return true, l.id
end

-- An item by name: the same name (case and diacritics aside), else the only one starting with it.
-- listId nil looks on every list; the same product on two of them has to be told apart.
local function find(text, listId)
    local k = key(text)
    if k == "" then return nil, "podaj nazwę produktu" end
    local scope = inScope(listId)

    local function matching(test)
        local hits = {}
        for _, cand in ipairs(scope) do
            if test(key(cand.label)) then hits[#hits + 1] = cand end
        end
        return hits
    end
    local function pick(hits)
        if #hits == 1 then return hits[1] end
        return nil, "„" .. text .. "” pasuje do kilku: " .. namesWithList(hits) .. (multi() and ". Podaj listę." or "")
    end

    local hits = matching(function(c) return c == k end)
    if #hits > 0 then return pick(hits) end
    local label, _, hasQty = parseQty(text)
    if hasQty then
        k = key(label)
        hits = matching(function(c) return c == k end)
        if #hits > 0 then return pick(hits) end
    end
    hits = matching(function(c) return c:sub(1, #k) == k end)
    if #hits > 0 then return pick(hits) end
    local where = (listId ~= nil and multi()) and (" „" .. (listName(listId) or "?") .. "”") or ""
    return nil, "nie ma „" .. text .. "” na liście" .. where
end

--------------------------------------------------------------------------------
-- The items
--------------------------------------------------------------------------------

-- One more use of a product on a list; hide: no longer suggested, until it is typed again
local function countUse(listId, label, hide)
    local k, at = key(label), nil
    for i, u in ipairs(often) do
        if u.listId == listId and key(u.label) == k then at = i end
    end
    local u = at and often[at]
    if not u then
        if #often >= MAX_OFTEN then -- the least used goes
            local least = 1
            for i, x in ipairs(often) do
                if x.n < often[least].n then least = i end
            end
            table.remove(often, least)
        end
        u = { listId = listId, label = label, n = 0 }
        often[#often + 1] = u
    end
    if hide then u.hidden, u.n = true, 0 else u.hidden, u.n = nil, u.n + 1 end
end

local function addItems(text, listRef, source)
    if type(text) ~= "string" then return nil, "podaj produkty jako tekst" end
    local list, listErr = findList(listRef)
    if not list then return nil, listErr end
    local parts = split(text)
    if #parts == 0 then return nil, "podaj nazwę produktu" end
    local r = { added = {}, increased = {}, already = {}, restored = {}, list = { id = list.id, name = list.name } }
    local full = {}
    local count = #inScope(list.id)
    local now = os.time()
    for _, part in ipairs(parts) do
        local label, qty, hasQty = parseQty(part)
        local it = byKey(key(label), list.id)
        if it and it.done then
            it.done, it.qty, it.addedAt = false, qty, now
            r.restored[#r.restored + 1] = show(it)
        elseif it and hasQty then
            it.qty, it.addedAt = math.min(MAX_QTY, it.qty + qty), now
            r.increased[#r.increased + 1] = show(it)
        elseif it then
            r.already[#r.already + 1] = show(it)
        elseif count >= MAX_ITEMS then
            full[#full + 1] = label
        else
            it = { id = tostring(ids.next), listId = list.id, label = label, done = false, qty = qty, addedAt = now }
            ids.next = ids.next + 1
            items[#items + 1] = it
            count = count + 1
            r.added[#r.added + 1] = show(it)
        end
    end
    local t = tag(list.id)
    local news = newsText(list.id, r.added, r.restored, r.increased)
    local touched = #r.added + #r.increased + #r.restored
    if touched > 0 then
        for _, part in ipairs(parts) do
            local it = byKey(key((parseQty(part))), list.id)
            if it then countUse(list.id, it.label) end
        end
        plugin:kvSet("often", often)
        changed(list.id)
        announce({ list = r.list, added = r.added, restored = r.restored, increased = r.increased, text = news,
            source = source })
    end
    if #full > 0 then
        plugin:log("warn", "list \"" .. list.name .. "\" full (" .. MAX_ITEMS .. "), not added: " .. #full)
        if touched == 0 and #r.already == 0 then return nil, "lista jest pełna (" .. MAX_ITEMS .. " pozycji)" end
    end
    r.text = sentence(
        news ~= "" and news or nil,
        #r.already > 0 and ("Już na liście" .. t .. ": " .. names(r.already) .. ".") or nil,
        #full > 0 and ("Lista pełna, nie dodano: " .. names(full) .. ".") or nil
    )
    return r
end

--- Add one or more items to a list: "mleko, 2 chleby i masło".
-- listRef is the list's name (case, diacritics and the start of the name do not matter);
-- without it the default list, the first. An item already on the list is not added again: with a
-- quantity ("2 mleka") its quantity grows, without one it stays as it is; a bought item goes
-- back on the list. Announces what is new to onAdded.
-- @return table { added, increased, already, restored (labels), list, text } or nil, error
function plugin:add(text, listRef)
    return addItems(text, listRef, "module")
end

-- Apply fn to each item named in text; stops at the first name that does not match
local function each(text, listId, fn, ticked)
    if type(text) ~= "string" then return nil, "podaj nazwę produktu" end
    local parts = split(text)
    if #parts == 0 then return nil, "podaj nazwę produktu" end
    local found = {}
    for _, part in ipairs(parts) do
        local it, err = find(part, listId)
        if not it then return nil, err end
        found[#found + 1] = it
    end
    local labels, same = {}, found[1].listId
    for i, it in ipairs(found) do
        if it.listId ~= same then same = nil end
        labels[i] = it.label
    end
    local sentenceNames = namesWithList(found, true)
    for _, it in ipairs(found) do fn(it) end
    changed(same, ticked)
    return labels, sentenceNames
end

--- Take items off a list: "mleko" or "mleko i chleb". Without a list, the item is looked for on
-- every list; the same product on two of them is an error that asks for the list.
-- @return table { removed, text } or nil, error (nothing is removed then)
function plugin:remove(text, listRef)
    local ok, listId = scopeId(listRef)
    if not ok then return nil, listId end
    local labels, said = each(text, listId, function(it)
        for i, cand in ipairs(items) do
            if cand == it then table.remove(items, i) return end
        end
    end)
    if not labels then return nil, said end
    return { removed = labels, text = "Usunięto: " .. said .. "." }
end

--- Mark items as bought.
-- @return table { done, text } or nil, error
function plugin:done(text, listRef)
    local ok, listId = scopeId(listRef)
    if not ok then return nil, listId end
    local labels, said = each(text, listId, function(it) it.done = true end, true)
    if not labels then return nil, said end
    return { done = labels, text = "Kupione: " .. said .. "." }
end

--- Mark one item bought or not, by id (the dashboard)
function plugin:setDone(id, done)
    for _, it in ipairs(items) do
        if it.id == tostring(id) then
            it.done = done and true or false
            changed(it.listId, it.done)
            return true
        end
    end
    return nil, "nie ma pozycji " .. tostring(id)
end

function plugin:removeId(id)
    for i, it in ipairs(items) do
        if it.id == tostring(id) then
            table.remove(items, i)
            changed(it.listId)
            return true
        end
    end
    return nil, "nie ma pozycji " .. tostring(id)
end

local editItem   -- defined below

--- Correct an item's name: edit("śmietana 18%", "śmietana 36%"). The item is found like in remove
-- (start of the name is enough), keeps its bought state and place; "x3" in the new text sets the
-- quantity, without it the quantity stays. Not an addition: no onAdded.
-- @return table { from, to, text } or nil, error
function plugin:edit(old, new, listRef)
    local ok, listId = scopeId(listRef)
    if not ok then return nil, listId end
    if type(old) ~= "string" or blank(old) then return nil, "podaj, którą pozycję poprawić" end
    if type(new) ~= "string" or blank(new) then return nil, "podaj nową nazwę pozycji" end
    local it, err = find(old, listId)
    if not it then return nil, err end
    return editItem(it, new)
end

function editItem(it, new)
    if type(new) ~= "string" or blank(new) then return nil, "podaj nową nazwę pozycji" end
    local label, qty, hasQty = parseQty(normalize(new))
    label = normalize(label, MAX_LABEL)
    if label == "" then return nil, "podaj nową nazwę pozycji" end
    local dup = byKey(key(label), it.listId)
    if dup and dup ~= it then return nil, "„" .. dup.label .. "” już jest na liście" end
    local was = show(it)
    it.label = label
    if hasQty then it.qty = qty end
    changed(it.listId)
    return { from = was, to = show(it), text = "Poprawiono: " .. was .. " → " .. show(it) .. "." }
end

local function refill(kept)
    clear(items)
    for i, it in ipairs(kept) do items[i] = it end
end

--- Remove the bought items of a list, of every list without one. @return number removed
function plugin:clearDone(listRef)
    local ok, listId = scopeId(listRef)
    if not ok then return nil, listId end
    local kept, n = {}, 0
    for _, it in ipairs(items) do
        if it.done and (listId == nil or it.listId == listId) then n = n + 1 else kept[#kept + 1] = it end
    end
    if n > 0 then
        refill(kept)
        changed(listId)
    end
    return n
end

--- Empty a list. With more than one list it has to be named. @return number removed
function plugin:clearAll(listRef)
    if blank(listRef) and multi() then return nil, "jest kilka list: podaj, którą wyczyścić" end
    local list, err = findList(listRef)
    if not list then return nil, err end
    local kept, n = {}, 0
    for _, it in ipairs(items) do
        if it.listId == list.id then n = n + 1 else kept[#kept + 1] = it end
    end
    if n > 0 then
        refill(kept)
        changed(list.id)
    end
    return n
end

--- The items, copies: { id, listId, list, label, done, qty, addedAt }. List by list, not bought
-- first; of one list if it is named, else of all. @return table or nil, error
function plugin:items(listRef)
    local ok, listId = scopeId(listRef)
    if not ok then return nil, listId end
    local out = {}
    for _, l in ipairs(lists) do
        if listId == nil or l.id == listId then
            for _, it in ipairs(items) do
                if it.listId == l.id and not it.done then out[#out + 1] = copy(it) end
            end
            for _, it in ipairs(items) do
                if it.listId == l.id and it.done then out[#out + 1] = copy(it) end
            end
        end
    end
    return out
end

--- What is left to buy: { items = { {label, qty, list} }, count, text }; of one list or of all
function plugin:pending(listRef)
    local ok, listId = scopeId(listRef)
    if not ok then return nil, listId end
    local out, groups, total = {}, {}, 0
    for _, l in ipairs(lists) do
        if listId == nil or l.id == listId then
            local pend = pendingIn(l.id)
            for _, it in ipairs(pend) do out[#out + 1] = { label = it.label, qty = it.qty, list = l.name } end
            total = total + #pend
            if #pend > 0 then groups[#groups + 1] = { name = l.name, items = pend } end
        end
    end
    local text
    if total == 0 then
        if not multi() then
            text = "Lista zakupów jest pusta."
        elseif listId ~= nil then
            text = "Lista „" .. listName(listId) .. "” jest pusta."
        else
            text = "Listy zakupów są puste."
        end
    elseif not multi() then
        text = "Do kupienia (" .. total .. "): " .. names(groups[1].items) .. "."
    elseif listId ~= nil then
        text = "Do kupienia („" .. groups[1].name .. "”, " .. total .. "): " .. names(groups[1].items) .. "."
    else
        local parts = {}
        for i, g in ipairs(groups) do parts[i] = g.name .. ": " .. names(g.items) end
        text = "Do kupienia (" .. total .. "): " .. table.concat(parts, "; ") .. "."
    end
    return { items = out, count = total, text = text }
end

--- cb(items, listId) after every change: items as from plugin:items() (every list), listId the
-- list that changed, nil when more than one did. Returns a function that unsubscribes.
function plugin:onChange(cb)
    if type(cb) ~= "function" then error("onChange(fn): fn is a function", 2) end
    listeners[#listeners + 1] = cb
    return function()
        for i, c in ipairs(listeners) do
            if c == cb then table.remove(listeners, i) return end
        end
    end
end

--- cb(ev) when something new lands on a list, from the dashboard, a voice assistant or a module:
-- ev = { list = { id, name }, added, restored, increased (labels), text (a Polish sentence),
-- source = "dashboard" | "action" | "module" | "mixed" }. Items that were already there do not count.
-- opts.delay (seconds, 0 to 600): wait that long after the first item and send one event per list
-- for everything added meanwhile; the vclu cloud allows 5 notifications a minute per home, so a
-- delay of 20 to 30 s keeps "milk, bread, butter" typed one by one to a single notification.
-- A module sends the notification: plugins have no Cloud.notify.
-- Returns a function that unsubscribes (an event still waiting for its delay is dropped).
function plugin:onAdded(cb, opts)
    if type(cb) ~= "function" then error("onAdded(fn): fn is a function", 2) end
    local delay = type(opts) == "table" and tonumber(opts.delay) or 0
    delay = math.max(0, math.min(600, delay))
    local rec = { cb = cb, delay = delay, buckets = {}, active = true }
    addListeners[#addListeners + 1] = rec
    return function()
        rec.active = false
        for i, r in ipairs(addListeners) do
            if r == rec then table.remove(addListeners, i) return end
        end
    end
end

--- Called when the last open item of a list is marked bought: fn({ list = { id, name }, total, text }).
-- Only ticking fires it: adding, removing or emptying never does, and a list that is complete
-- fires again only after it has had something open. A module sends the notification.
-- Returns a function that unsubscribes.
function plugin:onCompleted(cb)
    if type(cb) ~= "function" then error("onCompleted(fn): fn is a function", 2) end
    doneListeners[#doneListeners + 1] = cb
    return function()
        for i, c in ipairs(doneListeners) do
            if c == cb then table.remove(doneListeners, i) return end
        end
    end
end

--------------------------------------------------------------------------------
-- The lists
--------------------------------------------------------------------------------

--- The lists: { { id, name, count (to buy), total } }, the first is the default
function plugin:lists()
    local out = {}
    for i, l in ipairs(lists) do
        out[i] = { id = l.id, name = l.name, count = #pendingIn(l.id), total = #inScope(l.id) }
    end
    return out
end

local function listByName(name, exceptId)
    local k = key(name)
    for _, l in ipairs(lists) do
        if l.id ~= exceptId and key(l.name) == k then return l end
    end
end

--- Create a list, e.g. one per shop. @return table { id, name, text } or nil, error
function plugin:createList(name)
    name = normalize(name, MAX_LIST_NAME)
    if name == "" then return nil, "podaj nazwę listy" end
    if #lists >= MAX_LISTS then return nil, "jest już najwięcej list, ile się da (" .. MAX_LISTS .. ")" end
    local dup = listByName(name)
    if dup then return nil, "lista „" .. dup.name .. "” już jest" end
    local list = { id = tostring(ids.nextList), name = name }
    ids.nextList = ids.nextList + 1
    lists[#lists + 1] = list
    changed(list.id)
    return { id = list.id, name = list.name, text = "Utworzono listę „" .. name .. "”." }
end

--- Rename a list. @return table { id, name, text } or nil, error
function plugin:renameList(listRef, name)
    if blank(listRef) then return nil, "podaj nazwę listy do zmiany" end
    local list, err = findList(listRef)
    if not list then return nil, err end
    name = normalize(name, MAX_LIST_NAME)
    if name == "" then return nil, "podaj nową nazwę listy" end
    local dup = listByName(name, list.id)
    if dup then return nil, "lista „" .. dup.name .. "” już jest" end
    local old = list.name
    list.name = name
    changed(list.id)
    return { id = list.id, name = name, text = "Lista „" .. old .. "” nazywa się teraz „" .. name .. "”." }
end

--- Delete a list with everything on it; the last list stays. @return table { removed, items, text } or nil, error
function plugin:deleteList(listRef)
    if blank(listRef) then return nil, "podaj nazwę listy do usunięcia" end
    local list, err = findList(listRef)
    if not list then return nil, err end
    if #lists <= 1 then return nil, "musi zostać przynajmniej jedna lista" end
    local kept, n = {}, 0
    for _, it in ipairs(items) do
        if it.listId == list.id then n = n + 1 else kept[#kept + 1] = it end
    end
    refill(kept)
    for i = #often, 1, -1 do
        if often[i].listId == list.id then table.remove(often, i) end
    end
    plugin:kvSet("often", often)
    for i, l in ipairs(lists) do
        if l == list then table.remove(lists, i) break end
    end
    changed(list.id)
    return { removed = list.name, items = n,
        text = "Usunięto listę „" .. list.name .. "”" .. (n > 0 and (" razem z pozycjami: " .. n) or "") .. "." }
end

--------------------------------------------------------------------------------
-- Actions for agents and voice assistants
--------------------------------------------------------------------------------

-- plugin.json "actions" declares them (descriptions, params, confirm for clear_all, delete_list);
-- vclu before 1.13 has no actions: the list still works from the dashboard and modules
local function action(name, fn)
    if type(plugin.action) == "function" then plugin:action(name, fn) end
end

local function itemParam(p)
    if type(p) ~= "table" or type(p.item) ~= "string" or normalize(p.item) == "" then
        return nil, "brak parametru item (nazwa produktu)"
    end
    return p.item
end

-- The optional "list": nil means the default list (add) or every list (the rest)
local function listParam(p)
    if type(p) == "table" and type(p.list) == "string" and normalize(p.list) ~= "" then return p.list end
end

local function nameParam(p, field, what)
    if type(p) ~= "table" or type(p[field]) ~= "string" or normalize(p[field]) == "" then
        return nil, "brak parametru " .. field .. " (" .. what .. ")"
    end
    return p[field]
end

action("add", function(p)
    local item, err = itemParam(p)
    if not item then return nil, err end
    return addItems(item, listParam(p), "action")
end)

action("remove", function(p)
    local item, err = itemParam(p)
    if not item then return nil, err end
    return plugin:remove(item, listParam(p))
end)

action("done", function(p)
    local item, err = itemParam(p)
    if not item then return nil, err end
    return plugin:done(item, listParam(p))
end)

action("list", function(p)
    return plugin:pending(listParam(p))
end)

action("clear_done", function(p)
    local n, err = plugin:clearDone(listParam(p))
    if not n then return nil, err end
    return { removed = n, text = n == 0 and "Nie było kupionych produktów." or ("Usunięto kupione: " .. n .. ".") }
end)

-- "confirm": true in plugin.json: vclu runs it only once the user confirmed
action("clear_all", function(p)
    local n, err = plugin:clearAll(listParam(p))
    if not n then return nil, err end
    return { removed = n, text = "Lista zakupów wyczyszczona (" .. n .. ")." }
end)

action("lists", function()
    local all, said = plugin:lists(), {}
    for i, l in ipairs(all) do said[i] = l.name .. " (" .. l.count .. ")" end
    return { lists = all, text = "Listy: " .. table.concat(said, ", ") .. "." }
end)

action("edit", function(p)
    local item, err = itemParam(p)
    if not item then return nil, err end
    local to
    to, err = nameParam(p, "to", "nowa nazwa pozycji")
    if not to then return nil, err end
    return plugin:edit(item, to, listParam(p))
end)

action("create_list", function(p)
    local name, err = nameParam(p, "name", "nazwa nowej listy")
    if not name then return nil, err end
    return plugin:createList(name)
end)

action("rename_list", function(p)
    local list, err = nameParam(p, "list", "nazwa listy")
    if not list then return nil, err end
    local name
    name, err = nameParam(p, "name", "nowa nazwa listy")
    if not name then return nil, err end
    return plugin:renameList(list, name)
end)

-- "confirm": true in plugin.json
action("delete_list", function(p)
    local list, err = nameParam(p, "list", "nazwa listy")
    if not list then return nil, err end
    return plugin:deleteList(list)
end)

--------------------------------------------------------------------------------
-- Dashboard: fixed slots for MAX_LISTS lists, shown while a list is in them
--------------------------------------------------------------------------------

-- The dashboard is built once. Whether a section is there and what a widget shows are read on every
-- refresh (visible, getItems, getValue), so creating, renaming and deleting a list needs no rebuild
-- (the app keeps a built dashboard for a while and does not promise to pick up a new layout).
-- Slot n shows lists[n]. Deleting a list moves the later ones up a slot.

-- "śmietana 18% > śmietana 36%" -> "śmietana 18%", "śmietana 36%" (also -> => →)
local function splitEdit(text)
    if type(text) ~= "string" then return nil end
    for _, sep in ipairs({ "=>", "->", "\226\134\146", ">" }) do
        local a, b = text:find(sep, 1, true)
        if a then
            local old, new = normalize(text:sub(1, a - 1)), normalize(text:sub(b + 1))
            if old ~= "" and new ~= "" then return old, new end
            return nil
        end
    end
end

local function addFromDashboard(slot, text)
    local list = lists[slot]
    if not list then return false, "tej listy już nie ma" end
    local r, err = addItems(text, list.id, "dashboard")
    if not r then return false, err end
    if #r.added + #r.increased + #r.restored == 0 and #r.already > 0 then
        return false, "Już na liście: " .. names(r.already)
    end
    return true
end

-- What a dashboard shows next to an item someone has just put on the list. The dashboard is
-- polled, so this is the notification for whoever has it open; a phone gets one from a module (onAdded).
local function freshNote(it)
    if it.done then return nil end
    local age = os.time() - (it.addedAt or 0)
    if age < 0 or age >= FRESH_SECONDS then return nil end
    if age < 60 then return "nowe: przed chwilą" end
    return "nowe: " .. math.floor(age / 60) .. " min temu"
end

-- Open the ⋮ menu of a slot, close it with nil. One menu is open at a time.
local function setMenu(slot)
    if ui.timer then
        plugin:clearTimer(ui.timer)
        ui.timer = nil
    end
    ui.slot = slot
    if slot then
        ui.timer = after(MENU_SECONDS * 1000, function()
            ui.timer, ui.slot = nil, nil
        end)
    end
end

-- Slot 1 keeps the widget ids of 1.0.0
local function wid(base, slot)
    if slot == 1 then return base end
    return base .. "_" .. slot
end

-- A list is its name, the items and the field to add to it, with one small ⋮ button. The button opens
-- the rest for that list only: remove bought, clear, rename, delete. vclu has no menu widget.
local cardTitle   -- below, with buildDashboard

-- vclu 1.17 lets a tap on an item's text edit it (list onEdit). An older vclu refuses the option
-- when the dashboard is built, then buildDashboard clears this and the ⋮ menu has a field instead.
local listEdit = { on = true }

local function editFromList(id, text)
    for _, it in ipairs(items) do
        if it.id == tostring(id) then
            local r, err = editItem(it, text)
            if not r then return false, err end
            return true
        end
    end
    return false, "tej pozycji już nie ma"
end

local function sectionFor(b, slot)
    local function mine() return lists[slot] end
    local function open() return ui.slot == slot and mine() ~= nil end
    local function hasDone()
        local list = mine()
        if not list then return false end
        for _, it in ipairs(items) do
            if it.listId == list.id and it.done then return true end
        end
        return false
    end
    b:section("Lista " .. slot, "cart", { visible = function() return mine() ~= nil end })
        :list(wid("items", slot), cardTitle(slot), function()
            local list, out = mine(), {}
            if not list then return out end
            for i, it in ipairs(plugin:items(list.id)) do
                out[i] = { id = it.id, label = show(it), done = it.done, note = freshNote(it) }
            end
            return out
        end, {
            icon = "cart",
            placeholder = "mleko, 2 chleby i masło",
            empty = " ",
            onToggle = function(id, done) plugin:setDone(id, done) end,
            onDelete = function(id) plugin:removeId(id) end,
            onAdd = function(text) return addFromDashboard(slot, text) end,
            onEdit = listEdit.on and editFromList or nil,
        })
        :button(wid("menu", slot), "Opcje listy", "three-dots-vertical", function()
            if open() then setMenu(nil) else setMenu(slot) end
        end, { color = function() return open() and "warning" or nil end })
        :button(wid("clear_done", slot), "Usuń kupione", "check2-all", function()
            if mine() then plugin:clearDone(mine().id) end
        end, { visible = open, disabled = function() return not hasDone() end })
        :button(wid("clear_all", slot), "Wyczyść wszystko", "trash", function()
            if mine() then plugin:clearAll(mine().id) end
        end, {
            hold = true,
            visible = open,
            disabled = function() return not mine() or #inScope(mine().id) == 0 end,
        })
        :input(wid("edit", slot), "Popraw pozycję", "pencil-square", function(text)
            if not mine() then return false, "tej listy już nie ma" end
            local old, new = splitEdit(text)
            if not old then return false, "wpisz: stara nazwa > nowa nazwa, np. śmietana 18% > śmietana 36%" end
            local r, err = plugin:edit(old, new, mine().id)
            if not r then return false, err end
            return true
        end, { placeholder = "śmietana 18% > śmietana 36%", visible = function() return open() and not listEdit.on end })
        :input(wid("rename", slot), "Zmień nazwę listy", "pencil", function(text)
            if not mine() then return false, "tej listy już nie ma" end
            local r, err = plugin:renameList(mine().id, text)
            if not r then return false, err end
            return true
        end, { placeholder = "Nowa nazwa", visible = open })
        :button(wid("delete_list", slot), "Usuń listę", "x-circle", function()
            if mine() then
                setMenu(nil)
                plugin:deleteList(mine().id)
            end
        end, {
            hold = true,
            visible = open,
            disabled = function() return #lists <= 1 end,
        })
end

-- Labels are fixed text in vclu, so the list's name is written into the card title when the dashboard
-- is built: "Apteka - do kupienia". A new or renamed list builds it again; the app shows the new
-- title after it is reopened (it keeps the layout it has).
cardTitle = function(slot)
    local list = lists[slot]
    if list then return list.name .. " - do kupienia" end
    return "Do kupienia"
end

local function titles()
    local out = {}
    for slot = 1, MAX_LISTS do out[slot] = cardTitle(slot) end
    return table.concat(out, "\n")
end

local builtTitles   -- nil while the plugin's own page is not built

local function buildDashboard()
    if type(plugin.dashboard) ~= "function" then
        plugin:log("warn", "this vclu has no plugin dashboards (1.13 needed)")
        return
    end
    builtTitles = titles()
    local function build()
        local b = plugin:dashboard("lista"):icon("cart"):auth("session"):poll(5)
        for slot = 1, MAX_LISTS do sectionFor(b, slot) end
        b:section("Nowa lista", "plus-circle", { visible = function() return #lists < MAX_LISTS end })
            :input("new_list", "Nowa lista (np. sklep)", "plus", function(text)
                local r, err = plugin:createList(text)
                if not r then return false, err end
                return true
            end, { placeholder = "Biedronka" })
            :build()
    end
    local ok, err = pcall(build)
    if not ok and listEdit.on then
        listEdit.on = false   -- vclu before 1.17: no tap-to-edit, the ⋮ menu has the field
        plugin:log("info", "list onEdit is not available here (needs vclu 1.17), editing is in the ⋮ menu: " .. tostring(err))
        ok, err = pcall(build)
    end
    if not ok then error(err, 0) end
end

syncDashboard = function()
    if builtTitles and builtTitles ~= titles() then buildDashboard() end
end

--------------------------------------------------------------------------------
-- The drawn tiles: a list, the item open in the editor, products to add with one tap.
-- A plugin cannot place its tiles on its own page (vclu 1.16): the wizard's module does.
-- Theme tokens only, so light, dark and theme packs fit. What is open is shared by every screen.
--------------------------------------------------------------------------------

local tile = {}         -- functions of the tiles
local W, PAD, TOP, ROW = 400, 14, 112, 48
local LIST_SIZES, QUICK_SIZES = { 2, 4, 6, 10 }, { 2, 4 }
local EDIT_SECONDS = 180
local COMMON = { "mleko", "chleb", "masło", "jajka", "ser żółty", "woda", "pomidory", "ziemniaki", "banany", "jabłka",
    "makaron", "ryż", "kawa", "herbata", "papier toaletowy", "płyn do naczyń" }

-- The list chosen on the tile, the first until one is
function tile.current()
    for _, l in ipairs(lists) do
        if l.id == ui.list then return l end
    end
    return lists[1]
end

local function openMenu()
    return ui.menuAt ~= nil and os.time() - ui.menuAt <= MENU_SECONDS
end

local function edited()
    if not ui.edit or os.time() - ui.editAt > EDIT_SECONDS then ui.edit = nil return nil end
    for _, it in ipairs(items) do
        if it.id == ui.edit then return it end
    end
    ui.edit = nil
end

local function openEditor(id)
    ui.edit, ui.editAt = id, os.time()
end

local function sizeFor(n, sizes)
    for _, size in ipairs(sizes) do
        if n <= size then return size end
    end
    return sizes[#sizes]
end

local function pickBy(name, when, a, b, tween)
    return Draw.bind(name, { map = { [when] = a, ["else"] = b }, tween = tween })
end

-- A pill sending action with arg, lit while variable name is when
local function chip(s, c)
    local ink, on = c.ink or "$text", nil
    if c.name then
        ink = pickBy(c.name, c.when, "$onAccent", "$text", 150)
        on = pickBy(c.name, c.when, true, false)
    end
    local g = s:group{ x = c.x, y = c.y, press = 0.94, show = c.show,
        tap = { action = c.action, arg = c.arg, label = c.label or c.text, state = on, area = { 0, -3, c.w, c.h + 6 } } }
    g:rect{ w = c.w, h = c.h, r = c.h / 2, fill = c.fill or "$raised" }
    if c.name then g:rect{ w = c.w, h = c.h, r = c.h / 2, fill = pickBy(c.name, c.when, "$accent", "$accent/00", 150) } end
    g:text{ x = c.w / 2, y = c.h / 2, text = c.text, size = c.size or 13, weight = 600, fill = ink, maxW = c.w - 12 }
end

local CHECK = "M-6 0.5 L-2 5 L6.5 -4.5"
local PENCIL = "M-6 6 L-5 2 L3 -6 L6 -3 L-2 5 Z M1 -4 L4 -1"

function tile.draw(s, o)
    local rows = o.rows
    if rows % 1 ~= 0 or rows < 2 or rows > 12 then error("rows is a whole number from 2 to 12", 0) end
    local w, H = W - 2 * PAD, TOP + rows * ROW + (o.pager and 42 or 6)
    s:size(W, H)

    s:text{ x = PAD, y = 25, text = Draw.bind("name"), size = 19, weight = 700, align = "left", maxW = 214 }
    s:text{ x = PAD, y = 49, text = Draw.bind("sum"), size = 13, align = "left", maxW = 300,
        fill = pickBy("clear", true, "$ok", "$text2", 300) }
    chip(s, { x = W - 166, y = 11, w = 96, h = 28, size = 12, action = "menu", arg = pickBy("menu", true, "off", "on"),
        text = "Opcje", label = "Opcje listy", name = "menu", when = true })
    -- how much of the list is bought
    local ring = s:group{ x = W - 38, y = 36 }
    ring:ellipse{ rx = 20, ry = 20, stroke = "$dim", sw = 5 }
    ring:ellipse{ rx = 20, ry = 20, arc = { 0, Draw.bind("part", { range = { 0, 1 }, to = { 0, 360 }, tween = 500 }) },
        stroke = pickBy("clear", true, "$ok", "$accent", 300), sw = 5, cap = "round", show = Draw.bind("any") }
    ring:text{ text = Draw.bind("left", { format = "%d" }), size = 15, weight = 700, show = pickBy("clear", true, false, true) }
    ring:path{ d = CHECK, stroke = "$ok", sw = 3, cap = "round", show = Draw.bind("clear") }

    -- the lists: up to three across, more of them behind an arrow
    for _, set in ipairs({ { "few", (w - 12) / 3 }, { "many", (w - 58) / 3 } }) do
        local g = s:group{ show = Draw.bind(set[1]) }
        for i = 1, 3 do
            chip(g, { x = PAD + (i - 1) * (set[2] + 6), y = 70, w = set[2], h = 32, action = "list", arg = Draw.bind("l" .. i .. "_id"),
                text = Draw.bind("l" .. i .. "_t"), show = Draw.bind("l" .. i .. "_on"), name = "l" .. i .. "_sel", when = true })
        end
    end
    local more = s:group{ x = W - PAD - 40, y = 70, press = 0.94, show = Draw.bind("many"), tap = { action = "tabs",
        arg = Draw.bind("moretabs"), label = "Następne listy", area = { 0, -3, 40, 38 } } }
    more:rect{ w = 40, h = 32, r = 16, fill = "$raised" }
    more:path{ d = "M17 10 L23 16 L17 22", stroke = "$text", sw = 2.2, cap = "round" }

    local none = s:group{ x = W / 2, y = TOP + rows * ROW / 2 - 20, show = Draw.bind("none") }
    none:text{ size = 16, weight = 600, text = "Lista jest pusta" }
    none:text{ y = 24, size = 12, fill = "$text2", text = "Wpisz, co kupić, albo wybierz z najczęstszych" }

    for i = 1, rows do
        local k = "r" .. i .. "_"
        local g = s:group{ x = PAD, y = TOP + (i - 1) * ROW, show = Draw.bind(k .. "on") }
        local h, ink = ROW - 6, pickBy(k .. "done", true, "$text2", "$text", 200)
        g:rect{ w = w, h = h, r = 13, fill = "$surface2", stroke = pickBy(k .. "sel", true, "$accent", "$border", 150), sw = 1 }
        -- the whole row ticks, the pencil opens the editor
        local c = g:group{ x = 26, y = h / 2, press = 0.95, tap = { action = "toggle", arg = Draw.bind(k .. "arg"),
            label = Draw.bind(k .. "label", { format = "Kupione: %s" }), state = pickBy(k .. "done", true, true, false),
            area = { -26, -h / 2, w - 54, h } } }
        c:ellipse{ rx = 12, ry = 12, fill = pickBy(k .. "done", true, "$ok", "$ok/00", 250), sw = 2,
            stroke = pickBy(k .. "done", true, "$ok", "$accent", 250) }
        c:path{ d = CHECK, stroke = "$onAccent", sw = 2.6, cap = "round", show = Draw.bind(k .. "done") }
        g:text{ x = 52, y = h / 2, text = Draw.bind(k .. "label"), size = 15, weight = 600, align = "left", maxW = w - 108,
            fill = ink, show = pickBy(k .. "note", "", true, false) }
        g:group{ show = pickBy(k .. "note", "", false, true) }
            :text{ x = 52, y = 14, text = Draw.bind(k .. "label"), size = 15, weight = 600, align = "left", maxW = w - 108, fill = ink }
            :text{ x = 52, y = 31, text = Draw.bind(k .. "note"), size = 11, align = "left", maxW = w - 108, fill = "$accent" }
        g:group{ x = w - 24, y = h / 2, tap = { action = "edit", arg = Draw.bind(k .. "id"),
            label = Draw.bind(k .. "label", { format = "Zmień: %s" }), area = { -30, -h / 2, 54, h } } }
            :path{ d = PENCIL, stroke = "$text2", sw = 1.6, cap = "round" }
    end

    if not o.pager then return end
    local pager = s:group{ y = H - 38, show = Draw.bind("paged") }
    for _, b in ipairs({ { PAD, "prev", "Poprzednia strona", "M4 -6 L-3 0 L4 6" }, { W - PAD - 90, "next", "Następna strona", "M-4 -6 L3 0 L-4 6" } }) do
        local g = pager:group{ x = b[1], press = 0.94, opacity = pickBy(b[2], "", 0.3, 1), tap = { action = "page", arg = Draw.bind(b[2]),
            label = b[3], area = { 0, -4, 90, 38 } } }
        g:rect{ w = 90, h = 30, r = 15, fill = "$raised" }
        g:group{ x = 45, y = 15 }:path{ d = b[4], stroke = "$text", sw = 2.2, cap = "round" }
    end
    pager:text{ x = W / 2, y = 15, text = Draw.bind("pages"), size = 12.5, fill = "$text2" }
end

function tile.values(o)
    local list = tile.current()
    local all = plugin:items(list.id)
    local left, e = #pendingIn(list.id), edited()
    local pages = math.max(1, math.ceil(#all / o.rows))
    local page = math.min(ui.page or 1, pages)
    local v = {
        name = list.name, left = left, any = left < #all, clear = left == 0 and #all > 0, none = #all == 0,
        part = #all > 0 and (#all - left) / #all or 0, menu = openMenu(),
        sum = #all == 0 and "Nic do kupienia" or left == 0 and "Wszystko kupione" or ("Do kupienia: " .. left .. " z " .. #all),
        few = #lists > 1 and #lists <= 3, many = #lists > 3,
        paged = pages > 1, pages = page .. " z " .. pages,
        prev = page > 1 and tostring(page - 1) or "", next = page < pages and tostring(page + 1) or "",
    }
    local tabs = math.ceil(#lists / 3)
    local tab = math.min(ui.tabs or 1, tabs)
    v.moretabs = tostring(tab % tabs + 1)
    for i = 1, 3 do
        local l, k = lists[(tab - 1) * 3 + i], "l" .. i .. "_"
        local n = l and #pendingIn(l.id) or 0
        v[k .. "on"], v[k .. "id"], v[k .. "sel"] = l ~= nil, l and l.id or "", l == list
        v[k .. "t"] = l and (l.name .. (n > 0 and " · " .. n or "")) or ""
    end
    for i = 1, o.rows do
        local it, k = all[(page - 1) * o.rows + i], "r" .. i .. "_"
        v[k .. "on"] = it ~= nil
        if it then
            v[k .. "id"], v[k .. "label"], v[k .. "done"] = it.id, show(it), it.done
            v[k .. "arg"] = it.id .. (it.done and ":0" or ":1") -- what the tap wants: a second phone's tap does not take it back
            v[k .. "note"], v[k .. "sel"] = freshNote(it) or "", e ~= nil and e.id == it.id
        end
    end
    return v
end

local function whole(v, hi)
    v = tonumber(v)
    if v and v % 1 == 0 and v >= 1 and v <= hi then return v end
end

tile.actions = {
    list = function(_, id)
        for _, l in ipairs(lists) do
            if l.id == id then ui.list, ui.page = id, 1 end
        end
    end,
    tabs = function(_, n) ui.tabs = whole(n, MAX_LISTS) or 1 end,
    page = function(_, n) ui.page = whole(n, MAX_ITEMS) or ui.page end,
    menu = function(_, to) ui.menuAt = to == "on" and os.time() or nil end,
    toggle = function(_, arg)
        local id, done = tostring(arg):match("^(%d+):([01])$")
        if id then plugin:setDone(id, done == "1") end
    end,
    edit = function(_, id)
        for _, it in ipairs(items) do
            if it.id == id then openEditor(id) end
        end
    end,
}

function tile.drawEditor(s)
    s:size(W, 158)
    s:text{ x = PAD, y = 24, text = Draw.bind("label"), size = 18, weight = 700, align = "left", maxW = W - 2 * PAD }
    s:text{ x = PAD, y = 47, text = Draw.bind("where"), size = 13, fill = "$accent", align = "left", maxW = W - 2 * PAD }
    s:text{ x = PAD, y = 82, text = "Ilość", size = 14, weight = 600, align = "left" }
    for _, b in ipairs({ { 232, "less", "Mniej", "M-6 0 H6" }, { 342, "more", "Więcej", "M-6 0 H6 M0 -6 V6" } }) do
        local g = s:group{ x = b[1], y = 64, press = 0.94, opacity = pickBy(b[2], "", 0.3, 1),
            tap = { action = "qty", arg = Draw.bind(b[2]), label = b[3], area = { -4, -4, 52, 44 } } }
        g:rect{ w = 44, h = 36, r = 18, fill = "$raised" }
        g:group{ x = 22, y = 18 }:path{ d = b[4], stroke = "$accent", sw = 2.4, cap = "round" }
    end
    s:text{ x = 309, y = 82, text = Draw.bind("qty", { format = "%d" }), size = 18, weight = 700 }
    chip(s, { x = PAD, y = 116, w = 183, h = 32, action = "remove", arg = Draw.bind("id"), label = "Usuń z listy", text = "Usuń",
        fill = "$danger/22", ink = "$danger" })
    chip(s, { x = PAD + 189, y = 116, w = 183, h = 32, action = "close", arg = Draw.bind("id"), text = "Gotowe",
        fill = "$accent", ink = "$onAccent" })
end

function tile.editorValues()
    local it = edited()
    if not it then return { id = "", label = "", where = "", qty = 1, less = "", more = "" } end
    return { id = it.id, label = it.label, where = listName(it.listId) or "", qty = it.qty,
        less = it.qty > 1 and (it.id .. ":" .. it.qty - 1) or "", more = it.qty < MAX_QTY and (it.id .. ":" .. it.qty + 1) or "" }
end

tile.editorActions = {
    qty = function(_, arg)
        local id, n = tostring(arg):match("^(%d+):(%d+)$")
        n = whole(n, MAX_QTY)
        for _, it in ipairs(items) do
            if n and it.id == id then
                it.qty = n
                openEditor(id)
                changed(it.listId)
                return
            end
        end
    end,
    remove = function(_, id)
        for _, it in ipairs(items) do
            if it.id == id then
                ui.edit = nil
                plugin:removeId(id)
                return "Usunięto: " .. it.label
            end
        end
    end,
    close = function(_, id)
        if ui.edit == id then ui.edit = nil end
    end,
}

-- Products to add with one tap: what this list was given most, the common ones fill up the first list
function tile.often()
    local list = tile.current()
    local out, seen = {}, {}
    local mine = {}
    for i, u in ipairs(often) do
        if u.listId == list.id then mine[#mine + 1] = { u = u, i = i } end
    end
    table.sort(mine, function(a, b)
        if a.u.n ~= b.u.n then return a.u.n > b.u.n end
        return a.i < b.i
    end)
    local function offer(label)
        local k = key(label)
        local on = byKey(k, list.id)
        if not seen[k] and not (on and not on.done) and #out < QUICK_SIZES[#QUICK_SIZES] * 2 then out[#out + 1] = label end
        seen[k] = true
    end
    for _, m in ipairs(mine) do
        if m.u.hidden then seen[key(m.u.label)] = true else offer(m.u.label) end
    end
    if list == lists[1] then
        for _, label in ipairs(COMMON) do offer(label) end
    end
    return out
end

local function tidying()
    return ui.tidyAt ~= nil and os.time() - ui.tidyAt <= EDIT_SECONDS
end

function tile.drawQuick(s, o)
    if o.rows % 1 ~= 0 or o.rows < 1 or o.rows > 4 then error("rows is a whole number from 1 to 4", 0) end
    s:size(W, 52 + o.rows * 50)
    s:text{ x = PAD, y = 28, text = pickBy("tidy", true, "Dotknij, żeby usunąć z podpowiedzi", "Dotknij, żeby dodać"), size = 13,
        fill = pickBy("tidy", true, "$danger", "$text2"), align = "left" }
    chip(s, { x = W - PAD - 84, y = 12, w = 84, h = 30, action = "tidy", arg = pickBy("tidy", true, "off", "on"),
        text = pickBy("tidy", true, "Koniec", "Zmień"), label = "Zmień podpowiedzi", name = "tidy", when = true, size = 12 })
    local cw = (W - 2 * PAD - 8) / 2
    for i = 1, o.rows * 2 do
        local k = "q" .. i .. "_"
        local g = s:group{ x = PAD + ((i - 1) % 2) * (cw + 8), y = 52 + math.floor((i - 1) / 2) * 50, press = 0.96,
            show = Draw.bind(k .. "on"), tap = { action = "quick", arg = Draw.bind(k .. "arg"), label = Draw.bind(k .. "say"),
                area = { 0, 0, cw, 44 } } }
        g:rect{ w = cw, h = 44, r = 13, fill = "$surface2", stroke = pickBy("tidy", true, "$danger/88", "$border"), sw = 1 }
        g:text{ x = 14, y = 22, text = Draw.bind(k .. "label"), size = 14, weight = 600, align = "left", maxW = cw - 44 }
        g:group{ x = cw - 19, y = 22, show = pickBy("tidy", true, false, true) }
            :path{ d = "M-6 0 H6 M0 -6 V6", stroke = "$accent", sw = 2.4, cap = "round" }
        g:group{ x = cw - 19, y = 22, show = Draw.bind("tidy") }
            :path{ d = "M-5 -5 L5 5 M5 -5 L-5 5", stroke = "$danger", sw = 2.4, cap = "round" }
    end
end

function tile.quickValues(o)
    local list, tidy = tile.current(), tidying()
    local v, all = { tidy = tidy }, tile.often()
    for i = 1, o.rows * 2 do
        local k, label = "q" .. i .. "_", all[i]
        v[k .. "on"] = label ~= nil
        if label then
            v[k .. "label"] = label
            v[k .. "arg"] = (tidy and "del:" or "add:") .. list.id .. ":" .. label -- what the screen showed
            v[k .. "say"] = (tidy and "Usuń z podpowiedzi: " or "Dodaj: ") .. label
        end
    end
    return v
end

tile.quickActions = {
    tidy = function(_, to) ui.tidyAt = to == "on" and os.time() or nil end,
    quick = function(_, arg)
        local mode, listId, label = tostring(arg):match("^(%a+):(%d+):(.+)$")
        if not mode or not listName(listId) then return end
        if mode == "del" then
            ui.tidyAt = os.time()
            countUse(listId, label, true)
            plugin:kvSet("often", often)
            return "Usunięto z podpowiedzi: " .. label
        end
        local r, err = addItems(label, listId, "dashboard")
        return r and r.text or err
    end,
}

if type(plugin.widget) == "function" then
    plugin:widget("lista", {
        options = { rows = { type = "number", default = 6 }, pager = { type = "bool", default = true } },
        draw = tile.draw, values = tile.values, actions = tile.actions,
        strings = { en = {
            ["Opcje"] = "Options", ["Opcje listy"] = "List options", ["Następne listy"] = "More lists",
            ["Lista jest pusta"] = "The list is empty", ["Wpisz, co kupić, albo wybierz z najczęstszych"] = "Type what to buy or pick one below",
            ["Kupione: %s"] = "Bought: %s", ["Zmień: %s"] = "Edit: %s",
            ["Poprzednia strona"] = "Previous page", ["Następna strona"] = "Next page",
        } },
    })
    plugin:widget("edytor", { draw = tile.drawEditor, values = tile.editorValues, actions = tile.editorActions,
        strings = { en = { ["Ilość"] = "Quantity", ["Mniej"] = "Less", ["Więcej"] = "More", ["Usuń"] = "Delete",
            ["Usuń z listy"] = "Take off the list", ["Gotowe"] = "Done" } } })
    plugin:widget("czeste", {
        options = { rows = { type = "number", default = 4 } },
        draw = tile.drawQuick, values = tile.quickValues, actions = tile.quickActions,
        strings = { en = { ["Dotknij, żeby dodać"] = "Tap to add", ["Dotknij, żeby usunąć z podpowiedzi"] = "Tap to take off",
            ["Zmień"] = "Change", ["Koniec"] = "Finish", ["Zmień podpowiedzi"] = "Change the suggestions" } },
    })
end

--------------------------------------------------------------------------------
-- For the module's page: when each tile shows and what its plain fields and buttons do
--------------------------------------------------------------------------------

--- Rows of the list's tile that fits the chosen list: 2, 4, 6 or 10
function plugin:listRows() return sizeFor(#inScope(tile.current().id), LIST_SIZES) end

--- Rows of the suggestions' tile: 2 or 4, 0 when there is nothing to suggest
function plugin:quickRows()
    local n = #tile.often()
    return n == 0 and 0 or sizeFor(math.ceil(n / 2), QUICK_SIZES)
end

--- Whether an item is open in the editor
function plugin:editing() return edited() ~= nil end

--- Whether the options of the list are open
function plugin:menuOpen() return openMenu() end

--- The list chosen on the tile: { id, name, count (to buy), total, last }; last: it is the only one
function plugin:current()
    local l = tile.current()
    return { id = l.id, name = l.name, count = #pendingIn(l.id), total = #inScope(l.id), last = #lists <= 1 }
end

-- What a field gets: true or a text, or false and why not
local function fieldAnswer(r, err)
    if not r then return false, err end
    return r.text or true
end

--- The field over the list: adds to the chosen list
function plugin:submit(text)
    local list = tile.current()
    local r, err = addItems(text, list.id, "dashboard")
    if r and #r.added + #r.increased + #r.restored > 0 then ui.page = 1 end
    return fieldAnswer(r, err)
end

--- The field under the editor: a new name, "x3" at the end sets the quantity
function plugin:renameItem(text)
    local it = edited()
    if not it then return false, "Najpierw dotknij ołówka przy produkcie" end
    local r, err = editItem(it, text)
    if r then openEditor(it.id) end
    return fieldAnswer(r, err)
end

--- A new list from the page, chosen at once
function plugin:submitList(name)
    local r, err = plugin:createList(name)
    if r then ui.list, ui.page, ui.menuAt, ui.tabs = r.id, 1, nil, math.ceil(#lists / 3) end
    return fieldAnswer(r, err)
end

--- Empties or deletes the chosen list, or takes the bought off it
function plugin:clearCurrent() return plugin:clearAll(tile.current().id) end
function plugin:clearBought() return plugin:clearDone(tile.current().id) end
function plugin:renameCurrent(name) return fieldAnswer(plugin:renameList(tile.current().id, name)) end
function plugin:deleteCurrent()
    local r = plugin:deleteList(tile.current().id)
    if r then ui.list, ui.page, ui.menuAt, ui.tabs = nil, 1, nil, 1 end
    return r
end

--- Said by the wizard's module on every load: whether the plugin's own page is wanted beside the tiles
function plugin:ownPage(wanted)
    ui.told = true
    if (plugin:kvGet("ownPage", true) ~= false) ~= wanted then plugin:kvSet("ownPage", wanted) end
end

--------------------------------------------------------------------------------
-- Wizard: the module it writes to modules/plugins/vonxavier__zakupy.lua
--------------------------------------------------------------------------------

local function q(s) return string.format("%q", tostring(s or "")) end

-- The dashboard access the wizard's Dashboards step chose (config._dashboards.lista), written again
-- so the module keeps it. A new chain replaces the last one, so writing it twice does no harm.
-- A PIN is not written into the file: with auth "pin" the chain is left to the wizard.
local function dashboardCode(d)
    if type(d) ~= "table" or d.auth == "pin" then return nil end
    local out = { '    zakupy:dashboard("lista")' }
    if d.name and d.name ~= "" then out[#out + 1] = "        :name(" .. q(d.name) .. ")" end
    if d.auth and d.auth ~= "" then out[#out + 1] = "        :auth(" .. q(d.auth) .. ")" end
    if d.remote then out[#out + 1] = "        :remote({ pin = " .. tostring(d.remotePin == true) .. " })" end
    if type(d.roles) == "table" and #d.roles > 0 then
        local r = {}
        for i, v in ipairs(d.roles) do r[i] = q(v) end
        out[#out + 1] = "        :roles(" .. table.concat(r, ", ") .. ")"
    end
    return table.concat(out, "\n")
end

local PAGE = [==[
    -- Strona z kafelkami: /d/zakupy
    local edycja = function() return zakupy:editing() end
    local opcje = function() return zakupy:menuOpen() end
    Dashboard.new("zakupy"):name("Zakupy"):icon("cart"):auth("session"):poll(2)@@REMOTE@@
      -- produkt otwarty ołówkiem i opcje listy pokazują się na samej górze
      :section("Zmień produkt", "pencil", { visible = edycja })
        :widget("zakupy.edytor", "edytor", "Ilość", {}, { icon = "pencil", visible = edycja })
        :input("nazwa", "Nowa nazwa", "pencil", function(text) return zakupy:renameItem(text) end,
            { placeholder = "śmietana 36%", visible = edycja })
      :section("Opcje listy", "three-dots-vertical", { visible = opcje })
        :input("zmien_liste", "Zmień nazwę listy", "pencil", function(text) return zakupy:renameCurrent(text) end,
            { placeholder = "Biedronka", visible = opcje })
        :input("nowa_lista", "Nowa lista", "plus-circle", function(text) return zakupy:submitList(text) end,
            { placeholder = "Apteka", visible = opcje })
        :button("wyczysc", "Wyczyść listę", "trash", function() zakupy:clearCurrent() end,
            { hold = true, visible = opcje, disabled = function() return zakupy:current().total == 0 end })
        :button("usun_liste", "Usuń listę", "x-circle", function() zakupy:deleteCurrent() end,
            { hold = true, visible = opcje, disabled = function() return zakupy:current().last end })
      :section("Do kupienia", "cart")
        :input("nowe", "Co kupić?", "plus-lg", function(text) return zakupy:submit(text) end,
            { placeholder = "mleko, 2 chleby i masło" })
@@LISTS@@
        :button("usun_kupione", "Usuń kupione", "check2-all", function() zakupy:clearBought() end,
            { visible = function() local l = zakupy:current() return l.total > l.count end })
      :section("Szybkie dodawanie", "lightning", { visible = function() return zakupy:quickRows() > 0 end })
@@QUICK@@
    :build()
]==]

-- The same tile in a few heights (a tile's height is fixed): the one that fits shows
local function sized(wtype, id, label, icon, method, sizes, pager)
    local out = {}
    for _, n in ipairs(sizes) do
        out[#out + 1] = '        :widget("zakupy.' .. wtype .. '", "' .. id .. n .. '", ' .. q(label) .. ", { rows = " .. n
            .. (pager and n < sizes[#sizes] and ", pager = false" or "") .. ' },\n            { icon = "' .. icon
            .. '", visible = function() return zakupy:' .. method .. "() == " .. n .. " end })"
    end
    return table.concat(out, "\n")
end

-- The drawn page: behind login, in the app unless the "app" setting is off. The wizard's Dashboards step
-- is about the plugin's own page, and vclu does not hand its choice to this function.
local function pageCode(app)
    local fill = {
        REMOTE = app and ":remote({ pin = false })" or "",
        LISTS = sized("lista", "lista", "Lista", "list-check", "listRows", LIST_SIZES, true),
        QUICK = sized("czeste", "czeste", "Najczęstsze", "lightning", "quickRows", QUICK_SIZES),
    }
    return (PAGE:gsub("@@(%u+)@@", fill))
end

local NOTIFY = [==[
    -- Powiadomienia w aplikacji vclu (przez chmurę), gdy ktoś dopisze coś do listy.
    -- Wtyczka nie może wysłać push sama: Cloud.notify jest tylko w modułach.
    if not Cloud then
        Logger:getShared():warn("[Zakupy] brak Cloud (vclu niesparowane z chmurą?), powiadomienia wyłączone")
    else
        zakupy:onAdded(function(ev)
            Cloud.notify{
                title = "Zakupy: " .. ev.list.name,
                body = ev.text,                  -- np. „Dodano („Biedronka”): mleko, chleb.”
                tag = "zakupy-" .. ev.list.id,   -- nowsze powiadomienie z tej listy zastępuje starsze
                open = "@@OPEN@@",           -- dotknięcie otwiera dashboard z listą@@TO@@
            }
        end, { delay = @@DELAY@@ })                -- dopisania z tego czasu = jedno powiadomienie
        Logger:getShared():info("[Zakupy] powiadomienia włączone (zbieranie @@DELAY@@ s)")
    end
]==]

local NOTIFY_DONE = [==[
        -- ...i gdy ktoś zaznaczy wszystkie pozycje listy jako kupione.
        zakupy:onCompleted(function(ev)
            Cloud.notify{
                title = "Zakupy: " .. ev.list.name,
                body = ev.text,                      -- np. „Wszystko kupione („Biedronka”): 5 pozycji.”
                tag = "zakupy-done-" .. ev.list.id,
                open = "@@OPEN@@",@@TO@@
            }
        end)
]==]

plugin:moduleCode(function(cfg)
    cfg = cfg or {}
    local out = {
        "local zakupy = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not zakupy then",
        '    Logger:getShared():warn("[Zakupy] plugin nie jest wczytany (Plugins -> Installed, ma byc enabled)")',
        "else",
    }
    local access = type(cfg._dashboards) == "table" and cfg._dashboards.lista or nil
    local tiles = cfg.tiles ~= false and type(plugin.widget) == "function"
    local own = not tiles or cfg.page == true
    out[#out + 1] = "    zakupy:ownPage(" .. tostring(own) .. ")   -- czy powstaje też prosta strona wtyczki"
    out[#out + 1] = ""
    if tiles then out[#out + 1] = pageCode(cfg.app ~= false) end
    local dash = own and dashboardCode(access)
    if dash then
        out[#out + 1] = "    -- Dostęp do dashboardu (krok Dashboardy w kreatorze)"
        out[#out + 1] = dash
        out[#out + 1] = ""
    end
    if cfg.notify ~= false then
        local delay = math.floor(tonumber(cfg.delay) or 20)
        if delay < 0 then delay = 0 elseif delay > 600 then delay = 600 end
        local to = (cfg.to == "admins") and '\n                to = "admins",' or ""
        local block = NOTIFY:gsub("@@DELAY@@", tostring(delay)):gsub("@@TO@@", function() return to end)
        if cfg.notifyDone ~= false then
            local extra = NOTIFY_DONE:gsub("@@TO@@", function() return to end)
            -- before the closing "end" of the `else` branch (Cloud is there)
            block = block:gsub("\n    end\n$", function() return "\n" .. extra .. "    end\n" end)
        end
        out[#out + 1] = block
    else
        out[#out + 1] = "    -- Powiadomienia wyłączone w kreatorze."
    end
    out[#out + 1] = "end"
    return (table.concat(out, "\n"):gsub("@@OPEN@@", tiles and "zakupy" or "zakupy_lista"))
end)

plugin:onInit(function(cfg)
    cfg = type(cfg) == "table" and cfg or {}
    restore()
    checkComplete(nil, false)   -- what is complete now does not count as news
    -- Without the plugin's own page once the wizard's module has the drawn one instead
    local without = plugin:kvGet("ownPage", true) == false
    if cfg.page ~= nil then without = cfg.page == false and cfg.tiles ~= false and type(plugin.widget) == "function" end
    if not without then buildDashboard() end
    plugin:log("info", #lists .. " lists, " .. #pendingIn(nil) .. " to buy, " .. #items .. " in all")
    -- Modules load after plugins: give them time, then say once if no module sends notifications
    after(60 * 1000, function()
        if without and not ui.told then -- the module is gone: the lists still need a page
            plugin:kvSet("ownPage", true)
            buildDashboard()
        end
        if #addListeners == 0 then
            plugin:log("info", "no module listens to onAdded, so no phone notifications: turn them on "
                .. "in the plugin wizard (Plugins -> Lista zakupów -> Configure) and reload Lua (README, Powiadomienia)")
        end
    end)
end)

plugin:onCleanup(function()
    setMenu(nil)
    clear(listeners)
    clear(doneListeners)
    for _, rec in ipairs(addListeners) do rec.active = false end
    clear(addListeners)
end)

return plugin
