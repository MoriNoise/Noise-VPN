# Noise VPN - Android release key, made once.
#
# Run from the project folder:   powershell -ExecutionPolicy Bypass -File android\make-release-key.ps1
#
# What it does:
#   1. Creates android\app\noisevpn-release.jks (if it doesn't exist yet) with
#      a random password. Both files below are in android\.gitignore, so they
#      are never committed.
#   2. Writes android\key.properties, so local release builds use the same key.
#   3. Puts the two values GitHub Actions needs into GitHub Secrets (with the
#      GitHub CLI, if it is installed and logged in) or prints them for you to
#      paste in by hand.
#
# Keep a copy of the .jks file and its password somewhere safe. If they are
# lost, no new APK can be installed over the old one ever again.

$ErrorActionPreference = 'Stop'

$androidDir = $PSScriptRoot
$keystore = Join-Path $androidDir 'app\noisevpn-release.jks'
$propsFile = Join-Path $androidDir 'key.properties'
$alias = 'noisevpn'

function Find-Keytool {
    $cmd = Get-Command keytool -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @()
    if ($env:JAVA_HOME) { $candidates += (Join-Path $env:JAVA_HOME 'bin\keytool.exe') }
    $candidates += @(
        "$env:ProgramFiles\Android\Android Studio\jbr\bin\keytool.exe",
        "$env:ProgramFiles\Android\Android Studio\jre\bin\keytool.exe",
        "$env:LOCALAPPDATA\Programs\Android Studio\jbr\bin\keytool.exe",
        "${env:ProgramFiles(x86)}\Android\Android Studio\jbr\bin\keytool.exe"
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
    $jdks = Get-ChildItem "$env:ProgramFiles\Java", "$env:ProgramFiles\Eclipse Adoptium", "$env:ProgramFiles\Microsoft" -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { Join-Path $_.FullName 'bin\keytool.exe' } | Where-Object { Test-Path $_ }
    if ($jdks) { return @($jdks)[0] }
    return $null
}

function New-Password {
    $chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
    $bytes = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}

function Read-Props($path) {
    $map = @{}
    foreach ($line in Get-Content $path) {
        if ($line -match '^\s*([^#=]+?)\s*=\s*(.*)$') { $map[$Matches[1]] = $Matches[2].Trim() }
    }
    return $map
}

if (Test-Path $keystore) {
    if (-not (Test-Path $propsFile)) {
        throw "$keystore exists but android\key.properties is missing, so its password is unknown. Restore key.properties from your backup."
    }
    $props = Read-Props $propsFile
    $password = $props['storePassword']
    $alias = $props['keyAlias']
    Write-Host "Using the existing key: $keystore" -ForegroundColor Yellow
} else {
    $keytool = Find-Keytool
    if (-not $keytool) {
        throw "keytool was not found. Install Android Studio (it ships a JDK) or any JDK 17+, then run this again."
    }
    $password = New-Password
    # PKCS12 keystores use one password for the store and the key.
    & $keytool -genkeypair -v `
        -keystore $keystore -storetype PKCS12 -storepass $password -keypass $password `
        -alias $alias -keyalg RSA -keysize 4096 -validity 36500 `
        -dname 'CN=Noise VPN, O=Noise VPN'
    if ($LASTEXITCODE -ne 0) { throw 'keytool failed.' }
    Write-Host "Created $keystore" -ForegroundColor Green
}

# Local release builds use the same key.
@(
    "storePassword=$password",
    "keyPassword=$password",
    "keyAlias=$alias",
    'storeFile=noisevpn-release.jks'
) | Set-Content -Path $propsFile -Encoding ASCII
Write-Host "Wrote $propsFile"

$base64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystore))

$gh = Get-Command gh -ErrorAction SilentlyContinue
$setByGh = $false
if ($gh) {
    & gh auth status *> $null
    if ($LASTEXITCODE -eq 0) {
        Push-Location (Split-Path $androidDir -Parent)
        try {
            $ok = $true
            foreach ($pair in @(
                    @('ANDROID_KEYSTORE_BASE64', $base64),
                    @('ANDROID_KEYSTORE_PASSWORD', $password),
                    @('ANDROID_KEY_ALIAS', $alias))) {
                & gh secret set $pair[0] --body $pair[1]
                if ($LASTEXITCODE -ne 0) { $ok = $false }
            }
            $setByGh = $ok
        } finally {
            Pop-Location
        }
    }
}

Write-Host ''
if ($setByGh) {
    Write-Host 'GitHub Secrets are set. The next push builds a properly signed APK.' -ForegroundColor Green
} else {
    $secretsUrl = 'https://github.com/MoriNoise/Noise-VPN/settings/secrets/actions/new'
    Write-Host "Add these in GitHub -> Settings -> Secrets and variables -> Actions -> New repository secret:" -ForegroundColor Cyan
    Write-Host "  $secretsUrl"
    Write-Host ''
    Write-Host '  ANDROID_KEYSTORE_PASSWORD' -ForegroundColor Cyan
    Write-Host "    $password"
    Write-Host '  ANDROID_KEY_ALIAS' -ForegroundColor Cyan
    Write-Host "    $alias"
    Write-Host '  ANDROID_KEYSTORE_BASE64' -ForegroundColor Cyan
    Write-Host '    (long text, copied to the clipboard now - paste it as the value)'
    Set-Clipboard -Value $base64
}
Write-Host ''
Write-Host 'Back up android\app\noisevpn-release.jks and android\key.properties somewhere safe (not in the repo).' -ForegroundColor Yellow
