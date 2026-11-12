// Scoped Firebase Auth SMS-region setup. Does not request SMS or modify billing.
const fs = require('node:fs');
const { JWT } = require('C:/Users/muhamad hilmy/AppData/Roaming/npm/node_modules/firebase-tools/node_modules/google-auth-library');
(async () => {
  const account = JSON.parse(fs.readFileSync(process.argv[2], 'utf8').replace(/^\uFEFF/, ''));
  if (account.project_id !== 'liveride-fluter' || account.type !== 'service_account') throw Error('Wrong project');
  const client = new JWT({ email: account.client_email, key: account.private_key,
    scopes: ['https://www.googleapis.com/auth/cloud-platform'] });
  const url = `https://identitytoolkit.googleapis.com/admin/v2/projects/${account.project_id}/config`;
  // Partial response excludes phone test codes, password hashing settings, etc.
  const read = async () => (await client.request({ url, params: { fields: 'smsRegionConfig,signIn/phoneNumber/enabled' } })).data;
  let data = await read();
  const mode = process.argv[3];
  if (['--allow-indonesia', '--allow-us-for-test', '--remove-us-after-test'].includes(mode)) {
    if (!data.signIn?.phoneNumber?.enabled) throw Error('Phone provider disabled');
    const region = mode === '--allow-indonesia' ? 'ID' : 'US';
    const remove = mode === '--remove-us-after-test';
    let policy;
    if (data.smsRegionConfig?.allowByDefault) {
      const current = data.smsRegionConfig.allowByDefault.disallowedRegions ?? [];
      policy = { allowByDefault: { disallowedRegions: remove ? [...new Set([...current, region])] : current.filter((x) => x !== region) } };
    } else {
      const current = data.smsRegionConfig?.allowlistOnly?.allowedRegions ?? [];
      policy = { allowlistOnly: { allowedRegions: remove ? current.filter((x) => x !== region) : [...new Set([...current, region])] } };
    }
    await client.request({ url, method: 'PATCH', params: { updateMask: 'smsRegionConfig', fields: 'smsRegionConfig,signIn/phoneNumber/enabled' },
      data: { smsRegionConfig: policy } });
    data = await read();
  }
  console.log(JSON.stringify({ phone_enabled: !!data.signIn?.phoneNumber?.enabled,
    sms_region_config: data.smsRegionConfig ?? null }, null, 2));
})().catch((error) => {
  console.error(`Firebase SMS-region configuration unavailable: HTTP ${error.response?.status ?? 'unknown'} / ${error.response?.data?.error?.status ?? 'unknown'}`);
  process.exitCode = 1;
});
