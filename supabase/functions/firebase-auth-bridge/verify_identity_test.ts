import { generateKeyPair, SignJWT } from "npm:jose@6.2.14";
import { verifyIdentity } from "./verify_identity.ts";

const pair = await generateKeyPair("RS256");
const project = "test-project";
async function token(extra: Record<string, unknown> = {}, audience = project, issuer = `https://securetoken.google.com/${project}`, expiration = "1h") {
  return new SignJWT({ email: "rider@example.com", email_verified: true, auth_time: Math.floor(Date.now() / 1000), ...extra })
    .setProtectedHeader({ alg: "RS256" }).setIssuer(issuer).setAudience(audience)
    .setSubject("firebase-rider").setIssuedAt().setExpirationTime(expiration).sign(pair.privateKey);
}
async function mustReject(value: string) {
  try { await verifyIdentity(value, project, pair.publicKey); } catch { return; }
  throw new Error("Untrusted identity was accepted");
}
Deno.test("verified email may be mapped to an existing Supabase account", async () => {
  const result = await verifyIdentity(await token(), project, pair.publicKey);
  if (result.email !== "rider@example.com" || result.uid !== "firebase-rider") throw new Error("Wrong identity");
});
Deno.test("unverified email cannot claim an existing account", async () => {
  await mustReject(await token({ email_verified: false }));
});
Deno.test("a different Firebase project cannot access this database", async () => {
  await mustReject(await token({}, "attacker-project"));
  await mustReject(await token({}, project, "https://attacker.example"));
});
Deno.test("expired or unsigned tokens cannot create sessions", async () => {
  await mustReject(await token({}, project, `https://securetoken.google.com/${project}`, "-1h"));
  await mustReject("eyJhbGciOiJub25lIn0.e30.");
});
Deno.test("phone identity is supported but anonymous identity is rejected", async () => {
  const result = await verifyIdentity(await token({ email: null, email_verified: false, phone_number: "+628123456789" }), project, pair.publicKey);
  if (result.phone !== "+628123456789" || result.email !== null) throw new Error("Wrong phone identity");
  await mustReject(await token({ email: null, phone_number: null }));
});
