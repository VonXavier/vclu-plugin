# Pluginy vCLU (@vonxavier)

W panelu vCLU: **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin`.

## Założenia w tworzeniu wtyczek

Prosta induicyjna konfiguracja na zasadach "klik i działa". Pamiętaj, że w większości przypadków trzeba dokonać konfiguracji wtyczek.

## Lista wtyczek

| Wtyczka | Co robi |
|---|---|
| [Analiza Grenton](plugins/analiza/README.md) | Analiza instalacji na żywo w przeglądarce: zdarzenia, zdrowie CLU, audyt konfiguracji i mapa powiązań. |
| [Automatyczny Dashboard](plugins/auto-dashboard/README.md) | Sam buduje dashboard ze świateł, ściemniaczy, rolet i czujników w vCLU, także dla aplikacji vclu. |
| [Auto & Edit Dashboard](plugins/auto-edit-dashboard/README.md) | Automatyczny dashboard z edycją w aplikacji vclu: nazwy, sekcje, ukrywanie, kolejność, motywy, zdjęcie domu, pogoda i kamery. |
| [Dashboard Total](plugins/dashboard-total/README.md) | Natywny dashboard vCLU: edycja w aplikacji, pokoje, sceny, plany, energia, wykresy i plan domu. |
| [Car-Dash](plugins/car-dash/README.md) | Dashboard do samochodu (CarPlay i Android Auto): 6 przycisków wybieranych z listy w kreatorze. |
| [BleBox](plugins/blebox/README.md) | Steruje urządzeniami switchBox, switchBoxD i gateBox po lokalnym HTTP, bez chmury. |
| [Energetyczny Kompas](plugins/energetyczny-kompas/README.md) | Dane z Energetycznego Kompasu PSE: zalecenie „zużywaj / oszczędzaj” na bieżącą i następną godzinę, wiatr, fotowoltaika i zapotrzebowanie jako czujniki i sygnały dla Grentona. |
| [Gree](plugins/gree/README.md) | Klimatyzatory Gree lokalnie po UDP, bez chmury: kreator znajduje je w sieci, termostat (temperatura, tryb, wentylator, nawiew) w Home Assistancie i HomeKit, włącz/wyłącz dla Grentona przez DOUT. |
| [Home Assistant](plugins/home-assistant/README.md) | Wciąga encje Home Assistanta do vCLU jednym kreatorem (światła, przełączniki, zamki, czujniki, rolety, termostaty, wentylatory, odtwarzacze, odkurzacze, listy zadań, sceny; wywołuje usługi i zdarzenia HA) i opcjonalnie przypisuje je do obiektów Grenton. |
| [Grenton](plugins/grenton-ha/README.md) | Pokazuje obiekty Grenton w Home Assistancie: kreator wykrywa obiekty CLU, Ty wybierasz które, jako co, z jaką nazwą i w którym pomieszczeniu. Drugi kierunek to plugin Home Assistant. |
| [IFTTT](plugins/ifttt/README.md) | Wysyła zdarzenia do IFTTT i przyjmuje z niego polecenia, bez otwierania portów. |
| [Historia](plugins/historia/README.md) | Wykresy z miesięcy i lat: wysyła pomiary do InfluxDB 1.x lub 2.x, a Grafana je rysuje. Skrypt instalacyjny stawia Grafanę (i bazę, jeśli jej nie masz) jedną komendą. |
| [InPost Paczki](plugins/inpost/README.md) | Znajduje numery paczek w Gmailu i daje Grentonowi sygnał: nowa, do odbioru, odebrana. |
| [Kamery Pro](plugins/kamery/README.md) | Kamery IP jako czujniki: kreator sam znajduje Hikvision, Dahua, Reolink i ONVIF, zdarzenia na żywo (ruch, osoba, pojazd, linia, strefa, sabotaż) dla Grentona, watchdog, galeria klatek, PTZ, tryb prywatności i opcjonalne powiadomienia w aplikacji vclu. |
| [OM: odczyt i zapis CLU](plugins/om/README.md) | Odczyt i zapis konfiguracji CLU jak w Object Managerze: kopie plików przez TFTP, wykrywanie zmian projektu, diff, przywracanie ze sprawdzeniem i restartem, zmienne i skrypty CLU. Wymaga zgód raw i TFTP. |
| [Obecność domowników](plugins/obecnosc/README.md) | Pokazuje, kto jest w domu, z aplikacji vclu: czujnik dla każdego domownika, „ktoś w domu” i sygnały dla Grentona. |
| [Rotenso](plugins/rotenso/README.md) | Klimatyzatory Rotenso (NetHome Plus, protokół Midea) lokalnie po TCP: kreator znajduje je w sieci, termostat (temperatura, tryb, wentylator) w Home Assistancie i HomeKit, włącz/wyłącz dla Grentona przez DOUT. |
| [Shelly](plugins/shelly/README.md) | Łączy Shelly Gen2 i nowsze z Grentonem po HTTP lub MQTT: kreator znajduje urządzenia w sieci, przypisuje je do DOUT i cech użytkownika, z pomiarem mocy. |
| [Skaner sieci](plugins/skaner/README.md) | Urządzenia w sieci domowej, ich otwarte porty TCP i usługi, z oznaczaniem nowych portów. |
| [Smartbob](plugins/smartbob/README.md) | Sterowniki Smartbob (ESPHome) lokalnie przez HTTP lub MQTT: wyjścia, światła, rolety, wejścia i czujniki klikane w kreatorze, z wystawieniem do Home Assistanta i Apple Home oraz przypisaniem do obiektów Grenton. |
| [Strażnik CLU](plugins/straznik-clu/README.md) | Pilnuje CLU Grentona: wykrywa restart i brak odpowiedzi (Uptime co minutę) i wysyła powiadomienie w aplikacji vclu. |
| [Tuya](plugins/tuya/README.md) | Urządzenia Tuya i Smart Life przez chmurę, z logowaniem kodem QR jak w Home Assistant: przełączniki, światła z jasnością i kolorem, czujniki, termostaty, wentylatory, rolety i sceny. |
| [www dash](plugins/www-dash/README.md) | Twój panel domu w przeglądarce: automatyczny widok z pokoi, mozaika pomieszczeń ze zdjęciami, dom na planie ze strefami pokoi, karty, historia, zawartość z pluginów, tryb tabletu, przeciąganie palcem między widokami, wykresy z pluginu Historia; opcjonalnie za loginem i hasłem lub PIN-em. |
| [Vaillant eBusd](plugins/vaillant/README.md) | Ogrzewanie Vaillant przez ebusd i MQTT: temperatury, ciśnienie, płomień, błędy i uszkodzone czujniki w vCLU i Grentonie, z wyborem, gdzie je wystawić (na razie tylko odczyt), z symulatorem pieca. |
| [WhatsApp i Messenger](plugins/komunikatory/README.md) | Powiadomienia na WhatsApp i Messenger przez CallMeBot, z wyborem kanału dla każdej osoby. |
| [Xiaomi](plugins/xiaomi/README.md) | Urządzenia Xiaomi Home z logowaniem kodem QR, przez chmurę lub lokalnie: odkurzacze, lampki, czujniki, oczyszczacze, klimatyzacja, rolety i sceny. |
| [Lista zakupów](plugins/zakupy/README.md) | Kilka list zakupów (np. po sklepach) na dashboardzie, z obsługą głosową i przez agentów, z powiadomieniami o nowych pozycjach w aplikacji vclu. |
| [Zadania Pro](plugins/zadania-pro/README.md) | Zadania domowe z osobami i kolejką, punktami i rankingiem, priorytetami, krokami i powiadomieniami w aplikacji vclu; własna strona dashboardu i obsługa głosem. |
| [Zdalne CLU](plugins/zdalne-clu/README.md) | Reguły „gdy X, zrób Y” na obiektach CLU klikane w kreatorze, bez kodu: włącz, wyłącz, impuls, wartość, cecha i skrypt CLU, powiadomienie w aplikacji vclu. |
| [Zigbee](plugins/zigbee/README.md) | Urządzenia Zigbee z Zigbee2MQTT jednym kreatorem: czujniki, światła, gniazda, rolety, termostaty i przyciski, z wyborem, gdzie je wystawić (aplikacja vCLU, Home Assistant, Apple Home), opcjonalnie przypisane do obiektów Grenton. |

## Moduły

Moduły Lua, które nie są wtyczkami: [modules/](modules/README.md).
