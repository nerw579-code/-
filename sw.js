/* c1nta PWA service worker v2: network-first, HTML no-store so fixes land immediately */
const C='c1nta-v2';
self.addEventListener('install',e=>{e.waitUntil(caches.open(C).then(c=>c.addAll(['mac.html','manifest.webmanifest','icon.svg'])).then(()=>self.skipWaiting()))});
self.addEventListener('activate',e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!=C).map(k=>caches.delete(k)))).then(()=>self.clients.claim()))});
self.addEventListener('fetch',e=>{
 if(e.request.method!='GET')return;
 const u=new URL(e.request.url);
 const isPage=e.request.mode=='navigate'||u.pathname.endsWith('.html')||u.pathname.endsWith('/');
 const req=isPage?new Request(e.request,{cache:'no-store'}):e.request;
 e.respondWith(fetch(req).then(r=>{if(r.ok){let cp=r.clone();caches.open(C).then(c=>c.put(e.request,cp))}return r}).catch(()=>caches.match(e.request)));
});
