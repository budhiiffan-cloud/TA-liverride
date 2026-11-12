import { emailAuthHandler, type EmailAuthDependencies } from "./handler.ts";

function setup(firebase: boolean, extra: Partial<EmailAuthDependencies> = {}) {
  const calls: string[] = [];
  const handler = emailAuthHandler({
    firebaseExists: async () => firebase,
    legacySignIn: async () => { calls.push("sign-in"); return { refresh_token: "test-only" }; },
    firebaseReset: async () => { calls.push("firebase-reset"); },
    legacyReset: async () => { calls.push("legacy-reset"); },
    allow: async () => true,
    ...extra,
  });
  const request = (action: string, email = "rider@example.com", password = "test-only") => handler(new Request("http://localhost", {
    method: "POST", body: JSON.stringify({ action, email, password }),
  }));
  return { calls, request };
}
const check = (condition: boolean) => { if (!condition) throw new Error("Unexpected auth route"); };

Deno.test("existing Firebase email never accepts old Supabase credentials", async () => {
  const { calls, request } = setup(true);
  check((await request("legacy-sign-in")).status === 401);
  check(calls.length === 0);
});
Deno.test("legacy-only email verifies its password and returns its existing session", async () => {
  const { calls, request } = setup(false);
  const response = await request("legacy-sign-in");
  check(response.status === 200 && (await response.json()).refresh_token === "test-only");
  check(calls.join() === "sign-in");
});
Deno.test("unknown and wrong-password responses never reveal provider or account presence", async () => {
  const firebase = setup(true);
  const legacy = setup(false, { legacySignIn: async () => null });
  check(await (await firebase.request("legacy-sign-in")).text() === await (await legacy.request("legacy-sign-in")).text());
});
Deno.test("recovery routes once with identical public responses", async () => {
  const firebase = setup(true);
  const legacy = setup(false);
  check(await (await firebase.request("reset")).text() === await (await legacy.request("reset")).text());
  check(firebase.calls.join() === "firebase-reset");
  check(legacy.calls.join() === "legacy-reset");
});
Deno.test("provider lookup failure fails closed without password fallback or reset", async () => {
  const { calls, request } = setup(false, { firebaseExists: async () => { throw new Error("offline"); } });
  check((await request("legacy-sign-in")).status === 503);
  check((await request("reset")).status === 503);
  check(calls.length === 0);
});
Deno.test("malformed and throttled requests never query providers", async () => {
  let lookups = 0;
  const { request } = setup(false, { firebaseExists: async () => { lookups++; return false; }, allow: async () => false });
  check((await request("reset", "invalid")).status === 400);
  check((await request("unknown")).status === 400);
  check((await request("reset")).status === 429);
  check(lookups === 0);
});
