# client

Запуск: `godot --path "./" --run`

Исходники карт (`world_src/`) и экспорт чанков живут в репозитории карт — `Vaelor-world`:

После клонирования подтяните ассеты (сабмодуль `assets`, репозиторий `Vaelor-assets`):

```
git submodule update --init --recursive
git -C assets lfs pull
```
