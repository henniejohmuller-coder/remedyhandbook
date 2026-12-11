# SAFETY: this script publishes to the LIVE site (remedyhandbook.com), so it only
# runs from the 'main' branch. To try any other branch without touching the live
# site, run:  .\deploy_preview.ps1
$currentBranch = (git rev-parse --abbrev-ref HEAD 2>$null)
if ($currentBranch -ne 'main') {
    if ([string]::IsNullOrWhiteSpace($currentBranch)) { $currentBranch = '(unknown)' }
    Write-Host "STOP: deploy_web.ps1 publishes to the LIVE site and you are on branch '$currentBranch', not 'main'." -ForegroundColor Red
    Write-Host "To test this branch without touching the live site, run: .\deploy_preview.ps1" -ForegroundColor Yellow
    exit 1
}

Write-Host "Building web app..." -ForegroundColor Yellow
flutter build web --release --no-tree-shake-icons --pwa-strategy=none
# A failed build can leave a half-built build\web folder behind. Never publish it.
if ($LASTEXITCODE -ne 0) {
    Write-Host "STOP: the Flutter build failed (exit code $LASTEXITCODE). Nothing was published." -ForegroundColor Red
    exit 1
}

# Validate that key build outputs exist before post-processing
if (-not (Test-Path "build\web\main.dart.js")) {
    Write-Error "Build failed: build\web\main.dart.js not found"
    exit 1
}
if (-not (Test-Path "build\web\index.html")) {
    Write-Error "Build failed: build\web\index.html not found"
    exit 1
}
if (-not (Test-Path "build\web\flutter_bootstrap.js")) {
    Write-Error "Build failed: build\web\flutter_bootstrap.js not found"
    exit 1
}
if (-not (Test-Path "build\web\manifest.json")) {
    Write-Error "Build failed: build\web\manifest.json not found"
    exit 1
}
if (-not (Test-Path "build\web\sw.js")) {
    Write-Error "Build failed: build\web\sw.js not found"
    exit 1
}
if (-not (Test-Path "build\web\icons\Icon-192.png")) {
    Write-Error "Build failed: build\web\icons\Icon-192.png not found"
    exit 1
}
if (-not (Test-Path "build\web\icons\Icon-512.png")) {
    Write-Error "Build failed: build\web\icons\Icon-512.png not found"
    exit 1
}
if (-not (Test-Path "build\web\icons\Icon-maskable-192.png")) {
    Write-Error "Build failed: build\web\icons\Icon-maskable-192.png not found"
    exit 1
}
if (-not (Test-Path "build\web\icons\Icon-maskable-512.png")) {
    Write-Error "Build failed: build\web\icons\Icon-maskable-512.png not found"
    exit 1
}

# Stamp a cache-busting version into flutter_bootstrap.js
$ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$bootstrap = Get-Content "build\web\flutter_bootstrap.js" -Raw
$bootstrap = "/* v$ts */`n" + $bootstrap
Set-Content "build\web\flutter_bootstrap.js" $bootstrap

# Update the flutter_bootstrap.js script tag with the version query string
$index = Get-Content "build\web\index.html" -Raw
$index = $index -replace 'src="flutter_bootstrap\.js"', "src=`"flutter_bootstrap.js?v=$ts`""
Set-Content "build\web\index.html" $index

Write-Host "Deploying to Firebase..." -ForegroundColor Yellow
firebase deploy
if ($LASTEXITCODE -ne 0) {
    Write-Host "STOP: the Firebase deploy failed (exit code $LASTEXITCODE)." -ForegroundColor Red
    exit 1
}
Write-Host "Done! Version: $ts" -ForegroundColor Green
