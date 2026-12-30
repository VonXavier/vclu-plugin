# Zadania Pro (@vonxavier/zadania-pro) 1.2.1

Domowe zadania, jednorazowe i powtarzane, z osobami, punktami i przypomnieniami. Na podstawie wtyczki
[Zadania](https://github.com/Domktorymysli/vclu-plugins/tree/main/plugins/zadania) 1.0.0 (vCLU, MIT).
Wymaga vCLU 1.17 lub nowszego. Bez dodatkowych zgód.

## Nowe w 1.2.1

- Pole kreatora **Domownicy** jest teraz wymagane (wpisz np. `Ania, Tomek`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Instalacja

1. **Plugins → Repositories**: dodaj `https://github.com/VonXavier/vclu-plugin`.
2. **Install** przy Zadania Pro. Od razu powstaje strona `/d/zadania_pro_zadania` z kafelkami: lista, edytor,
   kroki na dziś, gotowe zadania, ranking i historia.
3. **⚙**: wpisz domowników (`Ania, Tomek`), wybierz powiadomienia, zapisz moduł w kroku **Kod**.
4. **Editor → Reload Lua Runtime**. Teraz strona jest też w aplikacji i działają powiadomienia.

Dotknij nazwy zadania (ołówek), a na górze otworzy się edytor: termin, osoba, punkty, priorytet, kroki.
W polu „Inny termin” wpiszesz to, czego nie ma na przyciskach: `co 2 tygodnie w piątek`, `24 grudnia o 15`,
`@Ania`. Krok na liście „Kroki na dziś” poprawisz, stukając jego treść (w panelu; w aplikacji, gdy to obsłuży).
Pole na nowe gotowe zadanie pojawia się po dotknięciu „Zmień”.

## Co wpisywać

Terminy jak w Zadaniach (`jutro 15`, `co niedziela rano`, `co 2 tygodnie`, `24 grudnia`), a do tego:

| Tekst | Znaczenie |
|---|---|
| `@Ania` | zadanie Ani |
| `@Ania @Tomek`, `na zmianę` | po każdym wykonaniu powtarzanego zadania kolej przechodzi dalej |
| `2pkt`, `3pkt` | punkty (domyślnie 1) |
| `ważne` lub `!` na końcu | na górze dnia |

## Osoby i punkty

Dashboard nie mówi, kto dotknął. Punkty dostaje osoba, do której zadanie należy. Przy zadaniu bez osoby
dotknij nazwy zrobionego na kafelku (`kto? dotknij`). Przycisk „Zrobione” w powiadomieniu daje punkty temu,
kto go nacisnął, jeśli nazywa się w aplikacji tak jak na liście domowników. Ranking liczy tydzień od
poniedziałku i miesiąc kalendarzowy; historia trzyma 90 dni.

## Powiadomienia

Wysyła je moduł z kreatora, więc vCLU musi być sparowane z chmurą.

- o godzinie zadania (`rano` 8:00, `po południu` 14:00, `wieczorem` 19:00), z przyciskami **Zrobione** i
  **Jutro** (działają 12 godzin); zadanie „ważne” idzie z wysokim priorytetem,
- rano (7:30) co jest na dziś i wieczorem (20:00) co zostało,
- o dodanych i zrobionych, zbierane i wysyłane najwyżej raz na 3 minuty.

Przypomnienie o zadaniu z osobą idzie tylko do niej, gdy imię jest takie samo jak w aplikacji vclu i osoba
udostępnia obecność. Pozostałe powiadomienia mają nadawcę `zadania`: na stronie **Powiadomienia** w vCLU
możesz je wyciszyć albo skierować gdzie indziej. Te osobiste są tam pod nadawcą `general`.

## Głos i moduły

Akcje `add`, `done` (z `who`), `postpone`, `list` (z `who`), `remove`. Z modułu także
`add`, `done(nazwa, kto)`, `steps()`, `toggleStep(id, zrobiony)`, `note`, `change`, `ranking("week"|"month")`, `history()`, `pending(kto)`, `onChange`.

## Ograniczenia

Zadania z wtyczki Zadania nie przenoszą się same. Obie wtyczki mogą działać obok siebie, ale głos
powinien mieć włączony tylko jedną, bo mają te same akcje.

## Aktualizacja

Zaktualizuj wtyczkę, przejdź jeszcze raz kreator (**⚙**), zapisz moduł w kroku **Kod** i przeładuj Lua. Zadania,
punkty i historia zostają. Nowy moduł nie tworzy już strony `/d/zadaniapro`, wszystko jest na
`/d/zadania_pro_zadania`; skróty i kafle ustawione na starą stronę przypnij od nowa.

## Zmiany

### 1.2.0

- Jedna strona: kafelki na własnej stronie wtyczki, od razu po instalacji. Zniknęła prosta strona z listami.
- Przyciski „Zrobione” i „Jutro” pod przypomnieniem.
- Powiadomienia na stronie Powiadomienia (nadawca `zadania`).
- Poprawianie kroku przez stuknięcie jego treści.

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
