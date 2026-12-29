# Kamery Pro (@vonxavier/kamery) 0.3.0

Kamery IP jako czujniki dla vCLU i Grentona. Plugin rozwija
[tutorial „Kamery” z dokumentacji vCLU](https://docs.vclu.pl/docs/tutorials/tutorial-26-kamery/): podgląd na
dashboardzie i w aplikacji robi tak samo (`Camera.register`, `Camera.snapshotUrl`), a do tego słucha zdarzeń kamer
i robi z nich obiekty 1/0 dla Grentona.

Co dostajesz:

- **kreator z wykrywaniem**: WS-Discovery i skan podsieci, rozpoznaje Hikvision, Dahua, Reolink i inne kamery
  ONVIF, sam dobiera adresy zdjęcia i strumieni RTSP;
- **zdarzenia na żywo**: ruch, osoba, pojazd, przekroczenie linii, wejście w strefę, sabotaż;
- **obiekty Grenton** dla każdego zdarzenia i dla stanu kamery (online);
- **watchdog**: zdjęcie z każdej kamery co minutę, czas odpowiedzi, online/offline;
- **galerię** klatek z ostatnich zdarzeń i dziennik zdarzeń;
- **PTZ**: przyciski presetów i reguły „wejście Grentona → kamera obraca się do presetu”;
- **tryb prywatności** dla kamer wewnętrznych, gdy ktoś jest w domu;
- **powiadomienia** w aplikacji vclu, **domyślnie wyłączone**, włączasz je w ustawieniach pluginu.

> **Status:** sprawdzony na atrapie vCLU i kamer (strumienie Hikvision i Dahua, ONVIF PullPoint, Reolink,
> wykrywanie, moduł, dashboard, powiadomienia), w Lua 5.1 i 5.4. Na żywych kamerach jeszcze nie.

Wymagania: vCLU 1.14 lub nowszy. Kamery ze stałym adresem IP. Do powiadomień, obecności i podglądu poza domem
vCLU musi być sparowany z chmurą.

## Jak użyć

1. W każdej kamerze załóż osobnego użytkownika tylko do podglądu (tutorial, krok 1), ten sam login i hasło
   na wszystkich. Do PTZ dodaj mu prawo sterowania PTZ.
2. Zainstaluj plugin, **Konfiguruj**: wpisz użytkownika, hasło i podsieć (np. `192.168.1`). **Zapisz**.
3. **Wykryj**. Pierwszy skan trwa do ~40 s. Jeśli kreator napisze, że szuka, kliknij **Wykryj** ponownie za chwilę.
   Kamery z wynikiem innym niż `OK` (np. złe hasło) są na liście wyłączone.
4. Popraw nazwy i pomieszczenia, wybierz, co wystawić do Home Assistanta i Apple Home, wpisz obiekty Grenton
   i presety PTZ, zaznacz kamery wewnętrzne. **Zapisz**. Kreator pokaże moduł przed zapisem.

Kamery spoza podsieci (np. w innej sieci przez VPN) wpisz w **Dodatkowe adresy kamer**. Kamerę możesz też dodać
w kreatorze ręcznie: id, nazwa, marka i adres IP wystarczą.

## Kamera z innym loginem lub hasłem

Domyślnie wszystkie kamery używają loginu i hasła z ustawień. Jeśli jakaś kamera ma inne (starsza, od innego
instalatora), wpisz ją w ustawieniach w polu **Dane logowania wybranych kamer**:

```
brama=admin:Tajne1; 192.168.1.226=viewer:abc
```

- format: `klucz=login:hasło`, wpisy rozdzielone średnikiem;
- kluczem jest **id kamery** (z kreatora) albo jej **adres IP**; adres działa też przy **Wykryj**, więc taka
  kamera dostanie status OK zamiast „Złe hasło”;
- średnik w haśle wpisz jako `;;`, dwukropek i `=` w haśle są dozwolone;
- pole jest tajne jak hasło ogólne: nie trafia do kodu modułu ani do przeglądarki. Kreator nie ma więc
  pól loginu i hasła przy kamerze, a pozostałe kamery nadal używają ogólnych danych.

## Zdarzenia według marki

| Marka | Jak plugin słucha | Co rozpoznaje |
|---|---|---|
| Hikvision / HiWatch | strumień `/ISAPI/Event/notification/alertStream` (stałe połączenie) | ruch (VMD, PIR), linia, strefa, sabotaż; osoba i pojazd z kamer AcuSense |
| Dahua / Imou / Amcrest | strumień `eventManager.cgi?action=attach` (stałe połączenie) | ruch, osoba i pojazd (SMD), linia, strefa, sabotaż |
| Reolink | pytanie o ruch i AI co 2 s (ustawienie **Odpytywanie Reolink**) | ruch, osoba, pojazd |
| Inne (ONVIF) | ONVIF PullPoint | ruch, linia, strefa, sabotaż, osoba i pojazd, jeśli kamera je zgłasza |

W kolumnie **Zdarzenia** przy kamerze możesz wymusić ONVIF zamiast natywnego API albo wyłączyć zdarzenia
(zostaje sam podgląd i watchdog).

Hikvision i ONVIF mówią tylko „jest ruch”, bez końca. Obiekt trzyma 1 przez **Jak długo trzymać 1 po zdarzeniu**
(domyślnie 10 s) od ostatniego zgłoszenia. Dahua i Reolink podają koniec, ale 1 i tak trwa co najmniej tyle samo.

## Grenton

Wszystko, co dotyczy Grentona, włącza opcja **Udostępniaj do Grentona** w ustawieniach pluginu. Jest
**domyślnie wyłączona**: plugin wtedy w ogóle nie dotyka obiektów Grentona. Dotyczy to pól „Grenton: …” przy
kamerach, reguł Grenton → kamera i uzbrojenia z obiektu Grenton (ten tryb wraca wtedy do „zawsze”). Kreator
vCLU nie potrafi wyszarzyć pól wiersza kamery zależnie od ustawienia pluginu, więc pola Grenton przy kamerach
są zawsze widoczne. Przy wyłączonej opcji wypełnione pola są pomijane, a krok „Kod” pisze w komentarzu, ile
pominięto.

Przy każdej kamerze są pola **Grenton: ruch, osoba, pojazd, przekroczenie linii, kamera online**. Wpisz ścieżkę
obiektu CLU (np. `CLU221010939.DOU0020` albo cechę użytkownika); obiekt dostaje 1 przy zdarzeniu i 0 po czasie
podtrzymania. Tak zrobisz w Object Managerze np. światło na podjeździe po wykryciu pojazdu albo wejście alarmu.

**Reguły Grenton → kamera** (w ustawieniach pluginu), oddzielone średnikiem:

```
CLU221010939.DIN0001 -> brama:2@60; CLU221010939.DIN0002 -> brama:zdjecie
```

- `brama:2` obraca kamerę `brama` do presetu 2, gdy obiekt się włączy;
- `brama:2@60` to samo, a po 60 s wraca do pierwszego presetu z listy kamery;
- `brama:zdjecie` zapisuje klatkę do galerii i wysyła powiadomienie „wyzwolenie z Grentona” (np. dzwonek),
  bez względu na uzbrojenie.

## Powiadomienia (opcjonalne)

Wyłączone, dopóki nie zaznaczysz **Powiadomienia w aplikacji vclu**. Idą przez chmurę vclu do aplikacji vclu,
bez Telegrama. Ustawienia:

- **O czym**: każde zdarzenie, tylko „inteligentne” (osoba, pojazd, linia, strefa, sabotaż) albo tylko osoba;
- **Kiedy**: zawsze, gdy nikogo nie ma w domu (obecność z aplikacji vclu), gdy obiekt Grenton = 1
  (np. alarm uzbrojony) albo według przycisku Uzbrój/Rozbrój na dashboardzie;
- **Przerwa** między powiadomieniami z jednej kamery (domyślnie 120 s), **offline** (gdy kamera przestanie
  odpowiadać), **tylko do administratorów**;
- przy każdej kamerze **Powiadomienia z tej kamery**.

Chmura przyjmuje 5 powiadomień na minutę i 30 na godzinę na dom, wspólnie z resztą Twojego kodu. Plugin wysyła
najwyżej 4 na minutę i 24 na godzinę, resztę pomija i zapisuje w logu. Powiadomienie nie ma zdjęcia
(`Cloud.notify` go nie przyjmuje); klatka jest w galerii na dashboardzie.

## Tryb prywatności

Zaznacz **Tryb prywatności kamer wewnętrznych** i przy kamerach **Wewnętrzna**. Gdy ktoś jest w domu (obecność
z aplikacji vclu), te kamery nie dają zdarzeń, klatek do galerii ani powiadomień, a na dashboardzie zamiast
podglądu jest napis „tryb prywatności”. Kamera nadal nagrywa po swojemu (karta SD, rejestrator), a aplikacja
w domu może otworzyć jej RTSP bezpośrednio: plugin tego nie blokuje.

## Galeria i dziennik

Przy zdarzeniu plugin pobiera 1–3 zdjęcia (**Zdjęć na zdarzenie**) i trzyma **Klatek w galerii na kamerę**
najnowszych (domyślnie 6, razem najwyżej 40 MB). Klatki są w pamięci: po restarcie vCLU galeria jest pusta.
Dziennik 50 ostatnich zdarzeń (czas, kamera, rodzaj) jest w kv pluginu i zostaje.

Moduł wystawia klatki lokalnym `HTTPServer` vCLU (port **8095**, z losowym hasłem) i rejestruje je jako kamery
`<id>-g1`, `<id>-g2`..., więc działają w aplikacji także przez chmurę, tak jak zwykłe kamery. Jeśli inny Twój
moduł już uruchomił `HTTPServer`, wpisz jego port w **Port serwera galerii**.

## Dashboard „Kamery”

Podgląd każdej kamery (odświeżanie co 5 s), stan (online, czas odpowiedzi, ostatnie zdarzenie, błąd), przyciski
presetów PTZ, galeria ostatnich zdarzeń i przyciski **Wstrzymaj powiadomienia na 1 h** oraz **Uzbrój/Rozbrój**.
W aplikacji poza domem tylko po zaznaczeniu **Dashboard w aplikacji vclu poza domem**. Bez PIN-u wymaga logowania
do vCLU.

## Własny moduł

```lua
local kp = Plugin.getPlugin("@vonxavier/kamery")
local brama = kp:camera("brama", { brand = "hikvision", host = "192.168.1.64" })
Camera.register("brama", brama:registration())   -- hasło z sekretów pluginu, nie z kodu

brama:signal("person"):onChange(function(v)
    if v == 1 then _:get("CLU221010939.DOU0020"):switchOn(60000) end
end)
brama:onEvent(function(ev) print(ev.camera, ev.type, os.date("%H:%M", ev.time)) end)
brama:gotoPreset("2")
brama:snapshot(function(jpeg, err) end)
```

`kp:camera(id, opts)`: `brand` (`hikvision`, `dahua`, `reolink`, `onvif`), `host`, opcjonalnie `port`, `channel`,
`snap` (ścieżka zdjęcia), `main`, `sub` (RTSP), `onvifPath`, `events` (`auto`, `onvif`, `off`).
Sygnały: `motion`, `person`, `vehicle`, `line`, `intrusion`, `tamper`, `online`.
Dalej: `cam:status()`, `cam:gallery()`, `cam:galleryImage(n)`, `cam:capture(rodzaj)`, `cam:setPrivacy(bool)`,
`kp:events(n)`, `kp:list()`, `kp:get(id)`.

Akcje pluginu (asystent głosowy, agenci): `preset` (kamera, preset) i `status`.

## Uprawnienia

| Uprawnienie | Po co |
|---|---|
| `lan` (każdy port) | zdjęcia, PTZ, ONVIF i wykrywanie; kamery ONVIF bywają na portach 80, 8000, 8080, 2020 |
| `tcp` 80, 8000, 8080 | strumienie zdarzeń Hikvision i Dahua (długie połączenie HTTP) |
| `udp` 3702 (broadcast) | WS-Discovery |

## Uwagi

- **Hikvision blokuje adres IP po kilku złych hasłach.** Po złym haśle plugin czeka 15 minut przed kolejną próbą.
  Najpierw sprawdź login w przeglądarce (tutorial, krok 2).
- **Reolink**: włącz HTTP w kamerze (Sieć → Zaawansowane → Ustawienia serwera); nowsze firmware ma go wyłączonego.
- **Hikvision przez ONVIF**: ONVIF jest w kamerze domyślnie wyłączony i ma osobnych użytkowników. Natywne API
  (domyślne) go nie potrzebuje.
- Kamery ONVIF z WS-Security wymagają zgodnego zegara; plugin czyta czas kamery i liczy poprawkę sam.
- Rejestratory (NVR) jako jedna kamera: kanał 1. Inny kanał: `channel` we własnym module.

## Problemy

| Objaw | Co sprawdzić |
|---|---|
| Dashboard pokazuje same puste sekcje | Wykryte kamery są „nowe” i trafiają do modułu dopiero po zaznaczeniu **Dodaj** w kroku 2, a potem **Gotowe**. Dashboard pisze „Brak kamer w konfiguracji”, gdy lista jest pusta, albo podaje błąd kamery, która nie ruszyła |
| Pola Grenton przy kamerze nic nie robią | Włącz **Udostępniaj do Grentona** w ustawieniach pluginu i zapisz kod w kroku „Kod” |
| Status „Złe hasło” dla jednej kamery, a reszta działa | Ta kamera ma inny login lub hasło: wpisz je w **Dane logowania wybranych kamer** (id kamery albo adres IP) |
| Wykryj nie znajduje kamer | Podsieć, login i hasło zapisane przed Wykryj; kamera odpowiada w przeglądarce; dla innej sieci **Dodatkowe adresy** |
| Status „Złe hasło” | Login w przeglądarce; użytkownik ma prawo podglądu; Hikvision mógł zablokować IP (odczekaj 30 min) |
| Stan „offline”, a kamera działa | Adres zdjęcia (tutorial, krok 2); `journalctl -u vclu` z `Kamera <id>` |
| Brak zdarzeń | Detekcja włączona w kamerze (strefy ruchu, linia, AI); w stanie na dashboardzie „zdarzenia: …” mówi, co nie działa; spróbuj **Zdarzenia: ONVIF** |
| Ruch trzyma się za długo lub za krótko | **Jak długo trzymać 1 po zdarzeniu** |
| Brak powiadomień | Włączone w ustawieniach i przy kamerze, **Kiedy** (np. ktoś jest w domu), przerwa, wstrzymanie na dashboardzie, vCLU sparowany z chmurą |
| Pusta galeria | Po restarcie vCLU to normalne; port serwera galerii zajęty (log `galeria: serwer HTTP`) |

## Nowe w 0.3.0

- Od vCLU 1.17 powiadomienia wysyłane do wszystkich mają własnego nadawcę `kamery`: na stronie Powiadomienia można go osobno wyciszyć albo wybrać mu kanały. Powiadomienia tylko dla administratorów i na starszym vCLU idą jak dotąd. Po aktualizacji otwórz kreator i zapisz moduł ponownie.
- Nowa opcja kreatora: dashboard w aplikacji tylko w domu (bez chmury), wymaga vCLU 1.17+.
