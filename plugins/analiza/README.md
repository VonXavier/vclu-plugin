# Analiza Grenton (@vonxavier/analiza) 0.1.3

Analiza instalacji Grentona na żywo w przeglądarce. Moduł tylko czyta stany i pyta CLU o czas pracy, niczego nie przełącza.

> **Status:** strona działa na vCLU (0.1.2). Poszczególne zakładki nie są jeszcze sprawdzone na prawdziwej instalacji.

Wymagania: vCLU 1.14 lub nowszy. Inne pluginy (np. www dash) nie są potrzebne.

## Instalacja

1. Zainstaluj plugin, w **Konfiguruj** ustaw hasło (co najmniej 8 znaków).
2. Obejrzyj kod modułu pokazany przez kreator i zapisz.
3. Otwórz `http://<adres vCLU>:8081/analiza` (login `admin`).

**Port.** vCLU ma jeden serwer HTTP dla wszystkich modułów, a port ustala ten, który uruchomi go pierwszy. Jeśli inny
moduł (np. galeria [Kamer](../kamery/README.md)) ładuje się wcześniej, strona jest na jego porcie, np. 8095. Wpisz
wtedy ten port w **Konfiguruj**.

## Co pokazuje

| Zakładka | Zawartość |
|---|---|
| Na żywo | zdarzenia z filtrem (kto wywołał), najaktywniejsze obiekty z 24 h, alarm przy 10 zmianach w 10 s, zapis CSV |
| Zdrowie | dla każdego CLU: czas odpowiedzi, czas pracy, restarty, błędy; lista wszystkich obiektów i stanów |
| Audyt | pętle, odwołania do nieistniejących obiektów, nieużywane wejścia, wyjścia i skrypty, domyślne nazwy |
| Mapa | co czym steruje, z kodem zdarzeń i skryptów |

## Audyt i mapa

Wczytaj projekt `.omp` albo pliki `om.lua` i `user.lua`, albo użyj **Pobierz z pluginu OM** (wymaga kopii w pluginie
[OM](../om/README.md)). Pliki są analizowane w przeglądarce. Z projektu czytane są tylko `system.xml` i skrypty,
bez `properties.xml` z kluczami. Analiza kodu jest przybliżona: odwołań budowanych dynamicznie nie widzi.

## Moduł i bezpieczeństwo

Plugin nie prosi o uprawnienia. Wygenerowany moduł działa jak każdy moduł vCLU, czyli poza piaskownicą pluginów:
czyta rejestr i zdarzenia, pyta CLU o `get(0)` i wystawia stronę za hasłem po HTTP (bez szyfrowania, używaj w sieci
domowej albo przez VPN). Historia zdarzeń jest w pamięci i znika po restarcie.
