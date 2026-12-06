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

local VERSION = "0.2.0"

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
    importUrl = "", importTitle = "Import z GitHub", importPath = "vclu-import", importMap = {},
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
    conn:onClose(function(code, reason)
        s:close()
        local detail = ""
        if code ~= nil and tostring(code) ~= "" then detail = " (" .. tostring(code) .. (reason and (": " .. tostring(reason)) or "") .. ")" end
        opening(false, "the WebSocket was closed before sign-in" .. detail
            .. ": the address answers over HTTP, so check that vclu may open WebSockets to it and that no proxy blocks /api/websocket")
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
-- Import from GitHub: a small YAML reader (enough for Lovelace files)
--------------------------------------------------------------------------------

local function unquote(s)
    local q = s:sub(1, 1)
    if q == "'" and #s >= 2 and s:sub(-1) == "'" then return (s:sub(2, -2):gsub("''", "'")) end
    if q == '"' and #s >= 2 and s:sub(-1) == '"' then
        return (s:sub(2, -2):gsub("\\(.)", function(c)
            if c == "n" then return "\n" elseif c == "t" then return "\t" end
            return c
        end))
    end
    return nil
end

local BOOL = { ["true"] = true, yes = true, on = true, ["false"] = false, no = false, off = false }

local function scalar(s)
    s = trim(s)
    if s == "" or s == "~" or s:lower() == "null" then return nil end
    local u = unquote(s)
    if u ~= nil then return u end
    local b = BOOL[s:lower()]
    if b ~= nil then return b end
    if s:match("^-?%d+$") or s:match("^-?%d+%.%d+$") then return tonumber(s) end
    return s
end

-- drops a # comment that is not inside quotes
local function stripComment(s)
    local q = nil
    for i = 1, #s do
        local c = s:sub(i, i)
        local prev = i > 1 and s:sub(i - 1, i - 1) or " "
        if q then
            if c == q and not (q == '"' and prev == "\\") then q = nil end
        elseif (c == "'" or c == '"') and prev:match("[%s%[{,:%-]") then
            q = c
        elseif c == "#" and prev:match("%s") then
            return (s:sub(1, i - 1):gsub("%s+$", ""))
        end
    end
    return (s:gsub("%s+$", ""))
end

-- "key: rest" -> key, rest; nil when the text is not a mapping entry
local function splitKey(t)
    local c1 = t:sub(1, 1)
    if c1 == "[" or c1 == "{" or c1 == "&" or c1 == "*" or c1 == "!" then return nil end
    local q = nil
    local n = #t
    for i = 1, n do
        local c = t:sub(i, i)
        if q then
            if c == q and not (q == '"' and t:sub(i - 1, i - 1) == "\\") then q = nil end
        elseif i == 1 and (c == "'" or c == '"') then
            q = c
        elseif c == ":" and (i == n or t:sub(i + 1, i + 1):match("%s")) then
            return trim(t:sub(1, i - 1)), trim(t:sub(i + 1))
        end
    end
    return nil
end

local function isSeq(t) return t == "-" or t:sub(1, 2) == "- " end

local function balanced(s)
    local depth, q = 0, nil
    for i = 1, #s do
        local c = s:sub(i, i)
        if q then
            if c == q then q = nil end
        elseif c == "'" or c == '"' then q = c
        elseif c == "[" or c == "{" then depth = depth + 1
        elseif c == "]" or c == "}" then depth = depth - 1 end
    end
    return depth <= 0
end

-- [a, b] and {k: v}
local function flow(s)
    local pos = 1
    local value
    local function ws() pos = s:find("%S", pos) or (#s + 1) end
    local function token(stops)
        ws()
        local c = s:sub(pos, pos)
        if c == '"' or c == "'" then
            local j = pos + 1
            while j <= #s do
                local d = s:sub(j, j)
                if c == '"' and d == "\\" then j = j + 2
                elseif d == c then
                    if c == "'" and s:sub(j + 1, j + 1) == "'" then j = j + 2 else break end
                else j = j + 1 end
            end
            local raw = s:sub(pos, j)
            pos = j + 1
            return unquote(raw)
        end
        local j = pos
        while j <= #s and not stops:find(s:sub(j, j), 1, true) do j = j + 1 end
        local raw = s:sub(pos, j - 1)
        pos = j
        return scalar(raw)
    end
    value = function()
        ws()
        local c = s:sub(pos, pos)
        if c == "[" then
            pos = pos + 1
            local arr = {}
            while pos <= #s do
                ws()
                if s:sub(pos, pos) == "]" then pos = pos + 1 break end
                local before = pos
                local v = value()
                if v ~= nil then arr[#arr + 1] = v end
                ws()
                if s:sub(pos, pos) == "," then pos = pos + 1 end
                if pos == before then pos = pos + 1 end
            end
            return arr
        elseif c == "{" then
            pos = pos + 1
            local map = {}
            while pos <= #s do
                ws()
                if s:sub(pos, pos) == "}" then pos = pos + 1 break end
                local before = pos
                local k = token(":,}")
                ws()
                if s:sub(pos, pos) == ":" then
                    pos = pos + 1
                    local v = value()
                    if k ~= nil and v ~= nil then map[tostring(k)] = v end
                end
                ws()
                if s:sub(pos, pos) == "," then pos = pos + 1 end
                if pos == before then pos = pos + 1 end
            end
            return map
        end
        return token(",]}")
    end
    return value()
end

local function deepCopy(v)
    if type(v) ~= "table" then return v end
    local c = {}
    for k, x in pairs(v) do c[k] = deepCopy(x) end
    return c
end

--- Parses YAML (block and flow mappings and lists, scalars, block texts, anchors, merge keys).
-- @param includeFn function(tag, path) the value of an !include, or nil
local function parseYaml(text, includeFn)
    local lines = {}
    local idx = 0
    for l in (tostring(text):gsub("\r", "") .. "\n"):gmatch("(.-)\n") do
        idx = idx + 1
        local body = l:gsub("\t", " ")
        local stripped = stripComment(body)
        local indent = #stripped:match("^ *")
        lines[idx] = {
            indent = indent, text = stripped:sub(indent + 1), raw = body,
            blank = stripped:match("^%s*$") ~= nil or stripped:match("^%s*%-%-%-%s*$") ~= nil,
        }
    end
    local i = 1
    local anchors = {}
    local parseNode, parseSeq, parseMap

    local function skip()
        while lines[i] and lines[i].blank do i = i + 1 end
    end

    local function blockScalar(style, parentIndent)
        local out, base = {}, nil
        while lines[i] do
            local raw = lines[i].raw
            if raw:match("^%s*$") then
                out[#out + 1] = ""
            else
                local ind = #raw:match("^ *")
                if ind <= parentIndent then break end
                base = base or ind
                out[#out + 1] = raw:sub(base + 1)
            end
            i = i + 1
        end
        while #out > 0 and out[#out] == "" do out[#out] = nil end
        return table.concat(out, style == ">" and " " or "\n")
    end

    -- the value after "key:" or "- " (the line is already consumed)
    local function value(rest, indent, inMap)
        local anchor
        local a, r = rest:match("^&([%w_%-]+)%s*(.*)$")
        if a then anchor, rest = a, r end
        local v
        if rest == "" then
            skip()
            local l = lines[i]
            if l and l.indent > indent then
                v = parseNode(l.indent)
            elseif inMap and l and l.indent == indent and isSeq(l.text) then
                v = parseSeq(indent)
            end
        elseif rest:match("^[|>]") then
            v = blockScalar(rest:sub(1, 1), indent)
        elseif rest:match("^!include") then
            local tag, path = rest:match("^(!include[%w_]*)%s*(.-)%s*$")
            local p = scalar(path)
            if includeFn and type(p) == "string" then v = includeFn(tag, p) end
        elseif rest:match("^!secret") then
            v = "SECRET"
        elseif rest:sub(1, 1) == "*" then
            v = deepCopy(anchors[rest:sub(2)])
        elseif rest:sub(1, 1) == "[" or rest:sub(1, 1) == "{" then
            local buf = rest
            while not balanced(buf) and lines[i] do
                buf = buf .. " " .. lines[i].text
                i = i + 1
            end
            v = flow(buf)
        else
            local buf = rest
            while lines[i] and not lines[i].blank and lines[i].indent > indent do
                buf = buf .. " " .. lines[i].text
                i = i + 1
            end
            v = scalar(buf)
        end
        if anchor then anchors[anchor] = v end
        return v
    end

    parseNode = function(minIndent)
        skip()
        local l = lines[i]
        if not l or l.indent < minIndent then return nil end
        if isSeq(l.text) then return parseSeq(l.indent) end
        if splitKey(l.text) then return parseMap(l.indent) end
        i = i + 1
        return value(l.text, l.indent - 1, false)
    end

    parseMap = function(indent)
        local map = {}
        while true do
            skip()
            local l = lines[i]
            if not l or l.indent < indent then break end
            if l.indent > indent or isSeq(l.text) then
                if l.indent == indent then break end -- a list at this level belongs to the caller
                i = i + 1
            else
                local key, rest = splitKey(l.text)
                i = i + 1
                if key then
                    local q = unquote(key)
                    if q ~= nil then key = q end
                    local v = value(rest, indent, true)
                    if key == "<<" then
                        if type(v) == "table" then
                            for k, x in pairs(v) do if map[k] == nil then map[k] = x end end
                        end
                    elseif v ~= nil then
                        map[key] = v
                    end
                end
            end
        end
        return map
    end

    parseSeq = function(indent)
        local arr = {}
        while true do
            skip()
            local l = lines[i]
            if not l or l.indent < indent then break end
            if l.indent > indent or not isSeq(l.text) then
                if l.indent == indent then break end
                i = i + 1
            else
                local content = trim(l.text:sub(2))
                local offset = #l.text - #content
                if content == "" then
                    i = i + 1
                    skip()
                    local n = lines[i]
                    if n and n.indent > indent then arr[#arr + 1] = parseNode(n.indent) end
                elseif isSeq(content) or splitKey(content) then
                    l.indent = l.indent + offset -- the item's own lines now start at this column
                    l.text = content
                    arr[#arr + 1] = parseNode(l.indent)
                else
                    i = i + 1
                    local v = value(content, indent, false)
                    if v ~= nil then arr[#arr + 1] = v end
                end
            end
        end
        return arr
    end

    return parseNode(0)
end

--------------------------------------------------------------------------------
-- Import from GitHub: fetching
--------------------------------------------------------------------------------

local RAW_HOST = "https://raw.githubusercontent.com/"
local MAX_FILES, MAX_BYTES = 40, 400000

local function resolvePath(dir, rel)
    local parts = {}
    local whole = (dir ~= "" and (dir .. "/") or "") .. tostring(rel):gsub("^/+", "")
    for seg in whole:gmatch("[^/]+") do
        if seg == ".." then parts[#parts] = nil elseif seg ~= "." then parts[#parts + 1] = seg end
    end
    return table.concat(parts, "/")
end

local function dirname(path) return (path:match("^(.*)/[^/]*$")) or "" end

local function safePath(p) return type(p) == "string" and p ~= "" and p:match("^[%w_%.%-/]+$") ~= nil end

local ROOTS = { "ui-lovelace.yaml", "lovelace/ui-lovelace.yaml", "dashboard.yaml", "lovelace.yaml" }

--- A link to a repository, a folder or a file on GitHub -> { owner, repo, ref, files = { candidate paths } }
local function parseSource(u)
    u = trim(u)
    local owner, repo, rest = u:match("^https?://github%.com/([%w_.%-]+)/([%w_.%-]+)/?(.*)$")
    local ref, path
    if owner then
        repo = repo:gsub("%.git$", "")
        local kind, r, p = rest:match("^(%a+)/([^/]+)/?(.*)$")
        ref, path = "HEAD", ""
        if kind == "blob" or kind == "tree" then
            ref = r
            path = p
            if kind == "blob" then
                if not safePath(path) then return nil end
                return { owner = owner, repo = repo, ref = ref, files = { path } }
            end
        end
    else
        owner, repo, ref, path = u:match("^https?://raw%.githubusercontent%.com/([%w_.%-]+)/([%w_.%-]+)/([^/]+)/(.+)$")
        if not owner or not safePath(path) then return nil end
        return { owner = owner, repo = repo, ref = ref, files = { path } }
    end
    path = path:gsub("/+$", "")
    local dir = path ~= "" and (path .. "/") or ""
    local files = {}
    for _, f in ipairs(ROOTS) do
        if safePath(dir .. f) then files[#files + 1] = dir .. f end
    end
    if #files == 0 or not safePath(ref) then return nil end
    return { owner = owner, repo = repo, ref = ref, files = files }
end

local function fetchText(src, path, cb)
    plugin:httpRequest({
        url = RAW_HOST .. src.owner .. "/" .. src.repo .. "/" .. src.ref .. "/" .. path,
        method = "GET", timeout = 20000,
    }, function(resp)
        local status = tonumber(resp.status) or 0
        if resp.err or status ~= 200 or type(resp.body) ~= "string" or #resp.body > MAX_BYTES then
            cb(nil, resp.err and tostring(resp.err) or ("HTTP " .. status))
        else
            cb(resp.body)
        end
    end)
end

local function loadYamlFile(path, cache, need, depth)
    local text = cache[path]
    if text == nil then need[path] = true return nil end
    if text == false or depth > 5 then return nil end
    return parseYaml(text, function(tag, rel)
        if tag ~= "!include" then return nil end -- !include_dir_* needs a folder listing
        local p = resolvePath(dirname(path), rel)
        if not safePath(p) then return nil end
        return loadYamlFile(p, cache, need, depth + 1)
    end)
end

--- Fetches the Lovelace file and the files it includes; cb(config table, root path) or cb(nil, error)
local function fetchLovelace(src, cb)
    local cache, count = {}, 0
    local function parseAll(root)
        local rounds = 0
        local function round()
            local need = {}
            local cfg = loadYamlFile(root, cache, need, 0)
            local list = {}
            for p in pairs(need) do list[#list + 1] = p end
            table.sort(list)
            rounds = rounds + 1
            if #list == 0 or rounds > 4 or count >= MAX_FILES then
                if type(cfg) == "table" then cb(cfg, root) else cb(nil, "could not read " .. root) end
                return
            end
            local function nextFile(k)
                local p = list[k]
                if not p or count >= MAX_FILES then round() return end
                count = count + 1
                fetchText(src, p, function(text)
                    cache[p] = text or false
                    nextFile(k + 1)
                end)
            end
            nextFile(1)
        end
        round()
    end
    local function tryRoot(k)
        local p = src.files[k]
        if not p then cb(nil, "no Lovelace file found (looked for " .. table.concat(src.files, ", ") .. ")") return end
        fetchText(src, p, function(text)
            if text then
                cache[p] = text
                count = count + 1
                parseAll(p)
            else
                tryRoot(k + 1)
            end
        end)
    end
    tryRoot(1)
end

--------------------------------------------------------------------------------
-- Import from GitHub: fitting a foreign dashboard to this Home Assistant
--------------------------------------------------------------------------------

local function convertCard(card, ctx)
    if type(card) ~= "table" then return nil end
    local t = tostring(card.type or "")
    if t == "" then return nil end
    if t:match("^custom:") then
        ctx.custom[t] = (ctx.custom[t] or 0) + 1
        return nil
    end
    if type(card.cards) == "table" then
        local kept = {}
        for _, c in ipairs(card.cards) do
            local k = convertCard(c, ctx)
            if k then kept[#kept + 1] = k end
        end
        if #kept == 0 then return nil end
        card.cards = kept
    end
    if card.card ~= nil then
        local k = convertCard(card.card, ctx)
        if not k then return nil end
        card.card = k
    end
    if type(card.conditions) == "table" then
        for _, cond in ipairs(card.conditions) do
            if type(cond) == "table" and type(cond.entity) == "string" then
                local e = ctx.resolve(cond.entity)
                if not e then return nil end
                cond.entity = e
            end
        end
    end
    if type(card.entity) == "string" then
        local e = ctx.resolve(card.entity)
        if not e then return nil end
        card.entity = e
    end
    if type(card.entities) == "table" then
        local rows, real = {}, 0
        for _, r in ipairs(card.entities) do
            if type(r) == "string" then
                local e = ctx.resolve(r)
                if e then rows[#rows + 1] = e real = real + 1 end
            elseif type(r) == "table" then
                if type(r.entity) == "string" then
                    local e = ctx.resolve(r.entity)
                    if e then r.entity = e rows[#rows + 1] = r real = real + 1 end
                else
                    rows[#rows + 1] = r
                end
            end
        end
        if real == 0 then return nil end
        card.entities = rows
    end
    return card
end

local function convertCards(list, ctx)
    local kept = {}
    for _, c in ipairs(type(list) == "table" and list or {}) do
        ctx.total = ctx.total + 1
        local k = convertCard(c, ctx)
        if k then kept[#kept + 1] = k ctx.kept = ctx.kept + 1 end
    end
    return kept
end

--- A Lovelace configuration from somewhere else, fitted to the entities this Home Assistant has.
-- cards of custom types, and cards of entities that do not exist (after the user's map) are dropped
-- @return table|nil config, table report { total, kept, missing = { id = true }, custom = { type = count } }
local function convertLovelace(cfg, exists, map, title)
    if type(cfg) ~= "table" then return nil end
    local views = cfg.views
    if views == nil and #cfg > 0 then views = cfg end
    if views == nil and type(cfg.cards) == "table" then views = { cfg } end
    if type(views) ~= "table" then return nil end
    local ctx = { total = 0, kept = 0, missing = {}, custom = {} }
    ctx.resolve = function(id)
        local e = map[id] or id
        if exists[e] then return e end
        ctx.missing[id] = true
        return nil
    end
    local out = {}
    for n, v in ipairs(views) do
        if type(v) == "table" then
            v.layout, v.visible, v.theme, v.background = nil, nil, nil, nil
            if tostring(v.type or ""):match("^custom:") then v.type = nil end
            if type(v.badges) == "table" then
                local b = {}
                for _, x in ipairs(v.badges) do
                    local id = type(x) == "string" and x or (type(x) == "table" and x.entity) or nil
                    if type(id) == "string" then
                        local e = ctx.resolve(id)
                        if e then b[#b + 1] = type(x) == "string" and e or x end
                    end
                end
                v.badges = #b > 0 and b or nil
            end
            local has = false
            if type(v.cards) == "table" then
                v.cards = convertCards(v.cards, ctx)
                has = #v.cards > 0
                if not has then v.cards = nil end
            end
            if type(v.sections) == "table" then
                local secs = {}
                for _, s in ipairs(v.sections) do
                    if type(s) == "table" and type(s.cards) == "table" then
                        s.cards = convertCards(s.cards, ctx)
                        if #s.cards > 0 then secs[#secs + 1] = s end
                    end
                end
                v.sections = #secs > 0 and secs or nil
                has = has or v.sections ~= nil
            end
            if has then
                v.title = isset(v.title) and v.title or ("Widok " .. n)
                out[#out + 1] = v
            end
        end
    end
    if #out == 0 then return nil, ctx end

    local lines = { "## Raport importu", "",
        "Przeniesiono kart: **" .. ctx.kept .. "** z " .. ctx.total .. ". Reszta nie pasuje do tego Home Assistanta." }
    local custom = sortedKeys(ctx.custom)
    if #custom > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "**Pominięte karty niestandardowe** (zainstaluj je w HACS, jeśli chcesz je mieć, i dodaj ręcznie w osobnym dashboardzie):"
        for _, t in ipairs(custom) do lines[#lines + 1] = "- `" .. t .. "`: " .. ctx.custom[t] end
    end
    local missing = sortedKeys(ctx.missing)
    if #missing > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "**Encje, których nie ma w Twoim Home Assistancie** (" .. #missing .. "). "
            .. "Karty z nimi pominięto. Żeby je przenieść, wpisz zamienniki w ustawieniu „Zamiana encji” w formie `stara=nowa`:"
        for k = 1, math.min(#missing, 40) do lines[#lines + 1] = "- `" .. missing[k] .. "`" end
        if #missing > 40 then lines[#lines + 1] = "- … i " .. (#missing - 40) .. " więcej" end
    end
    out[#out + 1] = { title = "Raport", path = "raport-importu", icon = "mdi:clipboard-text",
        cards = { { type = "markdown", content = table.concat(lines, "\n") } } }
    return { title = title, views = out }, ctx
end

--------------------------------------------------------------------------------
-- Running
--------------------------------------------------------------------------------

--- Asks Home Assistant's REST API first: it tells apart a wrong address, a refused token and a closed WebSocket.
local function checkHttp(base, token, cb)
    plugin:httpRequest({
        url = base .. "/api/", method = "GET", timeout = 10000,
        headers = { Authorization = plugin:bearerAuth(token) },
    }, function(resp)
        local status = tonumber(resp.status) or 0
        if resp.err then
            cb(false, "Home Assistant does not answer at " .. base .. " (" .. tostring(resp.err)
                .. "). Check the address and port; use the IP instead of homeassistant.local, which often does not resolve in vclu")
        elseif status == 401 or status == 403 then
            cb(false, "Home Assistant refused the token (HTTP " .. status .. "): create a new long-lived token and save the settings")
        elseif status < 200 or status >= 300 then
            cb(false, "Home Assistant answered HTTP " .. status .. " at " .. base .. "/api/: is this the address of Home Assistant itself?")
        else
            cb(true)
        end
    end)
end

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

    checkHttp(base, token, function(ok, why)
      if not ok then finish(false, why) return end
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
    end)
end

local importing = false
local lastImportHash = nil

local function runImport(force, done)
    if settings.importUrl == "" then
        if done then done(true, "") end
        return
    end
    if importing then
        if done then done(false, "import already running") end
        return
    end
    local src = parseSource(settings.importUrl)
    local base, token = baseUrl(), plugin:secret("token")
    local problem
    if not src then problem = "Unrecognised GitHub link: give a repository, a folder or a file, e.g. https://github.com/owner/repo"
    elseif not base or type(token) ~= "string" or token == "" then problem = "Enter the address of Home Assistant and a long-lived access token" end
    if problem then
        plugin:log("warn", problem)
        if done then done(false, problem) end
        return
    end
    importing = true
    local sess, timer
    local function finish(ok, msg)
        if timer then plugin:clearTimer(timer) timer = nil end
        importing = false
        if sess then local s = sess sess = nil s:close() end
        plugin:log(ok and "info" or "warn", msg)
        if done then done(ok, msg) end
    end
    timer = plugin:setTimeout(RUN_TIMEOUT * 2, function()
        timer = nil
        finish(false, "Import: no answer in time")
    end)
    fetchLovelace(src, function(cfg, root)
        if type(cfg) ~= "table" then finish(false, "GitHub: " .. tostring(root)) return end
        openSession(base, token, function(s, err)
            if not s then finish(false, "Home Assistant: " .. tostring(err)) return end
            sess = s
            s:request({ type = "get_states" }, function(states, e1)
                if e1 then finish(false, "states: " .. tostring(e1)) return end
                s:request({ type = "lovelace/dashboards/list" }, function(list, e2)
                    if e2 then finish(false, "dashboards: " .. tostring(e2) .. " (the token must belong to an administrator)") return end
                    local exists = {}
                    for _, st in ipairs(type(states) == "table" and states or {}) do
                        if isset(st.entity_id) then exists[st.entity_id] = true end
                    end
                    local config, report = convertLovelace(cfg, exists, settings.importMap, settings.importTitle)
                    if not config then
                        finish(false, "Import: nothing from " .. root .. " fits this Home Assistant (custom cards: "
                            .. #sortedKeys(report and report.custom or {}) .. ", missing entities: "
                            .. #sortedKeys(report and report.missing or {}) .. "). Set \"Entity map\" in the settings")
                        return
                    end
                    local hash = hashOf(JSON:encode(config))
                    local existing
                    for _, d in ipairs(type(list) == "table" and list or {}) do
                        if d.url_path == settings.importPath then existing = d end
                    end
                    if existing and not force and hash == lastImportHash then finish(true, "Import unchanged") return end
                    local function save()
                        s:request({ type = "lovelace/config/save", url_path = settings.importPath, config = config }, function(_, e)
                            if e then finish(false, "saving the import: " .. tostring(e)) return end
                            lastImportHash = hash
                            finish(true, string.format("Import \"%s\" ready: %d of %d cards from %s (%s/%s)",
                                settings.importTitle, report.kept, report.total, root, base, settings.importPath))
                        end)
                    end
                    if existing then
                        save()
                    else
                        s:request({
                            type = "lovelace/dashboards/create", url_path = settings.importPath, title = settings.importTitle,
                            icon = "mdi:github", show_in_sidebar = true, require_admin = false,
                        }, function(_, e)
                            if e then finish(false, "creating the import dashboard: " .. tostring(e)) return end
                            save()
                        end)
                    end
                end)
            end)
        end)
    end)
end

local function buildAll(force, done)
    run(force, function(ok, msg)
        runImport(force, function(ok2, msg2)
            if done then done(ok and ok2, (msg2 and msg2 ~= "") and (tostring(msg) .. "; " .. msg2) or msg) end
        end)
    end)
end

local function schedule()
    if timers.periodic then plugin:clearTimer(timers.periodic) timers.periodic = nil end
    if settings.interval <= 0 then return end
    timers.periodic = plugin:setTimeout(settings.interval * 3600 * 1000, function()
        timers.periodic = nil
        buildAll(false, function() schedule() end)
    end)
end

--- Builds the dashboard now (also what the "build" action does).
-- @param done function|nil called with (true, text) or (false, text)
function plugin:build(done)
    buildAll(true, done)
end

if type(plugin.action) == "function" then
    plugin:action("build", function()
        if running then return nil, "Już trwa budowanie dashboardu" end
        buildAll(true)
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
    lastHash, lastImportHash = nil, nil
    settings.importUrl = trim(cfg.importUrl)
    settings.importTitle = trim(cfg.importTitle) ~= "" and trim(cfg.importTitle) or "Import z GitHub"
    local ipath = trim(cfg.importPath):lower()
    if not (ipath:match("^[a-z0-9_%-]+$") and ipath:find("-", 1, true)) or ipath == settings.path then ipath = "vclu-import" end
    settings.importPath = ipath
    settings.importMap = {}
    for pair in tostring(cfg.importMap or ""):gmatch("[^,;\n]+") do
        local from, to = pair:match("^%s*([%w_]+%.[%w_]+)%s*=%s*([%w_]+%.[%w_]+)%s*$")
        if from then settings.importMap[from] = to end
    end
    if settings.onStart then
        timers.start = plugin:setTimeout(15000, function()
            timers.start = nil
            buildAll(true, function() schedule() end)
        end)
    else
        schedule()
    end
end)

plugin:onCleanup(function()
    for _, t in pairs(timers) do plugin:clearTimer(t) end
    timers = {}
end)
