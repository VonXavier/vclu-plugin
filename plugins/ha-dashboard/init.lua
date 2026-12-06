--[[
    Dashboard HA for vclu: builds a dashboard in Home Assistant with every available entity.

    Over Home Assistant's WebSocket the plugin reads the entities, rooms (areas), devices and the
    entity registry, lays them out as a Lovelace dashboard (a tab per room, cards chosen by the
    type of the entity) and saves it as a dashboard of its own in the left menu of Home Assistant.
    Nothing to write by hand: enter the address and a token, the dashboard appears and is
    refreshed from time to time.

    By hand, from a module:

        local d = Plugin.getPlugin("@vonxavier/ha-dashboard")
        d:build(function(ok, text) print(text) end)
]]

local VERSION = "0.1.0"

local plugin = Plugin:new("ha-dashboard", {
    name = "Dashboard HA",
    version = VERSION,
    description = "Builds a dashboard in Home Assistant with every available entity"
})
if type(plugin.websocket) ~= "function" then
    error("@vonxavier/ha-dashboard needs vclu 1.14 or newer", 0)
end

--------------------------------------------------------------------------------
-- Constants
--------------------------------------------------------------------------------

local RUN_TIMEOUT = 60000
local CHUNK = 25 -- rows of one entities card

-- what the tab of an entity is called, and in what order the groups go (lights first, readings last)
local DOMAINS = {
    light = { "Światła", 1 }, switch = { "Przełączniki", 2 }, cover = { "Rolety i bramy", 3 },
    lock = { "Zamki", 3 }, valve = { "Zawory", 3 }, camera = { "Kamery", 3 },
    climate = { "Klimat", 4 }, water_heater = { "Podgrzewacze wody", 4 }, humidifier = { "Nawilżacze", 5 },
    fan = { "Wentylatory", 5 }, vacuum = { "Odkurzacze", 5 }, lawn_mower = { "Kosiarki", 5 },
    media_player = { "Odtwarzacze", 6 }, remote = { "Piloty", 6 }, siren = { "Syreny", 6 },
    alarm_control_panel = { "Alarmy", 7 }, scene = { "Sceny", 8 }, script = { "Skrypty", 9 },
    button = { "Przyciski", 9 }, automation = { "Automatyzacje", 10 }, input_boolean = { "Pomocnicy: tak/nie", 11 },
    input_number = { "Pomocnicy: liczby", 11 }, number = { "Liczby", 11 }, input_select = { "Pomocnicy: listy", 12 },
    select = { "Listy wyboru", 12 }, input_text = { "Pomocnicy: teksty", 12 }, text = { "Teksty", 12 },
    input_datetime = { "Pomocnicy: data i czas", 12 }, input_button = { "Pomocnicy: przyciski", 12 },
    counter = { "Liczniki", 12 }, timer = { "Timery", 12 }, schedule = { "Harmonogramy", 12 },
    todo = { "Listy zadań", 13 }, calendar = { "Kalendarze", 13 }, weather = { "Pogoda", 13 },
    person = { "Osoby", 14 }, device_tracker = { "Śledzone urządzenia", 14 }, sun = { "Słońce", 14 },
    zone = { "Strefy", 14 }, event = { "Zdarzenia", 15 }, update = { "Aktualizacje", 15 },
    binary_sensor = { "Czujniki tak/nie", 16 }, sensor = { "Czujniki", 17 },
}

local settings = {
    url = "", title = "Cały dom", path = "vclu-caly-dom", skip = {}, technical = true,
    onStart = true, interval = 6,
}

local timers = {}
local running = false
local lastHash = nil

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function decode(s)
    if type(s) ~= "string" then return nil end
    local ok, v = pcall(function() return JSON:decode(s) end)
    if ok then return v end
    return nil
end

-- a non-empty text; JSON nulls and everything else give false
local function isset(v) return type(v) == "string" and v ~= "" end

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end

local function domainOf(id) return (tostring(id):match("^([^%.]+)%.")) end

local function baseUrl()
    local u = (trim(settings.url):gsub("/+$", ""))
    if u == "" then return nil end
    if not u:match("^https?://") then u = "http://" .. u end
    return u
end

local function hashOf(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
    return tostring(h) .. ":" .. tostring(#text)
end

--------------------------------------------------------------------------------
-- WebSocket session: s:request(message, cb(result, err)), s:close()
--------------------------------------------------------------------------------

local function openSession(base, token, done)
    local url = (base:gsub("^http", "ws")) .. "/api/websocket" -- http -> ws, https -> wss
    local conn, err = plugin:websocket(url)
    if not conn then done(nil, "WebSocket not opened: " .. tostring(err)) return end
    if type(conn.send) ~= "function" then
        pcall(function() conn:close() end)
        done(nil, "this vclu cannot send over a WebSocket")
        return
    end
    local s = { nextId = 0, pending = {}, closed = false }
    local opened = false
    local function opening(ok, e)
        if opened then return end
        opened = true
        if ok then done(s) else done(nil, e) end
    end
    function s:request(msg, cb)
        if self.closed then cb(nil, "connection closed") return end
        self.nextId = self.nextId + 1
        msg.id = self.nextId
        self.pending[msg.id] = cb
        conn:send(JSON:encode(msg))
    end
    function s:close()
        if self.closed then return end
        self.closed = true
        for id, cb in pairs(self.pending) do
            self.pending[id] = nil
            pcall(cb, nil, "connection closed")
        end
        pcall(function() conn:close() end)
    end
    conn:onMessage(function(data)
        local m = decode(data)
        if type(m) ~= "table" then return end
        if m.type == "auth_required" then
            conn:send(JSON:encode({ type = "auth", access_token = token }))
        elseif m.type == "auth_ok" then
            opening(true)
        elseif m.type == "auth_invalid" then
            opening(false, "the token was refused")
            s:close()
        elseif m.type == "result" and m.id then
            local cb = s.pending[m.id]
            s.pending[m.id] = nil
            if cb then
                if m.success then
                    cb(m.result)
                else
                    local e = type(m.error) == "table" and (m.error.message or m.error.code) or m.error
                    cb(nil, tostring(e or "error"))
                end
            end
        end
    end)
    conn:onClose(function()
        s:close()
        opening(false, "connection closed")
    end)
end

--------------------------------------------------------------------------------
-- The dashboard: pure function of what Home Assistant reports
--------------------------------------------------------------------------------

local function nameOf(state)
    local a = type(state.attributes) == "table" and state.attributes or {}
    return isset(a.friendly_name) and a.friendly_name or state.entity_id
end

local function sortedKeys(t, less)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, less)
    return keys
end

local function domainLabel(d) return DOMAINS[d] and DOMAINS[d][1] or d end
local function domainRank(d) return DOMAINS[d] and DOMAINS[d][2] or 50 end

local function domainLess(a, b)
    local ra, rb = domainRank(a), domainRank(b)
    if ra ~= rb then return ra < rb end
    return a < b
end

-- the cards of one group of entities of one domain: ids is a sorted list of { id, name }
local function cardsFor(domain, ids)
    local cards = {}
    local label = domainLabel(domain)
    if domain == "camera" then
        for _, e in ipairs(ids) do
            cards[#cards + 1] = { type = "picture-entity", entity = e.id, name = e.name, show_state = false, camera_view = "auto" }
        end
    elseif domain == "climate" then
        for _, e in ipairs(ids) do cards[#cards + 1] = { type = "thermostat", entity = e.id, name = e.name } end
    elseif domain == "media_player" then
        for _, e in ipairs(ids) do cards[#cards + 1] = { type = "media-control", entity = e.id } end
    elseif domain == "alarm_control_panel" then
        for _, e in ipairs(ids) do cards[#cards + 1] = { type = "alarm-panel", entity = e.id, name = e.name } end
    elseif domain == "weather" then
        for _, e in ipairs(ids) do cards[#cards + 1] = { type = "weather-forecast", entity = e.id, show_forecast = true } end
    elseif domain == "todo" then
        for _, e in ipairs(ids) do cards[#cards + 1] = { type = "todo-list", entity = e.id, title = e.name } end
    elseif domain == "calendar" then
        local list = {}
        for _, e in ipairs(ids) do list[#list + 1] = e.id end
        cards[#cards + 1] = { type = "calendar", title = label, entities = list }
    else
        local pages = math.ceil(#ids / CHUNK)
        for p = 1, pages do
            local rows = {}
            for i = (p - 1) * CHUNK + 1, math.min(p * CHUNK, #ids) do
                rows[#rows + 1] = { entity = ids[i].id, name = ids[i].name }
            end
            local title = label
            if pages > 1 then title = label .. " (" .. p .. "/" .. pages .. ")" end
            cards[#cards + 1] = { type = "entities", title = title, entities = rows }
        end
    end
    return cards
end

local function viewFrom(path, title, icon, byDomain)
    local cards = {}
    for _, d in ipairs(sortedKeys(byDomain, domainLess)) do
        local list = byDomain[d]
        table.sort(list, function(a, b)
            local x, y = a.name:lower(), b.name:lower()
            if x ~= y then return x < y end
            return a.id < b.id
        end)
        for _, c in ipairs(cardsFor(d, list)) do cards[#cards + 1] = c end
    end
    if #cards == 0 then return nil end
    return { title = title, path = path, icon = icon, cards = cards }
end

--- data = { states, areas, devices, entities } as Home Assistant's WebSocket gives them
-- @return table|nil the Lovelace configuration, table the counts { entities, rooms }
local function buildConfig(data, opts)
    local areaName, devArea, reg = {}, {}, {}
    for _, a in ipairs(type(data.areas) == "table" and data.areas or {}) do
        if isset(a.area_id) then areaName[a.area_id] = isset(a.name) and a.name or a.area_id end
    end
    for _, d in ipairs(type(data.devices) == "table" and data.devices or {}) do
        if isset(d.id) and isset(d.area_id) then devArea[d.id] = d.area_id end
    end
    for _, e in ipairs(type(data.entities) == "table" and data.entities or {}) do
        if isset(e.entity_id) then reg[e.entity_id] = e end
    end

    local rooms, free, technical = {}, {}, {}
    local count = 0
    for _, st in ipairs(type(data.states) == "table" and data.states or {}) do
        local id = st.entity_id
        local domain = domainOf(id)
        local r = reg[id]
        if isset(id) and domain and not opts.skip[domain] and not (r and isset(r.hidden_by)) then
            local area = r and (isset(r.area_id) and r.area_id or (isset(r.device_id) and devArea[r.device_id])) or nil
            local target
            if opts.technical and r and isset(r.entity_category) then
                target = technical
            elseif area and areaName[area] then
                rooms[area] = rooms[area] or {}
                target = rooms[area]
            else
                target = free
            end
            target[domain] = target[domain] or {}
            table.insert(target[domain], { id = id, name = nameOf(st) })
            count = count + 1
        end
    end

    local views = {}
    local roomIds = sortedKeys(rooms, function(a, b)
        local x, y = areaName[a]:lower(), areaName[b]:lower()
        if x ~= y then return x < y end
        return a < b
    end)
    for _, a in ipairs(roomIds) do
        local v = viewFrom(a, areaName[a], "mdi:door", rooms[a])
        if v then views[#views + 1] = v end
    end
    local nRooms = #views
    local v = viewFrom("bez-pomieszczenia", "Bez pomieszczenia", "mdi:help-circle-outline", free)
    if v then views[#views + 1] = v end
    v = viewFrom("techniczne", "Techniczne", "mdi:wrench", technical)
    if v then views[#views + 1] = v end

    local text = "## " .. opts.title .. "\n\n"
        .. "Encji: **" .. count .. "**, pomieszczeń: **" .. nRooms .. "**.\n\n"
        .. "Ten dashboard tworzy i odświeża automatycznie plugin **Dashboard HA** w vCLU. "
        .. "Ręczne zmiany tutaj znikną przy następnym odświeżeniu: własny układ zrób na osobnym dashboardzie."
    local start = { title = "Start", path = "start", icon = "mdi:home", cards = { { type = "markdown", content = text } } }
    table.insert(views, 1, start)

    return { title = opts.title, views = views }, { entities = count, rooms = nRooms, views = #views }
end

--------------------------------------------------------------------------------
-- Running
--------------------------------------------------------------------------------

local function run(force, done)
    if running then
        if done then done(false, "already running") end
        return
    end
    local base, token = baseUrl(), plugin:secret("token")
    if not base or type(token) ~= "string" or token == "" then
        local msg = "Enter the address of Home Assistant and a long-lived access token"
        plugin:log("warn", msg)
        if done then done(false, msg) end
        return
    end
    running = true
    local sess, timer
    local function finish(ok, msg)
        if timer then plugin:clearTimer(timer) timer = nil end
        running = false
        if sess then local s = sess sess = nil s:close() end
        plugin:log(ok and "info" or "warn", msg)
        if done then done(ok, msg) end
    end
    timer = plugin:setTimeout(RUN_TIMEOUT, function()
        timer = nil
        finish(false, "Home Assistant did not answer in time")
    end)

    openSession(base, token, function(s, err)
        if not s then finish(false, "Home Assistant: " .. tostring(err)) return end
        sess = s
        local data = {}
        local steps = {
            { "states", { type = "get_states" } },
            { "areas", { type = "config/area_registry/list" } },
            { "devices", { type = "config/device_registry/list" } },
            { "entities", { type = "config/entity_registry/list" } },
            { "dashboards", { type = "lovelace/dashboards/list" } },
        }

        local function save(config, stats, hash)
            s:request({ type = "lovelace/config/save", url_path = settings.path, config = config }, function(_, e)
                if e then finish(false, "saving the dashboard: " .. tostring(e)) return end
                lastHash = hash
                finish(true, string.format("Dashboard \"%s\" ready: %d entities, %d rooms, %d tabs (%s/%s)",
                    settings.title, stats.entities, stats.rooms, stats.views, base, settings.path))
            end)
        end

        local function build()
            local skip = {}
            for d in pairs(settings.skip) do skip[d] = true end
            local config, stats = buildConfig(data, { skip = skip, technical = settings.technical, title = settings.title })
            local hash = hashOf(JSON:encode(config))
            local existing
            for _, d in ipairs(type(data.dashboards) == "table" and data.dashboards or {}) do
                if d.url_path == settings.path then existing = d end
            end
            if existing and not force and hash == lastHash then
                finish(true, "Dashboard unchanged")
                return
            end
            if not existing then
                s:request({
                    type = "lovelace/dashboards/create", url_path = settings.path, title = settings.title,
                    icon = "mdi:home-search", show_in_sidebar = true, require_admin = false,
                }, function(_, e)
                    if e then finish(false, "creating the dashboard: " .. tostring(e)) return end
                    save(config, stats, hash)
                end)
            elseif existing.title ~= settings.title and isset(existing.id) then
                s:request({ type = "lovelace/dashboards/update", dashboard_id = existing.id, title = settings.title }, function()
                    save(config, stats, hash) -- the title is cosmetic: carry on whatever it says
                end)
            else
                save(config, stats, hash)
            end
        end

        local function step(i)
            local st = steps[i]
            if not st then build() return end
            s:request(st[2], function(res, e)
                if e then
                    local hint = (st[1] ~= "states") and " (the token must belong to an administrator)" or ""
                    finish(false, st[1] .. ": " .. tostring(e) .. hint)
                    return
                end
                data[st[1]] = res
                step(i + 1)
            end)
        end
        step(1)
    end)
end

local function schedule()
    if timers.periodic then plugin:clearTimer(timers.periodic) timers.periodic = nil end
    if settings.interval <= 0 then return end
    timers.periodic = plugin:setTimeout(settings.interval * 3600 * 1000, function()
        timers.periodic = nil
        run(false, function() schedule() end)
    end)
end

--- Builds the dashboard now (also what the "build" action does).
-- @param done function|nil called with (true, text) or (false, text)
function plugin:build(done)
    run(true, done)
end

if type(plugin.action) == "function" then
    plugin:action("build", function()
        if running then return nil, "Już trwa budowanie dashboardu" end
        run(true)
        return { text = "Budowanie dashboardu w Home Assistancie rozpoczęte, wynik jest w logu pluginu." }
    end)
end

plugin:onInit(function(cfg)
    cfg = type(cfg) == "table" and cfg or {}
    settings.url = tostring(cfg.url or "")
    settings.title = trim(cfg.title) ~= "" and trim(cfg.title) or "Cały dom"
    local path = trim(cfg.path):lower()
    if not (path:match("^[a-z0-9_%-]+$") and path:find("-", 1, true)) then path = "vclu-caly-dom" end
    settings.path = path
    settings.skip = {}
    for d in tostring(cfg.skipDomains or ""):gmatch("[^,%s]+") do settings.skip[d:lower()] = true end
    settings.technical = cfg.technical ~= false
    settings.onStart = cfg.onStart ~= false
    local hours = plugin:coerceNumber(cfg.interval, 6)
    settings.interval = math.max(0, math.min(168, hours))
    lastHash = nil
    if settings.onStart then
        timers.start = plugin:setTimeout(15000, function()
            timers.start = nil
            run(true, function() schedule() end)
        end)
    else
        schedule()
    end
end)

plugin:onCleanup(function()
    for _, t in pairs(timers) do plugin:clearTimer(t) end
    timers = {}
end)
