param(
    [Parameter(Mandatory = $true)][string]$AppDirectory,
    [Parameter(Mandatory = $true)][string]$BundleDirectory
)

$ErrorActionPreference = 'Stop'
$pairs = [ordered]@{
    'build/windows/app.so' = 'data/app.so'
    'build/flutter_assets/AssetManifest.bin' = 'data/flutter_assets/AssetManifest.bin'
    'windows/flutter/ephemeral/flutter_windows.dll' = 'flutter_windows.dll'
    'windows/flutter/ephemeral/icudtl.dat' = 'data/icudtl.dat'
}
foreach ($pair in $pairs.GetEnumerator()) {
    $built = Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $AppDirectory $pair.Key)
    $bundled = Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $BundleDirectory $pair.Value)
    if ($built.Hash -ne $bundled.Hash) {
        throw "Windows release bundle differs from the Flutter build at $($pair.Value)"
    }
}
Write-Output 'Verified Windows AOT, asset manifest, engine and ICU data.'
