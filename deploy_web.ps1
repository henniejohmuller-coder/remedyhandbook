Write-Host "Building web app..." -ForegroundColor Yellow
flutter build web --release --no-tree-shake-icons --pwa-strategy=offline-first
$content = Get-Content "lib\main.dart" -Raw
if ($content -notmatch "import 'config.dart'") {
    flutter build web --release --no-tree-shake-icons --pwa-strategy=offline-first
}
$ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$bootstrap = Get-Content "build\web\flutter_bootstrap.js" -Raw
$bootstrap = "/* v$ts */`n" + $bootstrap
Set-Content "build\web\flutter_bootstrap.js" $bootstrap
$index = Get-Content "build\web\index.html" -Raw
$index = $index -replace 'src="flutter_bootstrap\.js"', "src=`"flutter_bootstrap.js?v=$ts`""
# Inject service worker registration if not already present
if ($index -notmatch "sw\.js") {
    $swScript = "<script>if('serviceWorker' in navigator){navigator.serviceWorker.register('/sw.js').then(function(r){console.log('[PWA] SW registered',r.scope);}).catch(function(e){console.warn('[PWA] SW failed',e);});}</script>"
    $index = $index -replace "</body>", "$swScript`n</body>"
}
Set-Content "build\web\index.html" $index
Write-Host "Deploying to Firebase..." -ForegroundColor Yellow
firebase deploy
Write-Host "Done! Version: $ts" -ForegroundColor Green
