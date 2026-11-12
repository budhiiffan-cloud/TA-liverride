// Uses the existing Firebase CLI's Google auth SDK. Never prints credentials.
const fs = require('node:fs');
const path = require('node:path');
const sdk = process.argv[3];
const { JWT } = require(path.join(sdk, 'node_modules/google-auth-library'));
(async () => {
  const account = JSON.parse(fs.readFileSync(process.argv[2], 'utf8').replace(/^\uFEFF/, ''));
  if (account.project_id !== 'liveride-fluter' || account.type !== 'service_account') throw new Error('Wrong project');
  const client = new JWT({ email: account.client_email, key: account.private_key,
    scopes: ['https://www.googleapis.com/auth/firebase.messaging'] });
  await client.authorize();
  console.log('Google service account authorization: OK');
  try {
    await client.request({ url: `https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`,
      method: 'POST', data: { validate_only: true, message: {
        token: 'validation-only-invalid-registration-token',
        notification: { title: 'Configuration validation', body: 'No message is delivered.' },
      } } });
    console.log('FCM validation-only API: OK');
  } catch (error) {
    const code = error.response?.status;
    const status = error.response?.data?.error?.status;
    if (code === 400 && status === 'INVALID_ARGUMENT') {
      console.log('FCM API reachable; dummy device token rejected as expected. No message sent.');
    } else {
      console.error(`FCM validation failed: HTTP ${code ?? 'unknown'} / ${status ?? 'unknown'}`);
      process.exitCode = 1;
    }
  }
})().catch(() => { console.error('Credential authorization failed; secret values omitted.'); process.exitCode = 1; });
