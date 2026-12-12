--[[
    OM: odczyt i zapis CLU (@vonxavier/om, Plugin API 2)

    Robi z vCLU to, co Object Manager robi z CLU na poziomie plików i ramek, ale bez Javy:
      - czyta pliki konfiguracji z CLU przez TFTP (MAIN.LUA, OM.LUA, USER.LUA, CONFIG.JSON...),
        po wcześniejszym req_start_ftp, i trzyma wersje w magazynie pluginu;
      - wykrywa, że ktoś zmienił projekt (suma SHA-256 pliku inna niż w poprzedniej kopii);
      - pokazuje plik z kopii i różnice (diff) między kopiami albo kopią a stanem na żywo;
      - wgrywa pliki z kopii z powrotem: kopia bezpieczeństwa, req_start_ftp, TFTP put,
        odczyt kontrolny, opcjonalnie req_reset (tylko gdy w ustawieniach włączono zapis);
      - pyta CLU o firmware, czyta i ustawia zmienne użytkownika, wykonuje wyrażenie Lua;
      - wykrywa CLU w sieci (dscvr), jeśli podasz klucz rozgłoszeniowy.

    Uprawnienia: clu (UDP 1234 + szyfr CLU z kluczem, który podaje użytkownik) i tftp.
    Pluginu nie wiążą żadne klucze Grentona: klucz i IV projektu wpisujesz w ustawieniach.

    Ramki (jak w vCLU, pkg/commands):
        zapytanie  req:<IP vCLU>:<sesja 8 hex>:<wyrażenie>\r\n   (CLU dokleja return samo)
        odpowiedź  resp:<IP CLU>:<sesja>:<wynik>
        TFTP       req_start_ftp\r\n -> resp:OK
        restart    req_reset:<IP vCLU>\r\n -> resp_reset:<IP CLU>
        wykrywanie dscvr -> dscvr:<ip>:<serial>:<mac>:<hw>:<hwver>:<fw>:<fwver>

    Akcje sieciowe działają w tle (kolejka, jedno zadanie naraz) i oddają numer zadania;
    wynik daje akcja job.
]]

local VERSION = "0.1.0"

local plugin = Plugin:new("om", {
    name = "OM: odczyt i zapis CLU",
    version = VERSION,
    description = "Read and write CLU configuration over raw frames and TFTP"
})
if type(plugin.grentonSocket) ~= "function" or type(plugin.tftp) ~= "function" then
    error("@vonxavier/om needs vclu 1.14 or newer", 0)
end

--------------------------------------------------------------------------------
-- Stałe i stan
--------------------------------------------------------------------------------

local CLU_PORT = 1234
local MAX_FRAME = 1472            -- bajtów: jeden pakiet Ethernet bez fragmentów, większy CLU gubi
local JOB_LIMIT = 30
local JOB_TIMEOUT = 180           -- s: zadanie bez końca jest przerywane
local DEFAULT_FILES = "MAIN.LUA,OM.LUA,USER.LUA,CONFIG.JSON,config.txt"
local DIFF_MAX_LINES = 300
local DIFF_DP_MAX = 700           -- tyle linii z każdej strony po obcięciu wspólnych końców
local SHOW_MAX_CHARS = 6000

local S = {
    host = "", write = false, drive = "a:\\", files = {}, timeout = 4, keep = 10,
    maxBytes = 16 * 1024 * 1024, autoHours = 0,
}
local rows, order = {}, {}        -- klucz -> CLU, kolejność
local closing = false
local sock, sockErr = nil, nil
local projectCipher, projectErr = nil, nil
local bcastCipher = nil
local waiters = {}
local queue, busy = {}, false
local jobs, jobSeq = {}, 0
local sessionCounter = 0
local sessionBase = 0
local lastAuto = 0
local buildDashboard = nil
local ui = { clu = nil, file = "OM.LUA", snap = "latest", rows = {}, title = "", page = 1, kind = nil }
local refreshPending = false
--------------------------------------------------------------------------------
-- Pomocnicze
--------------------------------------------------------------------------------

local timerFnFirst, intervalFnFirst = false, false
local function after(ms, fn)
    if not timerFnFirst then
        local ok, id = pcall(plugin.setTimeout, plugin, ms, fn)
        if ok then return id end
        timerFnFirst = true
    end
    return plugin:setTimeout(fn, ms)
end
local function every(ms, fn)
    if not intervalFnFirst then
        local ok, id = pcall(plugin.setInterval, plugin, ms, fn)
        if ok then return id end
        intervalFnFirst = true
    end
    return plugin:setInterval(fn, ms)
end
local function cancel(id) if id then pcall(plugin.clearTimer, plugin, id) end end
-- Opcje wyboru wersji są stałe w chwili budowy dashboardu, więc po zmianie listy wersji budujemy go na nowo
local function refreshUI()
    if refreshPending or closing then return end
    refreshPending = true
    after(200, function()
        refreshPending = false
        if buildDashboard and not closing then buildDashboard() end
    end)
end


local function log(level, text) plugin:log(level, text) end
local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end
local function num(x, default)
    local n = tonumber(x)
    if n == nil then return default end
    return n
end
local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end

local function slug(s)
    s = tostring(s or ""):lower()
    s = s:gsub("ą", "a"):gsub("ć", "c"):gsub("ę", "e"):gsub("ł", "l"):gsub("ń", "n")
        :gsub("ó", "o"):gsub("ś", "s"):gsub("ź", "z"):gsub("ż", "z")
    s = s:gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if s == "" then s = "clu" end
    return s
end

local function validIP(ip)
    local a, b, c, d = tostring(ip or ""):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
    if not a then return false end
    for _, v in ipairs({ a, b, c, d }) do if tonumber(v) > 255 then return false end end
    return true
end

local function nowSeconds()
    local ok, t = pcall(os.time)
    if ok and type(t) == "number" then return t end
    return 0
end

local function stamp(t)
    local ok, s = pcall(os.date, "%Y%m%d-%H%M%S", t)
    if ok and type(s) == "string" then return s end
    return tostring(t)
end

local function human(t)
    if not t or t == 0 then return "brak" end
    local ok, s = pcall(os.date, "%Y-%m-%d %H:%M", t)
    if ok and type(s) == "string" then return s end
    return tostring(t)
end

local function sha(bytes) return Crypto.toHex(Crypto.sha256(bytes)) end
local function b64(bytes) return Crypto.toBase64(bytes) end
local function unb64(s) return Crypto.fromBase64(s) end

local function isText(bytes)
    if bytes:find("%z") then return false end
    local bad = 0
    local n = math.min(#bytes, 4096)
    for i = 1, n do
        local c = bytes:byte(i)
        if c < 9 or (c > 13 and c < 32) then bad = bad + 1 end
    end
    return bad * 50 < math.max(n, 1)
end

local function bytesText(n)
    if n >= 1048576 then return string.format("%.1f MB", n / 1048576) end
    if n >= 1024 then return string.format("%.1f kB", n / 1024) end
    return n .. " B"
end

-- Klucz z formularza: 32 znaki hex zamieniamy na 16 bajtów, resztę (base64, surowe) bierze szyfr
local function normKey(s)
    s = trim(s)
    if s == "" then return nil end
    if #s == 32 and s:match("^%x+$") then
        local ok, raw = pcall(Crypto.fromHex, s)
        if ok and raw then return raw end
    end
    return s
end

local function splitList(s)
    local out, seen = {}, {}
    for item in tostring(s or ""):gmatch("[^,;%s]+") do
        local key = item:lower()
        if not seen[key] then
            seen[key] = true
            out[#out + 1] = item
        end
    end
    return out
end

--------------------------------------------------------------------------------
-- Gniazdo UDP, szyfr i oczekiwanie na odpowiedzi
--------------------------------------------------------------------------------

local handleDatagram

local function openSocket()
    if sock then return sock end
    local s, err = plugin:grentonSocket()
    if not s then
        sockErr = tostring(err or "nie udało się otworzyć gniazda UDP (brak zgody clu w panelu?)")
        return nil, sockErr
    end
    sockErr = nil
    s:onReceive(function(bytes, ip, port) handleDatagram(bytes, ip, port) end)
    sock = s
    return sock
end

local function closeSocket()
    if sock then pcall(sock.close, sock) end
    sock = nil
end

local function makeCipher(key, iv)
    local k, v = normKey(key), normKey(iv)
    if not k or not v then return nil, "brak klucza albo IV" end
    local ok, c = pcall(plugin.grentonCipher, plugin, k, v)
    if not ok then return nil, tostring(c) end
    return c
end

local function removeWaiter(w)
    for i, x in ipairs(waiters) do
        if x == w then table.remove(waiters, i) break end
    end
    cancel(w.timer)
end

handleDatagram = function(bytes, ip, port)
    local list = {}
    for i, w in ipairs(waiters) do list[i] = w end
    for _, w in ipairs(list) do
        if w.ip == nil or w.ip == ip then
            local plain = w.cipher:decrypt(bytes)
            if plain then
                local ok, matched, value = pcall(w.match, plain, ip)
                if ok and matched then
                    if not w.multi then removeWaiter(w) end
                    w.cb(value, ip)
                    if not w.multi then break end
                end
            end
        end
    end
end

local function nextSession()
    sessionCounter = sessionCounter + 1
    return string.format("%08x", (sessionBase + sessionCounter) % 0xFFFFFFFF)
end

-- Wysyła ramkę zaszyfrowaną c do ip:1234 i czeka na odpowiedź, którą rozpozna match(plain)
-- (true, wartość). tries prób co perTry sekund. cb(wartość) albo cb(nil, błąd).
local function request(ip, c, plain, match, tries, cb)
    local s, serr = openSocket()
    if not s then return cb(nil, serr) end
    local enc, err = c:encrypt(plain)
    if not enc then return cb(nil, "szyfrowanie: " .. tostring(err)) end
    if #enc > MAX_FRAME then
        return cb(nil, "ramka za długa dla CLU (" .. #enc .. " B, najwyżej " .. MAX_FRAME .. ")")
    end
    local attempt = 0
    local w = { ip = ip, cipher = c, match = match }
    w.cb = function(value) cb(value) end
    waiters[#waiters + 1] = w
    local function try()
        if closing then removeWaiter(w) return end
        attempt = attempt + 1
        local ok, sendErr = s:send(ip, CLU_PORT, enc)
        if ok == nil and sendErr ~= nil then
            removeWaiter(w)
            return cb(nil, "wysyłanie do " .. ip .. ": " .. tostring(sendErr))
        end
        w.timer = after(S.timeout * 1000, function()
            if attempt < tries then
                try()
            else
                removeWaiter(w)
                cb(nil, "CLU " .. ip .. " nie odpowiedziało w " .. S.timeout * tries .. " s (adres, klucz i IV projektu, firewall?)")
            end
        end)
    end
    try()
end

local function needProject()
    if projectCipher then return projectCipher end
    return nil, "klucz i IV projektu: " .. tostring(projectErr or "uzupełnij w ustawieniach")
end

local function needHost()
    if validIP(S.host) then return S.host end
    return nil, "ustawienie 'Adres IP tego serwera vCLU' jest puste albo błędne"
end

-- Wyrażenie Lua na CLU; cb(wynik tekstem) albo cb(nil, błąd)
local function script(row, expr, tries, cb)
    local c, err = needProject()
    if not c then return cb(nil, err) end
    local host, herr = needHost()
    if not host then return cb(nil, herr) end
    local session = nextSession()
    local frame = string.format("req:%s:%s:%s\r\n", host, session, expr)
    request(row.host, c, frame, function(plain)
        local sess, result = plain:match("^resp:[^:]*:(%x+):(.*)$")
        if sess == session then return true, (result:gsub("[\r\n]+$", "")) end
        return false
    end, tries, cb)
end

local function startFtp(row, cb)
    local c, err = needProject()
    if not c then return cb(nil, err) end
    request(row.host, c, "req_start_ftp\r\n", function(plain)
        if plain:match("^resp:OK") then return true, true end
        return false
    end, 2, cb)
end

local function resetClu(row, cb)
    local c, err = needProject()
    if not c then return cb(nil, err) end
    local host, herr = needHost()
    if not host then return cb(nil, herr) end
    request(row.host, c, "req_reset:" .. host .. "\r\n", function(plain)
        if plain:match("^resp_reset:") then return true, true end
        return false
    end, 1, cb)
end

--------------------------------------------------------------------------------
-- TFTP
--------------------------------------------------------------------------------

local function tftpNames(row, name)
    local names = {}
    local drive = S.drive
    if drive ~= "" then names[#names + 1] = drive .. name end
    names[#names + 1] = name
    if row.style == 2 then names[1], names[2] = names[2], names[1] end
    if #names == 2 and names[1] == names[2] then names[2] = nil end
    return names
end

-- Czyta plik; cb(bytes) albo cb(nil, błąd). Próbuje przedrostka dysku i samej nazwy.
local function tftpGet(row, name, cb)
    local client = plugin:tftp(row.host)
    local names = tftpNames(row, name)
    local lastErr
    local function try(i)
        if i > #names then return cb(nil, tostring(lastErr or "brak pliku")) end
        client:get(names[i], function(bytes, err)
            if closing then return end
            if bytes then
                if names[i] == name and S.drive ~= "" then row.style = 2 elseif i == 1 then row.style = 1 end
                return cb(bytes)
            end
            lastErr = err
            try(i + 1)
        end)
    end
    try(1)
end

local function tftpPut(row, name, bytes, cb)
    local client = plugin:tftp(row.host)
    local names = tftpNames(row, name)
    local lastErr
    local function try(i)
        if i > #names then return cb(nil, tostring(lastErr or "zapis nieudany")) end
        client:put(names[i], bytes, function(ok, err)
            if closing then return end
            if ok then return cb(true) end
            lastErr = err
            try(i + 1)
        end)
    end
    try(1)
end

--------------------------------------------------------------------------------
-- Kopie: indeks i pliki w magazynie pluginu
--------------------------------------------------------------------------------

local function idxKey(row) return "idx:" .. row.key end
local function bkKey(row, id) return "bk:" .. row.key .. ":" .. id end

local function loadIndex(row)
    local idx = plugin:kvGet(idxKey(row), nil)
    if type(idx) ~= "table" then return {} end
    return idx
end

local function saveIndex(row, idx)
    local ok, err = plugin:kvSet(idxKey(row), idx)
    if not ok then log("warn", "indeks kopii " .. row.key .. ": " .. tostring(err)) end
end

local function totalBytes()
    local total = 0
    for _, row in pairs(rows) do
        for _, e in ipairs(loadIndex(row)) do total = total + (e.bytes or 0) end
    end
    return total
end

local function dropSnapshot(row, idx, pos)
    local e = table.remove(idx, pos)
    if e then plugin:kvDelete(bkKey(row, e.id)) end
end

-- Zostaje keep najnowszych kopii, potem kasujemy najstarsze, aż mieszczą się w limicie
local function prune(row, keep)
    local idx = loadIndex(row)
    while #idx > keep do dropSnapshot(row, idx, 1) end
    saveIndex(row, idx)
    refreshUI()
end

local function enforceLimit()
    local guard = 0
    while totalBytes() > S.maxBytes and guard < 500 do
        guard = guard + 1
        local victim, victimAt
        for _, row in pairs(rows) do
            local idx = loadIndex(row)
            if #idx > 1 and (not victimAt or (idx[1].at or 0) < victimAt) then victim, victimAt = row, idx[1].at or 0 end
        end
        if not victim then break end
        local idx = loadIndex(victim)
        dropSnapshot(victim, idx, 1)
        saveIndex(victim, idx)
        log("warn", "limit pamięci kopii: usunięto najstarszą kopię " .. victim.name)
    end
end

local function findSnapshot(row, id)
    local idx = loadIndex(row)
    if id == nil or id == "" or id == "latest" or id == "najnowsza" then return idx[#idx], idx end
    id = tostring(id)
    for _, e in ipairs(idx) do
        if e.id == id then return e, idx end
    end
    for _, e in ipairs(idx) do
        if e.id:find(id, 1, true) == 1 then return e, idx end
    end
    return nil, idx
end

local function loadFiles(row, entry)
    local data = plugin:kvGet(bkKey(row, entry.id), nil)
    local out = {}
    if type(data) == "table" and type(data.files) == "table" then
        for name, enc in pairs(data.files) do
            local raw = unb64(enc)
            if raw then out[name] = raw end
        end
    end
    return out
end

local function storeSnapshot(row, files, label, changedText)
    local at = nowSeconds()
    local id = stamp(at)
    local idx = loadIndex(row)
    local taken = {}
    for _, e in ipairs(idx) do taken[e.id] = true end
    while taken[id] do id = id .. "b" end
    local meta, stored, bytes = {}, {}, 0
    for name, raw in pairs(files) do
        meta[name] = { size = #raw, sha = sha(raw) }
        stored[name] = b64(raw)
        bytes = bytes + #raw
    end
    local ok, err = plugin:kvSet(bkKey(row, id), { files = stored })
    if not ok then return nil, "zapis kopii: " .. tostring(err) end
    idx[#idx + 1] = { id = id, at = at, label = label or "", files = meta, bytes = bytes, changed = changedText or "" }
    saveIndex(row, idx)
    prune(row, S.keep)
    enforceLimit()
    refreshUI()
    return idx[#idx]
end

local function changedBetween(prev, files)
    local changed = {}
    local seen = {}
    for name, raw in pairs(files) do
        seen[name] = true
        local old = prev and prev.files and prev.files[name]
        if not old then
            changed[#changed + 1] = name .. " (nowy)"
        elseif old.sha ~= sha(raw) then
            changed[#changed + 1] = name
        end
    end
    if prev and prev.files then
        for name in pairs(prev.files) do
            if not seen[name] then changed[#changed + 1] = name .. " (zniknął)" end
        end
    end
    table.sort(changed)
    return changed
end

--------------------------------------------------------------------------------
-- Diff linii
--------------------------------------------------------------------------------

local function splitLines(s)
    local lines = {}
    s = s:gsub("\r\n", "\n"):gsub("\r", "\n")
    local pos = 1
    while pos <= #s do
        local nl = s:find("\n", pos, true)
        if nl then
            lines[#lines + 1] = s:sub(pos, nl - 1)
            pos = nl + 1
        else
            lines[#lines + 1] = s:sub(pos)
            break
        end
    end
    return lines
end

-- Zwraca listę {op=" "|"-"|"+", text=} dla dwóch tablic linii
local function diffOps(a, b)
    local n, m = #a, #b
    local lo = 1
    while lo <= n and lo <= m and a[lo] == b[lo] do lo = lo + 1 end
    local hiA, hiB = n, m
    while hiA >= lo and hiB >= lo and a[hiA] == b[hiB] do hiA, hiB = hiA - 1, hiB - 1 end
    local ops = {}
    for i = 1, lo - 1 do ops[#ops + 1] = { op = " ", text = a[i] } end
    local la, lb = hiA - lo + 1, hiB - lo + 1
    if la > DIFF_DP_MAX or lb > DIFF_DP_MAX then
        -- za duży obszar na LCS: pokazujemy go jako jeden blok zmiany
        for i = lo, hiA do ops[#ops + 1] = { op = "-", text = a[i] } end
        for j = lo, hiB do ops[#ops + 1] = { op = "+", text = b[j] } end
    else
        local t = {}
        for i = 0, la do
            t[i] = {}
            for j = 0, lb do t[i][j] = 0 end
        end
        for i = la - 1, 0, -1 do
            for j = lb - 1, 0, -1 do
                if a[lo + i] == b[lo + j] then
                    t[i][j] = t[i + 1][j + 1] + 1
                else
                    t[i][j] = math.max(t[i + 1][j], t[i][j + 1])
                end
            end
        end
        local i, j = 0, 0
        while i < la and j < lb do
            if a[lo + i] == b[lo + j] then
                ops[#ops + 1] = { op = " ", text = a[lo + i] }
                i, j = i + 1, j + 1
            elseif t[i + 1][j] >= t[i][j + 1] then
                ops[#ops + 1] = { op = "-", text = a[lo + i] }
                i = i + 1
            else
                ops[#ops + 1] = { op = "+", text = b[lo + j] }
                j = j + 1
            end
        end
        while i < la do ops[#ops + 1] = { op = "-", text = a[lo + i] } i = i + 1 end
        while j < lb do ops[#ops + 1] = { op = "+", text = b[lo + j] } j = j + 1 end
    end
    for i = hiA + 1, n do ops[#ops + 1] = { op = " ", text = a[i] } end
    return ops
end

-- Wiersze różnic z 2 liniami kontekstu ({op, text}); nil gdy pliki są takie same
local function diffRows(oldText, newText)
    local ops = diffOps(splitLines(oldText), splitLines(newText))
    local changes = 0
    for _, o in ipairs(ops) do if o.op ~= " " then changes = changes + 1 end end
    if changes == 0 then return nil, 0 end
    local keep = {}
    for i, o in ipairs(ops) do
        if o.op ~= " " then
            for k = math.max(1, i - 2), math.min(#ops, i + 2) do keep[k] = true end
        end
    end
    local out, last = {}, 0
    for i, o in ipairs(ops) do
        if keep[i] then
            if last ~= 0 and i > last + 1 then out[#out + 1] = { op = ".", text = "..." } end
            out[#out + 1] = { op = o.op, text = o.text }
            last = i
        end
        if #out >= DIFF_MAX_LINES then
            out[#out + 1] = { op = ".", text = "... (obcięto, zmian razem: " .. changes .. ")" }
            break
        end
    end
    return out, changes
end

-- Tekst różnic jak w diff -u; nil gdy pliki są takie same
local function unifiedDiff(oldText, newText)
    local rowsOut, changes = diffRows(oldText, newText)
    if not rowsOut then return nil, 0 end
    local lines = {}
    for i, r in ipairs(rowsOut) do lines[i] = r.op == "." and r.text or (r.op .. " " .. r.text) end
    return table.concat(lines, "\n"), changes
end

--------------------------------------------------------------------------------
-- Zadania (kolejka, jedno naraz)
--------------------------------------------------------------------------------

local function trimJobs()
    local ids = {}
    for id in pairs(jobs) do ids[#ids + 1] = id end
    table.sort(ids)
    while #ids > JOB_LIMIT do jobs[table.remove(ids, 1)] = nil end
end

local pump

local function finish(job, result, err)
    if job.state == "done" or job.state == "failed" then return end
    cancel(job.timer)
    if err then
        job.state, job.error = "failed", tostring(err)
        if job.row then job.row.lastError = job.error end
    else
        job.state, job.result = "done", result
        if job.row then job.row.lastError = nil end
    end
    job.endedAt = nowSeconds()
    busy = false
    if job.cb then pcall(job.cb, result, err) end
    after(0, pump)
end

pump = function()
    if busy or closing then return end
    local job = table.remove(queue, 1)
    if not job then return end
    busy = true
    job.state = "running"
    job.timer = after(JOB_TIMEOUT * 1000, function() finish(job, nil, "przekroczono czas zadania " .. JOB_TIMEOUT .. " s") end)
    local ok, err = pcall(job.fn, function(result, e) finish(job, result, e) end)
    if not ok then finish(job, nil, tostring(err)) end
end

local function submit(op, row, fn, cb)
    jobSeq = jobSeq + 1
    local job = { id = jobSeq, op = op, clu = row and row.name or nil, row = row, fn = fn, cb = cb,
        state = "queued", at = nowSeconds() }
    jobs[job.id] = job
    trimJobs()
    queue[#queue + 1] = job
    after(0, pump)
    return job.id
end

local function jobView(job)
    return { id = job.id, op = job.op, clu = job.clu, state = job.state, result = job.result,
        error = job.error, started = human(job.at) }
end

--------------------------------------------------------------------------------
-- Operacje
--------------------------------------------------------------------------------

local function fileList(row)
    local list = splitList(row.files ~= "" and row.files or S.files_text)
    if #list == 0 then list = splitList(DEFAULT_FILES) end
    return list
end

-- Czyta wszystkie pliki z listy; cb(files, missing) albo cb(nil, nil, błąd)
local function readAll(row, names, cb)
    local files, missing, errors = {}, {}, {}
    local function step(i)
        if closing then return end
        if i > #names then
            local count = 0
            for _ in pairs(files) do count = count + 1 end
            if count == 0 then
                return cb(nil, nil, "żaden plik nie został odczytany: " .. (errors[1] or "brak odpowiedzi TFTP"))
            end
            return cb(files, missing)
        end
        tftpGet(row, names[i], function(bytes, err)
            if bytes then
                files[names[i]] = bytes
            else
                missing[#missing + 1] = names[i]
                errors[#errors + 1] = names[i] .. ": " .. tostring(err)
            end
            step(i + 1)
        end)
    end
    startFtp(row, function(_, err)
        if err then log("warn", row.name .. ": req_start_ftp: " .. tostring(err) .. " (próbuję TFTP mimo to)") end
        step(1)
    end)
end

local function opBackup(row, force, label, done)
    local names = fileList(row)
    readAll(row, names, function(files, missing, err)
        if not files then return done(nil, err) end
        local prev = loadIndex(row)
        prev = prev[#prev]
        local changed = changedBetween(prev, files)
        row.lastCheck = nowSeconds()
        local result = { clu = row.name, files = {}, missing = missing, changed = changed }
        for name, raw in pairs(files) do result.files[name] = { size = #raw, sha = sha(raw):sub(1, 12) } end
        if #changed == 0 and not force and prev then
            result.stored = false
            result.note = "bez zmian od kopii " .. prev.id
            row.msg = "bez zmian (" .. human(row.lastCheck) .. ")"
            return done(result)
        end
        local entry, serr = storeSnapshot(row, files, label, prev and #changed > 0 and table.concat(changed, ", ") or "")
        if not entry then return done(nil, serr) end
        row.lastBackup = entry.at
        result.stored, result.snapshot = true, entry.id
        if prev and #changed > 0 then
            row.lastChange = entry.at
            row.lastChangeFiles = table.concat(changed, ", ")
            log("info", row.name .. ": zmiana konfiguracji na CLU: " .. row.lastChangeFiles)
            pcall(plugin.emit, plugin, "config_changed", { clu = row.name, snapshot = entry.id, files = changed })
        end
        row.msg = "kopia " .. entry.id .. (#changed > 0 and prev and (", zmiany: " .. table.concat(changed, ", ")) or "")
        done(result)
    end)
end

local function opInfo(row, done)
    if row.id == "" then return done(nil, "CLU " .. row.name .. " nie ma id (np. CLU221000290) w konfiguracji") end
    local t0 = os.clock()
    script(row, row.id .. ":get(17)", 2, function(result, err)
        if err then return done(nil, err) end
        row.firmware = result
        done({ clu = row.name, firmware = result, ms = math.floor((os.clock() - t0) * 1000) })
    end)
end

-- Odczyt na żywo jednego pliku, do diffu
local function opLiveFile(row, name, done)
    startFtp(row, function()
        tftpGet(row, name, function(bytes, err)
            if not bytes then return done(nil, name .. ": " .. tostring(err)) end
            done(bytes)
        end)
    end)
end

local function opRestore(row, snapshotId, only, doReset, done)
    if not S.write then return done(nil, "zapis do CLU jest wyłączony w ustawieniach pluginu") end
    local entry = findSnapshot(row, snapshotId)
    if not entry then return done(nil, "nie ma takiej kopii: " .. tostring(snapshotId or "(najnowsza)")) end
    local files = loadFiles(row, entry)
    local names = {}
    if only and #only > 0 then
        for _, want in ipairs(only) do
            local found
            for name in pairs(files) do
                if name:lower() == want:lower() then found = name end
            end
            if not found then return done(nil, "kopia " .. entry.id .. " nie ma pliku " .. want) end
            names[#names + 1] = found
        end
    else
        for name in pairs(files) do names[#names + 1] = name end
    end
    table.sort(names)
    if #names == 0 then return done(nil, "kopia " .. entry.id .. " nie ma plików") end
    -- kopia bezpieczeństwa obecnego stanu, żeby dało się cofnąć
    opBackup(row, true, "przed przywróceniem " .. entry.id, function(safe, serr)
        if not safe then return done(nil, "bez kopii bezpieczeństwa nie zapisuję: " .. tostring(serr)) end
        local written = {}
        local function writeStep(i)
            if closing then return end
            if i > #names then
                local result = { clu = row.name, restored = entry.id, written = written, safety = safe.snapshot }
                row.msg = "przywrócono " .. entry.id
                if not doReset then
                    result.note = "pliki zapisane; CLU wczyta je po restarcie (akcja reset)"
                    return done(result)
                end
                resetClu(row, function(_, rerr)
                    if rerr then
                        result.resetError = rerr
                        result.note = "pliki zapisane i sprawdzone, restart się nie udał: zrób go ręcznie"
                    else
                        result.reset = true
                    end
                    done(result)
                end)
                return
            end
            local name = names[i]
            tftpPut(row, name, files[name], function(ok, perr)
                if not ok then
                    return done(nil, "zapis " .. name .. " nieudany: " .. tostring(perr) .. "; zapisane wcześniej: "
                        .. (#written > 0 and table.concat(written, ", ") or "nic") .. "; stan sprzed zapisu: kopia " .. tostring(safe.snapshot))
                end
                -- odczyt kontrolny
                tftpGet(row, name, function(back, gerr)
                    if not back then
                        return done(nil, "po zapisie nie da się odczytać " .. name .. ": " .. tostring(gerr)
                            .. "; stan sprzed zapisu: kopia " .. tostring(safe.snapshot))
                    end
                    if sha(back) ~= sha(files[name]) then
                        return done(nil, name .. " po zapisie różni się od kopii; stan sprzed zapisu: kopia " .. tostring(safe.snapshot))
                    end
                    written[#written + 1] = name
                    writeStep(i + 1)
                end)
            end)
        end
        startFtp(row, function(_, ferr)
            if ferr then log("warn", row.name .. ": req_start_ftp: " .. tostring(ferr) .. " (próbuję TFTP mimo to)") end
            writeStep(1)
        end)
    end)
end

--------------------------------------------------------------------------------
-- Wykrywanie CLU (dscvr)
--------------------------------------------------------------------------------

local function runDiscover(done)
    if not bcastCipher then
        return done(nil, "wykrywanie wymaga klucza i IV rozgłoszeniowego w ustawieniach (bez nich dodaj CLU ręcznie)")
    end
    local s, serr = openSocket()
    if not s then return done(nil, serr) end
    local found, seen = {}, {}
    local w = { cipher = bcastCipher, multi = true }
    w.match = function(plain)
        local ip, serial, mac, hw, hwver, fw, fwver = plain:match("^dscvr:([%d%.]+):(%x+):([%x:]+):(%x+):(%x+):(%x+):(%x+)")
        if not ip then return false end
        if not seen[ip] then
            seen[ip] = true
            -- Id z Object Managera to "CLU" i numer seryjny dziesiętnie; w ramce jest szesnastkowo
            local num = tonumber(serial, 16)
            local cluId = num and num > 0 and ("CLU" .. string.format("%d", num)) or nil
            found[#found + 1] = { host = ip, serial = serial, id = cluId, mac = mac, hardware = hw .. "." .. hwver,
                firmware = fw .. "." .. fwver }
        end
        return true
    end
    w.cb = function() end
    waiters[#waiters + 1] = w
    local enc, err = bcastCipher:encrypt("dscvr")
    if not enc then
        removeWaiter(w)
        return done(nil, "szyfrowanie: " .. tostring(err))
    end
    local ok, sendErr = s:broadcast(CLU_PORT, enc)
    if ok == nil and sendErr ~= nil then
        removeWaiter(w)
        return done(nil, "broadcast: " .. tostring(sendErr) .. " (zgoda na wykrywanie w panelu pluginu?)")
    end
    after(3000, function()
        removeWaiter(w)
        table.sort(found, function(a, b) return a.host < b.host end)
        done(found)
    end)
end

--------------------------------------------------------------------------------
-- CLU z konfiguracji i ustawienia
--------------------------------------------------------------------------------

local function findRow(ref)
    ref = trim(ref)
    if ref == "" then return nil end
    local low = ref:lower()
    for _, key in ipairs(order) do
        local r = rows[key]
        if r.key == low or r.name:lower() == low or r.id:lower() == low or r.host == ref or r.key == slug(ref) then return r end
    end
    return nil
end

local function rowOrError(ref)
    local r = findRow(ref)
    if r then return r end
    local names = {}
    for _, key in ipairs(order) do names[#names + 1] = rows[key].name end
    return nil, "nie znam CLU '" .. tostring(ref) .. "', są: " .. (#names > 0 and table.concat(names, ", ") or "(pusto: dodaj w konfiguracji)")
end

local function applySettings(cfg)
    S.host = trim(cfg.host)
    S.write = cfg.writeEnabled == true
    S.drive = tostring(cfg.drive == nil and "a:\\" or cfg.drive)
    S.files_text = trim(cfg.files) ~= "" and cfg.files or DEFAULT_FILES
    S.timeout = clamp(num(cfg.timeoutSeconds, 4), 1, 30)
    S.keep = math.floor(clamp(num(cfg.keepBackups, 10), 1, 100))
    S.maxBytes = math.floor(clamp(num(cfg.maxBackupMB, 16), 1, 200) * 1048576)
    S.autoHours = clamp(num(cfg.autoBackupHours, 0), 0, 720)

    local c, err = makeCipher(plugin:secret("key"), plugin:secret("iv"))
    projectCipher, projectErr = c, err
    local bc = makeCipher(plugin:secret("bcastKey"), plugin:secret("bcastIv"))
    bcastCipher = bc

    local old = rows
    rows, order = {}, {}
    for i, d in ipairs(type(cfg.devices) == "table" and cfg.devices or {}) do
        if type(d) == "table" and validIP(trim(d.host)) then
            local name = trim(d.name)
            if name == "" then name = "CLU " .. i end
            local id = trim(d.id)
            local key = slug(id ~= "" and id or name)
            while rows[key] do key = key .. "_" .. i end
            local prev = old[key] or {}
            rows[key] = {
                key = key, name = name, id = id, host = trim(d.host),
                enabled = d.enabled ~= false, files = trim(d.files),
                firmware = prev.firmware, lastBackup = prev.lastBackup, lastCheck = prev.lastCheck,
                lastChange = prev.lastChange, lastChangeFiles = prev.lastChangeFiles, msg = prev.msg,
                lastError = prev.lastError, style = prev.style,
            }
            order[#order + 1] = key
        elseif type(d) == "table" then
            log("warn", "CLU '" .. trim(d.name) .. "': zły adres IP '" .. trim(d.host) .. "', pominięty")
        end
    end
    for _, key in ipairs(order) do
        local r = rows[key]
        local idx = loadIndex(r)
        local last = idx[#idx]
        if last then r.lastBackup = r.lastBackup or last.at end
    end
end

--------------------------------------------------------------------------------
-- Dashboard
--------------------------------------------------------------------------------

local function wid(kind, row) return "om_" .. kind .. "_" .. row.key end

local function uiRow()
    if ui.clu and rows[ui.clu] then return rows[ui.clu] end
    return rows[order[1]]
end

local function uiSet(kind, title, list)
    ui.kind, ui.title, ui.rows, ui.page = kind, title, list, 1
end

local PAGE_LINES = 60

-- Pliki do wyboru w podglądzie: z ustawień, z list własnych CLU i z kopii
local function viewFiles()
    local seen, list = {}, {}
    local function add(n) if not seen[n:lower()] then seen[n:lower()] = true list[#list + 1] = n end end
    for _, n in ipairs(splitList(S.files_text or DEFAULT_FILES)) do add(n) end
    for _, key in ipairs(order) do
        local r = rows[key]
        for _, n in ipairs(fileList(r)) do add(n) end
        for _, e in ipairs(loadIndex(r)) do
            for n in pairs(e.files or {}) do add(n) end
        end
    end
    table.sort(list)
    return list
end

local function snapOptions(row)
    local opts = { { value = "latest", label = "najnowsza" } }
    local idx = loadIndex(row)
    for i = #idx, 1, -1 do
        local e = idx[i]
        local text = e.id .. (e.label ~= "" and (" (" .. e.label .. ")") or "")
        if e.changed and e.changed ~= "" then text = text .. " [" .. e.changed .. "]" end
        opts[#opts + 1] = { value = e.id, label = text }
    end
    return opts
end

local function chosenSnapshot(row)
    local entry, idx = findSnapshot(row, ui.snap)
    if not entry then
        ui.snap = "latest"
        entry, idx = findSnapshot(row, "latest")
    end
    return entry, idx
end

local function uiShowFile(row)
    local entry = chosenSnapshot(row)
    if not entry then return uiSet("text", "brak kopii: zrób Kopię teraz", {}) end
    local raw, err = plugin:getFile(row.name, entry.id, ui.file)
    if not raw then return uiSet("text", tostring(err), {}) end
    if not isText(raw) then
        return uiSet("text", ui.file .. ": plik binarny, " .. #raw .. " B, sha256 " .. sha(raw):sub(1, 16), {})
    end
    local list = {}
    for i, line in ipairs(splitLines(raw)) do list[i] = { n = i, op = " ", text = line } end
    uiSet("text", ui.file .. " z kopii " .. entry.id .. " (" .. #list .. " linii)", list)
end

local function uiDiffRows(oldRaw, newRaw, title)
    if not isText(oldRaw) or not isText(newRaw) then
        return uiSet("diff", title .. ": " .. (sha(oldRaw) == sha(newRaw) and "bez różnic (plik binarny)" or "różne (plik binarny)"), {})
    end
    local list, changes = diffRows(oldRaw, newRaw)
    if not list then return uiSet("diff", title .. ": bez różnic", {}) end
    local out = {}
    for i, r in ipairs(list) do out[i] = { n = i, op = r.op, text = r.text } end
    uiSet("diff", title .. ": zmian " .. changes, out)
end

local function uiDiffPrev(row)
    local entry, idx = chosenSnapshot(row)
    if not entry then return uiSet("diff", "brak kopii", {}) end
    local prev
    for i, e in ipairs(idx) do if e.id == entry.id then prev = idx[i - 1] end end
    if not prev then return uiSet("diff", "to najstarsza kopia, nie ma z czym porównać", {}) end
    local a = plugin:getFile(row.name, prev.id, ui.file)
    local b = plugin:getFile(row.name, entry.id, ui.file)
    if not a or not b then return uiSet("diff", ui.file .. ": nie ma go w obu kopiach", {}) end
    uiDiffRows(a, b, ui.file .. " " .. prev.id .. " -> " .. entry.id)
end

local function uiDiffLive(row)
    local entry = chosenSnapshot(row)
    if not entry then return uiSet("diff", "brak kopii", {}) end
    local old = plugin:getFile(row.name, entry.id, ui.file)
    if not old then return uiSet("diff", ui.file .. " nie ma w kopii " .. entry.id, {}) end
    uiSet("diff", "czytam " .. ui.file .. " z CLU...", {})
    local file, id = ui.file, entry.id
    submit("diff", row, function(done)
        opLiveFile(row, file, function(bytes, err)
            if not bytes then
                uiSet("diff", "odczyt na żywo: " .. tostring(err), {})
                return done(nil, err)
            end
            uiDiffRows(old, bytes, file .. " kopia " .. id .. " -> CLU teraz")
            done({ clu = row.name, file = file, live = true })
        end)
    end)
end

local function uiRestoreFile(row)
    local entry = chosenSnapshot(row)
    if not entry then return end
    plugin:restore(row.name, { snapshot = entry.id, files = { ui.file }, reset = false })
    uiSet("text", "zapis " .. ui.file .. " z kopii " .. entry.id .. " zlecony (wynik w Ostatni wynik)", {})
end

buildDashboard = function()
    if type(plugin.dashboard) ~= "function" then return end
    local ok, err = pcall(function()
        local b = plugin:dashboard("om"):icon("hdd-network"):auth("session"):poll(4)
        local files = viewFiles()
        local fileOpts = {}
        for i, n in ipairs(files) do fileOpts[i] = { value = n, label = n } end
        local cluOpts = {}
        for i, key in ipairs(order) do cluOpts[i] = { value = key, label = rows[key].name } end

        for _, key in ipairs(order) do
            local row = rows[key]
            b:section(row.name, "cpu")
                :status(wid("who", row), "CLU", "hdd-network", function()
                    return (row.id ~= "" and row.id or "brak Id") .. " · " .. row.host
                end)
                :status(wid("fw", row), "Firmware", "info-circle", function() return row.firmware or "nieznany" end)
                :status(wid("last", row), "Ostatnia kopia", "clock-history", function() return human(row.lastBackup) end)
                :status(wid("chg", row), "Ostatnia zmiana projektu", "pencil-square", function()
                    if not row.lastChange then return "nie wykryto" end
                    return human(row.lastChange) .. ": " .. tostring(row.lastChangeFiles)
                end, nil, { color = function() return row.lastChange and "warning" or nil end })
                :status(wid("msg", row), "Ostatni wynik", "chat-left-text", function()
                    return row.lastError and ("błąd: " .. row.lastError) or (row.msg or "-")
                end, nil, { color = function() return row.lastError and "danger" or nil end })
                :button(wid("bk", row), "Kopia teraz", "cloud-download", function()
                    plugin:backup(row.name, { force = true, label = "z dashboardu" })
                end, { disabled = function() return not row.enabled end })
                :button(wid("info", row), "Firmware", "cpu", function() plugin:info(row.name) end,
                    { disabled = function() return row.id == "" end })
                :button(wid("rst", row), "Restart CLU", "power", function() plugin:reset(row.name) end,
                    { hold = true, disabled = function() return not S.write end })
        end

        for _, key in ipairs(order) do
            local row = rows[key]
            local function mine() return uiRow() == row end
            local sec = b:section("Podgląd: " .. row.name, "file-earmark-code", { visible = mine })
            if #order > 1 then
                sec:select(wid("pick", row), "CLU", "cpu", cluOpts, function() return row.key end, function(v)
                    if rows[v] then ui.clu = v uiSet(nil, "", {}) end
                end)
            end
            sec:select(wid("file", row), "Plik", "file-earmark-text", fileOpts, function() return ui.file end, function(v)
                ui.file = v
                uiSet(nil, "", {})
            end)
                :select(wid("snap", row), "Wersja", "clock-history", snapOptions(row), function() return ui.snap end, function(v)
                    ui.snap = v
                    uiSet(nil, "", {})
                end)
                :button(wid("show", row), "Pokaż plik", "eye", function() uiShowFile(row) end)
                :button(wid("dprev", row), "Różnice: poprzednia wersja", "file-diff", function() uiDiffPrev(row) end)
                :button(wid("dlive", row), "Różnice: CLU teraz", "arrow-left-right", function() uiDiffLive(row) end,
                    { disabled = function() return not row.enabled end })
                :button(wid("rfile", row), "Przywróć ten plik na CLU", "arrow-counterclockwise", function() uiRestoreFile(row) end,
                    { hold = true, disabled = function() return not S.write end })
                :status(wid("title", row), "Widok", "card-text", function()
                    return ui.title ~= "" and ui.title or "wybierz plik i wersję, potem Pokaż plik albo Różnice"
                end)
                :button(wid("prevp", row), "Wcześniejsze linie", "chevron-up", function()
                    ui.page = math.max(1, ui.page - 1)
                end, { visible = function() return ui.kind == "text" and #ui.rows > PAGE_LINES end,
                       disabled = function() return ui.page <= 1 end })
                :button(wid("nextp", row), "Dalsze linie", "chevron-down", function()
                    if ui.page * PAGE_LINES < #ui.rows then ui.page = ui.page + 1 end
                end, { visible = function() return ui.kind == "text" and #ui.rows > PAGE_LINES end,
                       disabled = function() return ui.page * PAGE_LINES >= #ui.rows end })
                :table(wid("view", row), "Zawartość", function()
                    local out = {}
                    local from, to = 1, #ui.rows
                    if ui.kind == "text" and #ui.rows > PAGE_LINES then
                        from = (ui.page - 1) * PAGE_LINES + 1
                        to = math.min(#ui.rows, from + PAGE_LINES - 1)
                    end
                    for i = from, to do
                        local r = ui.rows[i]
                        out[#out + 1] = { n = r.n, op = r.op == "." and "" or r.op, text = r.text }
                    end
                    return out
                end, {
                    columns = { { key = "n", label = "#", align = "right" }, { key = "op", label = " " }, { key = "text", label = "Treść" } },
                    limit = 200, sort = "n",
                    color = function(r, k)
                        if r.op == "+" then return "success" end
                        if r.op == "-" then return "danger" end
                        return nil
                    end,
                    visible = function() return #ui.rows > 0 end,
                })
                :table(wid("hist", row), "Wersje", function()
                    local out, idx = {}, loadIndex(row)
                    for i = #idx, 1, -1 do
                        local e = idx[i]
                        out[#out + 1] = { n = #idx - i + 1, id = e.id, label = e.label or "", changed = e.changed or "",
                            size = bytesText(e.bytes or 0) }
                    end
                    return out
                end, {
                    columns = { { key = "n", label = "#", align = "right" }, { key = "id", label = "Wersja" },
                        { key = "label", label = "Opis" }, { key = "changed", label = "Zmienione pliki" },
                        { key = "size", label = "Rozmiar", align = "right" } },
                    limit = 100, sort = "n",
                })
        end

        b:section("Ogólne", "gear")
            :status("om_write", "Zapis do CLU", "shield-lock", function() return S.write and "włączony" or "wyłączony (tylko odczyt)" end,
                nil, { color = function() return S.write and "warning" or "success" end })
            :status("om_keys", "Klucz projektu", "key", function() return projectCipher and "ustawiony" or tostring(projectErr or "brak") end)
            :status("om_queue", "Kolejka zadań", "list-task", function()
                return (busy and "1 działa, " or "") .. #queue .. " czeka"
            end)
            :status("om_store", "Pamięć kopii", "database", function()
                return bytesText(totalBytes()) .. " z " .. bytesText(S.maxBytes)
            end)
            :build()
    end)
    if not ok then log("warn", "dashboard: " .. tostring(err)) end
end

--------------------------------------------------------------------------------
-- API dla modułów i akcji
--------------------------------------------------------------------------------

--- CLU z konfiguracji: lista {name, id, host, enabled, firmware, lastBackup, lastChange}
function plugin:clus()
    local out = {}
    for _, key in ipairs(order) do
        local r = rows[key]
        out[#out + 1] = { name = r.name, id = r.id, host = r.host, enabled = r.enabled, firmware = r.firmware,
            lastBackup = r.lastBackup, lastChange = r.lastChange }
    end
    return out
end

local function wrapCb(cb)
    if type(cb) ~= "function" then return nil end
    return cb
end

--- Kopia plików CLU. opts = {force = bool, label = text}; cb(wynik) albo cb(nil, błąd). Zwraca numer zadania.
function plugin:backup(ref, opts, cb)
    opts = type(opts) == "table" and opts or {}
    local row, err = rowOrError(ref)
    if not row then if cb then cb(nil, err) end return nil, err end
    return submit("backup", row, function(done) opBackup(row, opts.force == true, opts.label, done) end, wrapCb(cb))
end

--- Przywrócenie plików z kopii. opts = {snapshot = id, files = {"OM.LUA"}, reset = bool}
function plugin:restore(ref, opts, cb)
    opts = type(opts) == "table" and opts or {}
    local row, err = rowOrError(ref)
    if not row then if cb then cb(nil, err) end return nil, err end
    if not S.write then
        err = "zapis do CLU jest wyłączony w ustawieniach pluginu"
        if cb then cb(nil, err) end
        return nil, err
    end
    return submit("restore", row, function(done)
        opRestore(row, opts.snapshot, opts.files, opts.reset == true, done)
    end, wrapCb(cb))
end

function plugin:info(ref, cb)
    local row, err = rowOrError(ref)
    if not row then if cb then cb(nil, err) end return nil, err end
    return submit("info", row, function(done) opInfo(row, done) end, wrapCb(cb))
end

function plugin:reset(ref, cb)
    local row, err = rowOrError(ref)
    if not row then if cb then cb(nil, err) end return nil, err end
    if not S.write then
        err = "zapis do CLU jest wyłączony w ustawieniach pluginu"
        if cb then cb(nil, err) end
        return nil, err
    end
    return submit("reset", row, function(done)
        resetClu(row, function(ok, e)
            if e then return done(nil, e) end
            row.msg = "restart wysłany"
            done({ clu = row.name, reset = true })
        end)
    end, wrapCb(cb))
end

--- Wyrażenie Lua na CLU (bez return). Wymaga włączonego zapisu.
function plugin:request(ref, expr, cb)
    local row, err = rowOrError(ref)
    if not row then if cb then cb(nil, err) end return nil, err end
    if not S.write then
        err = "zapis do CLU jest wyłączony w ustawieniach pluginu"
        if cb then cb(nil, err) end
        return nil, err
    end
    expr = trim(expr)
    if expr == "" then if cb then cb(nil, "puste wyrażenie") end return nil, "puste wyrażenie" end
    return submit("run", row, function(done)
        script(row, expr, 1, function(result, e)
            if e then return done(nil, e) end
            done({ clu = row.name, result = result })
        end)
    end, wrapCb(cb))
end

--- Zawartość pliku z kopii (bajty) albo nil, błąd; do zapisania przez moduł gdzie chcesz
function plugin:getFile(ref, snapshotId, name)
    local row, err = rowOrError(ref)
    if not row then return nil, err end
    local entry = findSnapshot(row, snapshotId)
    if not entry then return nil, "nie ma takiej kopii" end
    local files = loadFiles(row, entry)
    for n, raw in pairs(files) do
        if n:lower() == tostring(name):lower() then return raw end
    end
    return nil, "kopia " .. entry.id .. " nie ma pliku " .. tostring(name)
end

--- Zapis dowolnego pliku na CLU (np. wygenerowany OM.LUA). Kopia bezpieczeństwa, TFTP put, odczyt kontrolny.
-- opts = {reset = bool}; cb(wynik) albo cb(nil, błąd). Wymaga włączonego zapisu.
function plugin:putFile(ref, name, bytes, opts, cb)
    opts = type(opts) == "table" and opts or {}
    local row, err = rowOrError(ref)
    if not row then if cb then cb(nil, err) end return nil, err end
    if not S.write then
        err = "zapis do CLU jest wyłączony w ustawieniach pluginu"
        if cb then cb(nil, err) end
        return nil, err
    end
    name, bytes = trim(name), tostring(bytes or "")
    if name == "" or name:find("[/\\:]") or #bytes == 0 then
        err = "nazwa pliku bez ścieżki i niepusta zawartość"
        if cb then cb(nil, err) end
        return nil, err
    end
    return submit("put", row, function(done)
        opBackup(row, true, "przed zapisem " .. name, function(safe, serr)
            if not safe then return done(nil, "bez kopii bezpieczeństwa nie zapisuję: " .. tostring(serr)) end
            startFtp(row, function()
                tftpPut(row, name, bytes, function(ok, perr)
                    if not ok then return done(nil, "zapis " .. name .. ": " .. tostring(perr) .. "; stan sprzed: kopia " .. tostring(safe.snapshot)) end
                    tftpGet(row, name, function(back, gerr)
                        if not back or sha(back) ~= sha(bytes) then
                            return done(nil, name .. " po zapisie nie zgadza się z wysłanym (" .. tostring(gerr or "inna suma") .. "); stan sprzed: kopia " .. tostring(safe.snapshot))
                        end
                        local result = { clu = row.name, written = name, safety = safe.snapshot }
                        if opts.reset == true then
                            resetClu(row, function(_, rerr)
                                if rerr then result.resetError = rerr else result.reset = true end
                                done(result)
                            end)
                        else
                            done(result)
                        end
                    end)
                end)
            end)
        end)
    end, wrapCb(cb))
end

function plugin:status()
    local out = { version = VERSION, writeEnabled = S.write, keySet = projectCipher ~= nil,
        keyProblem = projectCipher and nil or projectErr, queue = #queue, busy = busy, clus = {} }
    for _, key in ipairs(order) do
        local r = rows[key]
        local idx = loadIndex(r)
        out.clus[#out.clus + 1] = { name = r.name, id = r.id, host = r.host, enabled = r.enabled,
            firmware = r.firmware, backups = #idx, lastBackup = human(r.lastBackup),
            lastCheck = human(r.lastCheck), lastChange = r.lastChange and human(r.lastChange) or nil,
            lastChangeFiles = r.lastChangeFiles, lastError = r.lastError }
    end
    out.storage = bytesText(totalBytes()) .. " z " .. bytesText(S.maxBytes)
    return out
end

--------------------------------------------------------------------------------
-- Akcje
--------------------------------------------------------------------------------

local function started(id, extra)
    local out = { job = id, state = "queued", hint = "wynik: akcja job z numerem " .. tostring(id) }
    for k, v in pairs(extra or {}) do out[k] = v end
    return out
end

plugin:action("status", function() return plugin:status() end)

plugin:action("job", function(p)
    p = p or {}
    if p.id then
        local job = jobs[math.floor(p.id)]
        if not job then return nil, "nie ma zadania " .. tostring(p.id) end
        return jobView(job)
    end
    local ids, out = {}, {}
    for id in pairs(jobs) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b) return a > b end)
    for i = 1, math.min(#ids, 10) do out[#out + 1] = jobView(jobs[ids[i]]) end
    return { jobs = out }
end)

plugin:action("discover", function()
    local id = submit("discover", nil, function(done)
        runDiscover(function(found, err)
            if err then return done(nil, err) end
            done({ found = found, count = #found })
        end)
    end)
    return started(id)
end)

plugin:action("info", function(p)
    local row, err = rowOrError(p.clu)
    if not row then return nil, err end
    return started(plugin:info(row.name))
end)

plugin:action("backup", function(p)
    p = p or {}
    if trim(p.clu) == "" then
        local ids = {}
        for _, key in ipairs(order) do
            local r = rows[key]
            if r.enabled then ids[#ids + 1] = plugin:backup(r.name, { force = p.force == true, label = p.label }) end
        end
        if #ids == 0 then return nil, "brak włączonych CLU w konfiguracji" end
        return started(ids[1], { jobs = ids })
    end
    local row, err = rowOrError(p.clu)
    if not row then return nil, err end
    return started(plugin:backup(row.name, { force = p.force == true, label = p.label }))
end)

plugin:action("snapshots", function(p)
    local row, err = rowOrError(p.clu)
    if not row then return nil, err end
    local out = {}
    for i, e in ipairs(loadIndex(row)) do
        local names = {}
        for name in pairs(e.files or {}) do names[#names + 1] = name end
        table.sort(names)
        out[i] = { id = e.id, at = human(e.at), label = e.label ~= "" and e.label or nil,
            files = table.concat(names, ", "), size = bytesText(e.bytes or 0) }
    end
    return { clu = row.name, snapshots = out }
end)

plugin:action("show", function(p)
    local row, err = rowOrError(p.clu)
    if not row then return nil, err end
    local entry = findSnapshot(row, p.snapshot)
    if not entry then return nil, "nie ma takiej kopii" end
    local raw, ferr = plugin:getFile(row.name, entry.id, p.file)
    if not raw then return nil, ferr end
    if not isText(raw) then
        return { clu = row.name, snapshot = entry.id, file = p.file, binary = true, size = #raw, sha256 = sha(raw) }
    end
    local lines = splitLines(raw)
    local from = math.max(1, math.floor(num(p.from, 1)))
    local out, used = {}, 0
    local last = from - 1
    for i = from, #lines do
        used = used + #lines[i] + 1
        if used > SHOW_MAX_CHARS then break end
        out[#out + 1] = lines[i]
        last = i
    end
    return { clu = row.name, snapshot = entry.id, file = p.file, lines = #lines, from = from, to = last,
        more = last < #lines or nil, text = table.concat(out, "\n") }
end)

plugin:action("diff", function(p)
    local row, err = rowOrError(p.clu)
    if not row then return nil, err end
    local file = trim(p.file) ~= "" and p.file or "OM.LUA"
    local from = findSnapshot(row, p.from)
    if not from then return nil, "nie ma kopii wyjściowej" end
    local oldRaw, oerr = plugin:getFile(row.name, from.id, file)
    if not oldRaw then return nil, oerr end
    local to = trim(p.to):lower()
    local function compare(newRaw, label)
        if not isText(oldRaw) or not isText(newRaw) then
            return { clu = row.name, file = file, from = from.id, to = label, binary = true, same = sha(oldRaw) == sha(newRaw) }
        end
        local text, changes = unifiedDiff(oldRaw, newRaw)
        return { clu = row.name, file = file, from = from.id, to = label, same = text == nil, changes = changes,
            diff = text or "bez różnic" }
    end
    if to ~= "" and to ~= "live" then
        local target = findSnapshot(row, to)
        if not target then return nil, "nie ma kopii " .. tostring(p.to) end
        local newRaw, nerr = plugin:getFile(row.name, target.id, file)
        if not newRaw then return nil, nerr end
        return compare(newRaw, target.id)
    end
    local id = submit("diff", row, function(done)
        opLiveFile(row, file, function(bytes, lerr)
            if not bytes then return done(nil, lerr) end
            done(compare(bytes, "live"))
        end)
    end)
    return started(id)
end)

plugin:action("restore", function(p)
    local row, err = rowOrError(p.clu)
    if not row then return nil, err end
    local only = trim(p.files) ~= "" and splitList(p.files) or nil
    local id, rerr = plugin:restore(row.name, { snapshot = p.snapshot, files = only, reset = p.reset == true })
    if not id then return nil, rerr end
    return started(id)
end)

plugin:action("reset", function(p)
    local row, err = rowOrError(p.clu)
    if not row then return nil, err end
    local id, rerr = plugin:reset(row.name)
    if not id then return nil, rerr end
    return started(id)
end)

local function varName(name)
    name = trim(name)
    if not name:match("^[%a_][%w_]*$") then return nil end
    return name
end

plugin:action("var_get", function(p)
    local row, err = rowOrError(p.clu)
    if not row then return nil, err end
    local name = varName(p.name)
    if not name then return nil, "nazwa zmiennej: litery, cyfry i _" end
    local id = submit("var_get", row, function(done)
        local expr = '(function() local v = getVar("' .. name .. '") return type(v) .. ":" .. tostring(v) end)()'
        script(row, expr, 2, function(result, e)
            if e then return done(nil, e) end
            local kind, value = tostring(result):match("^(%a+):(.*)$")
            done({ clu = row.name, name = name, type = kind, value = value or result })
        end)
    end)
    return started(id)
end)

local function literal(v)
    local s = trim(v)
    if s == "true" or s == "false" then return s end
    if s:match("^%-?%d+%.?%d*$") then return s end
    return string.format("%q", tostring(v))
end

plugin:action("var_set", function(p)
    if not S.write then return nil, "zapis do CLU jest wyłączony w ustawieniach pluginu" end
    local row, err = rowOrError(p.clu)
    if not row then return nil, err end
    local name = varName(p.name)
    if not name then return nil, "nazwa zmiennej: litery, cyfry i _" end
    local id = submit("var_set", row, function(done)
        script(row, 'setVar("' .. name .. '", ' .. literal(p.value) .. ")", 2, function(result, e)
            if e then return done(nil, e) end
            done({ clu = row.name, name = name, set = literal(p.value), answer = result })
        end)
    end)
    return started(id)
end)

plugin:action("run", function(p)
    local id, err = plugin:request(p.clu, p.script)
    if not id then return nil, err end
    return started(id)
end)

plugin:action("prune", function(p)
    local row, err = rowOrError(p.clu)
    if not row then return nil, err end
    local keep = math.floor(clamp(num(p.keep, 1), 1, 100))
    local before = #loadIndex(row)
    prune(row, keep)
    return { clu = row.name, before = before, after = #loadIndex(row) }
end)

--------------------------------------------------------------------------------
-- Kreator: wykrywanie w kroku 2
--------------------------------------------------------------------------------

plugin:discover(function(cfg, done)
    applySettings(type(cfg) == "table" and cfg or {})
    runDiscover(function(found, err)
        if err then return done(nil, err) end
        local list = {}
        for _, f in ipairs(found) do
            list[#list + 1] = { name = f.id or ("CLU " .. f.host), host = f.host, id = f.id }
        end
        done(list)
    end)
end)

--------------------------------------------------------------------------------
-- Cykl życia
--------------------------------------------------------------------------------

local function autoTick()
    if S.autoHours <= 0 or closing then return end
    local t = nowSeconds()
    if t == 0 or t - lastAuto < S.autoHours * 3600 then return end
    lastAuto = t
    for _, key in ipairs(order) do
        local r = rows[key]
        if r.enabled then plugin:backup(r.name, { force = false, label = "automatyczna" }) end
    end
end

plugin:onInit(function(cfg)
    cfg = type(cfg) == "table" and cfg or {}
    closing = false
    local seed = nowSeconds()
    local ok, rnd = pcall(function() return Crypto.random(4) end)
    if ok and type(rnd) == "string" and #rnd >= 3 then
        seed = seed + rnd:byte(1) * 65536 + rnd:byte(2) * 256 + rnd:byte(3)
    end
    sessionBase = seed % 0xFFFFFF
    applySettings(cfg)
    -- pierwszy przebieg automatycznych kopii po godzinie od startu, nie w chwili ładowania
    lastAuto = nowSeconds() - math.max(0, S.autoHours * 3600 - 3600)
    every(60000, autoTick)
    buildDashboard()
    log("info", "OM " .. VERSION .. ": " .. #order .. " CLU, zapis " .. (S.write and "włączony" or "wyłączony"))
end)

plugin:onCleanup(function()
    closing = true
    for _, w in ipairs(waiters) do cancel(w.timer) end
    waiters, queue, busy = {}, {}, false
    closeSocket()
    projectCipher, bcastCipher = nil, nil
end)

return plugin
