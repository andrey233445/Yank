'use strict';
const $=id=>document.getElementById(id);
const db=window.supabase.createClient(YANK_CONFIG.url,YANK_CONFIG.publishableKey,{auth:{persistSession:true,autoRefreshToken:true}});
let section='stats',offset=0,search='',pending=null,version=0,authorized=false;
const captions={stats:'Обзор платформы',users:'Пользователи',jobs:'Объявления',reports:'Жалобы',log:'Журнал действий'};
const labels={open:'Опубликовано',assigned:'Исполнители выбраны',in_progress:'В работе',completed:'Завершено',cancelled:'Отменено',new:'Новая',reviewing:'На рассмотрении',resolved:'Решена',dismissed:'Отклонена',spam:'Спам',fraud:'Мошенничество',unsafe:'Опасное задание',incorrect:'Некорректное объявление',nonpayment:'Проблема с оплатой',no_show:'Неявка',abuse:'Оскорбления или угрозы',other:'Другое',suspend:'Ограничение аккаунта',unsuspend:'Снятие ограничения',hide:'Скрытие задания',restore:'Возврат задания'};
const date=v=>v?new Date(v).toLocaleString('ru-RU'):'';
const cash=v=>Number(v).toLocaleString('ru-RU')+' ₽';
const node=(tag,value,cls)=>{let n=document.createElement(tag);if(value!==undefined)n.textContent=String(value??'');if(cls)n.className=cls;return n};
function check(r){if(r.error)throw r.error;return r.data}
function error(e){$('status').textContent=e?.code==='42501'?'Нет прав доступа. Повторите вход с двухфакторной проверкой.':e?.message||'Произошла ошибка.'}
function gate(title,desc){authorized=false;++version;$('nav').hidden=true;$('dashboard').hidden=true;$('gate').hidden=false;$('gate').replaceChildren(node('h2',title),node('p',desc))}
function button(text,fn,cls){const b=node('button',text,cls);b.type='button';b.addEventListener('click',fn);return b}
function loginLink(){const a=node('a','Войти через Yank →');a.href='index.html#profile';a.className='chip';$('gate').append(a)}
async function verifyFactor(id,secret){
 gate(secret?'Подключение двухфакторной защиты':'Подтвердите вход',secret?'Добавьте ключ в приложение-аутентификатор (TOTP). Не передавайте ключ никому. Затем введите шестизначный код.':'Введите шестизначный код из приложения-аутентификатора.');
 if(secret)$('gate').append(node('code',secret));
 const f=node('form'),label=node('label','Код из приложения'),inp=node('input');inp.id='totp';label.htmlFor=inp.id;inp.autocomplete='one-time-code';inp.inputMode='numeric';inp.pattern='[0-9]{6}';inp.maxLength=6;inp.required=true;const b=node('button','Подтвердить');f.append(label,inp,b);$('gate').append(f);
 f.addEventListener('submit',async e=>{e.preventDefault();b.disabled=true;$('status').textContent='';try{check(await db.auth.mfa.challengeAndVerify({factorId:id,code:inp.value}));await start()}catch(e){error(e)}finally{b.disabled=false}})
}
async function start(){
 gate('Проверяем доступ…','');$('status').textContent='';
 try{const user=check(await db.auth.getUser()).user;$('logout').hidden=!user;if(!user){gate('Вход администратора','Сначала войдите в свой аккаунт на основном сайте.');loginLink();return}
 const member=check(await db.rpc('admin_member'));if(!member){gate('Доступ закрыт','Этот аккаунт не назначен администратором Yank.');return}
 const assurance=check(await db.auth.mfa.getAuthenticatorAssuranceLevel());if(assurance.currentLevel!=='aal2'){
 const factors=check(await db.auth.mfa.listFactors()).totp||[];const verified=factors.find(f=>f.status==='verified');
 if(verified){await verifyFactor(verified.id);return}
 gate('Настройка защиты','Для доступа к админ-панели обязательно подключите двухфакторную авторизацию.');
 $('gate').append(button('Подключить приложение-аутентификатор',async e=>{e.target.disabled=true;try{const data=check(await db.auth.mfa.enroll({factorType:'totp',friendlyName:'Yank Admin '+Date.now()}));await verifyFactor(data.id,data.totp.secret)}catch(e){error(e)}}));return
 }
 authorized=true;$('gate').hidden=true;$('nav').hidden=false;$('dashboard').hidden=false;await load();
 }catch(e){gate('Доступ недоступен','Проверьте вход и установку серверной части админ-панели.');loginLink();error(e)}
}
function rpc(name,args){return db.rpc(name,args).then(check)}
function navigate(s){if(!authorized||!captions[s])return;section=s;offset=0;search='';$('query').value='';load()}
function record(r){
 const item=node('article',undefined,'record'),left=node('div'),actions=node('div',undefined,'actions');item.append(left,actions);
 const add=(tag,v,cls)=>left.append(node(tag,v,cls)),chip=(v,bad=false)=>add('span',v,'chip'+(bad?' bad':''));
 const act=(title,a,id,bad=false)=>actions.append(button(title,()=>confirmAction(title,a,id),bad?'danger':''));
 if(section==='users'){add('h3',r.display_name);chip(r.administrator?'Администратор':r.suspension_reason?'Ограничен':'Активен',!!r.suspension_reason);add('p','Объявлений: '+r.jobs+' · '+date(r.created_at));if(r.suspension_reason)add('p','Причина: '+r.suspension_reason);add('small',r.id);if(!r.administrator)act(r.suspension_reason?'Снять ограничение':'Ограничить аккаунт',r.suspension_reason?'unsuspend':'suspend',r.id,!r.suspension_reason)}
 if(section==='jobs'){add('h3',r.title);chip(labels[r.status]||r.status);if(r.hidden_reason)chip('Скрыто',true);if(r.owner_suspended)chip('Заказчик ограничен',true);add('p',cash(r.price_rub)+' · '+r.city+' · '+r.customer);add('p',r.description);if(r.hidden_reason)add('p','Причина: '+r.hidden_reason);add('small',date(r.created_at));act(r.hidden_reason?'Вернуть в ленту':'Скрыть объявление',r.hidden_reason?'restore':'hide',r.id,!r.hidden_reason)}
 if(section==='reports'){add('h3',r.subject_id?'Жалоба на пользователя: '+(r.subject_name||r.subject_id):'Жалоба на объявление');add('p',r.title);chip(labels[r.status]||r.status,r.status==='new');chip(labels[r.reason]||r.reason);add('p',r.comment||'Без комментария');add('small','Отправитель: '+r.reporter+' · '+date(r.created_at));if(r.reviewed_at)add('small','Последнее решение: '+date(r.reviewed_at));if(r.subject_id)actions.append(button('Открыть пользователя',()=>{section='users';offset=0;search=r.subject_id;$('query').value=search;load()}));actions.append(button('Открыть задание',()=>{section='jobs';offset=0;search=r.job_id;$('query').value=search;load()}));if(r.status==='new')act('В работу','reviewing',r.id);if(['new','reviewing'].includes(r.status)){act('Решена','resolved',r.id);act('Отклонить','dismissed',r.id,true)}}
 if(section==='log'){add('h3',labels[r.action]||r.action);add('p',r.reason);add('small',r.actor+' · '+date(r.created_at)+' · '+r.target)}
 return item
}
async function load(){
 const v=++version,s=section;$('page-title').textContent=captions[s];$('subtitle').textContent='Yank · Управление платформой';$('status').textContent='';document.querySelectorAll('nav button').forEach(b=>b.classList.toggle('selected',b.dataset.section===s));
 $('report-filters').hidden=s!=='reports';document.querySelectorAll('[data-report-status]').forEach(b=>b.classList.toggle('selected',s==='reports'&&b.dataset.reportStatus===search));$('metrics').hidden=s!=='stats';$('overview').hidden=s!=='stats';$('listing').hidden=s==='stats';$('rows').replaceChildren(node('p','Загрузка…','empty'));$('prev').disabled=true;$('next').disabled=true;
 try{const data=await rpc('admin_data',{p_section:s,p_query:search,p_offset:offset});if(v!==version||!authorized)return;
 if(s==='stats'){const names={users:'Пользователи',jobs:'Все задания',open:'В ленте',reports:'Активные жалобы',suspended:'Ограниченные аккаунты',hidden:'Скрытые задания',applications:'Отклики',completed:'Завершённые'};$('metrics').replaceChildren(...Object.entries(names).map(([k,t])=>{const el=node('div',undefined,'metric'+(k==='reports'?' alert':''));el.append(node('span',t),node('strong',data[k]??0));return el}));return}
 $('list-title').textContent=captions[s];$('list-hint').textContent=s==='reports'?'Поиск по заданию, пользователю, статусу (new, reviewing, resolved, dismissed)':'До 50 записей на странице';const rows=data.slice(0,50);$('rows').replaceChildren(...(rows.length?rows.map(record):[node('p','Записей нет','empty')]));$('page-number').textContent='Страница '+(Math.floor(offset/50)+1);$('prev').disabled=!offset;$('next').disabled=data.length<51;
 }catch(e){if(v===version){if(e?.code==='42501'){gate('Доступ закрыт','Сессия или полномочия изменились. Войдите снова.');loginLink()}error(e)}}
}
function confirmAction(title,a,id){pending={a,id};$('action-title').textContent=title;$('action-description').textContent=a==='suspend'?'Аккаунт потеряет возможность публиковать, откликаться и отправлять сообщения. Открытые задания исчезнут из общей ленты.':'Действие будет отражено в журнале модерации.';$('reason').value='';$('confirm').showModal()}
$('cancel').addEventListener('click',()=>{$('confirm').close();pending=null});
$('action-form').addEventListener('submit',async e=>{e.preventDefault();if(!pending||!authorized)return;$('submit-action').disabled=true;try{await rpc('admin_action',{p_action:pending.a,p_target:pending.id,p_reason:$('reason').value.trim()});$('confirm').close();pending=null;await load();$('status').textContent='Действие сохранено.'}catch(e){error(e);$('confirm').close()}finally{$('submit-action').disabled=false}});
document.addEventListener('click',e=>{const b=e.target.closest('button[data-section]');if(b)navigate(b.dataset.section);const f=e.target.closest('button[data-report-status]');if(f&&authorized&&section==='reports'){search=f.dataset.reportStatus;offset=0;$('query').value=search;load()}});
$('search').addEventListener('submit',e=>{e.preventDefault();search=$('query').value.trim();offset=0;load()});
$('prev').addEventListener('click',()=>{offset=Math.max(0,offset-50);load()});$('next').addEventListener('click',()=>{offset+=50;load()});
$('logout').addEventListener('click',async()=>{try{check(await db.auth.signOut());location.href='index.html'}catch(e){error(e)}});
db.auth.onAuthStateChange(event=>{if(event==='SIGNED_OUT'){gate('Сессия завершена','Войдите снова через Yank.');loginLink()}});
start();
