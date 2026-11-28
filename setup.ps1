# Downloads a private JDK 17 and the Android SDK pieces needed by build.ps1 into .tools.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Tools = Join-Path $PSScriptRoot '.tools'
$Dl = Join-Path $Tools 'downloads'
New-Item -ItemType Directory -Force $Tools, $Dl | Out-Null

if (-not (Test-Path "$Tools\jdk")) {
    Write-Host '== JDK 17 (Temurin)'
    Invoke-WebRequest 'https://api.adoptium.net/v3/binary/latest/17/ga/windows/x64/jdk/hotspot/normal/eclipse' -OutFile "$Dl\jdk.zip"
    Expand-Archive "$Dl\jdk.zip" "$Tools\jdk"
}
$Jdk = Get-ChildItem "$Tools\jdk" -Directory | Select-Object -First 1
$env:JAVA_HOME = $Jdk.FullName
$env:Path = "$($Jdk.FullName)\bin;$env:Path"

$Sdk = Join-Path $Tools 'sdk'
if (-not (Test-Path "$Sdk\cmdline-tools\latest")) {
    Write-Host '== Android command-line tools'
    Invoke-WebRequest 'https://dl.google.com/android/repository/commandlinetools-win-11076708_latest.zip' -OutFile "$Dl\cmdline.zip"
    Expand-Archive "$Dl\cmdline.zip" "$Dl\cmdline" -Force
    New-Item -ItemType Directory -Force "$Sdk\cmdline-tools" | Out-Null
    Move-Item "$Dl\cmdline\cmdline-tools" "$Sdk\cmdline-tools\latest"
}

$libs = Join-Path $PSScriptRoot 'libs'
New-Item -ItemType Directory -Force $libs | Out-Null

# Pinned versions + SHA-256 of every third-party artifact we bundle (supply-chain protection).
# cloudflared: https://github.com/cloudflare/cloudflared/releases/tag/<version>
$CfVer = '2026.11.2'
# busybox-ndk commit: https://github.com/Magisk-Modules-Repo/busybox-ndk/tree/<commit>
$BbCommit = 'ad6700620120e3c475df05b0f8bfa7a40e741ee0'
$ltVer = '2.1.0-39'
$Expected = @{
    'libtorrent4j-2.1.0-39.jar'               = 'f3cc58c318c7bcb680c9e20fd69695dd149602f33ccd953f932790dc771a4e35'
    'libtorrent4j-android-arm64-2.1.0-39.jar' = '59aa4c32c0dc62c95e24c2e3fdf805624625a1f8214e2442fae492e381ecbbdc'
    'libtorrent4j-android-arm-2.1.0-39.jar'   = '914157778f514661aabe4d3e72451c1d3004401ce6659407ab7ce94a3f273fbc'
    'cloudflared-linux-arm64'                 = '04a7b7f08bce85d56b26ffe1fdbfbb21a074495a363d16f0783c40e25b5c5281'
    'cloudflared-linux-arm'                   = 'd219494581180764c6d2454409691bb06879d01b43cdeae12476070a7e4e4762'
    'busybox-arm64'                           = 'c629fce4b0dd3ba9775f851d0941e74582115f423258d3a79800f2bd11d30f5c'
    'busybox-arm'                             = '66436dc1e97d22886ed2d35bd69a9cb82bb0fdba4e4267c5184cee1d39a2f5f4'
}

function Fetch-Verified([string]$url, [string]$out, [string]$name) {
    if (-not (Test-Path $out)) {
        Write-Host "== $name"
        Invoke-WebRequest $url -OutFile $out
    }
    $h = (Get-FileHash $out -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($h -ne $Expected[$name]) {
        Remove-Item $out -Force
        throw "SHA-256 mismatch for $name (got $h, expected $($Expected[$name])) — refusing to bundle it"
    }
}

$ltBase = "https://repo1.maven.org/maven2/org/libtorrent4j"
foreach ($art in @('libtorrent4j', 'libtorrent4j-android-arm64', 'libtorrent4j-android-arm')) {
    $jar = Join-Path $libs "$art-$ltVer.jar"
    Fetch-Verified "$ltBase/$art/$ltVer/$art-$ltVer.jar" $jar "$art-$ltVer.jar"
}

foreach ($cf in @('arm64', 'arm')) {
    $bin = Join-Path $libs "cloudflared-linux-$cf"
    Fetch-Verified "https://github.com/cloudflare/cloudflared/releases/download/$CfVer/cloudflared-linux-$cf" $bin "cloudflared-linux-$cf"
}

foreach ($bb in @('busybox-arm64', 'busybox-arm')) {
    $bin = Join-Path $libs $bb
    Fetch-Verified "https://github.com/Magisk-Modules-Repo/busybox-ndk/raw/$BbCommit/$bb" $bin $bb
}

Write-Host '== platform 34 + build-tools 34 + 36 (accepting SDK licenses)'
$sm = "$Sdk\cmdline-tools\latest\bin\sdkmanager.bat"
('y`n' * 20) -replace '`n', "`n" | & $sm --sdk_root=$Sdk --licenses | Out-Null
# build-tools 36: 34's d8 crashes on libtorrent4j. 34 kept for other tools.
& $sm --sdk_root=$Sdk 'platforms;android-34' 'build-tools;34.0.0' 'build-tools;36.0.0'
if ($LASTEXITCODE -ne 0) { throw 'sdkmanager failed' }
Write-Host '== setup done — now run: .\build.ps1'
