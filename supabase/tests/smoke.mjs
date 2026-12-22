import { PGlite } from '@electric-sql/pglite';
import { postgis } from '@electric-sql/pglite-postgis';
import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';

const db = new PGlite({ extensions: { postgis } });
const uid = {
  customer: '10000000-0000-4000-8000-000000000001',
  worker: '10000000-0000-4000-8000-000000000002',
  other: '10000000-0000-4000-8000-000000000003'
};
let passed = 0;
const run = (sql, params = []) => db.query(sql, params);
const row = async (sql, params = []) => (await run(sql, params)).rows[0];
async function role(name) {
  await db.exec('reset role');
  await run("select set_config('request.jwt.claim.sub',$1,false)",[uid[name] || '']);
  if(name !== 'admin') await db.exec(name === 'anon' ? 'set role anon' : 'set role authenticated');
}
function ok(name, cond) {
  assert.ok(cond, name); passed++; console.log('PASS', name);
}
async function deny(name, sql, params=[]) {
  let failed=false;
  try { await run(sql, params); } catch(e) { if(e.code) failed=true; else throw e; }
  ok(name, failed);
}
try {
  // Emulate only the auth schema and database roles in an isolated test engine.
  // Supabase's real auth service is NOT simulated by this smoke test.
  await db.exec(`
   create role anon; create role authenticated;
   create schema auth;
   create table auth.users(id uuid primary key, raw_user_meta_data jsonb not null default '{}');
   create function auth.uid() returns uuid language sql stable as $$
     select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
   $$;
   grant usage on schema auth to anon,authenticated;
   grant execute on function auth.uid() to anon,authenticated;
  `);
  const sql = await readFile(new URL('../migrations/20261222092310_yank_core.sql',import.meta.url),'utf8');
  await db.exec(sql);
  await db.exec(await readFile(new URL('../migrations/20261222092430_yank_hardening.sql',import.meta.url),'utf8'));
  await db.exec(await readFile(new URL('../migrations/20261222093146_yank_job_feed.sql',import.meta.url),'utf8'));
  ok('Migration applied on fresh PostgreSQL + PostGIS', true);
  await run("insert into auth.users(id,raw_user_meta_data) values ($1,'{\"display_name\":\"Заказчик\"}'),($2,'{\"display_name\":\"Исполнитель\"}'),($3,'{\"display_name\":\"Другой\"}')",[uid.customer,uid.worker,uid.other]);
  ok('Auth signup creates profile and private settings', Number((await row('select count(*) as n from public.profiles')).n) === 3 && Number((await row('select count(*) as n from public.user_settings')).n)===3);
  const city = (await row("select id from cities where slug='izhevsk'")).id;
  await role('customer');
  const job = (await row("select public.publish_job('Тест: разгрузить машину','Вымышленное задание для проверки базы.','moving',$1,2500,1::smallint,'Центр',56.8528,53.2045,null,120,true,'Тестовый адрес 1') as id",[city])).id;
  ok('Authenticated owner publishes a real database record',Boolean(job));
  await deny('Owner cannot submit own application','select public.apply_to_job($1)',[job]);
  await role('anon');
  ok('Guest sees open job', (await run('select id from jobs where id=$1',[job])).rows.length===1);
  const publicFeed=await row('select title,latitude,longitude from job_feed where id=$1',[job]);
  ok('Guest feed exposes coarse coordinates and title', publicFeed.title.startsWith('Тест:') && Math.abs(publicFeed.latitude-56.85)<0.001 && Math.abs(publicFeed.longitude-53.20)<0.001);
  ok('Guest searches nearest jobs', (await run('select * from public.nearby_jobs($1,56.85,53.20,3::smallint)',[city])).rows.some(j=>j.id===job && Number(j.distance_m)<2000));
  await deny('Guest cannot read exact address','select * from job_addresses');
  await deny('Guest cannot create an application','select public.apply_to_job($1)',[job]);
  await deny('Guest cannot modify jobs','update jobs set price_rub=1');
  await role('worker');
  ok('Worker cannot see private address before selection',(await run('select * from job_addresses where job_id=$1',[job])).rows.length===0);
  const app = (await row("select public.apply_to_job($1,'Готов выполнить') as id",[job])).id;
  ok('Worker applies',Boolean(app));
  await deny('Duplicate application is rejected','select public.apply_to_job($1)',[job]);
  await deny('Worker cannot self-accept','select public.decide_application($1,true)',[app]);
  await run("insert into messages(application_id,body) values($1,'Тестовое сообщение')",[app]);
  ok('Application participants can chat',(await run('select * from messages where application_id=$1',[app])).rows.length===1);
  await deny('Worker cannot impersonate sender',"insert into messages(application_id,sender_id,body) values ($1,$2,'test')",[app,uid.customer]);
  await run('insert into favorites(job_id) values($1)',[job]);
  ok('Worker adds to favorites',(await run('select * from favorites')).rows.length===1);
  await run('update user_settings set available=true,nearby_enabled=true where user_id=$1',[uid.worker]);
  await run('select public.set_worker_location(56.85,53.20)');
  ok('Worker consent saves coarse location',(await row('select last_location is not null as has_location from user_settings where user_id=$1',[uid.worker])).has_location);
  await role('other');
  const app2=(await row('select public.apply_to_job($1) as id',[job])).id;
  ok('Third user cannot read private chat',(await run('select * from messages where application_id=$1',[app])).rows.length===0);
  ok('Third user cannot see another private application',(await run('select * from applications where id=$1',[app])).rows.length===0);
  ok('Third user cannot see private worker settings',(await run('select * from user_settings where user_id=$1',[uid.worker])).rows.length===0);
  ok('Third user cannot see another account favorites',(await run('select * from favorites where user_id=$1',[uid.worker])).rows.length===0);
  await deny('Third user cannot insert into another chat',"insert into messages(application_id,body) values($1,'test')",[app]);
  await deny('Third user cannot read another notification via direct identity insert',"insert into notifications(user_id,kind,title) values ($1,'message','test')",[uid.worker]);
  await role('customer');
  ok('Owner sees all legitimate applications',(await run('select * from applications where job_id=$1',[job])).rows.length===2);
  await run('select public.decide_application($1,true)',[app]);
  ok('Filled job is assigned',(await row('select status from jobs where id=$1',[job])).status==='assigned');
  ok('Excess application is rejected',(await row('select status from applications where id=$1',[app2])).status==='rejected');
  await deny('Cannot exceed required workers','select public.decide_application($1,true)',[app2]);
  await role('anon');
  ok('Assigned job is hidden from public feed',(await run('select * from jobs where id=$1',[job])).rows.length===0);
  ok('Security-invoker feed hides assigned jobs from guests',(await run('select id from job_feed where id=$1',[job])).rows.length===0);
  await role('worker');
  ok('Chosen worker sees exact address',(await run('select * from job_addresses where job_id=$1',[job])).rows.length===1);
  await deny('Worker cannot complete owner job',"select public.change_job_status($1,'completed')",[job]);
  await deny('Cannot review before completion','select public.leave_review($1,$2,5::smallint)',[job,uid.customer]);
  await role('customer');
  await run("select public.change_job_status($1,'in_progress')",[job]);
  await run("select public.change_job_status($1,'completed')",[job]);
  await run('select public.leave_review($1,$2,5::smallint,$3)',[job,uid.worker,'Хорошая работа']);
  await role('worker');
  ok('Review appears after completion',(await run('select * from profile_ratings where subject_id=$1',[uid.worker])).rows.length===1);
  await run('select public.leave_review($1,$2,5::smallint)',[job,uid.customer]);
  await deny('Duplicate review disallowed','select public.leave_review($1,$2,5::smallint)',[job,uid.customer]);
  await run('update user_settings set nearby_enabled=false where user_id=$1',[uid.worker]);
  ok('Turning off nearby mode clears saved location',(await row('select last_location is null as cleared from user_settings where user_id=$1',[uid.worker])).cleared);
  ok('Worker receives private notifications',(await run('select * from notifications where user_id=$1',[uid.worker])).rows.length>0);
  await role('other');
  await deny('Nonparticipant cannot review','select public.leave_review($1,$2,5::smallint)',[job,uid.customer]);
  ok('Nonparticipant cannot read the address',(await run('select * from job_addresses where job_id=$1',[job])).rows.length===0);
  console.log(`All ${passed} checks passed.`);
} finally {
  await db.close();
}
