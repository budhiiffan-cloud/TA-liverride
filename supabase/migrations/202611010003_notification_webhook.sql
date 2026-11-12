begin;
create extension if not exists pg_net with schema extensions;

-- The shared secret is installed separately in Vault and Edge Function secrets.
-- No private key or shared secret is embedded in this migration.
create or replace function public.dispatch_firebase_notification()
returns trigger language plpgsql security definer set search_path = '' as $$
declare webhook_secret text;
begin
  select decrypted_secret into webhook_secret from vault.decrypted_secrets
    where name = 'liverride_firebase_push_webhook' limit 1;
  if webhook_secret is null then
    raise warning 'Firebase notification webhook is not configured';
    return new;
  end if;
  perform net.http_post(
    url := 'https://rrgcvikwuqsxrzengdou.supabase.co/functions/v1/send-push-notification',
    headers := jsonb_build_object('Content-Type','application/json','x-push-secret',webhook_secret),
    body := jsonb_build_object('type','INSERT','schema','public','table','notifications',
      'record',jsonb_build_object('id',new.id)),
    timeout_milliseconds := 10000
  );
  return new;
exception when others then
  -- Keep the in-app notification even if the HTTP queue is unavailable.
  raise warning 'Firebase notification could not be queued';
  return new;
end;
$$;
revoke all on function public.dispatch_firebase_notification() from public, anon, authenticated;
create trigger liverride_firebase_push_insert
  after insert on public.notifications
  for each row execute function public.dispatch_firebase_notification();
commit;
