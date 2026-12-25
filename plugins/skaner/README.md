# Skaner sieci (@vonxavier/skaner) 0.1.0

Pokazuje urządzenia w sieci domowej, ich otwarte porty TCP i usługi, które na nich odpowiadają.

**Stan:** sprawdzony tylko na atrapie vCLU, jeszcze nie na prawdziwym.

## Użycie

1. Zainstaluj i w konfiguracji wpisz podsieć, np. `192.168.1`.
2. Otwórz dashboard **Skaner sieci** (`/d/skaner_siec`) i kliknij **Skanuj teraz**. Pierwszy skan trwa kilka minut.
3. Od drugiego skanu porty, których wcześniej nie było, są oznaczone jako „nowy”.

Akcje dla agentów i asystenta głosowego: `scan`, `results`.

## Powiadomienia o nowych portach

W module użytkownika:

```lua
Plugin.getPlugin("@vonxavier/skaner")
EventBus:getShared():on("@vonxavier/skaner:new", function(ev)
    local t = {}
    for _, p in ipairs(ev.ports) do t[#t + 1] = p.ip .. ":" .. p.port .. " " .. p.service end
    Cloud.notify{ title = "Nowe porty w sieci", body = table.concat(t, ", "), to = "admins" }
end)
```

## Ograniczenia

- Domyślnie ok. 30 popularnych portów TCP, nie wszystkie 65535. UDP nie jest sprawdzane.
- Widać tylko usługi dostępne z sieci. Nie zobaczysz procesów ani kontenerów, które nie wystawiają portu.
- Nie da się sprawdzić portów samego vCLU, a vCLU może blokować też inne; liczba zablokowanych jest w „Uwagi”.
- Urządzenie, które milczy na wszystkich portach 80, 443, 22, 445, 8080, 53 i 8123 (firewall), nie zostanie znalezione.
- Usługa, która milczy po zapytaniu HTTP, jest rozpoznawana po treści błędu vCLU.
- Skanuj tylko sieć, którą zarządzasz. Plugin przyjmuje wyłącznie adresy prywatne.
