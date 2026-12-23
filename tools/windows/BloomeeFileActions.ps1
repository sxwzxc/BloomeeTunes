# Optional portable-install file actions. Does not set Windows defaults.
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $Executable,
    [switch] $Uninstall
)

$ErrorActionPreference = 'Stop'
$classes = 'Registry::HKEY_CURRENT_USER\Software\Classes'
$programId = 'BloomeeTunes.PortableAudio'
$extensions = '.mp3', '.flac', '.m4a', '.ogg', '.opus', '.wav', '.aac', '.aiff', '.wv', '.ape', '.mpc', '.oga', '.spx', '.wma', '.m3u', '.m3u8', '.cue'
$verbs = @('BloomeeTunes.Play', 'BloomeeTunes.Enqueue')
$program = "$classes\$programId"

if ($Uninstall) {
    if (!$PSCmdlet.ShouldProcess('Current user AsterTune file actions', 'Remove')) { return }
    foreach ($extension in $extensions) {
        $openWith = "$classes\$extension\OpenWithProgids"
        if (Test-Path -LiteralPath $openWith) {
            Remove-ItemProperty -LiteralPath $openWith -Name $programId -ErrorAction SilentlyContinue
        }
        foreach ($verb in $verbs) {
            $key = "$classes\SystemFileAssociations\$extension\shell\$verb"
            if (Test-Path -LiteralPath "$key\command") { Remove-Item -LiteralPath "$key\command" }
            if (Test-Path -LiteralPath $key) { Remove-Item -LiteralPath $key }
        }
    }
    foreach ($key in @("$program\shell\open\command", "$program\shell\open", "$program\shell", $program)) {
        if (Test-Path -LiteralPath $key) { Remove-Item -LiteralPath $key }
    }
    return
}

if (!$Executable) { throw 'Specify -Executable with the portable AsterTune executable (bloomee.exe).' }
$exe = Get-Item -LiteralPath $Executable
if ($exe -isnot [System.IO.FileInfo] -or $exe.Name -ine 'bloomee.exe') {
    throw 'Choose bloomee.exe from your portable AsterTune installation.'
}
if (!$PSCmdlet.ShouldProcess($exe.FullName, 'Register current user Open With and Explorer actions')) { return }

function Set-DefaultValue([string] $Path, [string] $Value) {
    New-Item -Path $Path -Force | Out-Null
    Set-Item -LiteralPath $Path -Value $Value
}

$quotedExe = '"{0}"' -f $exe.FullName
Set-DefaultValue $program 'AsterTune'
Set-DefaultValue "$program\shell\open\command" "$quotedExe `"%1`""
foreach ($extension in $extensions) {
    $openWith = "$classes\$extension\OpenWithProgids"
    New-Item -Path $openWith -Force | Out-Null
    New-ItemProperty -LiteralPath $openWith -Name $programId -Value '' -PropertyType String -Force | Out-Null
    foreach ($verb in $verbs) {
        $key = "$classes\SystemFileAssociations\$extension\shell\$verb"
        $enqueue = $verb -eq 'BloomeeTunes.Enqueue'
        Set-DefaultValue $key $(if ($enqueue) { 'Add to AsterTune queue' } else { 'Play with AsterTune' })
        New-ItemProperty -LiteralPath $key -Name MultiSelectModel -Value Single -PropertyType String -Force | Out-Null
        $flag = if ($enqueue) { ' --enqueue' } else { '' }
        Set-DefaultValue "$key\command" "$quotedExe$flag `"%1`""
    }
}
