# Zadania Pro (@vonxavier/zadania-pro) 1.1.1

Domowe zadania, jednorazowe i powtarzane, z osobami, punktami i przypomnieniami. Na podstawie wtyczki
[Zadania](https://github.com/Domktorymysli/vclu-plugins/tree/main/plugins/zadania) 1.0.0 (vCLU, MIT).
Wymaga vCLU 1.15 lub nowszego. Bez dodatkowych zgód.

## Instalacja

1. **Plugins → Repositories**: dodaj `https://github.com/VonXavier/vclu-plugin`.
2. **Install** przy Zadania Pro. Od razu powstaje strona `/d/zadania_pro_zadania`.
3. **⚙**: wpisz domowników (`Ania, Tomek`), wybierz powiadomienia, zapisz moduł w kroku **Kod**.
4. **Editor → Reload Lua Runtime**. Powstaje strona z kafelkami: `/d/zadaniapro`. Zastępuje prostą, chyba że
   w kreatorze włączysz „Także prosta strona z listami”.

| Strona | Skąd | Co ma |
|---|---|---|
| `/d/zadania_pro_zadania` | wtyczka | listy na dziś i później, kroki, zmiana zadania, ranking, historia |
| `/d/zadaniapro` | moduł z kreatora | rysowane kafelki: lista, edytor, kroki na dziś, gotowe zadania, ranking i historia |

vCLU (do 1.16.1) nie pozwala wtyczce wstawić własnych kafelków na swoją stronę, stąd dwie strony.

Na stronie z kafelkami dotknij nazwy zadania (ołówek), a na górze otworzy się edytor: termin, osoba, punkty,
priorytet, kroki. W polu „Inny termin” wpiszesz to, czego nie ma na przyciskach: `co 2 tygodnie w piątek`,
`24 grudnia o 15`, `@Ania`. Pole na nowe gotowe zadanie pojawia się po dotknięciu „Zmień”.

## Co wpisywać

Terminy jak w Zadaniach (`jutro 15`, `co niedziela rano`, `co 2 tygodnie`, `24 grudnia`), a do tego:

| Tekst | Znaczenie |
|---|---|
| `@Ania` | zadanie Ani |
| `@Ania @Tomek`, `na zmianę` | po każdym wykonaniu powtarzanego zadania kolej przechodzi dalej |
| `2pkt`, `3pkt` | punkty (domyślnie 1) |
| `ważne` lub `!` na końcu | na górze dnia |

Na stronie wtyczki: `kwiaty > co sobotę @Ania` zmienia zadanie (`@nikt` i `zwykłe` cofają osobę i priorytet),
`zakupy > mleko; chleb` daje kroki (najwyżej 6), `zakupy > przy okazji apteka` notatkę, `zakupy > -` usuwa.

## Osoby i punkty

Dashboard nie mówi, kto dotknął. Punkty dostaje osoba, do której zadanie należy. Przy zadaniu bez osoby
dotknij nazwy zrobionego na kafelku (`kto? dotknij`) albo wybierz imię na stronie wtyczki. Ranking liczy
tydzień od poniedziałku i miesiąc kalendarzowy; historia trzyma 90 dni.

## Powiadomienia

Wysyła je moduł z kreatora przez `Cloud.notify`, więc vCLU musi być sparowane z chmurą.

- o godzinie zadania (`rano` 8:00, `po południu` 14:00, `wieczorem` 19:00),
- rano (7:30) co jest na dziś i wieczorem (20:00) co zostało,
- o dodanych i zrobionych, zbierane i wysyłane najwyżej raz na 3 minuty.

Przypomnienie o zadaniu z osobą idzie tylko do niej, gdy imię jest takie samo jak w aplikacji vclu i osoba
udostępnia obecność. W przeciwnym razie dostają je wszyscy.

## Głos i moduły

Akcje `add`, `done` (z `who`), `postpone`, `list` (z `who`), `remove`. Z modułu także
`add`, `done(nazwa, kto)`, `steps()`, `toggleStep(id, zrobiony)`, `note`, `change`, `ranking("week"|"month")`, `history()`, `pending(kto)`, `onChange`.

## Ograniczenia

Zadania z wtyczki Zadania nie przenoszą się same. Obie wtyczki mogą działać obok siebie, ale głos
powinien mieć włączony tylko jedną, bo mają te same akcje.

## Aktualizacja

Zaktualizuj wtyczkę, przejdź jeszcze raz kreator (**⚙**), zapisz moduł w kroku **Kod** i przeładuj Lua. Zadania,
punkty i historia zostają. Do tego czasu działa poprzedni wygląd stron.

## Zmiany

### 1.1.1

- Lista na stronie z kafelkami ma wysokość dopasowaną do liczby zadań: 2, 3, 4 albo 6 wierszy.

### 1.1.0

- Edytor otwiera się na górze strony, a przy zadaniach jest ołówek.
- Pole „Inny termin”, kroki na dziś do odhaczania na stronie, historia do 40 pozycji na stronach.
- Jedna strona w aplikacji: prosta tylko na życzenie (ustawienie w kreatorze) albo bez kafelków.
- Strona z kafelkami wymaga logowania.
- Niższe kafelki, ikony, nagłówki bez powtórzeń, pole na gotowe zadanie tylko podczas zmieniania.
- Notatka i kroki z edytora trafiają do otwartego zadania także wtedy, gdy dwa mają tę samą nazwę.

### 1.0.0

- Pierwsza wersja.
