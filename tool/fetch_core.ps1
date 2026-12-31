# Скачивает ядро sing-box для Windows в windows\core и сверяет его с закреплённым отпечатком.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$version = '1.14.12'
$sha256 = '9ac21f14aa2b5e7c9f93109959403fcdbce16932af774e134c34f0ee0da89a47'

$name = "sing-box-$version-windows-amd64"
$target = Join-Path (Split-Path -Parent $PSScriptRoot) 'windows\core\sing-box.exe'
$work = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $archive = Join-Path $work 'core.zip'
    Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/SagerNet/sing-box/releases/download/v$version/$name.zip" -OutFile $archive
    $actual = (Get-FileHash -Algorithm SHA256 -Path $archive).Hash
    if ($actual -ne $sha256) { throw "Отпечаток архива не совпал с закреплённым: $actual" }
    Expand-Archive -Path $archive -DestinationPath $work
    $core = Get-ChildItem -Path $work -Recurse -Filter 'sing-box.exe' | Select-Object -First 1
    if (-not $core) { throw 'В архиве нет sing-box.exe' }
    Copy-Item -Path $core.FullName -Destination $target -Force
} finally {
    Remove-Item -Recurse -Force -Path $work
}
Write-Output "Готово: windows\core\sing-box.exe, версия $version"
