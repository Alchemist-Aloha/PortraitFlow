const scope = self.registration.scope;
const prefix = `PortraitFlow:${scope}`;
const cacheName = prefix + new URL(self.location.href).searchParams.get('v');
const entrypoints = new Set(['flutter_bootstrap.js', 'image-worker.js'].map(file => scope + file));

self.addEventListener('install', event => {
  event.waitUntil((async () => {
    const response = await fetch(new URL('precache_manifest.json', scope), {cache: 'no-store'});
    if (!response.ok) throw new Error('Offline cache manifest unavailable');
    const {entries} = await response.json();
    const cache = await caches.open(cacheName);
    await cache.addAll(entries.filter(({url}) => !url.endsWith('.map')).map(({url}) =>
      new Request(new URL(url, scope), {cache: 'reload'})));
    await self.skipWaiting();
  })());
});

self.addEventListener('activate', event => {
  event.waitUntil((async () => {
    const names = await caches.keys();
    await Promise.all(names.filter(name => name.startsWith(prefix) && name !== cacheName).map(name => caches.delete(name)));
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', event => {
  const request = event.request;
  if (request.method !== 'GET' || !request.url.startsWith(scope)) return;
  if (request.mode === 'navigate' || entrypoints.has(request.url)) {
    event.respondWith(fetch(request).catch(async () => {
      const cache = await caches.open(cacheName);
      return (await cache.match(request.mode === 'navigate' ? scope + 'index.html' : request)) || Response.error();
    }));
  } else {
    event.respondWith((async () => (await (await caches.open(cacheName)).match(request)) || fetch(request))());
  }
});
