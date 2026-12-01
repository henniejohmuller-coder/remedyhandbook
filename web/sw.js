// Remedy Handbook PWA Service Worker
// Network-first strategy — satisfies Chrome's PWA install requirements

const CACHE_PREFIX = 'rh-';
const CACHE = 'rh-v2';
const PRECACHE = ['/', '/index.html', '/manifest.json', '/icons/Icon-192.png', '/icons/Icon-512.png'];

// URLs that must never be intercepted by the service worker
const PASSTHROUGH_PATTERNS = [
  /supabase\.co/,
  /stripe\.com/,
  /stripe\.network/,
  /paystack/,
  /firestore\.googleapis\.com/,
  /auth\//,
  /\/payment/,
  /\/api\//,
];

function isPassthrough(url) {
  return PASSTHROUGH_PATTERNS.some(p => p.test(url.href));
}

self.addEventListener('install', (e) => {
  self.skipWaiting();
  e.waitUntil(
    caches.open(CACHE).then(c => {
      return c.addAll(PRECACHE).catch(err => {
        console.warn('[SW] Pre-cache failed:', err);
      });
    })
  );
});

self.addEventListener('activate', (e) => {
  e.waitUntil(
    caches.keys().then(keys =>
      Promise.all(
        // Only delete caches that belong to this app (rh- prefix)
        keys
          .filter(k => k.startsWith(CACHE_PREFIX) && k !== CACHE)
          .map(k => {
            console.log('[SW] Deleting old cache:', k);
            return caches.delete(k);
          })
      )
    ).then(() => clients.claim())
  );
});

self.addEventListener('fetch', (e) => {
  // Only handle GET requests
  if (e.request.method !== 'GET') return;

  const url = new URL(e.request.url);

  // Let external origins and passthrough URLs go straight to network
  if (url.origin !== location.origin || isPassthrough(url)) return;

  e.respondWith(
    fetch(e.request)
      .then(resp => {
        // Cache successful responses for key assets only
        if (
          resp.ok &&
          (url.pathname === '/' ||
           url.pathname.endsWith('.html') ||
           url.pathname.includes('/icons/'))
        ) {
          const clone = resp.clone();
          caches.open(CACHE).then(c => c.put(e.request, clone)).catch(err => {
            console.warn('[SW] Cache put failed:', err);
          });
        }
        return resp;
      })
      .catch(err => {
        console.warn('[SW] Network request failed, trying cache:', e.request.url, err);
        return caches.match(e.request).then(cached => {
          if (cached) return cached;
          // Offline fallback for navigation requests
          if (e.request.mode === 'navigate') {
            return caches.match('/index.html').then(fallback => {
              if (fallback) return fallback;
              return new Response('App is offline. Please check your connection.', {
                status: 503,
                headers: { 'Content-Type': 'text/plain' },
              });
            });
          }
          return new Response('', { status: 503 });
        });
      })
  );
});
