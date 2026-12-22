[CmdletBinding()]
param([switch]$Apply)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
if (!(Test-Path -LiteralPath (Join-Path $root 'ToaplanV25.qpf') -PathType Leaf)) {
    throw "Not a ToaplanV25 checkout: $root"
}
foreach ($name in 'db', 'incremental_db') {
    $path = Join-Path $root $name
    if (!(Test-Path -LiteralPath $path)) { continue }
    $item = Get-Item -LiteralPath $path -Force
    if (!$item.PSIsContainer -or $item.FullName -ne $path -or
        ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Unexpected database path: $path"
    }
    if ($Apply) {
        if (Get-ChildItem -LiteralPath $path -Force -Recurse -Attributes ReparsePoint | Select-Object -First 1) {
            throw "Database contains a link: $path"
        }
        Remove-Item -LiteralPath $path -Force -Recurse
        Write-Output "Removed $path"
    } else {
        Write-Output "Would remove $path"
    }
}
