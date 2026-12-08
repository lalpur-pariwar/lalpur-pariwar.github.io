-- Supabase SQL Editor me ye poora run karo
create table if not exists public.people (
  id          bigint generated always as identity primary key,
  name        text not null check (char_length(trim(name)) between 1 and 100),
  parent_id   bigint references public.people(id) on delete set null,
  spouse_name text check (spouse_name is null or char_length(spouse_name) <= 100),
  birth_year  int  check (birth_year is null or birth_year between 1000 and 2100),
  notes       text check (notes is null or char_length(notes) <= 500),
  created_at  timestamptz not null default now()
);

create index if not exists people_parent_idx on public.people(parent_id);

alter table public.people enable row level security;

-- Koi bhi dekh sakta hai aur naam add kar sakta hai.
-- Update/Delete ki policy jaan-bujhkar nahi hai, isliye koi edit/delete nahi kar sakta.
drop policy if exists "public read"   on public.people;
drop policy if exists "public insert" on public.people;
create policy "public read"   on public.people for select to anon using (true);
create policy "public insert" on public.people for insert to anon with check (true);

-- Optional: pehla (root) naam
-- insert into public.people (name) values ('Dada ji');

-- Data API ke liye explicit access (project me auto-grant off hai)
grant usage on schema public to anon;
grant select, insert on public.people to anon;

-- ===== v2: DOB, photo, remove (koi bhi add/remove kar sakta hai) =====
alter table public.people add column if not exists birth_date date check (birth_date is null or (birth_date >= date '1000-01-01' and birth_date <= current_date));
alter table public.people add column if not exists photo_url text check (photo_url is null or char_length(photo_url) <= 500);

-- delete par bachhe ek level upar shift ho jate hain
create or replace function public.reparent_children() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.people set parent_id = old.parent_id where parent_id = old.id;
  return old;
end $$;
drop trigger if exists people_reparent on public.people;
create trigger people_reparent before delete on public.people for each row execute function public.reparent_children();

drop policy if exists "public delete" on public.people;
create policy "public delete" on public.people for delete to anon using (true);
grant delete on public.people to anon;

-- photos: public bucket, sirf images, max 2MB, upload sab kar sakte hain
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('photos', 'photos', true, 2097152, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = true, file_size_limit = 2097152, allowed_mime_types = array['image/jpeg','image/png','image/webp'];
drop policy if exists "public photo upload" on storage.objects;
create policy "public photo upload" on storage.objects for insert to anon with check (bucket_id = 'photos');

alter publication supabase_realtime add table public.people;

-- ===== v3: rename/edit (koi bhi edit kar sakta hai) =====
drop policy if exists "public update" on public.people;
create policy "public update" on public.people for update to anon using (true) with check (true);
grant update (name, parent_id, spouse_name, birth_date, notes, photo_url) on public.people to anon;

-- parent ko apna hi bachha/pota banane se rokta hai
create or replace function public.prevent_cycle() returns trigger language plpgsql as $$
declare c bigint := new.parent_id; n int := 0;
begin
  while c is not null and n < 1000 loop
    if c = new.id then raise exception 'Parent apna hi bachha ya pota nahi ho sakta'; end if;
    select parent_id into c from public.people where id = c;
    n := n + 1;
  end loop;
  return new;
end $$;
drop trigger if exists people_nocycle on public.people;
create trigger people_nocycle before update of parent_id on public.people for each row execute function public.prevent_cycle();

-- ===== v4: bhai-behen ka order (drag & drop) =====
alter table public.people add column if not exists sort_order int;
update public.people p set sort_order = r.rn from (select id, row_number() over (partition by parent_id order by created_at, id) as rn from public.people) r where p.id = r.id and p.sort_order is null;

-- naya naam ya parent badalne par wo bhai-behen me sabse aakhir me aata hai
create or replace function public.set_sort_order() returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' and new.sort_order is not null then return new; end if;
  if tg_op = 'UPDATE' and new.parent_id is not distinct from old.parent_id then return new; end if;
  select coalesce(max(sort_order), 0) + 1 into new.sort_order from public.people where parent_id is not distinct from new.parent_id and id is distinct from new.id;
  return new;
end $$;
drop trigger if exists people_sort_ins on public.people;
create trigger people_sort_ins before insert on public.people for each row execute function public.set_sort_order();
drop trigger if exists people_sort_upd on public.people;
create trigger people_sort_upd before update of parent_id on public.people for each row execute function public.set_sort_order();

create or replace function public.reorder_children(ids bigint[]) returns void language plpgsql security definer set search_path = public as $$
begin
  if ids is null or coalesce(array_length(ids, 1), 0) = 0 or array_length(ids, 1) > 500 then raise exception 'galat input'; end if;
  update public.people p set sort_order = u.ord from unnest(ids) with ordinality as u(id, ord) where p.id = u.id;
end $$;
grant execute on function public.reorder_children(bigint[]) to anon;

-- ===== v5: Hindi/English naam (localisation) =====
alter table public.people add column if not exists name_hi text check (name_hi is null or char_length(name_hi) <= 100);
alter table public.people add column if not exists name_en text check (name_en is null or char_length(name_en) <= 100);
-- purane naamo ki English: seed ke Hindi naam -> English mapping Supabase me run ki gayi thi
grant update (name_hi, name_en) on public.people to anon;

-- ===== v6: read-only for everyone; only login "Lala" can change data =====
-- (password hash is created in Supabase; the real password is NOT stored in this file)
create or replace function public.is_lala() returns boolean language sql stable as $$
  select coalesce(auth.jwt() ->> 'email', '') = 'lala@lalpur-pariwar.app'
$$;
grant execute on function public.is_lala() to anon, authenticated;

-- auth user (email = lala@lalpur-pariwar.app, password set via crypt)
do $$
declare uid uuid := gen_random_uuid();
begin
  if not exists (select 1 from auth.users where email = 'lala@lalpur-pariwar.app') then
    insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, recovery_token, email_change_token_new, email_change)
    values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', 'lala@lalpur-pariwar.app',
      crypt('__PASSWORD__', gen_salt('bf')), now(),
      '{"provider":"email","providers":["email"]}', '{"username":"Lala"}', now(), now(), '', '', '', '');
    insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
    values (gen_random_uuid(), uid, uid::text, jsonb_build_object('sub', uid::text, 'email', 'lala@lalpur-pariwar.app', 'email_verified', true), 'email', now(), now(), now());
  end if;
end $$;

-- table policies: everyone reads, only Lala writes
drop policy if exists "public read" on public.people;
drop policy if exists "public insert" on public.people;
drop policy if exists "public update" on public.people;
drop policy if exists "public delete" on public.people;
create policy "public read" on public.people for select to anon, authenticated using (true);
create policy "lala insert" on public.people for insert to authenticated with check (public.is_lala());
create policy "lala update" on public.people for update to authenticated using (public.is_lala()) with check (public.is_lala());
create policy "lala delete" on public.people for delete to authenticated using (public.is_lala());

revoke insert, update, delete on public.people from anon;
grant usage on schema public to authenticated;
grant select, insert, delete on public.people to authenticated;
grant update (name, parent_id, spouse_name, birth_date, notes, photo_url, name_hi, name_en) on public.people to authenticated;

-- reorder RPC: only Lala
create or replace function public.reorder_children(ids bigint[]) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_lala() then raise exception 'login required'; end if;
  if ids is null or coalesce(array_length(ids, 1), 0) = 0 or array_length(ids, 1) > 500 then raise exception 'galat input'; end if;
  update public.people p set sort_order = u.ord from unnest(ids) with ordinality as u(id, ord) where p.id = u.id;
end $$;
revoke execute on function public.reorder_children(bigint[]) from public, anon;
grant execute on function public.reorder_children(bigint[]) to authenticated;

-- photo upload: only Lala
drop policy if exists "public photo upload" on storage.objects;
drop policy if exists "lala photo upload" on storage.objects;
create policy "lala photo upload" on storage.objects for insert to authenticated with check (bucket_id = 'photos' and public.is_lala());

-- ===== v7: deceased flag + death date =====
alter table public.people add column if not exists is_deceased boolean not null default false;
alter table public.people add column if not exists death_date date check (death_date is null or (death_date >= date '1000-01-01' and death_date <= current_date));
grant update (is_deceased, death_date) on public.people to authenticated;


-- ===== v8: mobile number =====
alter table public.people add column if not exists phone text check (phone is null or phone ~ '^[0-9+() -]{6,20}$');
grant update (phone) on public.people to authenticated;


-- ===== v9: email + address =====
alter table public.people add column if not exists email text check (email is null or (char_length(email) <= 120 and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'));
alter table public.people add column if not exists address text check (address is null or char_length(address) <= 300);
grant update (email, address) on public.people to authenticated;


-- ===== v10: master login + approval queue (editor changes go to pending_changes) =====
create or replace function public.is_master() returns boolean language sql stable as $$
  select coalesce(auth.jwt() ->> 'email', '') = 'master@lalpur-pariwar.app' $$;
create or replace function public.is_editor() returns boolean language sql stable as $$
  select coalesce(auth.jwt() ->> 'email', '') in ('lala@lalpur-pariwar.app', 'master@lalpur-pariwar.app') $$;
grant execute on function public.is_master(), public.is_editor() to anon, authenticated;

do $$
declare uid uuid := gen_random_uuid();
begin
  if not exists (select 1 from auth.users where email = 'master@lalpur-pariwar.app') then
    insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at, confirmation_token, recovery_token, email_change_token_new, email_change)
    values ('00000000-0000-0000-0000-000000000000', uid, 'authenticated', 'authenticated', 'master@lalpur-pariwar.app',
      crypt('(set in Supabase; see .env GENEALOGY_MASTER_PASSWORD)', gen_salt('bf')), now(), '{"provider":"email","providers":["email"]}', '{"username":"Master"}', now(), now(), '', '', '', '');
    insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
    values (gen_random_uuid(), uid, uid::text, jsonb_build_object('sub', uid::text, 'email', 'master@lalpur-pariwar.app', 'email_verified', true), 'email', now(), now(), now());
  end if;
end $$;

create table if not exists public.pending_changes (
  id bigint generated always as identity primary key,
  action text not null check (action in ('insert','update','delete','reorder')),
  person_id bigint,
  payload jsonb not null default '{}' check (pg_column_size(payload) < 30000),
  summary text check (summary is null or char_length(summary) <= 200),
  submitted_by text,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_at timestamptz not null default now(),
  decided_at timestamptz
);
alter table public.pending_changes enable row level security;
drop policy if exists "master read pending" on public.pending_changes;
create policy "master read pending" on public.pending_changes for select to authenticated using (public.is_master());
grant select on public.pending_changes to authenticated;
do $$ begin alter publication supabase_realtime add table public.pending_changes; exception when duplicate_object then null; end $$;

-- people: only master writes directly
drop policy if exists "lala insert" on public.people;
drop policy if exists "lala update" on public.people;
drop policy if exists "lala delete" on public.people;
create policy "master insert" on public.people for insert to authenticated with check (public.is_master());
create policy "master update" on public.people for update to authenticated using (public.is_master()) with check (public.is_master());
create policy "master delete" on public.people for delete to authenticated using (public.is_master());

create or replace function public.reorder_children(ids bigint[]) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_master() then raise exception 'master login required'; end if;
  if ids is null or coalesce(array_length(ids, 1), 0) = 0 or array_length(ids, 1) > 500 then raise exception 'galat input'; end if;
  update public.people p set sort_order = u.ord from unnest(ids) with ordinality as u(id, ord) where p.id = u.id;
end $$;

create or replace function public.submit_change(p_action text, p_person bigint, p_payload jsonb, p_summary text) returns bigint
language plpgsql security definer set search_path = public as $$
declare nid bigint;
begin
  if not public.is_editor() then raise exception 'login required'; end if;
  if (select count(*) from public.pending_changes where status = 'pending') >= 300 then raise exception 'too many pending changes'; end if;
  insert into public.pending_changes (action, person_id, payload, summary, submitted_by)
  values (p_action, p_person, coalesce(p_payload, '{}'), left(p_summary, 200), split_part(auth.jwt() ->> 'email', '@', 1))
  returning id into nid;
  return nid;
end $$;
revoke execute on function public.submit_change(text, bigint, jsonb, text) from public, anon;
grant execute on function public.submit_change(text, bigint, jsonb, text) to authenticated;

create or replace function public.approve_change(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare c public.pending_changes; r public.people;
begin
  if not public.is_master() then raise exception 'master login required'; end if;
  select * into c from public.pending_changes where id = p_id and status = 'pending' for update;
  if not found then raise exception 'change not found or already decided'; end if;
  r := jsonb_populate_record(null::public.people, c.payload);
  if c.action = 'insert' then
    insert into public.people (name, name_hi, name_en, parent_id, spouse_name, birth_date, notes, photo_url, phone, email, address, is_deceased, death_date)
    values (r.name, r.name_hi, r.name_en, r.parent_id, r.spouse_name, r.birth_date, r.notes, r.photo_url, r.phone, r.email, r.address, coalesce(r.is_deceased, false), r.death_date);
  elsif c.action = 'update' then
    update public.people p set name = r.name, name_hi = r.name_hi, name_en = r.name_en, parent_id = r.parent_id, spouse_name = r.spouse_name,
      birth_date = r.birth_date, notes = r.notes, phone = r.phone, email = r.email, address = r.address,
      is_deceased = coalesce(r.is_deceased, false), death_date = r.death_date,
      photo_url = case when c.payload ? 'photo_url' then r.photo_url else p.photo_url end
    where p.id = c.person_id;
  elsif c.action = 'delete' then
    delete from public.people where id = c.person_id;
  elsif c.action = 'reorder' then
    update public.people p set sort_order = u.ord
    from jsonb_array_elements_text(c.payload -> 'ids') with ordinality as u(id, ord) where p.id = u.id::bigint;
  end if;
  update public.pending_changes set status = 'approved', decided_at = now() where id = p_id;
end $$;
revoke execute on function public.approve_change(bigint) from public, anon;
grant execute on function public.approve_change(bigint) to authenticated;

create or replace function public.reject_change(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_master() then raise exception 'master login required'; end if;
  update public.pending_changes set status = 'rejected', decided_at = now() where id = p_id and status = 'pending';
end $$;
revoke execute on function public.reject_change(bigint) from public, anon;
grant execute on function public.reject_change(bigint) to authenticated;

drop policy if exists "lala photo upload" on storage.objects;
drop policy if exists "editor photo upload" on storage.objects;
create policy "editor photo upload" on storage.objects for insert to authenticated with check (bucket_id = 'photos' and public.is_editor());


-- ===== v11: approval ON/OFF toggle (app_settings.require_approval) =====
-- app_settings(key text pk, value jsonb), readable by all; master flips it via rpc set_require_approval(bool).
-- _apply_change(id) holds the apply logic (not callable by clients); approve_change (master) and submit_change (when approval is OFF) call it.
-- (full function bodies were run in the Supabase SQL editor; see v10 for the base versions)


-- ===== v12: master login renamed to username lalahead (email lalahead@lalpur-pariwar.app); is_master()/is_editor() now use that email =====


-- ===== v13: master password reset by email =====
-- pg_net ext; hidden recovery auth user (owner's email) receives Supabase recovery mail; rpc request_master_reset() (anon, 2-min throttle, calls /auth/v1/recover server-side so the email is never in page source); rpc set_master_password(text) only callable by that recovery user. Site URL in Auth settings = https://lalpur-pariwar.netlify.app


-- ===== v14: reset password for Family OR Master login via the hidden recovery user: rpc set_account_password(account, new) (only the recovery user may call it); request_master_reset() redirects to the GitHub Pages URL =====

-- ===== v15: bina login sirf naam/spouse/deceased/photo dikhe =====
-- anon ko people ke sirf safe columns ka SELECT; DOB/phone/email/address/notes/death_date sirf logged-in (authenticated) ko.
-- people realtime se hata diya (realtime column-level hiding nahi manta); live refresh ke liye khali data_ping table.
revoke select on public.people from anon;
grant select (id, name, parent_id, spouse_name, photo_url, sort_order, name_hi, name_en, is_deceased, created_at) on public.people to anon;
create table if not exists public.data_ping (id int primary key default 1 check (id = 1), n bigint not null default 0);
insert into public.data_ping (id) values (1) on conflict do nothing;
alter table public.data_ping enable row level security;
create policy "ping read" on public.data_ping for select to anon, authenticated using (true);
grant select on public.data_ping to anon, authenticated;
create or replace function public.bump_ping() returns trigger language plpgsql security definer set search_path = public as $f$ begin update public.data_ping set n = n + 1 where id = 1; return null; end $f$;
create trigger people_ping after insert or update or delete on public.people for each statement execute function public.bump_ping();
alter publication supabase_realtime add table public.data_ping;
alter publication supabase_realtime drop table public.people;

-- ===== v16: gender (M/F) =====
-- people.gender 'M'|'F' (anon ko select, authenticated ko update); _apply_change me insert/update me gender (update me sirf jab payload me 'gender' key ho).
alter table public.people add column if not exists gender text check (gender is null or gender in ('M','F'));
grant select (gender) on public.people to anon;
grant update (gender) on public.people to authenticated;
-- (_apply_change ko regexp_replace se patch kiya gaya: insert column list + values + update set me gender)

-- ===== v12 (08-Dec-2026): single admin contact, editable by master =====
-- app_settings key 'admin' = {name_hi,name_en,phone,wa,updated_at}; only ONE row (single key) => only one admin at a time.
create or replace function public.set_admin(p_name_hi text, p_name_en text, p_phone text, p_wa text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  if not public.is_master() then raise exception 'Only master can change admin'; end if;
  p_phone := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');
  if length(p_phone) = 12 and left(p_phone, 2) = '91' then p_phone := substr(p_phone, 3); end if;
  if p_phone !~ '^[6-9][0-9]{9}$' then raise exception 'Invalid mobile number'; end if;
  p_wa := regexp_replace(coalesce(p_wa, ''), '\D', '', 'g');
  if length(p_wa) = 12 and left(p_wa, 2) = '91' then p_wa := substr(p_wa, 3); end if;
  if p_wa = '' then p_wa := p_phone; end if;
  if p_wa !~ '^[6-9][0-9]{9}$' then raise exception 'Invalid WhatsApp number'; end if;
  if coalesce(trim(p_name_hi), '') = '' and coalesce(trim(p_name_en), '') = '' then raise exception 'Admin name required'; end if;
  v := jsonb_build_object('name_hi', left(trim(coalesce(p_name_hi, '')), 60), 'name_en', left(trim(coalesce(p_name_en, '')), 60), 'phone', p_phone, 'wa', p_wa, 'updated_at', now());
  insert into public.app_settings(key, value) values ('admin', v)
  on conflict (key) do update set value = excluded.value;
  return v;
end $$;
revoke all on function public.set_admin(text, text, text, text) from public, anon;
grant execute on function public.set_admin(text, text, text, text) to authenticated;
insert into public.app_settings(key, value) values ('admin', '{"name_hi":"मिट्ठू","name_en":"Mitthu","phone":"9199584708","wa":"9199584708"}'::jsonb)
on conflict (key) do nothing;

-- ===== v13 (08-Dec-2026): family name editable by master (app_settings 'family' = {name_hi,name_en}) =====
create or replace function public.set_family(p_name_hi text, p_name_en text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  if not public.is_master() then raise exception 'Only master can change family name'; end if;
  if coalesce(trim(p_name_hi), '') = '' and coalesce(trim(p_name_en), '') = '' then raise exception 'Family name required'; end if;
  v := jsonb_build_object('name_hi', left(trim(coalesce(p_name_hi, '')), 60), 'name_en', left(trim(coalesce(p_name_en, '')), 60), 'updated_at', now());
  insert into public.app_settings(key, value) values ('family', v)
  on conflict (key) do update set value = excluded.value;
  return v;
end $$;
revoke all on function public.set_family(text, text) from public, anon;
grant execute on function public.set_family(text, text) to authenticated;
insert into public.app_settings(key, value) values ('family', '{"name_hi":"लालपुर परिवार","name_en":"Lalpur Pariwar"}'::jsonb)
on conflict (key) do nothing;
