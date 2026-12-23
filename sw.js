'use strict';
self.addEventListener('push',event=>{
 event.waitUntil(self.registration.showNotification('Yank · Новая подработка рядом',{body:'Откройте Yank, чтобы посмотреть новое задание.',icon:new URL('icon.svg',self.registration.scope).href,tag:'yank-nearby',data:{url:new URL('index.html#notifications',self.registration.scope).href}}));
});
self.addEventListener('notificationclick',event=>{
 event.notification.close();
 event.waitUntil((async()=>{const url=new URL('index.html#notifications',self.registration.scope);const windows=await clients.matchAll({type:'window',includeUncontrolled:true});const active=windows.find(c=>c.url.startsWith(self.registration.scope)&&!c.url.includes('admin.html'));if(active){await active.navigate(url.href);await active.focus()}else await clients.openWindow(url.href)})());
});
