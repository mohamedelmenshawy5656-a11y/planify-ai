/* خططلي — Service Worker
   - يخزّن الصفحة والأيقونات للعمل بدون إنترنت
   - الصفحة: الشبكة أولاً (عشان التحديثات توصل) مع بديل من الكاش لو النت ضعيف أو مقطوع
   - الخطوط وChart.js: من الكاش مع تحديث بالخلفية
   لإجبار كل المستخدمين على تحديث الكاش: غيّر رقم VERSION */
const VERSION = 'v3';
const CORE = 'khatetli-core-' + VERSION;
const EXT = 'khatetli-ext-' + VERSION;
const PRECACHE = ['./', './index.html', './manifest.webmanifest', './rank-config.js', './icons/icon-192.png', './icons/icon-512.png', './icons/icon-maskable-512.png', './icons/apple-touch-icon.png', './icons/favicon-32.png'];

self.addEventListener('install', e => {
  e.waitUntil(
    caches.open(CORE)
      .then(c => Promise.all(PRECACHE.map(u => c.add(u).catch(() => {}))))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', e => {
  e.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(k => k.startsWith('khatetli-') && k !== CORE && k !== EXT).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

async function navigate(req) {
  const cache = await caches.open(CORE);
  const cached = (await cache.match('./index.html')) || (await cache.match('./'));
  const net = fetch(req).then(res => {
    if (res && res.ok) cache.put('./index.html', res.clone());
    return res;
  });
  if (!cached) return net;
  return Promise.race([
    net.catch(() => cached),
    new Promise(r => setTimeout(() => r(cached), 3500))
  ]);
}

async function swr(req) {
  const cache = await caches.open(EXT);
  const hit = await cache.match(req);
  const net = fetch(req).then(res => {
    if (res && (res.ok || res.type === 'opaque')) cache.put(req, res.clone());
    return res;
  }).catch(() => hit);
  return hit || net;
}

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET' || req.headers.has('range')) return;
  const url = new URL(req.url);
  if (req.mode === 'navigate') { e.respondWith(navigate(req)); return; }
  if (url.origin === location.origin && /\/rank-config\.js$/.test(url.pathname)) {
    // ملف إعدادات السيرفر: الشبكة أولاً عشان أي تعديل يوصل فوراً
    e.respondWith(fetch(req).then(res => { if (res && res.ok) { const c = res.clone(); caches.open(CORE).then(x => x.put(req, c)); } return res; }).catch(() => caches.match(req)));
    return;
  }
  if (url.origin === location.origin) {
    e.respondWith(
      caches.match(req).then(hit => hit || fetch(req).then(res => {
        if (res && res.ok) { const copy = res.clone(); caches.open(CORE).then(c => c.put(req, copy)); }
        return res;
      }))
    );
    return;
  }
  if (/fonts\.(googleapis|gstatic)\.com|cdnjs\.cloudflare\.com|cdn\.jsdelivr\.net/.test(url.hostname)) {
    e.respondWith(swr(req));
  }
});

self.addEventListener('notificationclick', e => {
  e.notification.close();
  const target = (e.notification.data && e.notification.data.url) || './';
  e.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(list => {
      for (const c of list) { if ('focus' in c) return c.focus(); }
      return self.clients.openWindow(target);
    })
  );
});
