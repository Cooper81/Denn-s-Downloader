# Erzeugt einmalig den Signaturschlüssel für die Android-APKs.
#   .\tool\create_keystore.ps1                 nur lokal erzeugen
#   .\tool\create_keystore.ps1 -UploadSecrets  zusätzlich als GitHub-Secrets hinterlegen
param([switch]$UploadSecrets, [string]$Repository = 'Cooper81/Denn-s-Downloader')
$ErrorActionPreference = 'Stop'

$android = Join-Path (Split-Path $PSScriptRoot) 'android'
$keystore = Join-Path $android 'denns-downloader.p12'
$properties = Join-Path $android 'key.properties'

if (-not (Test-Path $keystore)) {
  if (Test-Path $properties) { throw "$properties existiert bereits, aber der Keystore fehlt." }
  $openssl = (Get-Command openssl -ErrorAction SilentlyContinue).Source
  if (-not $openssl) {
    $openssl = @("$env:ProgramFiles\Git\usr\bin\openssl.exe", "$env:ProgramFiles\Git\mingw64\bin\openssl.exe") |
      Where-Object { Test-Path $_ } | Select-Object -First 1
  }
  if (-not $openssl) { throw 'openssl nicht gefunden. Es ist Teil von Git für Windows.' }

  $bytes = New-Object byte[] 24
  $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
  $rng.GetBytes($bytes)
  $password = -join ($bytes | ForEach-Object { $_.ToString('x2') })
  $keyPem = [IO.Path]::GetTempFileName()
  $certPem = [IO.Path]::GetTempFileName()
  # openssl schreibt Fortschritt nach stderr; ausgewertet wird nur der Exitcode.
  $ErrorActionPreference = 'Continue'
  try {
    $env:DENNS_KS_PASS = $password
    & $openssl req -x509 -newkey rsa:4096 -sha256 -days 10950 -nodes -keyout $keyPem -out $certPem -subj '/CN=Cooper81/O=Cooper81' 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'Schlüssel konnte nicht erzeugt werden.' }
    & $openssl pkcs12 -export -inkey $keyPem -in $certPem -name denns-downloader -out $keystore -passout env:DENNS_KS_PASS
    if ($LASTEXITCODE -ne 0) { throw 'Keystore konnte nicht geschrieben werden.' }
  } finally {
    Remove-Item Env:\DENNS_KS_PASS
    Remove-Item $keyPem, $certPem -Force
    $ErrorActionPreference = 'Stop'
  }
  [IO.File]::WriteAllText($properties, "storeFile=denns-downloader.p12`nstorePassword=$password`nkeyAlias=denns-downloader`nkeyPassword=$password`n")
  Write-Host "Erzeugt: $keystore und $properties"
  Write-Host 'WICHTIG: Beide Dateien außerhalb des Projekts sichern. Ohne sie sind keine Updates mehr möglich.'
} else {
  Write-Host "Vorhandener Schlüssel wird verwendet: $keystore"
}

if ($UploadSecrets) {
  $password = (Get-Content $properties | Where-Object { $_ -like 'storePassword=*' }) -replace '^storePassword=', ''
  gh secret set ANDROID_KEYSTORE_PASSWORD --repo $Repository --body $password
  if ($LASTEXITCODE -ne 0) { throw 'Secret ANDROID_KEYSTORE_PASSWORD konnte nicht gesetzt werden.' }
  # Nicht per Pipe: PowerShell hängt dort Zeichen an, die base64 ablehnt.
  $encoded = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystore))
  gh secret set ANDROID_KEYSTORE_BASE64 --repo $Repository --body $encoded
  if ($LASTEXITCODE -ne 0) { throw 'Secret ANDROID_KEYSTORE_BASE64 konnte nicht gesetzt werden.' }
  Write-Host "Secrets in $Repository hinterlegt."
}
