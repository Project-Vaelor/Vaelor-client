# client

Запуск: `godot --path "./" --run`

Экспорт мира (сцены `world_src/*.tscn` -> чанки сервера `../vaelor_server/src/vaelor_server/data/world/<location>/<cx>_<cz>.json`):

```
godot --headless --path client --script res://tools/export_world.gd
```
