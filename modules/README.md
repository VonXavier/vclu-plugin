# Moduły vCLU

Zwykłe moduły Lua. To nie są wtyczki, więc nie instaluje się ich z panelu **Plugins**.

| Moduł | Co robi | Gdzie wgrać w vCLU |
|---|---|---|
| [zakupy_powiadomienia](zakupy_powiadomienia/init.lua) | Wysyła powiadomienie do aplikacji vclu, gdy ktoś dopisze coś do listy zakupów ([wtyczka zakupy](../plugins/zakupy/README.md)). | `modules/zakupy_powiadomienia/init.lua` |
| [rolety](rolety/init.lua) | Ustawia kąt lameli według pozycji słońca; roleta zostaje opuszczona. | `modules/rolety_slonce/init.lua` |

`rolety` to wersja archiwalna, nie najnowsza.

Przed użyciem uzupełnij w pliku położenie i listę rolet. Domyślnie `DRY_RUN = true`: moduł tylko zapisuje w logu, co by zrobił.
