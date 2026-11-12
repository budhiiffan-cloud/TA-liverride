-- Run inside a transaction and always ROLLBACK. Only generated fixtures change.
do $$
declare
  actor uuid;
  fixture_group uuid := gen_random_uuid();
  fixture_touring uuid := gen_random_uuid();
  blocked boolean;
begin
  select id into actor from public.profiles limit 1;
  if actor is null then raise exception 'A profile is needed for this rollback-only test'; end if;
  if has_function_privilege('anon', 'public.delete_touring_group(uuid)', 'EXECUTE') then
    raise exception 'Anonymous execute must be revoked';
  end if;
  if not has_function_privilege('authenticated', 'public.delete_touring_group(uuid)', 'EXECUTE') then
    raise exception 'Authenticated RPC execute is needed';
  end if;

  insert into public.groups(id,nama_grup,kode_undangan,dibuat_oleh)
    values(fixture_group,'Rollback-only deletion fixture',upper(substr(md5(fixture_group::text),1,6)),actor);
  insert into public.group_members(group_id,user_id,role,status)
    values(fixture_group,actor,'ketua','approved')
    on conflict(group_id,user_id) do update set role='ketua',status='approved';
  insert into public.tourings(id,group_id,nama_perjalanan,titik_awal,titik_tujuan,tanggal,kuota_peserta,status,created_by)
    values(fixture_touring,fixture_group,'Rollback-only touring','Awal','Tujuan',current_date,10,'RUNNING',actor);

  perform set_config('request.jwt.claim.sub','',true);
  blocked := false;
  begin perform public.delete_touring_group(fixture_group);
    exception when insufficient_privilege then blocked := true;
  end;
  if not blocked then raise exception 'Signed-out deletion was allowed'; end if;

  perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
  blocked := false;
  begin perform public.delete_touring_group(fixture_group);
    exception when insufficient_privilege then blocked := true;
  end;
  if not blocked then raise exception 'Nonmember deletion was allowed'; end if;

  perform set_config('request.jwt.claim.sub',actor::text,true);
  update public.group_members set role='panitia' where group_id=fixture_group and user_id=actor;
  blocked := false;
  begin perform public.delete_touring_group(fixture_group);
    exception when insufficient_privilege then blocked := true;
  end;
  if not blocked then raise exception 'Panitia deletion was allowed'; end if;

  update public.group_members set role='ketua',status='pending' where group_id=fixture_group and user_id=actor;
  blocked := false;
  begin perform public.delete_touring_group(fixture_group);
    exception when insufficient_privilege then blocked := true;
  end;
  if not blocked then raise exception 'Unapproved chair deletion was allowed'; end if;
  update public.group_members set status='approved' where group_id=fixture_group and user_id=actor;
  blocked := false;
  begin perform public.delete_touring_group(fixture_group);
    exception when raise_exception then
      if sqlerrm <> 'ACTIVE_TOURING' then raise; end if;
      blocked := true;
  end;
  if not blocked then raise exception 'Running touring deletion was allowed'; end if;
  if not exists(select 1 from public.groups where id=fixture_group) then raise exception 'Blocked group disappeared'; end if;

  update public.tourings set status='OPEN' where id=fixture_touring;
  if not public.delete_touring_group(fixture_group) then raise exception 'Chair deletion failed'; end if;
  if exists(select 1 from public.groups where id=fixture_group)
    or exists(select 1 from public.group_members where group_id=fixture_group)
    or exists(select 1 from public.tourings where id=fixture_touring) then
    raise exception 'Cascade did not remove generated fixture';
  end if;
end;
$$;
