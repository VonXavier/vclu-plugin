--- Tests for the zakupy plugin.
--
-- Run from the repository root:
--   lua plugins/zakupy/test.lua

local here = arg[0]:match("^(.*)[/\\][^/\\]+$") or "."
local harness = dofile(here .. "/../../test/harness.lua")
local check = harness.check

-- as plugin.json declares it
local ITEM = { type = "string", required = true }
local LIST = { type = "string", required = false }
local NAME = { type = "string", required = true }
local env = harness.install({ dashboards = { lista = "Zakupy" }, actions = {
    add = { params = { item = ITEM, list = LIST } }, edit = { params = { item = ITEM, to = NAME, list = LIST } }, remove = { params = { item = ITEM, list = LIST } },
    done = { params = { item = ITEM, list = LIST } }, list = { params = { list = LIST } },
    clear_done = { params = { list = LIST } }, clear_all = { params = { list = LIST }, confirm = true },
    lists = {}, create_list = { params = { name = NAME } },
    rename_list = { params = { list = NAME, name = NAME } }, delete_list = { params = { list = NAME }, confirm = true },
} })
-- The harness builder keeps no section options (visible): record them here, by section name
local sectionOpts = {}
do
    local build = Plugin.dashboard
    function Plugin.dashboard(self, id)
        local b = build(self, id)
        local section = b.section
        function b.section(me, name, icon, o)
            sectionOpts[name] = o
            return section(me, name, icon)
        end
        return b
    end
end
local plugin = dofile(here .. "/init.lua")
plugin._init({})

local function labels()
    local out = {}
    for _, it in ipairs(plugin:items()) do
        out[#out + 1] = it.label .. (it.qty > 1 and ("x" .. it.qty) or "") .. (it.done and "+" or "")
    end
    return table.concat(out, "|")
end

check("no setmetatable", io.open(here .. "/init.lua"):read("a"):find("setmetatable%s*%(") == nil)
check("starts empty", #plugin:items() == 0 and plugin:pending().text == "Lista zakupów jest pusta.")

--------------------------------------------------------------------------------
-- Adding: labels, several at once, quantities, merging
--------------------------------------------------------------------------------

local r = plugin:add("  mleko,  chleb   razowy i masło oraz jajka; ser ")
check("several items in one text", labels() == "mleko|chleb razowy|masło|jajka|ser")
check("the result says what was added", #r.added == 5 and r.text == "Dodano: mleko, chleb razowy, masło, jajka, ser.")
check("ids are distinct strings", plugin:items()[1].id ~= plugin:items()[2].id and type(plugin:items()[1].id) == "string")

r = plugin:add("Mleko")
check("the same item without a quantity is not added again", #plugin:items() == 5 and r.already[1] == "mleko"
    and r.text == "Już na liście: mleko.")
r = plugin:add("MASLO")
check("case and Polish diacritics do not matter", #plugin:items() == 5 and r.already[1] == "masło")
r = plugin:add("3 jajka")
check("with a quantity it grows", labels():find("jajkax4") ~= nil and r.increased[1] == "jajka ×4")

plugin:clearAll()
plugin:add("2 mleka, chleb x3, 2x kefir, woda ×6, 2 kg ziemniaków, 100 serwetek, mleko 3,2%, cukier 2")
check("quantities", labels() == "mlekax2|chlebx3|kefirx2|wodax6|2 kg ziemniaków|100 serwetek|mleko 3,2%|cukier 2")

plugin:clearAll()
plugin:add(string.rep("ż", 150))
check("a label is cut to 100 characters, not mid-letter", plugin:items()[1].label == string.rep("ż", 100))
check("empty text is an error", plugin:add(" , i ") == nil and select(2, plugin:add("")) == "podaj nazwę produktu")
check("not text is an error", plugin:add(nil) == nil)

plugin:clearAll()
local many = {}
for i = 1, 200 do many[i] = "p" .. i end
plugin:add(table.concat(many, ","))
r = plugin:add("p1, nowy")
check("a full list adds nothing more and says so", #plugin:items() == 200 and r.text == "Już na liście: p1. Lista pełna, nie dodano: nowy.")
local _, fullErr = plugin:add("nowy")
check("only new items on a full list is an error", fullErr == "lista jest pełna (200 pozycji)")

--------------------------------------------------------------------------------
-- Remove, done, matching
--------------------------------------------------------------------------------

plugin:clearAll()
plugin:add("mleko, masło, makaron, chleb")
r = plugin:done("Mleko")
check("done marks bought", labels() == "masło|makaron|chleb|mleko+" and r.text == "Kupione: mleko.")
check("bought items are not to buy", plugin:pending().count == 3
    and plugin:pending().text == "Do kupienia (3): masło, makaron, chleb.")
r = plugin:add("mleko")
check("adding a bought item puts it back", labels() == "mleko|masło|makaron|chleb" and r.restored[1] == "mleko")

local ok, err = plugin:remove("ma")
check("an ambiguous prefix is an error", ok == nil and err:find("pasuje do kilku") and #plugin:items() == 4)
r = plugin:remove("chl")
check("a unique prefix matches", r and r.removed[1] == "chleb" and labels() == "mleko|masło|makaron")
r = plugin:done("maslo i makar")
check("several at once, without diacritics", r and labels() == "mleko|masło+|makaron+")
ok, err = plugin:done("mleko i kawa")
check("a name not on the list changes nothing", ok == nil and err == "nie ma „kawa” na liście" and labels() == "mleko|masło+|makaron+")
r = plugin:done("2x mleko")
check("a quantity is ignored when finding", r and labels() == "mleko+|masło+|makaron+")

--------------------------------------------------------------------------------
-- Clear, onChange, persistence
--------------------------------------------------------------------------------

plugin:clearAll()
plugin:add("mleko, chleb, masło")
plugin:done("chleb")
local seen = {}
local off = plugin:onChange(function(items) seen[#seen + 1] = #items end)
check("clearDone removes only bought", plugin:clearDone() == 1 and labels() == "mleko|masło")
check("onChange gets the list", seen[1] == 2)
check("clearDone with nothing bought is quiet", plugin:clearDone() == 0 and #seen == 1)
plugin:add("mleko")
check("nothing changed, no callback", #seen == 1)
off()
plugin:add("kawa")
check("unsubscribed is quiet", #seen == 1)

local mine = plugin:items()
mine[1].label = "zmienione"
check("items() is a copy", plugin:items()[1].label == "mleko")

plugin:done("kawa")
local before = labels()
plugin._cleanup()
env.actions, env.dashboards = {}, {}   -- the runtime drops them with the plugin
plugin = dofile(here .. "/init.lua")
plugin._init({})
check("the list survives a restart", labels() == before)
plugin:add("cukier")
local ids = {}
for _, it in ipairs(plugin:items()) do
    check("no id used twice (" .. it.label .. ")", not ids[it.id])
    ids[it.id] = true
end

--------------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------------

env.actions = {}
env.dashboards = {}
plugin._cleanup()
plugin = dofile(here .. "/init.lua")
plugin._init({})
plugin:clearAll()

local names = {}
for n in pairs(env.actions) do names[#names + 1] = n end
table.sort(names)
check("ten actions", table.concat(names, ",") == "add,clear_all,clear_done,create_list,delete_list,done,edit,list,lists,remove,rename_list")

r = env.callAction("add", { item = "mleko i chleb" })
check("add through the action", r and #r.added == 2)
r, err = env.callAction("add", {})
check("add without item is refused", r == nil and err ~= nil)
r, err = env.actions.add.fn({})
check("and by the plugin itself", r == nil and err == "brak parametru item (nazwa produktu)")
r, err = env.actions.add.fn({ item = 5 })
check("a number is not an item", r == nil and err ~= nil)
r, err = env.actions.add.fn({ item = "   " })
check("blank item", r == nil and err ~= nil)

plugin:clearAll()
env.callAction("add", { item = "mleko, chleb i masło" })
r = env.callAction("done", { item = "chleb" })
check("done", r and r.done[1] == "chleb")
r = env.callAction("list")
check("list gives what is left and a sentence", r.count == 2 and r.items[1].label == "mleko"
    and r.text == "Do kupienia (2): mleko, masło.")
r = env.callAction("remove", { item = "MAS" })
check("remove by prefix", r and r.removed[1] == "masło")
r, err = env.callAction("remove", { item = "kawa" })
check("remove of a missing item", r == nil and err:find("kawa"))
r = env.callAction("clear_done")
check("clear_done", r.removed == 1 and labels() == "mleko")
r, err = env.callAction("clear_all", {})
check("clear_all without confirmation is refused", r == nil and err and labels() == "mleko")
r = env.callAction("clear_all", {}, true)
check("clear_all once confirmed", r and r.removed == 1 and #plugin:items() == 0)

--------------------------------------------------------------------------------
-- Dashboard
--------------------------------------------------------------------------------

local d = env.dashboards.zakupy_lista
check("dashboard zakupy_lista built behind login, the manifest's name", d and d.built and d.name == "Zakupy" and d.auth == "session")
check("no app nor PIN from the plugin: the user grants them", d.remote == nil and d.pin == nil)
local list = d.widgets.items
check("one list, adding is its own field", list and list.type == "list" and d.widgets.add == nil)

check("the list's field adds", env.submit("zakupy_lista", "items", "  mleko, 2 jajka ") == true and labels() == "mleko|jajkax2")
ok, err = env.submit("zakupy_lista", "items", "mleko")
check("already on the list is said", ok == false and err == "Już na liście: mleko")
plugin:add("śmietana 18%")
local smId
for _, it in ipairs(plugin:items()) do if it.label == "śmietana 18%" then smId = it.id end end
check("list has onEdit (vclu 1.17)", type(list.opts.onEdit) == "function")
check("a tap on the text edits it", list.opts.onEdit(smId, "śmietana 36%") == true and labels():find("śmietana 36%", 1, true) ~= nil)
check("onEdit refuses an empty name", select(1, list.opts.onEdit(smId, "  ")) == false)
check("onEdit refuses a gone item", select(1, list.opts.onEdit("9999", "x")) == false)
check("the menu field is only for an older vclu", d.widgets.edit.opts.visible() == false)
plugin:remove("śmietana", nil)
check("list onAdd adds", list.opts.onAdd("chleb") == true and labels() == "mleko|jajkax2|chleb")

local rows = list.getItems()
check("list rows", #rows == 3 and rows[2].label == "jajka ×2" and rows[2].done == false and type(rows[1].id) == "string")
list.opts.onToggle(rows[1].id, true)
check("toggle marks bought", labels() == "jajkax2|chleb|mleko+" and list.getItems()[3].done == true)
list.opts.onToggle(rows[1].id, false)
check("and back", labels() == "mleko|jajkax2|chleb")
list.opts.onDelete(rows[3].id)
check("delete", labels() == "mleko|jajkax2")

check("no separate counter: the list shows it", d.widgets.left == nil)
local clearDone, clearAll = d.widgets.clear_done, d.widgets.clear_all
local menu = d.widgets.menu
check("the ⋮ button is there, the rest is not shown", menu and menu.opts.color() == nil and clearDone.opts.visible() == false
    and clearAll.opts.visible() == false and d.widgets.rename.opts.visible() == false and d.widgets.delete_list.opts.visible() == false)
menu.onTap()
check("the ⋮ button opens the options and is highlighted", menu.opts.color() == "warning" and clearDone.opts.visible()
    and clearAll.opts.visible() and d.widgets.rename.opts.visible() and d.widgets.delete_list.opts.visible())
check("nothing bought: Usuń kupione is disabled", clearDone.opts.disabled() == true)
plugin:done("mleko")
check("something bought: Usuń kupione is enabled", clearDone.opts.disabled() == false)
clearDone.onTap()
check("Usuń kupione", labels() == "jajkax2" and clearDone.opts.disabled() == true)
check("Wyczyść wszystko is held", clearAll.opts.hold == true and d.widgets.delete_list.opts.hold == true)
clearAll.onTap()
check("Wyczyść wszystko", #plugin:items() == 0 and clearAll.opts.disabled() == true)
menu.onTap()
check("tapping ⋮ again closes it", clearAll.opts.visible() == false and menu.opts.color() == nil)
local timersBefore = env.pendingTimers()   -- the 60 s start-up checks of earlier reloads may still wait
menu.onTap()
check("it closes itself after 5 minutes", clearAll.opts.visible() and env.pendingTimers() == timersBefore + 1)
local timerMs
for _, t in pairs(env.timers) do timerMs = t.ms end
check("the delay is 5 minutes", timerMs == 300000)
env.runTimers()
check("closed after the timer", clearAll.opts.visible() == false)
menu.onTap()
menu.onTap()
check("closing by hand drops the timer", env.pendingTimers() == 0)

--------------------------------------------------------------------------------
-- Several lists
--------------------------------------------------------------------------------

env.actions, env.dashboards = {}, {}
plugin._cleanup()
plugin = dofile(here .. "/init.lua")
plugin._init({})
plugin:clearAll()
plugin:add("mleko, chleb")
check("one list by default, named Zakupy", #plugin:lists() == 1 and plugin:lists()[1].name == "Zakupy")

r = plugin:createList("  Biedronka ")
check("a list is created", r and r.name == "Biedronka" and r.text == "Utworzono listę „Biedronka”." and #plugin:lists() == 2)
check("a duplicate name (case, diacritics) is refused", plugin:createList("BIEDRONKA") == nil and plugin:createList("zakupy") == nil)
check("an empty name is refused", plugin:createList("  ") == nil)
check("a name is cut to 40 characters", #plugin:createList(string.rep("a", 60)).name == 40)
for i = 1, 7 do plugin:createList("sklep" .. i) end
local _, maxErr = plugin:createList("jedenasta")
check("at most 10 lists", #plugin:lists() == 10 and maxErr ~= nil)
for _, l in ipairs(plugin:lists()) do
    if l.name ~= "Zakupy" and l.name ~= "Biedronka" then plugin:deleteList(l.id) end
end
check("back to two lists", #plugin:lists() == 2)

r = plugin:add("kawa, mleko x2", "biedr")
check("add to a list by the start of its name", r.list.name == "Biedronka" and r.text == "Dodano („Biedronka”): kawa, mleko ×2.")
check("lists are separate", plugin:pending("Zakupy").count == 2 and plugin:pending("Biedronka").count == 2)
r = plugin:add("ser")
check("no list is the first one", r.list.name == "Zakupy" and plugin:pending("Zakupy").count == 3)
r, err = plugin:add("ser", "Lidl")
check("an unknown list is an error", r == nil and err == "nie ma listy „Lidl”")
check("the same product can be on two lists", plugin:add("mleko", "Biedronka").already[1] == "mleko ×2" and #plugin:items("Zakupy") == 3)

local all = plugin:pending()
check("pending of every list, grouped", all.count == 5 and all.text == "Do kupienia (5): Zakupy: mleko, chleb, ser; Biedronka: kawa, mleko ×2.")
check("pending of one list", plugin:pending("Biedronka").text == "Do kupienia („Biedronka”, 2): kawa, mleko ×2.")
check("an empty list says so", plugin:createList("Lidl") and plugin:pending("Lidl").text == "Lista „Lidl” jest pusta.")
check("items() of every list carry their list", #plugin:items() == 5 and plugin:items()[1].list == "Zakupy" and plugin:items()[4].list == "Biedronka")

r, err = plugin:done("mleko")
check("a product on two lists must be told apart", r == nil and err:find("Podaj listę") and err:find("„Biedronka”"))
r = plugin:done("mleko", "Biedronka")
check("done on a named list", r and r.text == "Kupione: mleko („Biedronka”)." and plugin:pending("Zakupy").count == 3)
r = plugin:done("kawa")
check("a product on one list needs no list", r and r.text == "Kupione: kawa („Biedronka”).")
r, err = plugin:remove("kawa", "Zakupy")
check("the name is looked for on that list only", r == nil and err == "nie ma „kawa” na liście „Zakupy”")
check("clearDone of a list", plugin:clearDone("Biedronka") == 2 and #plugin:items("Biedronka") == 0)
r, err = plugin:clearAll()
check("clearAll must name the list when there are several", r == nil and err:find("podaj"))
check("clearAll of a list", plugin:clearAll("Zakupy") == 3 and #plugin:items() == 0)

r = plugin:renameList("Biedronka", "Żabka")
check("rename", r and r.text == "Lista „Biedronka” nazywa się teraz „Żabka”." and plugin:lists()[2].name == "Żabka")
check("rename to a taken name is refused", plugin:renameList("Żabka", "zakupy") == nil)
check("rename to its own name in other case is fine", plugin:renameList("Żabka", "ŻABKA") ~= nil)
plugin:add("chleb", "Żabka")
r = plugin:deleteList("żab")
check("delete takes the items too", r and r.items == 1 and #plugin:items() == 0 and #plugin:lists() == 2)
plugin:deleteList("Lidl")
check("the last list cannot be deleted", plugin:deleteList("Zakupy") == nil and #plugin:lists() == 1)

-- persistence of lists and ids, and the move from 1.0.0 (items with no list, no "lists")
plugin:createList("Lidl")
plugin:add("ser", "Lidl")
plugin._cleanup()
env.actions, env.dashboards = {}, {}
plugin = dofile(here .. "/init.lua")
plugin._init({})
check("lists and their items survive a restart", #plugin:lists() == 2 and plugin:pending("Lidl").count == 1)
plugin:createList("Nowa")
check("a list id is not used twice", plugin:lists()[1].id ~= plugin:lists()[3].id and plugin:lists()[2].id ~= plugin:lists()[3].id)

plugin._cleanup()
env.actions, env.dashboards = {}, {}
env.kv.lists, env.kv.nextListId = nil, nil
env.kv.items = { { id = "1", label = "mleko", done = false, qty = 1, addedAt = 1 }, { id = "2", label = "chleb", done = true, qty = 2, addedAt = 2 } }
env.kv.nextId = 3
plugin = dofile(here .. "/init.lua")
plugin._init({})
check("1.0.0 data moves to one list named Zakupy", #plugin:lists() == 1 and plugin:lists()[1].name == "Zakupy" and #plugin:items() == 2
    and plugin:items()[2].list == "Zakupy" and plugin:pending().text == "Do kupienia (1): mleko.")
check("and widget ids of the first list stay", env.dashboards.zakupy_lista.widgets.items ~= nil)

--------------------------------------------------------------------------------
-- Notifications: onAdded
--------------------------------------------------------------------------------

plugin:clearAll()
plugin:createList("Lidl")
local evs = {}
local offAdded = plugin:onAdded(function(ev) evs[#evs + 1] = ev end)
plugin:add("mleko, 2 chleby")
check("onAdded gets what is new", #evs == 1 and evs[1].added[2] == "chleby ×2" and evs[1].list.name == "Zakupy"
    and evs[1].text == "Dodano („Zakupy”): mleko, chleby ×2." and evs[1].source == "module")
plugin:add("mleko")
check("an item already there is no news", #evs == 1)
plugin:add("mleko x2", "Zakupy")
check("a bigger quantity is news", #evs == 2 and evs[2].increased[1] == "mleko ×3")
plugin:done("mleko")
plugin:add("mleko")
check("a bought item back on the list is news", #evs == 3 and evs[3].restored[1] == "mleko")
plugin:add("ser", "Lidl")
check("the list is in the event", evs[4].list.name == "Lidl")
env.callAction("add", { item = "kawa", list = "Lidl" })
check("from an action", evs[5].source == "action" and evs[5].list.name == "Lidl")
env.submit("zakupy_lista", "items_2", "herbata")
check("from the dashboard", evs[6].source == "dashboard" and evs[6].added[1] == "herbata")
evs[1].added[1] = "zmienione"
plugin:add("jajka")
check("an event is a copy", evs[7].added[1] == "jajka")
local n = #evs
plugin:remove("jajka")
plugin:done("chleb")
check("removing and buying are not news", #evs == n)
offAdded()
plugin:add("masło")
check("unsubscribed is quiet", #evs == n)
plugin:onAdded(function() error("boom") end)
check("a failing onAdded listener does not break add", plugin:add("sól") ~= nil and env.log[#env.log]:find("onAdded"))
check("onAdded wants a function", not pcall(plugin.onAdded, plugin, 5))

--------------------------------------------------------------------------------
-- edit
plugin:createList("Test edycja")
plugin:add("śmietana 18%, mleko, chleb", "Test edycja")
local ev1 = 0
local offEv = plugin:onAdded(function() ev1 = ev1 + 1 end)
plugin:done("śmietana", "Test edycja")
local e1 = plugin:edit("śmietana 18%", "śmietana 36%", "Test edycja")
check("edit corrects the name", e1 and e1.to == "śmietana 36%" and e1.text == "Poprawiono: śmietana 18% → śmietana 36%.")
local sm
for _, it in ipairs(plugin:items("Test edycja")) do if it.label == "śmietana 36%" then sm = it end end
check("it stays bought", sm and sm.done == true and #plugin:items("Test edycja") == 3)
check("edit is not an addition", ev1 == 0)
check("a start of the name is enough", plugin:edit("mle", "mleko 3,2%", "Test edycja") ~= nil)
check("a quantity in the new text is set", plugin:edit("chleb", "chleb x3", "Test edycja").to == "chleb ×3")
check("without a quantity it stays", plugin:edit("chleb", "chleb razowy", "Test edycja").to == "chleb razowy ×3")
check("a name already on the list is refused", plugin:edit("chleb", "mleko 3,2%", "Test edycja") == nil)
check("a missing item is refused", plugin:edit("pomidory", "ogórki", "Test edycja") == nil)
check("an empty new name is refused", plugin:edit("chleb", "  ", "Test edycja") == nil and plugin:edit("", "x", "Test edycja") == nil)
check("edit by action", env.callAction("edit", { item = "mleko", to = "mleko 2%", list = "Test edycja" }).to == "mleko 2%")
check("edit action wants both", select(1, env.callAction("edit", { item = "mleko" })) == nil)
offEv()
plugin:deleteList("Test edycja")

-- onCompleted: every item of a list ticked
local fin = {}
local offFin = plugin:onCompleted(function(ev) fin[#fin + 1] = ev end)
plugin:createList("Test koniec")
plugin:add("jabłka, gruszki", "Test koniec")
local its = {}
for _, it in ipairs(plugin:items("Test koniec")) do its[#its + 1] = it end
plugin:setDone(its[1].id, true)
check("onCompleted does not fire while something is open", #fin == 0)
plugin:setDone(its[2].id, true)
check("onCompleted fires when the last item is ticked", #fin == 1 and fin[1].list.name == "Test koniec"
    and fin[1].total == 2 and fin[1].text:find("Wszystko kupione", 1, true))
plugin:setDone(its[2].id, false); plugin:setDone(its[2].id, true)
check("it fires again after the list had something open", #fin == 2)
plugin:add("masło", "Test koniec")
check("adding to a complete list does not fire", #fin == 2)
plugin:remove("masło", "Test koniec")
check("removing the last open item is not ticking", #fin == 2)
plugin:setDone(its[1].id, false); plugin:done("jabłka", "Test koniec")
check("done by name fires too", #fin == 3)
plugin:onCompleted(function() error("boom") end)
plugin:setDone(its[1].id, false); plugin:setDone(its[1].id, true)
check("a failing onCompleted listener does not break ticking", #fin == 4 and plugin:items("Test koniec")[1].done)
offFin()
plugin:setDone(its[1].id, false); plugin:setDone(its[1].id, true)
check("onCompleted unsubscribes", #fin == 4)
check("onCompleted wants a function", not pcall(plugin.onCompleted, plugin, 5))
plugin:deleteList("Test koniec")

-- onAdded with a delay: one notification for a burst (the cloud allows 5 a minute)
--------------------------------------------------------------------------------

plugin:clearAll("Zakupy")
plugin:clearAll("Lidl")
local burst = {}
local burstBase = env.pendingTimers()
local offBurst = plugin:onAdded(function(ev) burst[#burst + 1] = ev end, { delay = 30 })
plugin:add("mleko")
plugin:add("chleb, 2 jajka")
plugin:add("mleko")
plugin:add("ser", "Lidl")
check("nothing is sent before the delay", #burst == 0 and env.pendingTimers() == burstBase + 2)
env.runTimers()
check("one event per list after the delay", #burst == 2)
check("it holds everything added meanwhile", burst[1].list.name == "Zakupy" and #burst[1].added == 3
    and burst[1].text == "Dodano („Zakupy”): mleko, chleb, jajka ×2." and burst[1].source == "module")
check("the other list has its own", burst[2].list.name == "Lidl" and burst[2].text == "Dodano („Lidl”): ser.")
plugin:add("kawa")
check("a new burst starts a new clock", #burst == 2 and env.pendingTimers() == 1)
env.callAction("add", { item = "herbata" })
env.runTimers()
check("a mixed source is said so", #burst == 3 and burst[3].source == "mixed" and #burst[3].added == 2)
plugin:add("sól")
offBurst()
env.runTimers()
check("unsubscribed before the delay ends: dropped", #burst == 3)
local okLimit, offLimit = pcall(plugin.onAdded, plugin, function() end, { delay = 99999 })
check("a huge delay is accepted and capped at 10 minutes", okLimit and type(offLimit) == "function")
plugin:add("pieprz")
check("capped to 600 s", env.timers[next(env.timers)].ms == 600000)
offLimit()
env.runTimers()

--------------------------------------------------------------------------------
-- Actions for lists
--------------------------------------------------------------------------------

plugin:clearAll("Zakupy")
plugin:clearAll("Lidl")
r = env.callAction("lists")
check("lists action", r and #r.lists == 2 and r.text == "Listy: Zakupy (0), Lidl (0).")
r = env.callAction("add", { item = "mleko", list = "lid" })
check("add to a list by action", r and r.list.name == "Lidl")
r = env.callAction("list", { list = "Zakupy" })
check("list action of one list", r.count == 0 and r.text == "Lista „Zakupy” jest pusta.")
check("list action of all", env.callAction("list").count == 1)
check("create_list", env.callAction("create_list", { name = "Rossmann" }).name == "Rossmann")
check("rename_list", env.callAction("rename_list", { list = "Rossmann", name = "Hebe" }).name == "Hebe")
check("rename_list wants both", env.callAction("rename_list", { list = "Hebe" }) == nil)
check("delete_list asks for confirmation", env.callAction("delete_list", { list = "Hebe" }) == nil and #plugin:lists() == 3)
check("delete_list once confirmed", env.callAction("delete_list", { list = "Hebe" }, true).removed == "Hebe")
r, err = env.callAction("clear_all", {}, true)
check("clear_all by action wants a list now", r == nil and err:find("podaj"))
check("clear_all of a named list", env.callAction("clear_all", { list = "Lidl" }, true).removed == 1)

--------------------------------------------------------------------------------
-- Dashboard with lists
--------------------------------------------------------------------------------

d = env.dashboards.zakupy_lista
local function visible(slot) return sectionOpts["Lista " .. slot].visible() end
check("a section for each of the 10 slots and one to add a list", #d.sections == 11 and d.sections[1].name == "Lista 1"
    and d.sections[10].name == "Lista 10" and d.sections[11].name == "Nowa lista")
check("only slots with a list are visible", visible(1) and visible(2) and not visible(3) and not visible(10))
check("no name tile, the name is in the card title", d.widgets.name == nil and d.widgets.items.label == "Zakupy - do kupienia"
    and d.widgets.items_2.label == "Lidl - do kupienia" and d.widgets.items_3.label == "Do kupienia")
check("each slot has its own widgets", d.widgets.items_2 and d.widgets.clear_done_2 and d.widgets.rename_2 and d.widgets.delete_list_2)
local addList = d.widgets.new_list
check("new_list widget creates a list", env.submit("zakupy_lista", "new_list", "Apteka") == true and #plugin:lists() == 3)
check("the new list shows at once and gets its title", visible(3)
    and env.dashboards.zakupy_lista.widgets.items_3.label == "Apteka - do kupienia")
d = env.dashboards.zakupy_lista
ok, err = env.submit("zakupy_lista", "new_list", "apteka")
check("a taken name is shown as an error", ok == false and err ~= nil)
check("a slot adds to its own list", env.submit("zakupy_lista", "items_3", "aspiryna") == true
    and plugin:pending("Apteka").count == 1 and d.widgets.items_3.getItems()[1].label == "aspiryna")
check("and shows only its own items", #d.widgets.items_2.getItems() == 0 or d.widgets.items_2.getItems()[1].label ~= "aspiryna")
ok = env.submit("zakupy_lista", "rename_2", "Lidl 24h")
check("rename shows in the same slot", ok == true and env.dashboards.zakupy_lista.widgets.items_2.label == "Lidl 24h - do kupienia")
ok, err = env.submit("zakupy_lista", "rename_2", "zakupy")
check("a taken name on rename is an error", ok == false and err ~= nil)
d.widgets.menu_2.onTap()
check("each list has its own menu: only slot 2 is open", d.widgets.rename_2.opts.visible() and not d.widgets.rename.opts.visible())
d.widgets.menu.onTap()
check("opening another closes the first", d.widgets.rename.opts.visible() and not d.widgets.rename_2.opts.visible())
d.widgets.menu_2.onTap()
d.widgets.delete_list_2.onTap()
check("deleting a list closes its menu", not d.widgets.delete_list.opts.visible() and not d.widgets.delete_list_2.opts.visible())
check("delete list: the next one moves up a slot", #plugin:lists() == 2 and env.dashboards.zakupy_lista.widgets.items_2.label == "Apteka - do kupienia"
    and visible(2) and not visible(3) and d.widgets.items_2.getItems()[1].label == "aspiryna")
check("the add section is there while there is room", sectionOpts["Nowa lista"].visible() == true)
for i = 1, 8 do plugin:createList("s" .. i) end
check("at 10 lists the add section goes", sectionOpts["Nowa lista"].visible() == false and visible(10))
for i = 1, 8 do plugin:deleteList("s" .. i) end
plugin:deleteList("Apteka")
check("one list: delete is disabled", d.widgets.delete_list.opts.disabled() == true)
check("a callback for an empty slot does nothing", d.widgets.delete_list_5.onTap() == nil and d.widgets.items_5.getItems()[1] == nil
    and select(1, env.submit("zakupy_lista", "items_5", "x")) == false)

plugin:clearAll()
local fresh = env.dashboards.zakupy_lista
plugin:add("mleko")
local row = fresh.widgets.items.getItems()[1]
check("a new item is marked on the dashboard", row.note == "nowe: przed chwilą" and fresh.widgets.fresh == nil)
plugin:done("mleko")
check("a bought one is not new", fresh.widgets.items.getItems()[1].note == nil)
plugin:add("ser")
for _, it in ipairs(env.kv.items) do it.addedAt = os.time() - 600 end
plugin._cleanup()
env.dashboards, env.actions = {}, {}
plugin = dofile(here .. "/init.lua")
plugin._init({})
check("minutes ago", env.dashboards.zakupy_lista.widgets.items.getItems()[1].note == "nowe: 10 min temu")
for _, it in ipairs(env.kv.items) do it.addedAt = os.time() - 7200 end
plugin._cleanup()
env.dashboards, env.actions = {}, {}
plugin = dofile(here .. "/init.lua")
plugin._init({})
check("an old item is not new", env.dashboards.zakupy_lista.widgets.items.getItems()[1].note == nil)

-- the old wizard settings do nothing now: access is the module's dashboardAccess
env.dashboards = {}
env.actions = {}
plugin._cleanup()
plugin = dofile(here .. "/init.lua")
plugin._init({ dashboard = false, dashboardName = "Inna", dashboardAuth = "public", remote = true, roles = "gosia" })
d = env.dashboards.zakupy_lista
check("old settings are ignored", d and d.name == "Zakupy" and d.auth == "session" and d.remote == nil)

-- the builder refuses what is the user's, as vclu does
for what, f in pairs({
    public = function() plugin:dashboard("lista"):auth("public") end,
    remote = function() plugin:dashboard("lista"):remote() end,
    roles = function() plugin:dashboard("lista"):roles("gosia") end,
    pin = function() plugin:dashboard("lista"):pin("1234") end,
    undeclared = function() plugin:dashboard("inna") end,
}) do
    check("a plugin cannot set " .. what, not pcall(f))
end
-- last: after a caught error gopher-lua can lose this file's reassigned locals
plugin:onChange(function() error("boom") end)
plugin:add("herbata")
check("a failing callback is logged, the list still changes", labels():find("herbata") and env.log[#env.log]:find("onChange"))

do
    local code = plugin._moduleCode({ notify = true, delay = 20, to = "admins" })
    check("module code compiles", load(code) ~= nil)
    check("module code has onCompleted", code:find("onCompleted", 1, true) ~= nil)
    check("module code without the option", not plugin._moduleCode({ notify = true, notifyDone = false }):find("onCompleted", 1, true))
end

--------------------------------------------------------------------------------
-- The drawn tiles and the wizard's page
--------------------------------------------------------------------------------

do
    env.dashboards, env.actions, env.kv = {}, {}, {}
    plugin._cleanup()
    local p = dofile(here .. "/init.lua")
    p._init({ page = false, tiles = true })
    check("no plain page beside the tiles", env.dashboards.zakupy_lista == nil)

    local function values(name, o) return env.widgets[name].values(o or {}) end
    local function act(name, a, arg) return env.widgets[name].actions[a](nil, arg) end
    -- every variable a tile binds has a value while its group shows; every tap has its action
    local function sound(name, o)
        local s, err = env.drawWidget(name, o)
        if not s then return false, err end
        local v = values(name, s.o)
        local function get(x)
            if type(x) ~= "table" or not x.var then return x end
            local val = v[x.var]
            if val == nil then error("no value: " .. x.var, 0) end
            local m = x.opt.map
            if m then
                if m[val] ~= nil then return m[val] end
                return m["else"]
            end
            return val
        end
        local function walk(n)
            if n.p and n.p.show ~= nil and not get(n.p.show) then return end
            for _, x in pairs(n.p or {}) do get(x) end
            if n.p and n.p.tap then
                for _, x in pairs(n.p.tap) do get(x) end
                if not env.widgets[name].actions[n.p.tap.action] then error("no action: " .. n.p.tap.action, 0) end
            end
            for _, c in ipairs(n.kids) do walk(c) end
        end
        return pcall(walk, s)
    end
    local function allSound(what)
        for name, opts in pairs({ lista = { { rows = 2, pager = false }, { rows = 10 }, {} }, edytor = { {} }, czeste = { { rows = 2 }, { rows = 4 } } }) do
            for _, o in ipairs(opts) do
                local fine, why = sound(name, o)
                check("tile " .. name .. ", " .. what .. (fine and "" or ": " .. tostring(why)), fine)
            end
        end
    end
    allSound("empty list")
    local v = values("lista", { rows = 4 })
    check("an empty list", v.none and not v.clear and v.sum == "Nic do kupienia" and not v.few and not v.many and p:listRows() == 2)

    check("the field adds", p:submit("mleko, 2 chleby i masło") == "Dodano: mleko, chleby ×2, masło.")
    local no, why = p:submit("  ")
    check("the field says what is wrong", no == false and why == "podaj nazwę produktu")
    v = values("lista", { rows = 4 })
    check("rows and the sum", v.sum == "Do kupienia: 3 z 3" and v.r2_label == "chleby ×2" and v.r3_on and not v.r4_on and p:listRows() == 4)
    act("lista", "toggle", v.r1_arg)
    act("lista", "toggle", v.r1_arg)
    check("a second tap of the same screen does not take it back", p:pending().count == 2)
    v = values("lista", { rows = 4 })
    check("bought goes last", v.r3_label == "mleko" and v.r3_done and v.part > 0.3 and v.any)
    act("lista", "toggle", v.r3_arg)
    check("and can be taken back", p:pending().count == 3)
    act("lista", "toggle", "x")
    act("lista", "toggle", "999:1")
    check("a wrong tap changes nothing", p:pending().count == 3)

    check("the editor is closed", not p:editing() and p:renameItem("x") == false)
    v = values("lista", { rows = 4 })
    act("lista", "edit", v.r2_id)
    local e = values("edytor")
    check("the pencil opens the editor", p:editing() and e.label == "chleby" and e.qty == 2 and values("lista", { rows = 4 }).r2_sel)
    allSound("editor open")
    act("edytor", "qty", e.more)
    act("edytor", "qty", e.more)
    check("a repeated tap sets the same quantity", values("edytor").qty == 3)
    act("edytor", "qty", e.id .. ":0")
    act("edytor", "qty", e.id .. ":100")
    check("quantity stays in range", values("edytor").qty == 3)
    check("a new name", p:renameItem("bułki x6") == "Poprawiono: chleby ×3 → bułki ×6." and values("edytor").label == "bułki")
    check("a taken name", select(2, p:renameItem("Mleko")) == "„mleko” już jest na liście")
    act("edytor", "close", e.id)
    check("done closes it", not p:editing())
    act("lista", "edit", e.id)
    check("delete says what went", act("edytor", "remove", e.id) == "Usunięto: bułki" and not p:editing() and p:pending().count == 2)

    check("options open and close", (function()
        act("lista", "menu", "on")
        local open = p:menuOpen()
        act("lista", "menu", "off")
        return open and not p:menuOpen()
    end)())
    check("a new list is chosen at once", p:submitList("Apteka") == "Utworzono listę „Apteka”." and p:current().name == "Apteka")
    p:submit("aspiryna")
    v = values("lista", { rows = 4 })
    check("two lists have buttons", v.few and not v.many and v.l1_t == "Zakupy · 2" and v.l2_sel and not v.l1_sel and v.l3_on == false)
    check("only this list's items", v.r1_label == "aspiryna" and not v.r2_on)
    act("lista", "list", v.l1_id)
    check("a button changes the list", p:current().name == "Zakupy")
    act("lista", "list", "999")
    check("a missing list changes nothing", p:current().name == "Zakupy")
    for i = 1, 3 do p:createList("sklep" .. i) end
    v = values("lista", { rows = 4 })
    check("more than three: an arrow", v.many and not v.few and v.moretabs == "2")
    act("lista", "tabs", v.moretabs)
    v = values("lista", { rows = 4 })
    check("the arrow shows the next lists", v.l1_t == "sklep2" and v.l2_t == "sklep3" and not v.l3_on and v.moretabs == "1")
    allSound("many lists")
    for i = 1, 3 do p:deleteList("sklep" .. i) end
    check("rename from the page", p:renameCurrent("Dom") == "Lista „Zakupy” nazywa się teraz „Dom”." and p:renameCurrent("apteka") == false)

    for i = 1, 25 do p:submit("rzecz " .. i) end
    v = values("lista", { rows = 10 })
    check("pages", p:listRows() == 10 and v.paged and v.pages == "1 z 3" and v.prev == "" and v.next == "2")
    act("lista", "page", "3")
    v = values("lista", { rows = 10 })
    check("the last page", v.r7_on and not v.r8_on and v.next == "" and v.prev == "2")
    act("lista", "page", "x")
    check("a wrong page stays", values("lista", { rows = 10 }).pages == "3 z 3")
    allSound("many items")
    p:clearCurrent()
    check("clearing leaves the other list", p:current().total == 0 and p:pending("Apteka").count == 1)

    -- suggestions
    p:add("kefir")
    p:done("kefir")
    p:add("kefir")
    p:done("kefir")
    v = values("czeste", { rows = 4 })
    check("the most added is first, bought ones are offered", v.q1_label == "kefir" and not v.tidy)
    check("one tap adds", act("czeste", "quick", v.q1_arg):find("kefir") and p:pending("Dom").count == 1)
    check("what is on the list is not offered", values("czeste", { rows = 4 }).q1_label ~= "kefir")
    p:done("kefir")
    act("czeste", "tidy", "on")
    allSound("tidying")
    v = values("czeste", { rows = 4 })
    act("czeste", "quick", v.q1_arg)
    check("a suggestion can be taken off", v.tidy and v.q1_label == "kefir" and values("czeste", { rows = 4 }).q1_label ~= "kefir")
    act("czeste", "tidy", "off")
    for _ = 1, 3 do -- counted from nothing again
        p:add("kefir")
        p:done("kefir")
    end
    v = values("czeste", { rows = 4 })
    local back = false
    for i = 1, 8 do back = back or v["q" .. i .. "_label"] == "kefir" end
    check("and comes back when typed again", back)
    act("czeste", "quick", "add:999:mleko")
    act("czeste", "quick", "zle")
    check("a wrong suggestion adds nothing", p:pending("Dom").count == 0)
    p:add("syrop", "Apteka")
    act("lista", "list", p:lists()[2].id)
    check("another list has its own", p:quickRows() == 0 and values("czeste", { rows = 2 }).q1_on == false)
    for i = 1, 100 do p:add("towar " .. i) end
    check("a bounded memory", #env.kv.often <= 80)
    p:deleteCurrent()
    check("deleting goes back to the first", p:current().name == "Dom" and p:current().last)
    local gone = true
    for _, u in ipairs(env.kv.often) do gone = gone and u.listId == p:current().id end
    check("a deleted list's products are forgotten", gone)

    -- the module of the wizard
    local function run(cfg)
        env.dashboards = {}
        local code = p._moduleCode(cfg)
        _G.Cloud = { notify = function(n) env.sent = n end }
        _G.Dashboard = { new = function(id) return env.builder(id) end }
        local chunk, bad = load(code)
        if not chunk then return nil, bad end
        local fine, bad2 = pcall(chunk)
        return fine and code or nil, bad2
    end
    local access = { lista = { name = "Zakupy", auth = "session", remote = true, remotePin = false, roles = {} } }
    local code, bad = run({ notify = true, delay = 0, to = "all" }) -- as vclu calls it: no _dashboards
    check("the module runs" .. (code and "" or ": " .. tostring(bad)), code ~= nil)
    local d = env.dashboards.zakupy
    check("the drawn page: login, app, name", d and d.built and d._auth == "session" and d._remote and d._name == "Zakupy" and d._poll == 2)
    check("nothing left to fill in", code and not code:find("@@", 1, true) and not code:find("zakupy_lista", 1, true))
    check("the plain page is off", env.kv.ownPage == false and env.dashboards.zakupy_lista == nil)
    local function shown(prefix)
        local out = {}
        for _, id in ipairs(d.order) do
            local w = d.widgets[id]
            if id:match("^" .. prefix .. "%d+$") and w.opts.visible() then out[#out + 1] = id end
        end
        return table.concat(out, ",")
    end
    p:clearAll()
    check("one height at a time", shown("lista") == "lista2" and shown("czeste") == "czeste4")
    d.widgets.nowe.fn("a, b, c, d, e")
    check("a longer list, a higher tile", shown("lista") == "lista6" and env.sent.open == "zakupy")
    check("only the highest has pages", d.widgets.lista10.options.pager and not d.widgets.lista6.options.pager)
    for _, n in ipairs({ 2, 4, 6, 10 }) do
        check("height of " .. n, d.widgets["lista" .. n].scene.h == 112 + n * 48 + (n == 10 and 42 or 6))
    end
    check("nothing bought: no button", not d.widgets.usun_kupione.opts.visible())
    p:done("a")
    check("something bought: the button", d.widgets.usun_kupione.opts.visible())
    d.widgets.usun_kupione.onTap()
    check("it takes the bought off", p:current().total == 4)
    check("the editor and options hide", not d.widgets.edytor.opts.visible() and not d.widgets.usun_liste.opts.visible())
    act("lista", "menu", "on")
    check("options show; the only list stays", d.widgets.usun_liste.opts.visible() and d.widgets.usun_liste.opts.disabled()
        and d.widgets.usun_liste.opts.hold and d.widgets.wyczysc.opts.hold and not d.widgets.wyczysc.opts.disabled())
    d.widgets.wyczysc.onTap()
    check("clear from the page", p:current().total == 0 and d.widgets.wyczysc.opts.disabled())

    code = p._moduleCode({ page = true, _dashboards = access })
    check("both pages", load(code) and code:find('dashboard("lista")', 1, true) and code:find("ownPage(true)", 1, true))
    code = p._moduleCode({ tiles = false, _dashboards = access })
    check("without tiles the plain page", load(code) and not code:find("Dashboard.new", 1, true) and code:find("ownPage(true)", 1, true)
        and code:find('open = "zakupy_lista"', 1, true))
    code = p._moduleCode({ app = false })
    check("the app can be turned off, login stays", load(code) and not code:find(":remote(", 1, true) and code:find(':auth("session")', 1, true))
    code = p._moduleCode({ _dashboards = { lista = { auth = "public" } } })
    check("the plain page's access does not open this one", load(code) and not code:find("public", 1, true))

    -- the wizard's module is gone: after a minute the plain page is back
    env.dashboards, env.actions, env.timers = {}, {}, {}
    p._cleanup()
    local again = dofile(here .. "/init.lua")
    again._init({})
    check("remembered without the setting", env.dashboards.zakupy_lista == nil)
    env.runTimers()
    check("no module: the plain page is back", env.dashboards.zakupy_lista ~= nil and env.kv.ownPage == true)
end

os.exit(harness.report())

