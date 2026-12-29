/* c1nta PWA service worker v3-glass: purge old caches, network-first no-store */
const C='c1nta-v3-glass';
self.addEventListener('install',e=>{e.waitUntil(self.skipWaiting())});
self.addEventListener('activate',e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.map(k=>caches.delete(k)))).then(()=>self.clients.claim()).then(()=>self.clients.matchAll({type:'window'})).then(cs=>Promise.all(cs.map(c=>c.navigate(c.url).catch(()=>{})))) )});
self.addEventListener('fetch',e=>{
 if(e.request.method!='GET')return;
 const u=new URL(e.request.url);
 if(u.origin!==self.location.origin)return;
 const req=new Request(e.request,{cache:'no-store'});
 e.respondWith(fetch(req).catch(()=>caches.match(e.request)));
});
