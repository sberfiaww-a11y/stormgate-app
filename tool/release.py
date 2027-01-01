"""Подготовка сборки и выпуска. Запускается в GitHub Actions, работает и на своём компьютере. Нужен Python 3.9 или новее.

    version    номер версии из pubspec.yaml, с --tag сверяет его с меткой
    defines    настройки сборки для --dart-define-from-file
    signing    ключ подписи Android из секретов
    manifest   latest.json и контрольные суммы готовых файлов
"""
import argparse
import base64
import binascii
import hashlib
import json
import os
import re
import sys
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parent.parent

# Имена без номера версии: ссылка releases/latest/download/... остаётся прежней, и в боте её не нужно менять.
ANDROID = "StormGate-android-universal.apk"
ANDROID_ARM64 = "StormGate-android-arm64-v8a.apk"
WINDOWS = "StormGate-windows-x64-setup.exe"
WINDOWS_PORTABLE = "StormGate-windows-x64-portable.zip"
BUILDS = (ANDROID, ANDROID_ARM64, WINDOWS, WINDOWS_PORTABLE)


class Problem(Exception):
    pass


def app_version(root: Path = ROOT) -> str:
    found = re.search(r"^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$", (root / "pubspec.yaml").read_text("utf-8"), re.MULTILINE)
    if not found:
        raise Problem("pubspec.yaml: нужна строка вида version: 1.0.0+1")
    return found[1]


def check_tag(version: str, tag: str) -> None:
    if tag and tag != f"v{version}":
        raise Problem(f"Метка {tag} не совпадает с версией {version} в pubspec.yaml")


def _https(name: str, value: str, *, origin: bool = False) -> str:
    link = urlsplit(value)
    if link.scheme != "https" or not link.hostname or link.username or (origin and (link.path.strip("/") or link.query or link.fragment)):
        raise Problem(f"{name}: нужен адрес https://домен" + ("" if origin else "/путь"))
    return value.rstrip("/") if origin else value


def defines(env, version: str) -> tuple[dict[str, str], list[str]]:
    """Настройки сборки и список того, чего не хватает для выпуска."""
    repository = f"https://github.com/{env['GITHUB_REPOSITORY']}" if env.get("GITHUB_REPOSITORY") else ""
    api, bot = env.get("API_BASE", "").strip(), env.get("BOT_USERNAME", "").strip().removeprefix("@")
    manifest = env.get("UPDATE_MANIFEST", "").strip() or (f"{repository}/releases/latest/download/latest.json" if repository else "")
    source = env.get("SOURCE_URL", "").strip() or repository
    winter = env.get("SEASON_WINTER", "").strip().lower() or "false"
    if winter not in ("true", "false"):
        raise Problem("SEASON_WINTER: допустимы true и false")
    if bot and not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]{3,31}", bot):
        raise Problem("BOT_USERNAME: нужно имя бота без ссылки")
    values = {
        "APP_VERSION": version,
        "API_BASE": _https("API_BASE", api, origin=True) if api else "",
        "BOT_USERNAME": bot,
        "UPDATE_MANIFEST": _https("UPDATE_MANIFEST", manifest) if manifest else "",
        "SOURCE_URL": _https("SOURCE_URL", source) if source else "",
        "SEASON_WINTER": winter,
    }
    return values, [name for name in ("API_BASE", "BOT_USERNAME", "SOURCE_URL") if not values[name]]


def _property(value: str) -> str:
    """Значение для key.properties. Java читает его как Latin-1 и понимает обратную косую черту как начало кода."""
    text = "".join(c if " " < c < "\x7f" and c not in "\\:=#!" else f"\\u{ord(c):04x}" for c in value)
    if any(ord(c) > 0xFFFF for c in value):
        raise Problem("В пароле ключа есть знак, который не принимает Java")
    return text


def signing(env, android: Path) -> bool:
    """Записывает ключ и key.properties. False: ключа нет, сборка пойдёт с отладочной подписью."""
    names = ("ANDROID_KEYSTORE_BASE64", "ANDROID_KEYSTORE_PASSWORD", "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD")
    missing = [name for name in names if not env.get(name)]
    if len(missing) == len(names):
        return False
    if missing:
        raise Problem("Не хватает секретов: " + ", ".join(missing))
    try:
        keystore = base64.b64decode("".join(env[names[0]].split()), validate=True)
    except binascii.Error:
        raise Problem("ANDROID_KEYSTORE_BASE64: значение не похоже на Base64") from None
    store = android / "release.keystore"
    store.write_bytes(keystore)
    lines = {"storeFile": store.resolve().as_posix(), "storePassword": env[names[1]], "keyAlias": env[names[2]], "keyPassword": env[names[3]]}
    (android / "key.properties").write_text("".join(f"{name}={_property(value)}\n" for name, value in lines.items()), "ascii")
    return True


def notes_of(changelog: str, version: str) -> dict[str, str]:
    section = re.search(rf"^## {re.escape(version)}\s*$(.*?)(?=^## |\Z)", changelog, re.MULTILINE | re.DOTALL)
    notes = dict(re.findall(r"^- (ru|en): (\S.*?)\s*$", section[1] if section else "", re.MULTILINE))
    if set(notes) != {"ru", "en"}:
        raise Problem(f"CHANGELOG.md: в разделе {version} нужны строки «- ru:» и «- en:»")
    return notes


def manifest(dist: Path, base: str, version: str, notes: dict[str, str]) -> dict:
    lost = [name for name in BUILDS if not (dist / name).is_file()]
    if lost:
        raise Problem("Нет готовых файлов: " + ", ".join(lost))
    base = _https("DOWNLOAD_BASE", base).rstrip("/")

    def build(name: str) -> dict:
        data = (dist / name).read_bytes()
        return {"url": f"{base}/{name}", "sha256": hashlib.sha256(data).hexdigest(), "size": len(data)}

    return {"version": version, "notes": notes, "android": build(ANDROID), "windows": build(WINDOWS)}


def main(arguments: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Подготовка сборки и выпуска StormGate")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("version").add_argument("--tag", default="")
    for name in ("defines", "signing"):
        command = commands.add_parser(name)
        command.add_argument("--release", action="store_true", help="остановиться, если для выпуска чего-то не хватает")
        if name == "defines":
            command.add_argument("--out", type=Path, default=ROOT / "dist" / "defines.json")
    command = commands.add_parser("manifest")
    command.add_argument("--dist", type=Path, default=ROOT / "dist")
    command.add_argument("--base", required=True, help="адрес папки, из которой файлы будут скачивать")
    command.add_argument("--notes", type=Path, help="куда записать описание выпуска для GitHub")
    options = parser.parse_args(arguments)
    try:
        version = app_version()
        if options.command == "version":
            check_tag(version, options.tag)
            print(version)
        elif options.command == "defines":
            values, missing = defines(os.environ, version)
            if missing and options.release:
                raise Problem("Для выпуска задайте переменные репозитория: " + ", ".join(missing))
            if missing:
                print("::warning::Не заданы " + ", ".join(missing) + ": такая сборка годится только для проверки")
            options.out.parent.mkdir(parents=True, exist_ok=True)
            options.out.write_text(json.dumps(values, ensure_ascii=False, indent=2) + "\n", "utf-8")
        elif options.command == "signing":
            if not signing(os.environ, ROOT / "android"):
                if options.release:
                    raise Problem("Для выпуска нужен ключ подписи Android: четыре секрета ANDROID_*, порядок в docs/RELEASE.md")
                print("::warning::Ключа подписи нет: APK подписан отладочным ключом и годится только для проверки")
        else:
            notes = notes_of((ROOT / "CHANGELOG.md").read_text("utf-8"), version)
            data = manifest(options.dist, options.base, version, notes)
            (options.dist / "latest.json").write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", "utf-8")
            sums = [f"{hashlib.sha256((options.dist / name).read_bytes()).hexdigest()}  {name}\n" for name in sorted((*BUILDS, "latest.json"))]
            (options.dist / "SHA256SUMS.txt").write_bytes("".join(sums).encode("ascii"))
            if options.notes:
                options.notes.write_text(f"{notes['ru']}\n\n{notes['en']}\n", "utf-8")
    except Problem as problem:
        print(f"::error::{problem}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8")
    raise SystemExit(main(sys.argv[1:]))
