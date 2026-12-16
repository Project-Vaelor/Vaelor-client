# client

Запуск: `godot --path "./" --run`

Исходники карт (`world_src/`) и экспорт чанков живут в репозитории карт — `Vaelor-world`:

```
godot --headless --path ../Vaelor-world --script res://tools/export_world.gd
```

После клонирования подтяните ассеты (сабмодуль `assets`, репозиторий `Vaelor-assets`):

```
git submodule update --init --recursive
git -C assets lfs pull
```
