import { createClient } from "npm:@supabase/supabase-js@2.118.0";
import { verifyIdentity } from "./verify_identity.ts";

const project = Deno.env.get("FIREBASE_PROJECT_ID")!;
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const headers = { "Content-Type": "application/json", "Cache-Control": "no-store" };
const reply = (body: object, status = 200) => new Response(JSON.stringify(body), { status, headers });

Deno.serve(async (request) => {
  if (request.method !== "POST") return reply({ error: "Method not allowed" }, 405);
  try {
    if (!project) return reply({ error: "Firebase project not configured" }, 503);
    const { idToken } = await request.json();
    const { uid, email, phone, name } = await verifyIdentity(idToken, project);

    const { data: mapping, error: mappingError } = await admin.from("firebase_identities")
      .select("user_id").eq("firebase_uid", uid).maybeSingle();
    if (mappingError) throw mappingError;
    let userId = mapping?.user_id;
    if (!userId) {
      const lookup = async () => {
        const { data, error } = await admin.rpc("firebase_lookup_user", { p_email: email, p_phone: phone });
        if (error) throw error;
        return data;
      };
      let existing = await lookup();
      if (!existing) {
        const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(`${project}:${uid}`)));
        const alias = [...digest].map((n) => n.toString(16).padStart(2, "0")).join("");
        const { data, error } = await admin.auth.admin.createUser({
          email: email ?? `${alias}@firebase.invalid`, email_confirm: true,
          ...(phone ? { phone, phone_confirm: true } : {}),
          user_metadata: { nama: name },
        });
        // A simultaneous request may have created the same email first.
        if (error) existing = await lookup();
        else existing = data.user;
        if (!existing) throw new Error("Account provisioning failed");
      }
      const { error } = await admin.from("firebase_identities").upsert(
        { firebase_uid: uid, user_id: existing.id }, { onConflict: "firebase_uid", ignoreDuplicates: true },
      );
      if (error) throw error;
      const { data: saved, error: savedError } = await admin.from("firebase_identities")
        .select("user_id").eq("firebase_uid", uid).single();
      if (savedError) throw savedError;
      userId = saved.user_id;
    }
    const { data: userData, error: userError } = await admin.auth.admin.getUserById(userId);
    if (userError || !userData.user.email) throw new Error("Account cannot establish session");
    const { data: link, error } = await admin.auth.admin.generateLink({
      type: "magiclink", email: userData.user.email,
    });
    if (error || !link.properties.hashed_token) throw new Error("Session provisioning failed");
    // One-time hash is returned only to the holder of a verified Firebase JWT.
    return reply({ token_hash: link.properties.hashed_token });
  } catch {
    return reply({ error: "Identity verification or provisioning failed" }, 401);
  }
});
