import { createRemoteJWKSet, jwtVerify, type JWTVerifyGetKey } from "npm:jose@6.2.14";

const googleKeys = createRemoteJWKSet(new URL(
  "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com",
));

export async function verifyIdentity(token: unknown, project: string, key: CryptoKey | JWTVerifyGetKey = googleKeys) {
  if (!project || typeof token !== "string" || token.length > 16384) throw new Error("Invalid token");
  const { payload } = await jwtVerify(token, key, {
    issuer: `https://securetoken.google.com/${project}`, audience: project,
    algorithms: ["RS256"], requiredClaims: ["sub", "iat", "exp", "auth_time"],
    maxTokenAge: "1h",
  });
  const uid = payload.sub!;
  if (!uid || uid.length > 128) throw new Error("Invalid identity");
  const email = typeof payload.email === "string" ? payload.email : null;
  const phone = typeof payload.phone_number === "string" ? payload.phone_number : null;
  if (email && payload.email_verified !== true) throw new Error("Verify email first");
  if (!email && !phone) throw new Error("Verified email or phone required");
  return { uid, email, phone, name: typeof payload.name === "string" ? payload.name : "Anggota" };
}
