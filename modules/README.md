# Moduły vCLU

Zwykłe moduły Lua. To nie są wtyczki, więc nie instaluje się ich z panelu **Plugins**.

| Moduł | Co robi | Gdzie wgrać w vCLU |
|---|---|---|
| [rolety](rolety/init.lua) | Ustawia kąt lameli według pozycji słońca; roleta zostaje opuszczona. | `modules/rolety_slonce/init.lua` |

`rolety` to wersja archiwalna, nie najnowsza.

Przed użyciem uzupełnij w pliku położenie i listę rolet. Domyślnie `DRY_RUN = true`: moduł tylko zapisuje w logu, co by zrobił.

Moduł powiadomień listy zakupów jest od wersji 1.2.2 w pakiecie wtyczki: [plugins/zakupy/zakupy_powiadomienia.lua](../plugins/zakupy/zakupy_powiadomienia.lua) (wgraj jako `modules/zakupy_powiadomienia.lua`).
