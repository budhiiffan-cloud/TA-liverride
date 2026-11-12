// Registers only Google's documented fictional example number. No SMS request,
// real phone test credential, billing change, or production password is created.
const fs = require('node:fs');
const { JWT } = require('C:/Users/muhamad hilmy/AppData/Roaming/npm/node_modules/firebase-tools/node_modules/google-auth-library');
const phone = '+16505553434';
const code = '864209';
(async () => {
  const account = JSON.parse(fs.readFileSync(process.argv[2], 'utf8').replace(/^\uFEFF/, ''));
  if (account.type !== 'service_account' || account.project_id !== 'liveride-fluter') throw Error('Wrong project');
  const client = new JWT({ email: account.client_email, key: account.private_key,
    scopes: ['https://www.googleapis.com/auth/cloud-platform'] });
  const url = `https://identitytoolkit.googleapis.com/admin/v2/projects/${account.project_id}/config`;
  const fields = 'signIn/phoneNumber/enabled,signIn/phoneNumber/testPhoneNumbers';
  const before = (await client.request({ url, params: { fields } })).data;
  if (!before.signIn?.phoneNumber?.enabled) throw Error('Phone provider disabled');
  const numbers = { ...(before.signIn.phoneNumber.testPhoneNumbers ?? {}), [phone]: code };
  if (Object.keys(numbers).length > 10) throw Error('Test phone limit reached');
  await client.request({ url, method: 'PATCH',
    params: { updateMask: 'signIn.phoneNumber.testPhoneNumbers', fields },
    data: { signIn: { phoneNumber: { testPhoneNumbers: numbers } } } });
  const after = (await client.request({ url, params: { fields } })).data;
  if (after.signIn?.phoneNumber?.testPhoneNumbers?.[phone] !== code) throw Error('Verification failed');
  console.log(JSON.stringify({ configured: true, test_phone: phone, test_code: code, sms_sent: false }, null, 2));
})().catch((error) => {
  console.error(`Test phone setup failed: HTTP ${error.response?.status ?? 'unknown'} / ${error.response?.data?.error?.status ?? 'unknown'}`);
  process.exitCode = 1;
});
