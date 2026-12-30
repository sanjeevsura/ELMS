const CACHE_NAME = 'elms-web-shell-v2';
const SHELL_URLS = ['/web/', '/web/index.html', '/web/app.js', '/web/manifest.json', '/web/icon.svg'];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then((cache) => cache.addAll(SHELL_URLS)).catch(() => {})
  );
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);
  if (event.request.method !== 'GET' || !url.pathname.startsWith('/web')) return;
  event.respondWith(
    fetch(event.request)
      .then((resp) => {
        const clone = resp.clone();
        caches.open(CACHE_NAME).then((c) => c.put(event.request, clone)).catch(() => {});
        return resp;
      })
      .catch(() => caches.match(event.request))
  );
});

self.addEventListener('push', (event) => {
  const data = event.data ? event.data.json() : {};
  const title = data.title || 'ELMS Emergency Advisory';
  const body = data.body || 'Emergency vehicle approaching. Give way when safe.';
  event.waitUntil(
    self.registration.showNotification(title, {
      body,
      tag: data.emergency_id || 'elms-advisory',
      renotify: true,
    })
  );
});
