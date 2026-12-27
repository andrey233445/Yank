'use strict';
// Official Yandex JS API, loaded only when a visitor explicitly opens the map.
window.YankYandex = (() => {
 let loadPromise=null; const active={};
 function configured(){return typeof window.YANK_YANDEX_MAP_KEY==='string' && window.YANK_YANDEX_MAP_KEY.trim().length>0}
 function load(){if(!configured())return Promise.reject(new Error('Ключ не настроен'));if(loadPromise)return loadPromise;loadPromise=new Promise((resolve,reject)=>{
  const script=document.createElement('script');const timer=setTimeout(()=>{script.remove();reject(new Error('Яндекс Карты недоступны'))},15000);
  script.src='https://api-maps.yandex.ru/2.1/?apikey='+encodeURIComponent(window.YANK_YANDEX_MAP_KEY.trim())+'&lang=ru_RU';script.async=true;
  script.onload=()=>{if(!window.ymaps){clearTimeout(timer);reject(new Error('API не загрузился'));return}window.ymaps.ready(()=>{clearTimeout(timer);resolve(window.ymaps)})};script.onerror=()=>{clearTimeout(timer);script.remove();reject(new Error('Не удалось загрузить карту'))};document.head.append(script);
 }).catch(e=>{loadPromise=null;throw e});return loadPromise}
 function dispose(mode){const current=active[mode];if(current){current.map?.destroy();delete active[mode]}}
 async function render(mode,el,settings){let state=active[mode];if(state&&state.el!==el){dispose(mode);state=null}if(!state){state={el,map:null,version:0};active[mode]=state}const version=++state.version;const api=await load();if(active[mode]!==state||!el.isConnected||version!==state.version)return;const {center,zoom,points,onPick,onCenter}=settings;
  if(!state.map){el.replaceChildren();state.map=new api.Map(el,{center:[center.lat,center.lon],zoom,controls:[]},{suppressMapOpenBlock:false});state.map.behaviors.disable('scrollZoom');state.map.events.add('boundschange',e=>{if(state.map&&onCenter){const c=e.get('newCenter');onCenter({lat:c[0],lon:c[1]},e.get('newZoom'))}});if(onPick)state.map.events.add('click',e=>{const c=e.get('coords');state.onPick(c[0],c[1])})}else{const old=state.map.getCenter();if(Math.abs(old[0]-center.lat)>0.00001||Math.abs(old[1]-center.lon)>0.00001||state.map.getZoom()!==zoom)state.map.setCenter([center.lat,center.lon],zoom)}
  state.onPick=onPick;state.map.geoObjects.removeAll();for(const p of points){const pin=new api.Placemark([p.lat,p.lon],{iconContent:p.label},{preset:p.urgent?'islands#redStretchyIcon':'islands#blueStretchyIcon',hideIconOnBalloonOpen:false});if(p.onClick)pin.events.add('click',p.onClick);state.map.geoObjects.add(pin)}state.map.container.fitToViewport();
 }
 return {configured,render,dispose};
})();
