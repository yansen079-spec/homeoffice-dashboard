begin;
create table public.order_commissions (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null default auth.uid(),
 buyer text not null check(length(btrim(buyer)) between 1 and 120),
 product text not null check(length(btrim(product)) between 1 and 180),
 ordered_on date not null check(ordered_on <= (now() at time zone 'Asia/Jakarta')::date),
 quantity integer not null check(quantity between 1 and 9999),
 reference text not null default '' check(length(reference)<=180),
 submitted_at timestamptz not null default now(),
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 reason text, reviewed_at timestamptz, reviewed_by uuid,
 check(status <> 'rejected' or length(btrim(coalesce(reason,''))) between 1 and 500)
);
create index commission_month on public.order_commissions(ordered_on,owner_id);
create unique index commission_ref on public.order_commissions(lower(btrim(reference)))
 where btrim(reference)<>'' and status<>'rejected';
alter table public.order_commissions enable row level security;
revoke all on public.order_commissions from public,anon,authenticated;
grant select,insert(buyer,product,ordered_on,quantity,reference),update(status,reason) on public.order_commissions to authenticated;
create policy commission_read on public.order_commissions for select to authenticated using (
 owner_id=auth.uid() or exists(select from public.employees where active and auth_user_id=auth.uid() and role='admin'));
create policy commission_add on public.order_commissions for insert to authenticated with check (
 owner_id=auth.uid() and exists(select from public.employees where active and auth_user_id=auth.uid() and role<>'admin'));
create policy commission_review on public.order_commissions for update to authenticated using (
 status='pending' and owner_id<>auth.uid() and exists(select from public.employees where active and role='admin' and auth_user_id=auth.uid()))
 with check(status in ('approved','rejected'));
create function public.stamp_commission() returns trigger language plpgsql set search_path='' as $$
begin
 new.reviewed_at:=now();
 new.reviewed_by:=auth.uid();
 return new;
end $$;
create trigger commission_review_stamp before update on public.order_commissions
 for each row execute function public.stamp_commission();
commit;
