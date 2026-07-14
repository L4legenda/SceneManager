# ScreenManager для Godot 4

Плагин добавляет в верхнюю панель редактора вкладку **ScreenManager** со штатным
`GraphEdit`. В графе доступны два узла:

- **Start** — выбор сцены и сигнала её корневого узла;
- **End** — конечная точка перехода.

После выбора сигнала у `Start` появляется выходной порт, который можно соединить
с `End`. При смене сцены или сигнала старое соединение удаляется.

Состояние графа автоматически хранится в `res://screen_manager_graph.json`:
сцены, выбранные сигналы, созданные узлы, соединения, позиции и прокрутка
восстанавливаются при следующем открытии плагина.

Во время игры Autoload `ScreenManager` читает этот граф, подписывается на
выбранные сигналы корневого узла активной сцены и автоматически переходит к
сцене, соединённой с соответствующим выходом.

## Установка

1. Скопируйте папку `addons/screen_manager` в корень проекта Godot.
2. Откройте **Project → Project Settings → Plugins**.
3. Включите **ScreenManager**.
4. Откройте вкладку **ScreenManager** в верхней части редактора.

Плагин также добавляет одноимённый Autoload для переключения сцен с затемнением,
историей переходов и возвратом назад.

```gdscript
await ScreenManager.change_screen("res://screens/main_menu.tscn")
await ScreenManager.change_screen("res://screens/game.tscn", 0.5)
await ScreenManager.go_back()
await ScreenManager.reload_screen()
```

Доступны сигналы `transition_started`, `transition_finished` и
`transition_failed`, свойство `is_transitioning`, а также методы
`clear_history()` и `get_current_screen_path()`.
