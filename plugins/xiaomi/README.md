# Xiaomi

Łączy vCLU z urządzeniami z aplikacji **Mi Home (Xiaomi Home)** przez chmurę Xiaomi. Logujesz się kodem QR,
kreator pobiera urządzenia z konta i sam pisze moduł.

Wymagania: vCLU 1.14 lub nowsze, konto Xiaomi z dodanymi urządzeniami, dostęp vCLU do internetu.

> **Status: wersja 0.1.0, jeszcze nie sprawdzona na prawdziwym koncie ani urządzeniach.** Testowana tylko na
> symulacji chmury Xiaomi. Możliwy problem przy logowaniu opisuje sekcja „Znane ograniczenia”.

## Instalacja

1. **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin`, zainstaluj **Xiaomi**.
2. **Konfiguruj → Ustawienia:** wybierz region `de`, jeśli konto jest europejskie (np. polskie), i zapisz.
   Przy złym regionie kreator nie znajdzie urządzeń; po zmianie regionu zaloguj się ponownie.
3. Kliknij **Zaloguj**. Zeskanuj kod w Mi Home albo otwórz link i zaloguj się.
4. **Urządzenia → Wykryj**, popraw nazwy i pomieszczenia.
5. **Kod → Zapisz do modułu i przeładuj**.

Hasło do konta Xiaomi nie trafia do vCLU. Tokeny sesji są trzymane w sekretach wtyczki.

## Co obsługuje

Wtyczka czyta opis funkcji każdego modelu z [miot-spec.org](https://miot-spec.org).

| Urządzenie | Jako co |
|---|---|
| Lampki i żarówki | światło: włącz/wyłącz, jasność, temperatura barwowa, kolor (jeśli lampka je ma) |
| Gniazdka i przełączniki | przełącznik |
| Czujniki | temperatura, wilgotność, bateria, światło, moc; ruch, obecność, drzwi, zalanie |
| Odkurzacze (np. X20+) | przełącznik (włącz: sprzątanie, wyłącz: powrót do bazy), stan, tryb, bateria, przyciski stop i do bazy |
| Każde urządzenie | stan online (domyślnie nie wystawiany) |

Sprzątanie wybranych pokoi i stref nie jest obsługiwane.

## Znane ograniczenia

- **Logowanie:** vCLU przekazuje wtyczce tylko pierwsze ciasteczko z odpowiedzi serwera. Jeśli Xiaomi nie wyśle
  `serviceToken` jako pierwszego, kreator pokaże błąd z nazwą ciasteczka, które dostał. Wtedy potrzebna jest
  zmiana w vCLU.
- **Czujniki Bluetooth** (np. Mi Temperature and Humidity Monitor): chmura dostaje odczyty tylko przez bramkę
  lub hub Bluetooth dodany do tego samego konta. Bez niego wartości nie będą się odświeżać.
- Zmiany z aplikacji lub przycisku na urządzeniu pojawiają się przy następnym odczycie (domyślnie do 30 s).
- To rozwiązanie chmurowe: bez internetu urządzenia nie odpowiedzą. Sterowanie lokalne nie jest zaimplementowane.
- Urządzenia udostępnione z cudzego konta mogą nie pojawić się na liście.

## Ze skryptu

```lua
local xiaomi = Plugin.getPlugin("@vonxavier/xiaomi")
-- identyfikatory (did, siid, piid) widać w kroku z urządzeniami kreatora
local lampka = xiaomi:entity("DID", "light", { siid = 2, on = 1, bright = 2 })
lampka:setBrightness(40)
```

Rodzaje: `switch`, `light`, `vacuum` (`start()`, `stop()`, `dock()`), `number`, `binary`, `text` (`setMode(nazwa)`),
`button` (`execute()`), `online`.
