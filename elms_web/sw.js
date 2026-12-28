self.addEventListener('install', (event) => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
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
