-- Yank MVP: PostgreSQL + PostGIS, compatible with Supabase Auth and PostgREST.
-- Apply once to a NEW development project, via migrations (not a reset).
begin;

create schema if not exists extensions;
create extension if not exists postgis with schema extensions;
create schema if not exists yank_private;
revoke all on schema yank_private from public, anon, authenticated;
grant usage on schema yank_private to authenticated;
grant usage on schema extensions to anon, authenticated;

create type public.job_status as enum ('open','assigned','in_progress','completed','cancelled');
create type public.application_status as enum ('pending','accepted','rejected','withdrawn','cancelled');

create table public.cities (
  id bigint generated always as identity primary key,
  slug text not null unique check (slug ~ '^[a-z0-9-]+$'),
  name text not null check (char_length(name) between 2 and 100),
  center extensions.geography(point,4326) not null,
  active boolean not null default true
);
create table public.categories (
  id text primary key check (id ~ '^[a-z0-9-]+$'),
  name text not null,
  sort_order smallint not null default 0,
  active boolean not null default true
);
-- Public-facing name/avatar/bio only. Email, phone and credentials stay in auth.users.
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Пользователь' check (char_length(btrim(display_name)) between 2 and 40),
  avatar_url text check (avatar_url is null or char_length(avatar_url) <= 500),
  bio text not null default '' check (char_length(bio) <= 500),
  created_at timestamptz not null default now()
);
create table public.user_settings (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  city_id bigint references public.cities(id),
  available boolean not null default false,
  nearby_enabled boolean not null default false,
  radius_km smallint not null default 5 check (radius_km between 1 and 50),
  preferred_categories text[] not null default '{}',
  last_location extensions.geography(point,4326),
  location_updated_at timestamptz,
  updated_at timestamptz not null default now()
);
create table public.jobs (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.profiles(id) on delete restrict,
  category_id text not null references public.categories(id),
  city_id bigint not null references public.cities(id),
  title text not null check (char_length(btrim(title)) between 5 and 90),
  description text not null check (char_length(btrim(description)) between 10 and 1500),
  price_rub integer not null check (price_rub between 100 and 1000000),
  workers_required smallint not null default 1 check (workers_required between 1 and 30),
  district text not null check (char_length(btrim(district)) between 1 and 100),
  -- Only an approximate location is public; no exact apartment number/address.
  approx_location extensions.geography(point,4326) not null,
  starts_at timestamptz,
  duration_minutes integer check (duration_minutes is null or duration_minutes between 5 and 10080),
  urgent boolean not null default false,
  status public.job_status not null default 'open',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz,
  check ((status = 'completed') = (completed_at is not null))
);
create table public.job_addresses (
  job_id uuid primary key references public.jobs(id) on delete cascade,
  exact_address text not null check (char_length(btrim(exact_address)) between 3 and 200)
);
create table public.applications (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.jobs(id) on delete cascade,
  worker_id uuid not null references public.profiles(id) on delete restrict,
  cover_note text not null default '' check (char_length(cover_note) <= 500),
  offered_price_rub integer check (offered_price_rub is null or offered_price_rub between 100 and 1000000),
  status public.application_status not null default 'pending',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (job_id, worker_id)
);
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.applications(id) on delete cascade,
  sender_id uuid not null default auth.uid() references public.profiles(id) on delete restrict,
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
create table public.favorites (
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  job_id uuid not null references public.jobs(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(user_id,job_id)
);
create table public.reviews (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.jobs(id) on delete restrict,
  author_id uuid not null references public.profiles(id) on delete restrict,
  subject_id uuid not null references public.profiles(id) on delete restrict,
  rating smallint not null check (rating between 1 and 5),
  comment text not null default '' check (char_length(comment) <= 1000),
  created_at timestamptz not null default now(),
  check (author_id <> subject_id),
  unique (job_id,author_id,subject_id)
);
create table public.notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('application','accepted','rejected','withdrawn','job_status','message','nearby')),
  job_id uuid references public.jobs(id) on delete cascade,
  application_id uuid references public.applications(id) on delete cascade,
  title text not null,
  body text not null default '',
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null default auth.uid() references public.profiles(id) on delete restrict,
  job_id uuid not null references public.jobs(id) on delete restrict,
  reason text not null check (reason in ('spam','fraud','unsafe','incorrect','other')),
  comment text not null default '' check (char_length(comment) <= 1000),
  status text not null default 'new' check (status in ('new','reviewing','resolved','dismissed')),
  created_at timestamptz not null default now(),
  unique(reporter_id,job_id)
);
-- Future ad slots. Clients cannot create campaigns. Nothing is active at launch.
create table public.advertisements (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(title) <= 120),
  image_url text,
  destination_url text,
  city_id bigint references public.cities(id),
  category_id text references public.categories(id),
  active boolean not null default false,
  starts_at timestamptz,
  ends_at timestamptz,
  created_at timestamptz not null default now(),
  check (ends_at is null or starts_at is null or ends_at > starts_at),
  check (destination_url is null or destination_url ~ '^https://')
);

-- Feed, nearest-neighbour searches, account history and unread messages.
create index jobs_open_geo_idx on public.jobs using gist (approx_location) where status='open';
create index jobs_city_recent_idx on public.jobs(city_id,created_at desc) where status='open';
create index jobs_city_price_idx on public.jobs(city_id,price_rub desc) where status='open';
create index jobs_category_idx on public.jobs(category_id,city_id,created_at desc) where status='open';
create index jobs_customer_idx on public.jobs(customer_id,created_at desc);
create index applications_job_status_idx on public.applications(job_id,status,created_at);
create index applications_worker_idx on public.applications(worker_id,created_at desc);
create index messages_application_idx on public.messages(application_id,created_at,id);
create index favorites_job_idx on public.favorites(job_id);
create index reviews_subject_idx on public.reviews(subject_id,created_at desc);
create index notifications_user_idx on public.notifications(user_id,created_at desc);
create index notifications_unread_idx on public.notifications(user_id,created_at desc) where read_at is null;
create index available_location_idx on public.user_settings using gist(last_location)
  where nearby_enabled and available and last_location is not null;
create index reports_status_idx on public.reports(status,created_at);
create index ads_city_idx on public.advertisements(city_id,category_id) where active;

insert into public.cities(slug,name,center) values
 ('izhevsk','Ижевск',extensions.st_setsrid(extensions.st_makepoint(53.2045,56.8528),4326)::extensions.geography),
 ('perm','Пермь',extensions.st_setsrid(extensions.st_makepoint(56.2502,58.0105),4326)::extensions.geography),
 ('kazan','Казань',extensions.st_setsrid(extensions.st_makepoint(49.1347,55.7903),4326)::extensions.geography);
insert into public.categories(id,name,sort_order) values
 ('moving','Грузчики',10),('transport','Перевозки',20),('repair','Ремонт и помощь',30),
 ('delivery','Доставка',40),('clean','Уборка',50),('shift','Смены',60),('other','Разное',70);

-- Profile creation is bound to the authenticated identity, not to client input.
create function yank_private.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles(id,display_name) values (
    new.id,
    case when char_length(btrim(coalesce(new.raw_user_meta_data->>'display_name',''))) >= 2
      then left(btrim(new.raw_user_meta_data->>'display_name'),40) else 'Пользователь' end
  ) on conflict(id) do nothing;
  insert into public.user_settings(user_id) values(new.id) on conflict(user_id) do nothing;
  return new;
end $$;
create trigger yank_on_auth_user_created after insert on auth.users
  for each row execute function yank_private.handle_new_user();

-- Helpers bypass RLS only for narrowly scoped membership checks; no raw private data.
create function yank_private.is_customer(p_job uuid) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.jobs j where j.id=p_job and j.customer_id=(select auth.uid()))
$$;
create function yank_private.has_application(p_job uuid) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.applications a where a.job_id=p_job and a.worker_id=(select auth.uid()))
$$;
create function yank_private.is_accepted_worker(p_job uuid) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.applications a where a.job_id=p_job and a.worker_id=(select auth.uid()) and a.status='accepted')
$$;
create function yank_private.is_chat_member(p_application uuid) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.applications a join public.jobs j on j.id=a.job_id
 where a.id=p_application and ((select auth.uid())=a.worker_id or (select auth.uid())=j.customer_id))
$$;
create function yank_private.can_send_message(p_application uuid) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.applications a join public.jobs j on j.id=a.job_id
 where a.id=p_application and a.status in ('pending','accepted') and j.status in ('open','assigned','in_progress')
 and ((select auth.uid())=a.worker_id or (select auth.uid())=j.customer_id))
$$;
-- All exposed tables must enforce RLS. Explicit table and function grants below.
alter table public.cities enable row level security;
alter table public.categories enable row level security;
alter table public.profiles enable row level security;
alter table public.user_settings enable row level security;
alter table public.jobs enable row level security;
alter table public.job_addresses enable row level security;
alter table public.applications enable row level security;
alter table public.messages enable row level security;
alter table public.favorites enable row level security;
alter table public.reviews enable row level security;
alter table public.notifications enable row level security;
alter table public.reports enable row level security;
alter table public.advertisements enable row level security;

create policy cities_read on public.cities for select to anon,authenticated using (active);
create policy categories_read on public.categories for select to anon,authenticated using (active);
create policy public_profile_read on public.profiles for select to anon,authenticated using (true);
create policy profile_self_update on public.profiles for update to authenticated using ((select auth.uid())=id) with check ((select auth.uid())=id);
create policy settings_self_read on public.user_settings for select to authenticated using ((select auth.uid())=user_id);
create policy settings_self_update on public.user_settings for update to authenticated using ((select auth.uid())=user_id) with check ((select auth.uid())=user_id);
create policy job_public_read on public.jobs for select to anon,authenticated using (status='open');
create policy job_participant_read on public.jobs for select to authenticated using ((select auth.uid())=customer_id or yank_private.has_application(id));
create policy address_participant_read on public.job_addresses for select to authenticated using (yank_private.is_customer(job_id) or yank_private.is_accepted_worker(job_id));
create policy application_participant_read on public.applications for select to authenticated using ((select auth.uid())=worker_id or yank_private.is_customer(job_id));
create policy chat_member_read on public.messages for select to authenticated using (yank_private.is_chat_member(application_id));
create policy chat_member_insert on public.messages for insert to authenticated with check ((select auth.uid())=sender_id and yank_private.can_send_message(application_id));
create policy favorites_read on public.favorites for select to authenticated using ((select auth.uid())=user_id);
create policy favorites_add on public.favorites for insert to authenticated with check ((select auth.uid())=user_id and exists(select 1 from public.jobs j where j.id=job_id and j.status='open'));
create policy favorites_delete on public.favorites for delete to authenticated using ((select auth.uid())=user_id);
create policy reviews_read on public.reviews for select to anon,authenticated using (true);
create policy notifications_read on public.notifications for select to authenticated using ((select auth.uid())=user_id);
create policy notifications_mark_read on public.notifications for update to authenticated using ((select auth.uid())=user_id) with check ((select auth.uid())=user_id);
create policy reports_read on public.reports for select to authenticated using ((select auth.uid())=reporter_id);
create policy reports_add on public.reports for insert to authenticated with check ((select auth.uid())=reporter_id and exists(select 1 from public.jobs j where j.id=job_id));
create policy ads_active_read on public.advertisements for select to anon,authenticated using (active and (starts_at is null or starts_at<=now()) and (ends_at is null or ends_at>now()));

-- Only server-side procedures mutate job or application state.
create function public.publish_job(
 p_title text,p_description text,p_category_id text,p_city_id bigint,p_price_rub integer,
 p_workers_required smallint,p_district text,p_lat double precision,p_lon double precision,
 p_starts_at timestamptz default null,p_duration_minutes integer default null,
 p_urgent boolean default false,p_exact_address text default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_job uuid; v_center extensions.geography;
begin
 if v_uid is null or not exists(select 1 from public.profiles where id=v_uid) then
   raise exception 'Sign in required' using errcode='42501';
 end if;
 if p_lat is null or p_lon is null or p_lat not between -90 and 90 or p_lon not between -180 and 180 then
   raise exception 'Invalid coordinates' using errcode='22023';
 end if;
 select center into v_center from public.cities where id=p_city_id and active;
 if not found or not extensions.st_dwithin(v_center,
    extensions.st_setsrid(extensions.st_makepoint(p_lon,p_lat),4326)::extensions.geography,60000) then
   raise exception 'Location outside selected city' using errcode='22023';
 end if;
 if not exists(select 1 from public.categories where id=p_category_id and active) then
   raise exception 'Invalid category' using errcode='22023';
 end if;
 if p_starts_at is not null and p_starts_at < now() - interval '1 hour' then
   raise exception 'Start time is in the past' using errcode='22023';
 end if;
 insert into public.jobs(customer_id,category_id,city_id,title,description,price_rub,workers_required,
   district,approx_location,starts_at,duration_minutes,urgent)
 values(v_uid,p_category_id,p_city_id,btrim(p_title),btrim(p_description),p_price_rub,p_workers_required,
   btrim(p_district),extensions.st_setsrid(extensions.st_makepoint(round(p_lon::numeric,2)::double precision,
   round(p_lat::numeric,2)::double precision),4326)::extensions.geography,p_starts_at,p_duration_minutes,coalesce(p_urgent,false))
 returning id into v_job;
 if nullif(btrim(p_exact_address),'') is not null then
   insert into public.job_addresses(job_id,exact_address) values(v_job,btrim(p_exact_address));
 end if;
 return v_job;
end $$;

create function public.apply_to_job(p_job_id uuid,p_cover_note text default '',p_offered_price_rub integer default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare j public.jobs%rowtype; v_id uuid; v_uid uuid:=auth.uid();
begin
 if v_uid is null then raise exception 'Sign in required' using errcode='42501'; end if;
 select * into j from public.jobs where id=p_job_id for update;
 if not found or j.status <> 'open' then raise exception 'Job is unavailable'; end if;
 if j.customer_id=v_uid then raise exception 'Cannot apply to your own job'; end if;
 insert into public.applications(job_id,worker_id,cover_note,offered_price_rub)
 values(p_job_id,v_uid,btrim(coalesce(p_cover_note,'')),p_offered_price_rub)
 on conflict (job_id,worker_id) do update
   set status='pending',cover_note=excluded.cover_note,offered_price_rub=excluded.offered_price_rub,updated_at=now()
 where public.applications.status='withdrawn'
 returning id into v_id;
 if v_id is null then raise exception 'Application already exists'; end if;
 insert into public.notifications(user_id,kind,job_id,application_id,title,body)
 values(j.customer_id,'application',p_job_id,v_id,'Новый отклик',j.title);
 return v_id;
end $$;

create function public.withdraw_application(p_application_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare a public.applications%rowtype; j public.jobs%rowtype;
begin
 if auth.uid() is null then raise exception 'Sign in required' using errcode='42501'; end if;
 select * into a from public.applications where id=p_application_id;
 if not found or a.worker_id<>auth.uid() then raise exception 'Forbidden' using errcode='42501'; end if;
 select * into j from public.jobs where id=a.job_id for update;
 select * into a from public.applications where id=p_application_id for update;
 if a.status<>'pending' then raise exception 'Only pending applications can be withdrawn'; end if;
 update public.applications set status='withdrawn',updated_at=now() where id=a.id;
 insert into public.notifications(user_id,kind,job_id,application_id,title,body)
 values(j.customer_id,'withdrawn',j.id,a.id,'Отклик отозван',j.title);
end $$;

create function public.decide_application(p_application_id uuid,p_accept boolean) returns void
language plpgsql security definer set search_path='' as $$
declare a public.applications%rowtype; j public.jobs%rowtype; v_count integer;
begin
 if auth.uid() is null then raise exception 'Sign in required' using errcode='42501'; end if;
 if p_accept is null then raise exception 'Invalid decision'; end if;
 select * into a from public.applications where id=p_application_id;
 if not found then raise exception 'Application not found'; end if;
 select * into j from public.jobs where id=a.job_id for update;
 if j.customer_id<>auth.uid() then raise exception 'Forbidden' using errcode='42501'; end if;
 select * into a from public.applications where id=p_application_id for update;
 if j.status<>'open' or a.status<>'pending' then raise exception 'Application is no longer available'; end if;
 if p_accept then
   select count(*) into v_count from public.applications where job_id=j.id and status='accepted';
   if v_count>=j.workers_required then raise exception 'All slots filled'; end if;
   update public.applications set status='accepted',updated_at=now() where id=a.id;
   insert into public.notifications(user_id,kind,job_id,application_id,title,body)
   values(a.worker_id,'accepted',j.id,a.id,'Отклик принят',j.title);
   if v_count+1=j.workers_required then
     update public.jobs set status='assigned',updated_at=now() where id=j.id;
     with rejected as (
       update public.applications set status='rejected',updated_at=now()
       where job_id=j.id and status='pending' returning id,worker_id
     )
     insert into public.notifications(user_id,kind,job_id,application_id,title,body)
     select worker_id,'rejected',j.id,id,'Исполнители уже найдены',j.title from rejected;
   end if;
 else
   update public.applications set status='rejected',updated_at=now() where id=a.id;
   insert into public.notifications(user_id,kind,job_id,application_id,title,body)
   values(a.worker_id,'rejected',j.id,a.id,'Отклик отклонён',j.title);
 end if;
end $$;

create function public.change_job_status(p_job_id uuid,p_status public.job_status) returns void
language plpgsql security definer set search_path='' as $$
declare j public.jobs%rowtype;
begin
 if auth.uid() is null then raise exception 'Sign in required' using errcode='42501'; end if;
 select * into j from public.jobs where id=p_job_id for update;
 if not found or j.customer_id<>auth.uid() then raise exception 'Forbidden' using errcode='42501'; end if;
 if p_status is null or not (
    (j.status='assigned' and p_status='in_progress') or
    (j.status='in_progress' and p_status='completed') or
    (j.status in ('open','assigned') and p_status='cancelled')
 ) then raise exception 'Invalid job status transition'; end if;
 update public.jobs set status=p_status,updated_at=now(),
 completed_at=case when p_status='completed' then now() else null end where id=j.id;
 insert into public.notifications(user_id,kind,job_id,application_id,title,body)
 select worker_id,'job_status',j.id,id,
   case p_status when 'in_progress' then 'Работа началась' when 'completed' then 'Работа завершена' else 'Задание отменено' end,j.title
 from public.applications where job_id=j.id and status in ('pending','accepted');
 if p_status='cancelled' then
   update public.applications set status='cancelled',updated_at=now()
   where job_id=j.id and status in ('pending','accepted');
 end if;
end $$;

-- Chat notification: recipients are derived from the application, not client parameters.
create function yank_private.notify_message() returns trigger
language plpgsql security definer set search_path='' as $$
declare v_recipient uuid; v_job uuid; v_title text;
begin
 select case when new.sender_id=j.customer_id then a.worker_id else j.customer_id end, j.id,j.title
 into v_recipient,v_job,v_title from public.applications a join public.jobs j on j.id=a.job_id
 where a.id=new.application_id;
 insert into public.notifications(user_id,kind,job_id,application_id,title,body)
 values(v_recipient,'message',v_job,new.application_id,'Новое сообщение',v_title);
 return new;
end $$;
create trigger yank_message_notification after insert on public.messages
 for each row execute function yank_private.notify_message();

create function public.leave_review(p_job_id uuid,p_subject_id uuid,p_rating smallint,p_comment text default '')
returns uuid language plpgsql security definer set search_path='' as $$
declare j public.jobs%rowtype; v_author uuid:=auth.uid(); v_id uuid;
begin
 if v_author is null then raise exception 'Sign in required' using errcode='42501'; end if;
 select * into j from public.jobs where id=p_job_id;
 if not found or j.status<>'completed' then raise exception 'Job has not been completed'; end if;
 if not exists(select 1 from public.applications a where a.job_id=j.id and a.status='accepted'
   and ((v_author=j.customer_id and p_subject_id=a.worker_id) or
        (v_author=a.worker_id and p_subject_id=j.customer_id))) then
   raise exception 'Only actual job participants can review one another' using errcode='42501';
 end if;
 insert into public.reviews(job_id,author_id,subject_id,rating,comment)
 values(j.id,v_author,p_subject_id,p_rating,btrim(coalesce(p_comment,''))) returning id into v_id;
 return v_id;
end $$;

-- Search publicly visible OPEN jobs; the supplied viewer position is not persisted.
create function public.nearby_jobs(
 p_city_id bigint,p_lat double precision,p_lon double precision,p_radius_km smallint default 5,
 p_category_id text default null,p_min_price integer default 0,p_urgent_only boolean default false,
 p_limit integer default 50,p_offset integer default 0
) returns table (
 id uuid,customer_id uuid,title text,description text,category_id text,city_id bigint,
 district text,price_rub integer,workers_required smallint,starts_at timestamptz,
 duration_minutes integer,urgent boolean,created_at timestamptz,
 latitude double precision,longitude double precision,distance_m double precision
) language sql stable security invoker set search_path='' as $$
 select j.id,j.customer_id,j.title,j.description,j.category_id,j.city_id,
 j.district,j.price_rub,j.workers_required,j.starts_at,j.duration_minutes,j.urgent,j.created_at,
 extensions.st_y(j.approx_location::extensions.geometry),extensions.st_x(j.approx_location::extensions.geometry),
 extensions.st_distance(j.approx_location,q.location)
 from public.jobs j cross join lateral (
   select case when p_lat between -90 and 90 and p_lon between -180 and 180
    then extensions.st_setsrid(extensions.st_makepoint(p_lon,p_lat),4326)::extensions.geography
    else null end as location
 ) q
 where j.status='open' and j.city_id=p_city_id and q.location is not null
 and p_radius_km between 1 and 50
 and (p_category_id is null or j.category_id=p_category_id)
 and j.price_rub>=greatest(0,coalesce(p_min_price,0))
 and (not coalesce(p_urgent_only,false) or j.urgent)
 and extensions.st_dwithin(j.approx_location,q.location,least(50,greatest(1,p_radius_km))*1000)
 order by extensions.st_distance(j.approx_location,q.location),j.created_at desc,j.id
 limit least(100,greatest(1,coalesce(p_limit,50))) offset greatest(0,coalesce(p_offset,0))
$$;

-- Optional private, coarse location for future proximity notifications. No background tracking.
create function public.set_worker_location(p_lat double precision,p_lon double precision)
returns void language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Sign in required' using errcode='42501'; end if;
 if p_lat is null or p_lon is null or p_lat not between -90 and 90 or p_lon not between -180 and 180 then
   raise exception 'Invalid coordinates' using errcode='22023';
 end if;
 update public.user_settings set last_location=extensions.st_setsrid(
   extensions.st_makepoint(round(p_lon::numeric,2)::double precision,round(p_lat::numeric,2)::double precision),4326)::extensions.geography,
   location_updated_at=now(),updated_at=now()
 where user_id=auth.uid() and available and nearby_enabled;
 if not found then raise exception 'Enable nearby work preferences first'; end if;
end $$;
create function public.clear_worker_location() returns void
language sql security definer set search_path='' as $$
 update public.user_settings set last_location=null,location_updated_at=null,updated_at=now()
 where user_id=(select auth.uid())
$$;
create function yank_private.validate_settings()
returns trigger language plpgsql set search_path='' as $$
begin
 if cardinality(new.preferred_categories)>20 or exists (
   select 1 from unnest(new.preferred_categories) c(id)
   where c.id is null or not exists(select 1 from public.categories where id=c.id and active)
 ) then raise exception 'Invalid notification categories'; end if;
 if not new.available or not new.nearby_enabled then
   new.last_location=null; new.location_updated_at=null;
 end if;
 new.updated_at=now(); return new;
end $$;
create trigger yank_validate_settings before update on public.user_settings
 for each row execute function yank_private.validate_settings();
 
create view public.profile_ratings with (security_invoker=true) as
 select subject_id,round(avg(rating)::numeric,2) as average_rating,count(*) as review_count
 from public.reviews group by subject_id;

-- Explicit grants: only these operations are available to browser roles.
revoke all on public.cities,public.categories,public.profiles,public.user_settings,public.jobs,
 public.job_addresses,public.applications,public.messages,public.favorites,public.reviews,
 public.notifications,public.reports,public.advertisements,public.profile_ratings from public,anon,authenticated;
grant select on public.cities,public.categories,public.profiles,public.jobs,public.reviews,
 public.advertisements,public.profile_ratings to anon,authenticated;
grant select,update(display_name,avatar_url,bio) on public.profiles to authenticated;
grant select,update(city_id,available,nearby_enabled,radius_km,preferred_categories) on public.user_settings to authenticated;
grant select on public.job_addresses,public.applications to authenticated;
grant select,insert(application_id,body) on public.messages to authenticated;
grant select,insert(job_id),delete on public.favorites to authenticated;
grant select,update(read_at) on public.notifications to authenticated;
grant select,insert(job_id,reason,comment) on public.reports to authenticated;

revoke all on all functions in schema yank_private from public,anon,authenticated;
grant execute on function yank_private.is_customer(uuid),yank_private.has_application(uuid),
 yank_private.is_accepted_worker(uuid),yank_private.is_chat_member(uuid),yank_private.can_send_message(uuid)
 to authenticated;

revoke all on function public.publish_job(text,text,text,bigint,integer,smallint,text,double precision,double precision,timestamptz,integer,boolean,text),
 public.apply_to_job(uuid,text,integer),public.withdraw_application(uuid),public.decide_application(uuid,boolean),
 public.change_job_status(uuid,public.job_status),public.leave_review(uuid,uuid,smallint,text),
 public.nearby_jobs(bigint,double precision,double precision,smallint,text,integer,boolean,integer,integer),
 public.set_worker_location(double precision,double precision),public.clear_worker_location() from public,anon,authenticated;
grant execute on function public.publish_job(text,text,text,bigint,integer,smallint,text,double precision,double precision,timestamptz,integer,boolean,text),
 public.apply_to_job(uuid,text,integer),public.withdraw_application(uuid),public.decide_application(uuid,boolean),
 public.change_job_status(uuid,public.job_status),public.leave_review(uuid,uuid,smallint,text),
 public.set_worker_location(double precision,double precision),public.clear_worker_location() to authenticated;
grant execute on function public.nearby_jobs(bigint,double precision,double precision,smallint,text,integer,boolean,integer,integer) to anon,authenticated;

commit;
