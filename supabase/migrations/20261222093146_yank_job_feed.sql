create view public.job_feed with (security_invoker=true) as
select j.id,j.customer_id,j.category_id,j.city_id,j.title,j.description,j.price_rub,j.workers_required,j.district,j.starts_at,j.duration_minutes,j.urgent,j.status,j.created_at,j.updated_at,j.completed_at,extensions.st_y(j.approx_location::extensions.geometry) as latitude,extensions.st_x(j.approx_location::extensions.geometry) as longitude,p.display_name as customer_name,r.average_rating,r.review_count
from public.jobs j join public.profiles p on p.id=j.customer_id left join public.profile_ratings r on r.subject_id=j.customer_id;
revoke all on public.job_feed from public,anon,authenticated;
grant select on public.job_feed to anon,authenticated;
