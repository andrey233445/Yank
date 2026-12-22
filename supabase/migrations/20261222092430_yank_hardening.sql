-- Hide SECURITY DEFINER implementations from the exposed API schema.
-- Public RPC wrappers run with INVOKER permissions and delegate to authenticated,
-- narrowly scoped private implementations that check auth.uid() and ownership.
begin;

alter function public.publish_job(text,text,text,bigint,integer,smallint,text,double precision,double precision,timestamptz,integer,boolean,text) set schema yank_private;
alter function public.apply_to_job(uuid,text,integer) set schema yank_private;
alter function public.withdraw_application(uuid) set schema yank_private;
alter function public.decide_application(uuid,boolean) set schema yank_private;
alter function public.change_job_status(uuid,public.job_status) set schema yank_private;
alter function public.leave_review(uuid,uuid,smallint,text) set schema yank_private;
alter function public.set_worker_location(double precision,double precision) set schema yank_private;
alter function public.clear_worker_location() set schema yank_private;

create function public.publish_job(
 p_title text,p_description text,p_category_id text,p_city_id bigint,p_price_rub integer,
 p_workers_required smallint,p_district text,p_lat double precision,p_lon double precision,
 p_starts_at timestamptz default null,p_duration_minutes integer default null,
 p_urgent boolean default false,p_exact_address text default null)
returns uuid language sql security invoker set search_path='' as $$
 select yank_private.publish_job(p_title,p_description,p_category_id,p_city_id,p_price_rub,
 p_workers_required,p_district,p_lat,p_lon,p_starts_at,p_duration_minutes,p_urgent,p_exact_address)
$$;
create function public.apply_to_job(p_job_id uuid,p_cover_note text default '',p_offered_price_rub integer default null)
returns uuid language sql security invoker set search_path='' as $$
 select yank_private.apply_to_job(p_job_id,p_cover_note,p_offered_price_rub)
$$;
create function public.withdraw_application(p_application_id uuid) returns void
language sql security invoker set search_path='' as $$
 select yank_private.withdraw_application(p_application_id)
$$;
create function public.decide_application(p_application_id uuid,p_accept boolean) returns void
language sql security invoker set search_path='' as $$
 select yank_private.decide_application(p_application_id,p_accept)
$$;
create function public.change_job_status(p_job_id uuid,p_status public.job_status) returns void
language sql security invoker set search_path='' as $$
 select yank_private.change_job_status(p_job_id,p_status)
$$;
create function public.leave_review(p_job_id uuid,p_subject_id uuid,p_rating smallint,p_comment text default '')
returns uuid language sql security invoker set search_path='' as $$
 select yank_private.leave_review(p_job_id,p_subject_id,p_rating,p_comment)
$$;
create function public.set_worker_location(p_lat double precision,p_lon double precision) returns void
language sql security invoker set search_path='' as $$
 select yank_private.set_worker_location(p_lat,p_lon)
$$;
create function public.clear_worker_location() returns void
language sql security invoker set search_path='' as $$
 select yank_private.clear_worker_location()
$$;

-- Moving functions preserves their existing permissions. Explicitly lock down the new wrappers.
revoke all on function public.publish_job(text,text,text,bigint,integer,smallint,text,double precision,double precision,timestamptz,integer,boolean,text),
 public.apply_to_job(uuid,text,integer),public.withdraw_application(uuid),public.decide_application(uuid,boolean),
 public.change_job_status(uuid,public.job_status),public.leave_review(uuid,uuid,smallint,text),
 public.set_worker_location(double precision,double precision),public.clear_worker_location()
 from public,anon,authenticated;
grant execute on function public.publish_job(text,text,text,bigint,integer,smallint,text,double precision,double precision,timestamptz,integer,boolean,text),
 public.apply_to_job(uuid,text,integer),public.withdraw_application(uuid),public.decide_application(uuid,boolean),
 public.change_job_status(uuid,public.job_status),public.leave_review(uuid,uuid,smallint,text),
 public.set_worker_location(double precision,double precision),public.clear_worker_location()
 to authenticated;

-- One SELECT policy per role; same visibility rules as the original two policies.
alter policy job_public_read on public.jobs to anon using(status='open');
alter policy job_participant_read on public.jobs to authenticated
 using (status='open' or (select auth.uid())=customer_id or yank_private.has_application(id));

-- Cover foreign keys for joins and parent-row integrity checks.
create index ads_category_fk_idx on public.advertisements(category_id);
create index ads_city_fk_idx on public.advertisements(city_id);
create index messages_sender_fk_idx on public.messages(sender_id);
create index notifications_application_fk_idx on public.notifications(application_id);
create index notifications_job_fk_idx on public.notifications(job_id);
create index reports_job_fk_idx on public.reports(job_id);
create index reviews_author_fk_idx on public.reviews(author_id);
create index user_settings_city_fk_idx on public.user_settings(city_id);
-- Cover all jobs, including non-open assignments and historical jobs, for FK enforcement.
create index jobs_city_fk_idx on public.jobs(city_id);
create index jobs_category_fk_idx on public.jobs(category_id);

commit;
