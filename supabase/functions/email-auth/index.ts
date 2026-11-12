import { createClient } from "npm:@supabase/supabase-js@2.118.0";
import { importPKCS8, SignJWT } from "npm:jose@6.2.14";
import { emailAuthHandler } from "./handler.ts";

let cachedToken: { value: string; expires: number } | undefined;
async function googleToken() {
  if (cachedToken && cachedToken.expires > Date.now()) return cachedToken.value;
  const account = JSON.parse(Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON")!);
  if (account.project_id !== Deno.env.get("FIREBASE_PROJECT_ID")) throw new Error("Configuration mismatch");
  const key = await importPKCS8(account.private_key, "RS256");
  const assertion = await new SignJWT({ scope: "https://www.googleapis.com/auth/identitytoolkit" })
    .setProtectedHeader({ alg: "RS256" }).setIssuer(account.client_email)
    .setAudience("https://oauth2.googleapis.com/token").setIssuedAt().setExpirationTime("1h").sign(key);
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }),
    signal: AbortSignal.timeout(15000),
  });
  if (!response.ok) throw new Error("Authorization unavailable");
  const data = await response.json();
  if (!data.access_token) throw new Error("Authorization unavailable");
  cachedToken = { value: data.access_token, expires: Date.now() + 50 * 60 * 1000 };
  return cachedToken.value;
}

async function firebasePost(path: string, body: object) {
  const response = await fetch(`https://identitytoolkit.googleapis.com/v1/${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${await googleToken()}` },
    body: JSON.stringify(body), signal: AbortSignal.timeout(15000),
  });
  if (!response.ok) throw new Error("Identity service unavailable");
  return response.json();
}

function legacyClient() {
  // Public-key Auth client, never service-role sign-in or admin-generated links.
  return createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { fetch: (url, options) => fetch(url, { ...options, signal: AbortSignal.timeout(15000) }) },
  });
}

// Additional per-instance abuse guard. Firebase/Supabase retain their own
// Auth limits. This is not a distributed rate limiter across Edge isolates.
const attempts = new Map<string, { count: number; expires: number }>();
async function budget(key: string, max: number) {
  const hash = [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(key)))].map(n => n.toString(16).padStart(2, "0")).join("");
  const now = Date.now();
  for (const [key, item] of attempts) if (item.expires <= now) attempts.delete(key);
  if (attempts.size > 10000) return false;
  const item = attempts.get(hash) ?? { count: 0, expires: now + 60000 };
  attempts.set(hash, item);
  return ++item.count <= max;
}

Deno.serve(emailAuthHandler({
  async allow(request, email) {
    const ip = request.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ?? "unknown";
    return await budget(`ip:${ip}`, 30) && await budget(`email:${email}`, 5);
  },
  async firebaseExists(email) {
    const data = await firebasePost(`projects/${Deno.env.get("FIREBASE_PROJECT_ID")}/accounts:lookup`, { email: [email] });
    return Array.isArray(data.users) && data.users.length > 0;
  },
  async legacySignIn(email, password) {
    const { data, error } = await legacyClient().auth.signInWithPassword({ email, password });
    if (error) {
      if (error.status && error.status >= 500) throw new Error("Auth unavailable");
      return null;
    }
    return data.session;
  },
  async firebaseReset(email, userIp) {
    await firebasePost("accounts:sendOobCode", {
      requestType: "PASSWORD_RESET", email,
      targetProjectId: Deno.env.get("FIREBASE_PROJECT_ID"), returnOobLink: false,
      ...(userIp ? { userIp } : {}),
    });
  },
  async legacyReset(email) {
    const { error } = await legacyClient().auth.resetPasswordForEmail(email, { redirectTo: "liverride://auth-callback" });
    if (error) throw new Error("Recovery unavailable");
  },
}));
