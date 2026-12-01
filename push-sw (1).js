// أضف السطر ده في أول ملف sw.js الحالي:  importScripts('push-sw.js');
self.addEventListener('push',e=>{let d={};try{d=e.data.json()}catch(x){d={title:'العيادة',body:e.data?e.data.text():''}}
e.waitUntil(self.registration.showNotification(d.title||'العيادة',{body:d.body||'',icon:'apple-touch-icon.png',badge:'apple-touch-icon.png',dir:'rtl',lang:'ar',vibrate:[200,100,200],data:{url:d.url||'./'}}))});
self.addEventListener('notificationclick',e=>{e.notification.close();const u=(e.notification.data&&e.notification.data.url)||'./';
e.waitUntil(clients.matchAll({type:'window',includeUncontrolled:true}).then(l=>{for(const c of l){if('focus' in c)return c.focus()}return clients.openWindow(u)}))});
