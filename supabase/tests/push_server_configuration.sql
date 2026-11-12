-- Authenticated server-only check. Creates no notification and sends no push.
select net.http_post(
  url := 'https://rrgcvikwuqsxrzengdou.supabase.co/functions/v1/send-push-notification',
  headers := (select jsonb_build_object('Content-Type','application/json','x-push-secret',decrypted_secret)
    from vault.decrypted_secrets where name = 'liverride_firebase_push_webhook' limit 1),
  body := '{"type":"CHECK_CONFIGURATION"}'::jsonb,
  timeout_milliseconds := 10000
) as request_id;
