param(
    [Parameter(Mandatory=$true)][string]$SqlCipherDll,
    [Parameter(Mandatory=$true)][string]$ExpectedSha256,
    [string]$ReleaseDirectory = "build/windows/x64/runner/Release"
)
$ErrorActionPreference = "Stop"
if ($ExpectedSha256 -notmatch '^[a-fA-F0-9]{64}$') {
    throw "A trusted SHA-256 digest is required."
}
$source = (Resolve-Path -LiteralPath $SqlCipherDll).Path
$actual = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
if ($actual -ne $ExpectedSha256) {
    throw "SQLCipher binary checksum mismatch."
}
$destination = (Resolve-Path -LiteralPath $ReleaseDirectory).Path
if (-not (Get-ChildItem -LiteralPath $destination -Filter '*.exe' -File)) {
    throw "Build the Windows release before packaging SQLCipher."
}
$target = Join-Path $destination 'sqlcipher.dll'
Copy-Item -LiteralPath $source -Destination $target -Force
if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $ExpectedSha256) {
    throw "Packaged SQLCipher checksum mismatch."
}
Write-Host "Verified SQLCipher DLL packaged. Run encrypted-storage smoke tests before distribution."
