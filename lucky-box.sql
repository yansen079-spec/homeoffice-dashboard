begin;
create function public.ys_buyer(v text) returns text language sql immutable set search_path='' as $$
select case when lower(btrim(v)) in ('reseler intan','riseller intan','reseller intan') then 'reseller intan' else btrim(v) end
$$;
create table public.ys_boxes (
 customer_id text primary key, ticket uuid unique not null default gen_random_uuid(),
 purchases bigint not null check(purchases>=100), prize integer check(prize in (10000,15000,25000,50000,100000)),
 opened_at timestamptz, issued_by uuid not null default auth.uid()
);
alter table public.ys_boxes enable row level security;
revoke all on public.ys_boxes from public,anon,authenticated;
grant select on public.ys_boxes to authenticated;
create policy ys_admin on public.ys_boxes for select to authenticated using
(exists(select from public.employees where auth_user_id=auth.uid() and active and role='admin'));
create unique index ys_one_reward on public.homeoffice_buyer_rewards(public.ys_buyer(customer_id));
create function public.ys_issue(buyer text) returns uuid language plpgsql security definer set search_path='' as $$
declare k text:=public.ys_buyer(buyer); t uuid;
begin
 if not exists(select from public.employees where auth_user_id=auth.uid() and active and role='admin') or k in ('','-') then raise exception 'Forbidden'; end if;
 perform pg_advisory_xact_lock(hashtextextended(k,42));
 if exists(select from public.homeoffice_buyer_rewards where public.ys_buyer(customer_id)=k) then raise exception 'Already delivered'; end if;
 insert into public.ys_boxes(customer_id,purchases) select k,count(*) from public.sales_transactions where amount>0 and public.ys_buyer(customer_name)=k having count(*)>=100 on conflict do nothing;
 select ticket into strict t from public.ys_boxes where customer_id=k;
 return t;
end $$;
revoke all on function public.ys_issue(text) from public,anon;
grant execute on function public.ys_issue(text) to authenticated;
create function public.ys_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin
 new.customer_id:=public.ys_buyer(new.customer_id);
 perform pg_advisory_xact_lock(hashtextextended(new.customer_id,42));
 if exists(select from public.ys_boxes where customer_id=new.customer_id and prize is null) then raise exception 'Unopened'; end if;
 return new;
end $$;
create trigger ys_check before insert on public.homeoffice_buyer_rewards for each row execute function public.ys_guard();
alter policy "HomeOffice record reward" on public.homeoffice_buyer_rewards with check (
 given_by=auth.uid() and exists(select from public.employees where auth_user_id=auth.uid() and active and role='admin')
 and (select count(*) from public.sales_transactions s where public.ys_buyer(s.customer_name)=homeoffice_buyer_rewards.customer_id and s.amount>0)>=100);
create function public.ys_gift(code uuid, draw boolean default false) returns jsonb language plpgsql security definer set search_path='' as $$
declare b public.ys_boxes; r float;
begin
 select * into strict b from public.ys_boxes where ticket=code for update;
 if draw and b.prize is null then
 r:=random();
 update public.ys_boxes set prize=case when r<0.40 then 10000 when r<0.70 then 15000 when r<0.90 then 25000 when r<0.98 then 50000 else 100000 end, opened_at=now() where ticket=code returning * into b;
 end if;
 return jsonb_build_object('buyer',b.customer_id,'count',b.purchases,'value',b.prize,'given',exists(select from public.homeoffice_buyer_rewards where public.ys_buyer(customer_id)=b.customer_id));
end $$;
revoke all on function public.ys_gift(uuid,boolean) from public;
grant execute on function public.ys_gift(uuid,boolean) to anon,authenticated;
commit;
