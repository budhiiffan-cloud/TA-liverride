begin;

-- The application never receives direct DELETE permission on groups.
-- Group/FK locks also serialize new tourings; row locks serialize status changes.
create or replace function public.delete_touring_group(p_group_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'AUTH_REQUIRED';
  end if;

  perform 1 from public.groups where id = p_group_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'GROUP_NOT_FOUND';
  end if;

  perform 1 from public.group_members
    where group_id = p_group_id and user_id = auth.uid()
      and role = 'ketua' and status = 'approved'
    for update;
  if not found then
    raise exception using errcode = '42501', message = 'CHAIR_REQUIRED';
  end if;

  perform 1 from public.tourings where group_id = p_group_id for update;
  if exists (select 1 from public.tourings
      where group_id = p_group_id and status = 'RUNNING') then
    raise exception using errcode = 'P0001', message = 'ACTIVE_TOURING';
  end if;

  -- Existing foreign keys cascade members, tourings and their database records.
  delete from public.groups where id = p_group_id;
  return true;
end;
$$;

revoke all on function public.delete_touring_group(uuid) from public, anon;
grant execute on function public.delete_touring_group(uuid) to authenticated;

commit;
