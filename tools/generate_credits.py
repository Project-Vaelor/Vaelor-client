#!/usr/bin/env python3
"""Генерация credits.json из SPDX-отчёта `reuse spdx`.

Данные об авторстве и лицензиях берутся из REUSE.toml и SPDX-заголовков
клиента и сабмодуля assets. Скрипт не хранит ручной список ассетов.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ASSETS_ROOT = ROOT / "assets"
CREDITS_PATH = ROOT / "credits.json"

CLIENT_URL = "https://github.com/Project-Vaelor/Vaelor-client"
ASSETS_URL = "https://github.com/Project-Vaelor/Vaelor-assets"

LICENSE_URLS = {
    "CC0-1.0": "https://creativecommons.org/publicdomain/zero/1.0/",
    "CC-BY-4.0": "https://creativecommons.org/licenses/by/4.0/",
    "MPL-2.0": "https://www.mozilla.org/MPL/2.0/",
}

ASSET_EXTENSIONS = {
    ".fbx",
    ".gd",
    ".glb",
    ".gltf",
    ".jpg",
    ".jpeg",
    ".mp3",
    ".obj",
    ".ogg",
    ".png",
    ".tres",
    ".tscn",
    ".wav",
    ".webp",
}

COPYRIGHT_RE = re.compile(r"^SPDX-FileCopyrightText:\s*(.+)$")
AUTHOR_RE = re.compile(r"^(?:\d{4}(?:-\d{4})?\s+)?(.+)$")


def _find_reuse() -> str:
    reuse = shutil.which("reuse")
    if reuse is None:
        raise SystemExit(
            "Не найден reuse. Установите его, например: uv tool install reuse"
        )
    return reuse


def _reuse_spdx(reuse: str, root: Path) -> tuple[list[dict], str]:
    result = subprocess.run(
        [reuse, "--root", str(root), "spdx"],
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    if result.returncode != 0:
        raise SystemExit(
            f"reuse spdx завершился с ошибкой для {root}:\n{result.stdout}\n{result.stderr}"
        )
    files = _parse_spdx(result.stdout)
    if not files:
        raise SystemExit(f"reuse spdx не вернул файлов для {root}")
    match = re.search(r"^Creator: Tool: reuse-(\S+)", result.stdout, re.MULTILINE)
    version = match.group(1) if match else ""
    return files, version


def _parse_spdx(text: str) -> list[dict]:
    files: list[dict] = []
    current: dict | None = None
    collecting_copyright = False
    copyright_parts: list[str] = []

    def flush_copyright() -> None:
        nonlocal collecting_copyright, copyright_parts
        if current is not None and copyright_parts:
            value = " ".join(copyright_parts).strip()
            value = value.replace("<text>", "").replace("</text>", "").strip()
            if value and value != "NONE" and not current.get("copyright"):
                current["copyright"] = value
        collecting_copyright = False
        copyright_parts = []

    for raw_line in text.splitlines():
        line = raw_line.strip()
        if collecting_copyright:
            if "</text>" in line:
                copyright_parts.append(line.split("</text>", 1)[0])
                flush_copyright()
            else:
                copyright_parts.append(line)
            continue
        if line.startswith("FileName: "):
            flush_copyright()
            path = line[len("FileName: ") :].strip()
            if path.startswith("./"):
                path = path[2:]
            current = {"path": path, "licenses": [], "copyright": ""}
            files.append(current)
        elif current is not None and line.startswith("LicenseInfoInFile: "):
            license_id = line[len("LicenseInfoInFile: ") :].strip()
            if license_id and license_id not in current["licenses"]:
                current["licenses"].append(license_id)
        elif current is not None and line.startswith("FileCopyrightText: "):
            value = line[len("FileCopyrightText: ") :].strip()
            if value.startswith("<text>"):
                value = value[len("<text>") :]
                if "</text>" in value:
                    copyright_parts.append(value.split("</text>", 1)[0])
                    flush_copyright()
                else:
                    copyright_parts.append(value)
                    collecting_copyright = True
            elif value and value != "NONE":
                copyright_parts.append(value)
                flush_copyright()
    flush_copyright()
    return files


def _entry_metadata(file_entry: dict) -> tuple[str, str]:
    copyright_value = str(file_entry.get("copyright", ""))
    licenses = file_entry.get("licenses") or []
    license_value = " AND ".join(str(item) for item in licenses)
    match = COPYRIGHT_RE.match(copyright_value)
    if match:
        copyright_value = match.group(1).strip()
    return copyright_value, license_value


def _author_from_copyright(copyright_text: str) -> str:
    match = AUTHOR_RE.match(copyright_text)
    return match.group(1).strip() if match else copyright_text


def _make_entry(
    *,
    name: str,
    copyright_text: str,
    license_id: str,
    source: str,
    paths: list[str],
    modifications: str,
    files_count: int | None = None,
) -> dict:
    entry = {
        "name": name,
        "author": _author_from_copyright(copyright_text) if copyright_text else "",
        "copyright": copyright_text,
        "license": license_id,
        "license_url": LICENSE_URLS.get(license_id, ""),
        "source": source,
        "paths": paths,
        "modifications": modifications,
    }
    if files_count is not None:
        entry["files_count"] = files_count
    return entry


def _generate_code(reuse: str) -> tuple[dict, str]:
    files, reuse_version = _reuse_spdx(reuse, ROOT)
    groups: dict[tuple[str, str], int] = {}
    for file_entry in files:
        copyright_text, license_id = _entry_metadata(file_entry)
        key = (copyright_text, license_id)
        groups[key] = groups.get(key, 0) + 1
    if not groups:
        raise SystemExit("reuse spdx не вернул файлов клиента")

    (copyright_text, license_id), count = sorted(groups.items())[0]
    code = _make_entry(
        name="Vaelor Client — исходный код",
        copyright_text=copyright_text,
        license_id=license_id,
        source=CLIENT_URL,
        paths=[],
        modifications="Исходный код клиента Vaelor.",
        files_count=sum(groups.values()),
    )
    return code, reuse_version


def _generate_assets(reuse: str) -> list[dict]:
    files, _ = _reuse_spdx(reuse, ASSETS_ROOT)
    groups: dict[tuple[str, str], set[str]] = {}
    for file_entry in files:
        path = str(file_entry.get("path", "")).replace("\\", "/").lstrip("./")
        if Path(path).suffix.lower() not in ASSET_EXTENSIONS:
            continue
        copyright_text, license_id = _entry_metadata(file_entry)
        groups.setdefault((copyright_text, license_id), set()).add(path)

    entries = []
    for (copyright_text, license_id), paths_set in sorted(
        groups.items(), key=lambda item: (item[0][1], item[0][0])
    ):
        paths = sorted(paths_set)
        if len(paths) == 1:
            name = f"Ассет: {paths[0].rsplit('/', 1)[-1]}"
            source = f"{ASSETS_URL}/blob/main/{paths[0]}"
        else:
            author = _author_from_copyright(copyright_text)
            name = f"Ассеты Vaelor — {author}" if author else "Ассеты Vaelor"
            source = f"{ASSETS_URL}/tree/main"
        entries.append(
            _make_entry(
                name=name,
                copyright_text=copyright_text,
                license_id=license_id,
                source=source,
                paths=paths,
                modifications="Без изменений (используется в Vaelor как есть).",
            )
        )
    if not entries:
        raise SystemExit("reuse lint не нашёл ассетов в assets")
    return entries


def _render() -> str:
    reuse = _find_reuse()
    code, reuse_version = _generate_code(reuse)
    assets = _generate_assets(reuse)
    payload = {
        "schema_version": 1,
        "generator": "reuse",
        "reuse_version": reuse_version,
        "code": code,
        "assets": assets,
    }
    return json.dumps(payload, indent=2, ensure_ascii=False) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description="Сгенерировать credits.json через reuse")
    parser.add_argument(
        "--check",
        action="store_true",
        help="Проверить, что credits.json актуален, не перезаписывая файл",
    )
    args = parser.parse_args()
    rendered = _render()
    if args.check:
        current = CREDITS_PATH.read_text(encoding="utf-8") if CREDITS_PATH.exists() else ""
        if current != rendered:
            print(
                "credits.json устарел. Запустите: python3 tools/generate_credits.py",
                file=sys.stderr,
            )
            return 1
        print("credits.json актуален")
        return 0
    CREDITS_PATH.write_text(rendered, encoding="utf-8")
    print(f"Записан {CREDITS_PATH.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
