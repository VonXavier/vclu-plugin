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
    add = { params = { item = ITEM, list = LIST } }, remove = { params = { item = ITEM, list = LIST } },
    done = { params = { item = ITEM, list = LIST } }, list = { params = { list = LIST } },
    clear_done = { params = { list = LIST } }, clear_all = { params = { list = LIST }, confirm = true },
    lists = {}, create_list = { params = { name = NAME } },
    rename_list = { params = { list = NAME, name = NAME } }, delete_list = { params = { list = NAME }, confirm = true },
} })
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
check("ten actions", table.concat(names, ",") == "add,clear_all,clear_done,create_list,delete_list,done,list,lists,remove,rename_list")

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
check("nothing bought: clear_done disabled", clearDone.opts.disabled() == true)
plugin:done("mleko")
check("something bought: clear_done enabled", clearDone.opts.disabled() == false)
clearDone.onTap()
check("Usuń kupione", labels() == "jajkax2")
check("Wyczyść wszystko is held", clearAll.opts.hold == true)
clearAll.onTap()
check("Wyczyść wszystko", #plugin:items() == 0 and clearAll.opts.disabled() == true)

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
env.runTimers()   -- the dashboard is built again after createList
env.submit("zakupy_lista", "items_" .. plugin:lists()[2].id, "herbata")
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

env.runTimers()
d = env.dashboards.zakupy_lista
check("a section per list and one to add a list", #d.sections == 3 and d.sections[1].name == "Zakupy"
    and d.sections[2].name == "Lidl" and d.sections[3].name == "Nowa lista")
local lidl = plugin:lists()[2].id
check("each list has its own widgets", d.widgets["items_" .. lidl] and d.widgets["clear_done_" .. lidl] and d.widgets["rename_" .. lidl])
check("new_list widget creates a list", env.submit("zakupy_lista", "new_list", "Apteka") == true and #plugin:lists() == 3)
ok, err = env.submit("zakupy_lista", "new_list", "apteka")
check("a taken name is shown as an error", ok == false and err ~= nil)
check("the dashboard is built again after the callback", env.pendingTimers() == 1 and env.runTimers() == 1
    and #env.dashboards.zakupy_lista.sections == 4)
env.submit("zakupy_lista", "rename_" .. lidl, "Lidl 24h")
env.runTimers()
check("rename shows in the section name", env.dashboards.zakupy_lista.sections[2].name == "Lidl 24h")
local apteka = plugin:lists()[3].id
env.dashboards.zakupy_lista.widgets["delete_list_" .. apteka].onTap()
env.runTimers()
check("delete list from the dashboard", #plugin:lists() == 2 and #env.dashboards.zakupy_lista.sections == 3)
plugin:deleteList("Lidl 24h")
check("one list: delete is disabled", env.dashboards.zakupy_lista.widgets.delete_list.opts.disabled() == true)

plugin:clearAll()
local fresh = env.dashboards.zakupy_lista
plugin:add("mleko")
local row = fresh.widgets.items.getItems()[1]
check("a new item is marked on the dashboard", row.note == "nowe: przed chwilą" and fresh.widgets.fresh.getValue() == 1)
plugin:done("mleko")
check("a bought one is not new", fresh.widgets.items.getItems()[1].note == nil and fresh.widgets.fresh.getValue() == 0)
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

os.exit(harness.report())
