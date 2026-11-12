-- Read-only behavioral checks against actual membership relationships.
-- No notifications are inserted and no messages are sent.
begin;
do $$
declare c record; checked integer := 0;
begin
  for c in
    select s.user_id as sender, r.user_id as recipient, s.group_id as related, 'approval'::text as kind
    from public.group_members s join public.group_members r on r.group_id = s.group_id
    where s.role = 'ketua' and s.status = 'approved' and r.status = 'approved'
    union all
    select s.user_id, r.user_id, t.id, k.kind
    from public.tourings t join public.group_members s on s.group_id = t.group_id
    join public.touring_participants r on r.touring_id = t.id
    cross join (values ('approval'::text),('status_touring'::text)) k(kind)
    where s.role = 'ketua' and s.status = 'approved' and r.status = 'confirmed'
    union all
    select p.user_id,p.user_id,p.touring_id,'status_touring'
    from public.touring_participants p where p.status = 'confirmed' and p.is_leader
    union all
    select s.user_id,r.user_id,t.id,'sos'
    from public.tourings t join public.touring_participants s on s.touring_id = t.id
    join public.group_members r on r.group_id = t.group_id
    where s.status = 'confirmed' and r.status = 'approved' and r.role = 'ketua'
    union all
    select s.user_id,r.user_id,s.touring_id,'sos'
    from public.touring_participants s join public.touring_participants r on r.touring_id = s.touring_id
    where s.status = 'confirmed' and r.status = 'confirmed' and r.is_leader
  loop
    perform set_config('request.jwt.claims',jsonb_build_object('sub',c.sender,'role','authenticated')::text,true);
    if not public.firebase_can_notify(c.recipient,c.related,c.kind) then
      raise exception 'Valid notification context rejected';
    end if;
    if public.firebase_can_notify(c.recipient,gen_random_uuid(),c.kind) then
      raise exception 'Unrelated context accepted';
    end if;
    if public.firebase_can_notify(c.recipient,c.related,'unsupported') then
      raise exception 'Unsupported notification type accepted';
    end if;
    checked := checked + 1;
  end loop;
  if checked = 0 then raise exception 'No membership fixtures available'; end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',gen_random_uuid(),'role','authenticated')::text,true);
  if public.firebase_can_notify(gen_random_uuid(),gen_random_uuid(),'approval') then
    raise exception 'Unrelated sender accepted';
  end if;
  perform set_config('request.jwt.claims','{}',true);
  if public.firebase_can_notify(gen_random_uuid(),gen_random_uuid(),'sos') then
    raise exception 'Anonymous sender accepted';
  end if;
  raise notice 'Notification context checks passed for % existing relationships', checked;
end;
$$;
rollback;
