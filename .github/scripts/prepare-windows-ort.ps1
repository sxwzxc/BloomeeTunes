$ErrorActionPreference = 'Stop'
if (-not $env:ORT_VERSION) {
    $env:ORT_VERSION = '1.24.4'
    Write-Warning 'BLOOMEE_WINDOWS_ORT_VERSION is unset. Using the pinned default 1.24.4.'
}
if ($env:ORT_VERSION -notmatch '^1\.24\.\d+$') {
    throw 'Expected a pinned 1.24.x release of Microsoft.ML.OnnxRuntime.DirectML.'
}
if (-not $env:DIRECTML_VERSION) {
    $env:DIRECTML_VERSION = '1.15.4'
    Write-Warning 'BLOOMEE_WINDOWS_DIRECTML_VERSION is unset. Using the pinned default 1.15.4.'
}
if ($env:DIRECTML_VERSION -notmatch '^\d+\.\d+\.\d+$') {
    throw 'Expected a pinned Microsoft.AI.DirectML release.'
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$stage = Join-Path $env:RUNNER_TEMP 'bloomee-windows-inference'
$packages = Join-Path $stage 'packages'
New-Item -ItemType Directory -Force -Path $packages | Out-Null

function Download-Package([string] $Id, [string] $Version) {
    $lower = $Id.ToLowerInvariant()
    $name = "$lower.$Version.nupkg"
    $file = Join-Path $packages $name
    Invoke-WebRequest -Uri "https://api.nuget.org/v3-flatcontainer/$lower/$Version/$name" -OutFile $file
    dotnet nuget verify $file --all | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Signature validation failed for $Id.$Version" }
    return $file
}

function Copy-Library([string] $Package, [string] $Name, [string[]] $Candidates) {
    $archive = [System.IO.Compression.ZipFile]::OpenRead($Package)
    try {
        foreach ($path in $Candidates) {
            $entry = $archive.GetEntry($path)
            if ($null -ne $entry -and $entry.Length -gt 0) {
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile(
                    $entry, (Join-Path $stage $Name), $true)
                return $true
            }
        }
        return $false
    } finally {
        $archive.Dispose()
    }
}

function Copy-Notices([string] $Package, [string] $Prefix) {
    $archive = [System.IO.Compression.ZipFile]::OpenRead($Package)
    try {
        foreach ($entry in $archive.Entries) {
            if ($entry.Name -notmatch '^(LICENSE|ThirdPartyNotices|ThirdPartyNotice|NOTICE)(\.txt|\.md)?$') { continue }
            $target = Join-Path $stage "$Prefix-$($entry.Name)"
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
        }
    } finally {
        $archive.Dispose()
    }
}

$ort = Download-Package 'Microsoft.ML.OnnxRuntime.DirectML' $env:ORT_VERSION
if (-not (Copy-Library $ort 'onnxruntime.dll' @('runtimes/win-x64/native/onnxruntime.dll'))) {
    throw 'Signed ONNX Runtime package does not contain the expected x64 DLL.'
}
Copy-Notices $ort 'onnxruntime'
if (-not (Copy-Library $ort 'DirectML.dll' @('runtimes/win-x64/native/DirectML.dll'))) {
    if (-not $env:DIRECTML_VERSION) { throw 'Set BLOOMEE_WINDOWS_DIRECTML_VERSION for this ORT package.' }
    $dml = Download-Package 'Microsoft.AI.DirectML' $env:DIRECTML_VERSION
    if (-not (Copy-Library $dml 'DirectML.dll' @('bin/x64-win/DirectML.dll', 'runtimes/win-x64/native/DirectML.dll'))) {
        throw 'Signed DirectML package does not contain the expected x64 DLL.'
    }
    Copy-Notices $dml 'directml'
}
"BLOOMEE_ORT_RUNTIME_DIR=$stage" >> $env:GITHUB_ENV
