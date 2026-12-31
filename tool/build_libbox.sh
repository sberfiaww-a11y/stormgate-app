#!/usr/bin/env bash
# Собирает ядро sing-box для Android: android/app/libs/libbox.aar.
#
# Нужны git, Go 1.26, JDK 17 и Android SDK с NDK 28.0.13004108. На Windows запускайте в WSL: сценарий ядра рассчитан
# на Linux и macOS. Первая сборка занимает десятки минут, дальше файл берётся готовым.
#
#   tool/build_libbox.sh [android/arm64,android/arm,android/amd64]
set -euo pipefail

version=1.14.12
commit=68c269c0f816ab3740a29f8531ba544e56694506
gomobile=v0.1.13
platform=${1:-android/arm64,android/arm,android/amd64}

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

git -c advice.detachedHead=false clone --quiet --depth 1 --branch "v$version" https://github.com/SagerNet/sing-box "$work/sing-box"
cd "$work/sing-box"
# Метку можно переставить на другой коммит, отпечаток коммита подменить нельзя.
actual=$(git rev-parse HEAD)
if [ "$actual" != "$commit" ]; then
  echo "Метка v$version указывает на $actual, ожидался $commit" >&2
  exit 1
fi

go install "github.com/sagernet/gomobile/cmd/gomobile@$gomobile"
go install "github.com/sagernet/gomobile/cmd/gobind@$gomobile"
PATH="$PATH:$(go env GOPATH)/bin"
export PATH
go run ./cmd/internal/build_libbox -target android -platform "$platform"

mkdir -p "$root/android/app/libs"
cp libbox.aar "$root/android/app/libs/libbox.aar"
echo "Готово: android/app/libs/libbox.aar"
