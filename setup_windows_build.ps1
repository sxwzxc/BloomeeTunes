[CmdletBinding()]
param(
    [string] $FlutterRoot = '',
    [switch] $SkipFlutter,
    [switch] $SkipMsys2
)

$ErrorActionPreference = 'Stop'
$FlutterVersion = '3.47.7'
$ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

function Require-Command([string] $Name) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required command '$Name' was not found."
    }
}

function Add-UserPathEntry([string] $Entry) {
    $current = [Environment]::GetEnvironmentVariable('Path', 'User')
    $entries = @($current -split ';' | Where-Object { $_ })
    if ($entries -notcontains $Entry) {
        $entries += $Entry
        [Environment]::SetEnvironmentVariable('Path', ($entries -join ';'), 'User')
    }
    if (($env:Path -split ';') -notcontains $Entry) {
        $env:Path = "$Entry;$env:Path"
    }
}

function Remove-UserPathEntry([string] $Entry) {
    $current = [Environment]::GetEnvironmentVariable('Path', 'User')
    $entries = @($current -split ';' | Where-Object { $_ -and $_ -ne $Entry })
    [Environment]::SetEnvironmentVariable('Path', ($entries -join ';'), 'User')
    $env:Path = (($env:Path -split ';' | Where-Object { $_ -and $_ -ne $Entry }) -join ';')
}

Require-Command 'git'
Require-Command 'rustup'
Require-Command 'cmake'

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path -LiteralPath $vswhere)) {
    throw 'Visual Studio 2022 with the Desktop development with C++ workload is required.'
}
$vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vsPath) {
    throw 'Visual Studio 2022 C++ tools were not found. Install the Desktop development with C++ workload.'
}
Write-Host "Visual Studio: $vsPath"

if ([string]::IsNullOrWhiteSpace($FlutterRoot)) {
    $FlutterRoot = [Environment]::GetEnvironmentVariable('BLOOMEE_FLUTTER_ROOT', 'User')
}
if ([string]::IsNullOrWhiteSpace($FlutterRoot)) {
    $FlutterRoot = "C:\src\flutter-$FlutterVersion"
}
$FlutterRoot = [IO.Path]::GetFullPath($FlutterRoot)
$flutterBat = Join-Path $FlutterRoot 'bin\flutter.bat'

if (-not $SkipFlutter -and -not (Test-Path -LiteralPath $flutterBat)) {
    New-Item -ItemType Directory -Path (Split-Path -Parent $FlutterRoot) -Force | Out-Null
    Write-Host "Cloning Flutter $FlutterVersion into $FlutterRoot ..."
    & git clone --branch $FlutterVersion --depth 1 https://github.com/flutter/flutter.git $FlutterRoot
    if ($LASTEXITCODE -ne 0) { throw 'Flutter clone failed.' }
}
if (-not (Test-Path -LiteralPath $flutterBat)) {
    throw "Flutter SDK not found at $FlutterRoot. Remove -SkipFlutter to install it."
}

[Environment]::SetEnvironmentVariable('BLOOMEE_FLUTTER_ROOT', $FlutterRoot, 'User')
Add-UserPathEntry (Join-Path $FlutterRoot 'bin')
& $flutterBat config --enable-windows-desktop
if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows desktop configuration failed.' }
& $flutterBat precache --windows
if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows engine download failed.' }
$versionLine = (& $flutterBat --version | Select-Object -First 1) -join ''
if ($versionLine -notmatch "Flutter $FlutterVersion") {
    throw "Expected Flutter $FlutterVersion but found: $versionLine"
}
Write-Host $versionLine

$msysRoot = 'C:\msys64'
$msysBash = Join-Path $msysRoot 'usr\bin\bash.exe'
if (-not $SkipMsys2 -and -not (Test-Path -LiteralPath $msysBash)) {
    Require-Command 'winget'
    Write-Host 'Installing MSYS2 ...'
    & winget install --id MSYS2.MSYS2 --exact --silent --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) { throw 'MSYS2 installation failed.' }
}
if (-not (Test-Path -LiteralPath $msysBash)) {
    throw "MSYS2 was not found at $msysRoot. Install MSYS2 or omit -SkipMsys2."
}

$env:MSYS2_PATH_TYPE = 'inherit'
$packages = @(
    'git', 'curl', 'patch', 'unzip', 'python',
    'mingw-w64-ucrt-x86_64-gcc',
    'mingw-w64-ucrt-x86_64-meson',
    'mingw-w64-ucrt-x86_64-pkgconf',
    'mingw-w64-ucrt-x86_64-ffmpeg',
    'mingw-w64-ucrt-x86_64-libplacebo',
    'mingw-w64-ucrt-x86_64-libass',
    'mingw-w64-ucrt-x86_64-libiconv'
)
Write-Host 'Installing/updating MSYS2 UCRT64 build dependencies ...'
& $msysBash -lc ("export MSYSTEM=UCRT64; export MSYS_NO_PATHCONV=1; export MSYS2_ARG_CONV_EXCL='*'; pacman -Sy --noconfirm --needed " + ($packages -join ' '))
if ($LASTEXITCODE -ne 0) { throw 'MSYS2 dependency installation failed.' }

Write-Host 'Installing the Rust GNU Windows target ...'
& rustup target add x86_64-pc-windows-gnu
if ($LASTEXITCODE -ne 0) { throw 'Rust GNU Windows target installation failed.' }

Set-Location $ProjectRoot
Write-Host ''
Write-Host 'Windows build environment is ready.' -ForegroundColor Green
Write-Host "Flutter: $FlutterRoot"
Write-Host 'Run .\run_windows_release.ps1 to build and launch the release app.'
Write-Host 'The first run builds the cached native audio runtime and may take several minutes.'
