[CmdletBinding()]
param(
    [switch] $NoRun,
    [switch] $CleanNativeRuntime,
    [switch] $SkipNativeRuntime,
    [switch] $SkipOrt,
    [switch] $NoPubGet,
    [string] $BuildNumber = '',
    [string] $FlutterRoot = ''
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$FlutterVersion = '3.47.7'
$RuntimeRoot = Join-Path $ProjectRoot 'build\windows-local'
$NativeStage = Join-Path $RuntimeRoot 'audio'
$NativeRuntime = Join-Path $NativeStage 'runtime'
$OrtRuntime = Join-Path $RuntimeRoot 'inference'

function Stop-RunningApp {
    Get-Process -Name 'bloomee' -ErrorAction SilentlyContinue | Stop-Process -Force
}

function Resolve-Flutter([string] $RequestedRoot) {
    if (-not [string]::IsNullOrWhiteSpace($RequestedRoot)) {
        $candidate = Join-Path ([IO.Path]::GetFullPath($RequestedRoot)) 'bin\flutter.bat'
        if (Test-Path -LiteralPath $candidate) { return $candidate }
        throw "Flutter SDK not found at $RequestedRoot."
    }
    $configured = [Environment]::GetEnvironmentVariable('BLOOMEE_FLUTTER_ROOT', 'User')
    if (-not [string]::IsNullOrWhiteSpace($configured)) {
        $candidate = Join-Path $configured 'bin\flutter.bat'
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    $command = Get-Command flutter.bat -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $candidate = "C:\src\flutter-$FlutterVersion\bin\flutter.bat"
    if (Test-Path -LiteralPath $candidate) { return $candidate }
    throw 'Flutter was not found. Run .\setup_windows_build.ps1 first.'
}

function Invoke-Checked([string] $FilePath, [string[]] $Arguments) {
    & $FilePath @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Command failed with exit code $LASTEXITCODE`: $FilePath $($Arguments -join ' ')"
    }
}

function Find-MsysBash {
    foreach ($candidate in @('C:\msys64\usr\bin\bash.exe', 'C:\Program Files\MSYS2\usr\bin\bash.exe')) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    throw 'MSYS2 was not found. Run .\setup_windows_build.ps1 first.'
}

function Build-NativeRuntime([string] $Bash) {
    if ($CleanNativeRuntime -and (Test-Path -LiteralPath $NativeStage)) {
        Remove-Item -LiteralPath $NativeStage -Recurse -Force
    }
    New-Item -ItemType Directory -Path $NativeStage -Force | Out-Null
    $sdkDir = Join-Path $NativeStage 'sdk'
    $env:BLOOMEE_STEAM_AUDIO_SDK_DIR = $sdkDir
    if (-not (Test-Path -LiteralPath (Join-Path $sdkDir 'steamaudio\lib\windows-x64\phonon.dll'))) {
        Write-Host 'Downloading and verifying Steam Audio SDK ...'
        $fetch = (Join-Path $ProjectRoot 'packages\bloomee_mpv\fetch-steam-audio-sdk.sh').Replace('\', '/')
        $sdkArg = $sdkDir.Replace('\', '/')
        Invoke-Checked $Bash @('-lc', "bash '$fetch' '$sdkArg' windows")
    }
    Write-Host 'Building the Windows native audio runtime (first run can take several minutes) ...'
    $buildScript = (Join-Path $ProjectRoot 'packages\bloomee_mpv\build-windows-ucrt64.sh').Replace('\', '/')
    $stageArg = $NativeStage.Replace('\', '/')
    $cargo = Get-Command cargo.exe -ErrorAction SilentlyContinue
    if (-not $cargo) { throw 'cargo.exe was not found. Install Rust with rustup and rerun setup_windows_build.ps1.' }
    $cargoBin = (Split-Path -Parent $cargo.Source).Replace('\', '/')
    $cargoDrive = $cargoBin.Substring(0, 1).ToLowerInvariant()
    $cargoBinMsys = "/$cargoDrive$($cargoBin.Substring(2))"
    $ucrtBinMsys = '/ucrt64/bin'
    $env:Path = "$cargoBin;$env:Path"
    $nativeCommand = "export MSYSTEM=UCRT64; export PATH='$cargoBinMsys':'$ucrtBinMsys':`$PATH; bash '$buildScript' '$stageArg'"
    Invoke-Checked $Bash @('-lc', $nativeCommand)
    if (-not (Test-Path -LiteralPath (Join-Path $NativeRuntime 'libmpv-2.dll')) -or
        -not (Test-Path -LiteralPath (Join-Path $NativeRuntime 'bloomee_dsp.dll'))) {
        throw "Native runtime was not produced at $NativeRuntime."
    }
}

Set-Location $ProjectRoot
$flutter = Resolve-Flutter $FlutterRoot
$bash = Find-MsysBash
Stop-RunningApp

if (-not $NoPubGet) {
    Write-Host 'Restoring locked Flutter dependencies ...'
    Invoke-Checked $flutter @('pub', 'get', '--enforce-lockfile')
}

if (-not $SkipNativeRuntime) {
    $runtimeReady =
        (Test-Path -LiteralPath (Join-Path $NativeRuntime 'libmpv-2.dll')) -and
        (Test-Path -LiteralPath (Join-Path $NativeRuntime 'bloomee_dsp.dll'))
    if ($CleanNativeRuntime -or -not $runtimeReady) {
        Build-NativeRuntime $bash
    } else {
        Write-Host "Reusing cached native runtime at $NativeRuntime"
    }
} elseif (-not (Test-Path -LiteralPath (Join-Path $NativeRuntime 'libmpv-2.dll')) -or
          -not (Test-Path -LiteralPath (Join-Path $NativeRuntime 'bloomee_dsp.dll'))) {
    throw "-SkipNativeRuntime requires an existing native runtime at $NativeRuntime. Run without -SkipNativeRuntime first."
}

$env:BLOOMEE_MPV_RUNTIME_DIR = $NativeRuntime
if ($SkipOrt) {
    Remove-Item Env:BLOOMEE_ORT_RUNTIME_DIR -ErrorAction SilentlyContinue
} elseif ((Test-Path -LiteralPath (Join-Path $OrtRuntime 'onnxruntime.dll')) -and
           (Test-Path -LiteralPath (Join-Path $OrtRuntime 'DirectML.dll'))) {
    $env:BLOOMEE_ORT_RUNTIME_DIR = $OrtRuntime
} else {
    Remove-Item Env:BLOOMEE_ORT_RUNTIME_DIR -ErrorAction SilentlyContinue
    Write-Warning "No staged ONNX Runtime found at $OrtRuntime; continuing without offline inference DLLs."
}

$number = if ([string]::IsNullOrWhiteSpace($BuildNumber)) {
    [DateTimeOffset]::Now.ToUnixTimeSeconds().ToString()
} else { $BuildNumber }
$defines = @('--dart-define=BLOOMEE_RELEASE_CHANNEL=preview')
if (-not [string]::IsNullOrWhiteSpace($env:BLOOMEE_RELEASE_REPOSITORY)) {
    $defines += "--dart-define=BLOOMEE_RELEASE_REPOSITORY=$env:BLOOMEE_RELEASE_REPOSITORY"
}
Write-Host 'Building Windows release ...'
Invoke-Checked $flutter (@('build', 'windows', '--release', '--build-number', $number) + $defines)

$exe = Join-Path $ProjectRoot 'build\windows\x64\runner\Release\bloomee.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw "Release executable not found at $exe." }
Write-Host "Release build ready: $exe" -ForegroundColor Green

if (-not $NoRun) {
    Write-Host 'Launching release build ...'
    Start-Process -FilePath $exe -WorkingDirectory (Split-Path -Parent $exe)
}
