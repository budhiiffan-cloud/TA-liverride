begin;
-- Restrict the previously broad authenticated INSERT policy without removing it.
create or replace function public.firebase_can_notify(p_recipient uuid, p_related uuid, p_type text)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and (
    -- The Leader's geofencing alerts are addressed to that same Leader.
    (p_type = 'status_touring' and p_recipient = auth.uid() and exists (
      select 1 from public.touring_participants p where p.touring_id = p_related
      and p.user_id = auth.uid() and p.status = 'confirmed' and p.is_leader
    ))
    or (p_type = 'approval' and exists (
      select 1 from public.group_members s join public.group_members r on r.group_id = s.group_id
      where s.group_id = p_related and s.user_id = auth.uid()
      and s.role = 'ketua' and s.status = 'approved'
      and r.user_id = p_recipient and r.status = 'approved'
    ))
    or (p_type in ('approval', 'status_touring') and exists (
      select 1 from public.tourings t
      join public.group_members s on s.group_id = t.group_id
      join public.touring_participants r on r.touring_id = t.id
      where t.id = p_related and s.user_id = auth.uid()
      and s.role = 'ketua' and s.status = 'approved'
      and r.user_id = p_recipient and r.status = 'confirmed'
    ))
    or (p_type = 'sos' and exists (
      select 1 from public.tourings t
      join public.touring_participants s on s.touring_id = t.id
      where t.id = p_related and s.user_id = auth.uid() and s.status = 'confirmed'
      and (
        exists (select 1 from public.group_members r where r.group_id = t.group_id
          and r.user_id = p_recipient and r.role = 'ketua' and r.status = 'approved')
        or exists (select 1 from public.touring_participants r where r.touring_id = t.id
          and r.user_id = p_recipient and r.status = 'confirmed' and r.is_leader)
      )
    ))
  );
$$;
revoke all on function public.firebase_can_notify(uuid, uuid, text) from public, anon;
grant execute on function public.firebase_can_notify(uuid, uuid, text) to authenticated;
create policy firebase_notification_insert_context on public.notifications
  as restrictive for insert to authenticated
  with check (public.firebase_can_notify(user_id, related_id, tipe));
commit;
