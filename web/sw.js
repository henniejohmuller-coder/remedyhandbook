// Remedy Handbook PWA Service Worker
// Network-first strategy — satisfies Chrome's PWA install requirements

const CACHE = 'rh-v1';
const PRECACHE = ['/', '/index.html', '/manifest.json', '/icons/Icon-192.png', '/icons/Icon-512.png'];

self.addEventListener('install', (e) => {
  self.skipWaiting();
  e.waitUntil(
    caches.open(CACHE).then(c => c.addAll(PRECACHE).catch(() => {}))
  );
});

self.addEventListener('activate', (e) => {
  e.waitUntil(
    caches.keys().then(keys =>
      Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k)))
    ).then(() => clients.claim())
  );
});

self.addEventListener('fetch', (e) => {
  // Only handle GET requests for same-origin
  if (e.request.method !== 'GET') return;
  const url = new URL(e.request.url);
  if (url.origin !== location.origin) return;

  e.respondWith(
    fetch(e.request)
      .then(resp => {
        // Cache successful responses for key assets
        if (resp.ok && (url.pathname === '/' || url.pathname.endsWith('.html') ||
            url.pathname.includes('/icons/'))) {
          const clone = resp.clone();
          caches.open(CACHE).then(c => c.put(e.request, clone));
        }
        return resp;
      })
      .catch(() => caches.match(e.request))
  );
});
