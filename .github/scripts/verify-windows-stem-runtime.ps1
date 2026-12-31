param(
    [Parameter(Mandatory = $true)]
    [string] $Bundle
)

$ErrorActionPreference = 'Stop'
$bundlePath = (Resolve-Path -LiteralPath $Bundle).Path
$rust = Join-Path $bundlePath 'rust_lib_Bloomee.dll'
$ort = Join-Path $bundlePath 'onnxruntime.dll'
$directml = Join-Path $bundlePath 'DirectML.dll'

foreach ($path in @($rust, $ort, $directml)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Windows stem runtime is missing $path"
    }
}

$env:ORT_DYLIB_PATH = $ort
$source = @"
using System;
using System.Runtime.InteropServices;

public static class BloomeeWindowsStemProbe
{
    [DllImport(@"$rust", CallingConvention = CallingConvention.Cdecl)]
    public static extern UInt32 bloomee_windows_stem_capabilities();
}
"@
Add-Type -TypeDefinition $source

$capabilities = [BloomeeWindowsStemProbe]::bloomee_windows_stem_capabilities()
if (($capabilities -band 1) -eq 0) {
    throw 'Windows stem runtime loaded, but CPU inference is unavailable.'
}

[pscustomobject]@{
    Capabilities = $capabilities
    CpuAvailable = (($capabilities -band 1) -ne 0)
    DirectMLAvailable = (($capabilities -band 2) -ne 0)
}
