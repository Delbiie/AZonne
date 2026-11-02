-- AZonne initial schema; idempotent adoption of the reviewed prototype.
begin;
-- AZonne independent sync backend. Draft source; migration generated after review.
create schema if not exists azonne_private;
revoke all on schema azonne_private from public;
grant usage on schema azonne_private to authenticated;

create table if not exists public.device_sessions (
  session_id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  device_id uuid not null,
  name text not null check (length(name) between 1 and 120),
  platform text not null default 'windows',
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  revoked_at timestamptz
);
create index if not exists device_sessions_user on public.device_sessions(user_id);
alter table public.device_sessions enable row level security;

create table if not exists public.viewer_profiles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null check (length(name) between 1 and 60),
  is_child boolean not null default false,
  avatar text not null default 'sun',
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (id, user_id)
);
create index if not exists viewer_profiles_user on public.viewer_profiles(user_id);
alter table public.viewer_profiles enable row level security;

create table if not exists public.sync_documents (
  user_id uuid not null references auth.users(id) on delete cascade,
  profile_id uuid not null,
  path text not null check (length(path) between 1 and 1500),
  data jsonb not null default '{}'::jsonb check (octet_length(data::text) <= 2097152),
  version bigint not null default 1,
  updated_at timestamptz not null default now(),
  deleted boolean not null default false,
  primary key (profile_id, path),
  foreign key (profile_id, user_id) references public.viewer_profiles(id,user_id) on delete cascade
);
create index if not exists sync_documents_changes on public.sync_documents(user_id,profile_id,updated_at,path);
alter table public.sync_documents enable row level security;

-- SECURITY DEFINER only to inspect auth.sessions and avoid RLS recursion.
-- Caller identity always comes from the signed JWT; no caller-supplied user ID.
create or replace function azonne_private.session_allowed() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.device_sessions d
    join auth.sessions s on s.id = d.session_id and s.user_id = d.user_id
    where d.user_id = (select auth.uid())
      and d.session_id = nullif((select auth.jwt())->>'session_id','')::uuid
      and d.revoked_at is null
  );
$$;
revoke all on function azonne_private.session_allowed() from public,anon;
grant execute on function azonne_private.session_allowed() to authenticated;

drop policy if exists device_read on public.device_sessions;
create policy device_read on public.device_sessions for select to authenticated
using (user_id = (select auth.uid()) and (select azonne_private.session_allowed()));
drop policy if exists profile_access on public.viewer_profiles;
create policy profile_access on public.viewer_profiles for all to authenticated
using (user_id = (select auth.uid()) and (select azonne_private.session_allowed()))
with check (user_id = (select auth.uid()) and (select azonne_private.session_allowed()));
drop policy if exists document_access on public.sync_documents;
create policy document_access on public.sync_documents for all to authenticated
using (user_id = (select auth.uid()) and (select azonne_private.session_allowed()))
with check (user_id = (select auth.uid()) and (select azonne_private.session_allowed()));

revoke all on public.device_sessions,public.viewer_profiles,public.sync_documents from anon,authenticated;
grant select on public.device_sessions to authenticated;
grant select,insert,update on public.viewer_profiles,public.sync_documents to authenticated;

create or replace function azonne_private.register_device(p_device_id uuid, p_name text, p_platform text default 'windows')
returns uuid language plpgsql security definer set search_path = '' as $$
declare sid uuid := nullif(auth.jwt()->>'session_id','')::uuid; uid uuid := auth.uid();
begin
  if uid is null or sid is null or not exists(select 1 from auth.sessions where id=sid and user_id=uid) then
    raise exception 'Session expired' using errcode='42501';
  end if;
  if exists(select 1 from public.device_sessions where session_id=sid and revoked_at is not null) then
    raise exception 'Device access revoked' using errcode='42501';
  end if;
  insert into public.device_sessions(session_id,user_id,device_id,name,platform)
    values(sid,uid,p_device_id,left(p_name,120),left(p_platform,30))
    on conflict(session_id) do update set last_seen_at=now();
  return sid;
end;
$$;

create or replace function azonne_private.revoke_device(p_session_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not azonne_private.session_allowed() then raise exception 'Unauthorized' using errcode='42501'; end if;
  update public.device_sessions set revoked_at=coalesce(revoked_at,now())
    where session_id=p_session_id and user_id=auth.uid();
  -- Remove the auth session as well: a refresh token cannot re-register it.
  delete from auth.sessions where id=p_session_id and user_id=auth.uid();
end;
$$;

create or replace function azonne_private.resolve_server_time(value jsonb, stamp timestamptz) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare result jsonb; pair record;
begin
  if value = '{"__azonne_server_time__":true}'::jsonb then
    return jsonb_build_object('timestampValue',to_char(stamp at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'));
  elsif jsonb_typeof(value)='object' then
    result := '{}'::jsonb;
    for pair in select * from jsonb_each(value) loop
      result := result || jsonb_build_object(pair.key,azonne_private.resolve_server_time(pair.value,stamp));
    end loop;
    return result;
  elsif jsonb_typeof(value)='array' then
    return coalesce((select jsonb_agg(azonne_private.resolve_server_time(v,stamp)) from jsonb_array_elements(value) v),'[]'::jsonb);
  end if;
  return value;
end;
$$;
revoke all on function azonne_private.resolve_server_time(jsonb,timestamptz) from public,anon;
grant execute on function azonne_private.resolve_server_time(jsonb,timestamptz) to authenticated;

-- Optimistic, atomic compare-and-swap across a batch. Retains tombstones.
create or replace function public.sync_write(p_profile uuid, p_writes jsonb) returns jsonb
language plpgsql security invoker set search_path = '' as $$
declare w jsonb; current_version bigint; stamp timestamptz := clock_timestamp(); result jsonb := '[]'::jsonb;
begin
  if not azonne_private.session_allowed() then raise exception 'Unauthorized' using errcode='42501'; end if;
  if not exists(select 1 from public.viewer_profiles where id=p_profile and user_id=auth.uid() and deleted_at is null) then
    raise exception 'Unknown profile' using errcode='42501';
  end if;
  if jsonb_typeof(p_writes)<>'array' or jsonb_array_length(p_writes)>500 then
    raise exception 'Invalid batch' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_profile::text,0));
  for w in select * from jsonb_array_elements(p_writes) loop
    select version into current_version from public.sync_documents where profile_id=p_profile and path=w->>'path';
    if coalesce(current_version,0) <> (w->>'expected_version')::bigint then
      raise exception 'Version conflict' using errcode='40001';
    end if;
    insert into public.sync_documents(user_id,profile_id,path,data,version,updated_at,deleted)
      values(auth.uid(),p_profile,w->>'path',azonne_private.resolve_server_time(coalesce(w->'data','{}'::jsonb),stamp),coalesce(current_version,0)+1,stamp,coalesce((w->>'deleted')::boolean,false))
      on conflict(profile_id,path) do update set data=excluded.data,version=excluded.version,updated_at=excluded.updated_at,deleted=excluded.deleted;
    result := result || jsonb_build_array(jsonb_build_object('path',w->>'path','version',coalesce(current_version,0)+1,'updated_at',stamp));
  end loop;
  return result;
end;
$$;


create or replace function public.register_device(p_device_id uuid, p_name text, p_platform text default 'windows')
returns uuid language sql security invoker set search_path='' as $$
  select azonne_private.register_device(p_device_id,p_name,p_platform);
$$;
create or replace function public.revoke_device(p_session_id uuid)
returns void language sql security invoker set search_path='' as $$
  select azonne_private.revoke_device(p_session_id);
$$;
revoke all on function azonne_private.register_device(uuid,text,text),azonne_private.revoke_device(uuid) from public,anon;
grant execute on function azonne_private.register_device(uuid,text,text),azonne_private.revoke_device(uuid) to authenticated;

revoke all on function public.register_device(uuid,text,text),public.revoke_device(uuid),public.sync_write(uuid,jsonb) from public,anon;
grant execute on function public.register_device(uuid,text,text),public.revoke_device(uuid),public.sync_write(uuid,jsonb) to authenticated;
-- Account-wide add-on configuration; viewing history stays profile-specific.
create table if not exists public.account_documents (
  user_id uuid not null references auth.users(id) on delete cascade,
  path text not null check(length(path) between 1 and 1500),
  data jsonb not null default '{}'::jsonb check(octet_length(data::text)<=2097152),
  version bigint not null default 1,
  updated_at timestamptz not null default now(),
  deleted boolean not null default false,
  primary key(user_id,path)
);
alter table public.account_documents enable row level security;
drop policy if exists account_document_owner on public.account_documents;
create policy account_document_owner on public.account_documents for all to authenticated
using(user_id=(select auth.uid()) and (select azonne_private.session_allowed()))
with check(user_id=(select auth.uid()) and (select azonne_private.session_allowed()));
revoke all on public.account_documents from public,anon,authenticated;
grant select,insert,update on public.account_documents to authenticated;

create or replace function public.account_sync_write(p_path text,p_data jsonb,p_expected bigint,p_deleted boolean default false)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare current_version bigint; stamp timestamptz:=clock_timestamp();
begin
  if not azonne_private.session_allowed() then raise exception 'Unauthorized' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text || ':' || p_path,0));
  select version into current_version from public.account_documents where user_id=auth.uid() and path=p_path;
  if coalesce(current_version,0)<>p_expected then raise exception 'Version conflict' using errcode='40001'; end if;
  insert into public.account_documents(user_id,path,data,version,updated_at,deleted)
    values(auth.uid(),p_path,p_data,coalesce(current_version,0)+1,stamp,p_deleted)
    on conflict(user_id,path) do update set data=excluded.data,version=excluded.version,updated_at=excluded.updated_at,deleted=excluded.deleted;
  return jsonb_build_object('version',coalesce(current_version,0)+1,'updated_at',stamp);
end;
$$;
revoke all on function public.account_sync_write(text,jsonb,bigint,boolean) from public,anon;
grant execute on function public.account_sync_write(text,jsonb,bigint,boolean) to authenticated;

create index if not exists sync_documents_profile_owner on public.sync_documents(profile_id,user_id);
revoke all on public.device_sessions,public.viewer_profiles,public.sync_documents from public;

commit;
