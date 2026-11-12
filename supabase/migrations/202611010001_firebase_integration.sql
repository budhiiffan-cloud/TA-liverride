-- Apply once in the existing Supabase project. Existing user IDs stay unchanged.
begin;
create table if not exists public.firebase_identities (
  firebase_uid text primary key,
  user_id uuid not null unique references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.firebase_identities enable row level security;
revoke all on public.firebase_identities from anon, authenticated;
grant all on public.firebase_identities to service_role;

create or replace function public.firebase_lookup_user(p_email text, p_phone text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', id, 'email', email) from auth.users
  where (p_email is not null and lower(email) = lower(p_email))
     or (p_email is null and p_phone is not null and phone = ltrim(p_phone, '+'))
  limit 1;
$$;
revoke all on function public.firebase_lookup_user(text, text) from public, anon, authenticated;
grant execute on function public.firebase_lookup_user(text, text) to service_role;

create table if not exists public.push_tokens (
  token text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  updated_at timestamptz not null default now()
);
create index if not exists push_tokens_user_id_idx on public.push_tokens(user_id);
alter table public.push_tokens enable row level security;
revoke all on public.push_tokens from anon, authenticated;
grant select, delete on public.push_tokens to authenticated;
grant all on public.push_tokens to service_role;
create policy push_tokens_select_own on public.push_tokens for select to authenticated
  using (user_id = (select auth.uid()));
create policy push_tokens_delete_own on public.push_tokens for delete to authenticated
  using (user_id = (select auth.uid()));

-- A token belongs to this installation's current authenticated account.
create or replace function public.register_push_token(p_token text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if length(p_token) < 20 or length(p_token) > 4096 then raise exception 'Invalid token'; end if;
  insert into public.push_tokens(token, user_id, updated_at)
  values(p_token, auth.uid(), now())
  on conflict(token) do update set user_id = excluded.user_id, updated_at = now();
end;
$$;
revoke all on function public.register_push_token(text) from public, anon;
grant execute on function public.register_push_token(text) to authenticated;
commit;
