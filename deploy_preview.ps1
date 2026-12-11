<#
  deploy_preview.ps1

  Builds the CURRENT git branch with the same settings as the live build and
  publishes it to a temporary Firebase PREVIEW link.

  It cannot touch the live site (remedyhandbook.com): the only Firebase command
  it runs is "hosting:channel:deploy", and it refuses the channel name "live".

  Usage:
    .\deploy_preview.ps1
    .\deploy_preview.ps1 -Channel test -Expires 7d

  IMPORTANT: a preview uses the LIVE database and the LIVE payment and courier
  accounts. Browse and test freely, but do not complete a checkout or create a
  shipment from a preview unless you really mean to.
#>
param(
    [string]$Channel = 'test',
    [string]$Expires = '7d'
)

function Stop-Script([string]$Message) {
    Write-Host "STOP: $Message" -ForegroundColor Red
    exit 1
}

if (-not $PSScriptRoot) {
    Stop-Script "Run this as a file from the project folder:  .\deploy_preview.ps1"
}
Set-Location -Path $PSScriptRoot

# --- Check the inputs and the tools -----------------------------------------
if ($Channel -cnotmatch '^[a-z0-9][a-z0-9-]{0,40}$') {
    Stop-Script "Channel name must be lowercase letters, digits and hyphens (got '$Channel')."
}
if ($Channel -eq 'live') {
    Stop-Script "'live' is the real site. This script only publishes to preview channels."
}
if ($Expires -cnotmatch '^[0-9]{1,2}d$') {
    Stop-Script "Expires must be a number of days such as 7d (got '$Expires')."
}
foreach ($tool in @('git', 'flutter', 'firebase')) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Stop-Script "'$tool' was not found. Use the same PowerShell window you normally use for builds."
    }
}

# --- Show exactly what is being previewed -----------------------------------
$branch = (git rev-parse --abbrev-ref HEAD)
if ($LASTEXITCODE -ne 0) { Stop-Script "This folder is not a git repository." }
$commit = (git rev-parse --short HEAD)
if ($LASTEXITCODE -ne 0) { Stop-Script "Could not read the current git commit." }
Write-Host "Preview of branch '$branch' at commit $commit" -ForegroundColor Cyan
if (git status --porcelain) {
    Write-Host "Note: you have uncommitted changes, and the preview includes them." -ForegroundColor Yellow
}

# --- Build (same flags as deploy_web.ps1; the base href stays "/") ----------
Write-Host "Building web app..." -ForegroundColor Yellow
if (Test-Path 'build/web') {
    # Clear old output first so a failed build can never publish stale files.
    try { Remove-Item -Recurse -Force 'build/web' -ErrorAction Stop }
    catch { Stop-Script "Could not clear the old build folder: $($_.Exception.Message)" }
}
flutter build web --release --no-tree-shake-icons --pwa-strategy=none
if ($LASTEXITCODE -ne 0) { Stop-Script "The Flutter build failed (exit code $LASTEXITCODE). Nothing was published." }

# Same list of required files that deploy_web.ps1 checks.
$required = @(
    'build/web/main.dart.js',
    'build/web/index.html',
    'build/web/flutter_bootstrap.js',
    'build/web/manifest.json',
    'build/web/sw.js',
    'build/web/icons/Icon-192.png',
    'build/web/icons/Icon-512.png',
    'build/web/icons/Icon-maskable-192.png',
    'build/web/icons/Icon-maskable-512.png'
)
foreach ($file in $required) {
    if (-not (Test-Path $file)) {
        Stop-Script "Build output is missing $file. Nothing was published."
    }
}

# --- Cache-busting stamp, same idea as deploy_web.ps1 (UTF-8, no BOM) -------
$ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
try {
    $utf8 = New-Object System.Text.UTF8Encoding($false)

    $bootstrapPath = (Resolve-Path 'build/web/flutter_bootstrap.js' -ErrorAction Stop).Path
    $bootstrap = [System.IO.File]::ReadAllText($bootstrapPath, $utf8)
    [System.IO.File]::WriteAllText($bootstrapPath, ("/* v$ts */`n" + $bootstrap), $utf8)

    $indexPath = (Resolve-Path 'build/web/index.html' -ErrorAction Stop).Path
    $index = [System.IO.File]::ReadAllText($indexPath, $utf8)
    $index = $index -replace 'src="flutter_bootstrap\.js"', "src=`"flutter_bootstrap.js?v=$ts`""
    [System.IO.File]::WriteAllText($indexPath, $index, $utf8)
}
catch {
    Stop-Script "Could not stamp the build output: $($_.Exception.Message). Nothing was published."
}
if ($index -notmatch 'flutter_bootstrap\.js\?v=') {
    Write-Host "Warning: the cache-busting version was not added to index.html." -ForegroundColor Yellow
}

# --- Publish to a PREVIEW channel only. Never "live". -----------------------
Write-Host "Publishing to preview channel '$Channel' (expires in $Expires). The live site is NOT touched." -ForegroundColor Yellow
firebase hosting:channel:deploy $Channel --expires $Expires
if ($LASTEXITCODE -ne 0) { Stop-Script "The Firebase preview deploy failed (exit code $LASTEXITCODE). The live site was not touched." }

Write-Host "Done. Open the preview link printed above." -ForegroundColor Green
Write-Host "Previewed: branch '$branch', commit $commit, build stamp $ts." -ForegroundColor Green
Write-Host "Reminder: a preview uses the LIVE database, payments and couriers. Do not complete a checkout or create a shipment from it." -ForegroundColor Yellow
