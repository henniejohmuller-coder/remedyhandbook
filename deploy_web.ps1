Write-Host "Building web app..." -ForegroundColor Yellow
flutter build web --release --no-tree-shake-icons
$content = Get-Content "lib\main.dart" -Raw
if ($content -notmatch "import 'config.dart'") {
    flutter build web --release --no-tree-shake-icons
}
$idx = Get-Content 'build\web\index.html' -Raw
if ($idx -notmatch 'install-bar') {
    $banner = "<style>#install-bar{position:fixed;top:0;left:0;right:0;height:44px;background:#2C1A00;color:#F5C518;padding:0 12px;display:flex;align-items:center;justify-content:space-between;font-family:sans-serif;font-size:12px;z-index:999999;}#install-bar.hidden{display:none;}flt-glass-pane{top:44px!important;height:calc(100% - 44px)!important;}flt-glass-pane.no-bar{top:0!important;height:100%!important;}</style><div id='install-bar'><span id='bar-text'>Get the app for the best experience</span><div style='display:flex;align-items:center'><button id='install-btn' onclick='handleInstall()' style='background:#F5C518;color:#2C1A00;border:none;padding:6px 14px;border-radius:20px;font-weight:700;font-size:12px;cursor:pointer;margin-left:8px;'>Install App</button><button onclick='closeBanner()' style='background:none;border:none;color:#F5C518;font-size:20px;cursor:pointer;padding:0 8px;'>&#x2715;</button></div></div><script>var K='rhInstallDismiss';var _dp=null;function hideBanner(){var b=document.getElementById('install-bar');if(b)b.classList.add('hidden');document.querySelectorAll('flt-glass-pane').forEach(function(p){p.classList.add('no-bar');});}function closeBanner(){var m=new Date();m.setHours(24,0,0,0);localStorage.setItem(K,m.getTime());hideBanner();}function handleInstall(){if(_dp){_dp.prompt();_dp.userChoice.then(function(r){_dp=null;if(r.outcome==='accepted'){localStorage.setItem(K,Date.now()+365*24*3600*1000);hideBanner();}});}else{var isAndroid=/android/i.test(navigator.userAgent);alert(isAndroid?'Tap the Chrome menu (top right) then \"Add to Home screen\"':'Tap Share then \"Add to Home Screen\"');}}window.addEventListener('beforeinstallprompt',function(e){e.preventDefault();_dp=e;});var u=localStorage.getItem(K);if(u&&Date.now()<parseInt(u)){hideBanner();}if(window.matchMedia('(display-mode: standalone)').matches||('standalone' in navigator&&navigator.standalone)){hideBanner();}var _ios=/iphone|ipad|ipod/i.test(navigator.userAgent)&&!(/crios/i.test(navigator.userAgent));if(_ios){var bt=document.getElementById('bar-text');if(bt)bt.innerHTML='Tap Share → Add to Home Screen';var ib=document.getElementById('install-btn');if(ib)ib.style.display='none';}<\/script>"
    $idx = $idx -replace "<body>", "<body>`n$banner"
    Set-Content 'build\web\index.html' $idx
}
$ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$bootstrap = Get-Content "build\web\flutter_bootstrap.js" -Raw
$bootstrap = "/* v$ts */`n" + $bootstrap
Set-Content "build\web\flutter_bootstrap.js" $bootstrap
$index = Get-Content "build\web\index.html" -Raw
$index = $index -replace 'src="flutter_bootstrap\.js"', "src=`"flutter_bootstrap.js?v=$ts`""
Set-Content "build\web\index.html" $index
Write-Host "Deploying to Firebase..." -ForegroundColor Yellow
firebase deploy
Write-Host "Done! Version: $ts" -ForegroundColor Green
