import { createClient } from "npm:@supabase/supabase-js@2.118.0";
import { importPKCS8, SignJWT } from "npm:jose@6.2.14";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

async function fcmAuthorization() {
  const account = JSON.parse(Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON")!);
  if (account.project_id !== Deno.env.get("FIREBASE_PROJECT_ID")) throw new Error("Wrong Firebase project");
  const key = await importPKCS8(account.private_key, "RS256");
  const assertion = await new SignJWT({ scope: "https://www.googleapis.com/auth/firebase.messaging" })
    .setProtectedHeader({ alg: "RS256" }).setIssuer(account.client_email)
    .setAudience("https://oauth2.googleapis.com/token").setIssuedAt().setExpirationTime("1h").sign(key);
  const oauth = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }),
  });
  if (!oauth.ok) throw new Error("FCM authorization failed");
  const { access_token } = await oauth.json();
  return { projectId: account.project_id as string, accessToken: access_token as string };
}
// Configure a database INSERT webhook for public.notifications. Never expose
// this secret or the service account private key in the Flutter application.
Deno.serve(async (request) => {
  const secret = Deno.env.get("PUSH_WEBHOOK_SECRET");
  if (request.method !== "POST") return new Response("Method not allowed", { status: 405 });
  if (!secret || request.headers.get("x-push-secret") !== secret) return new Response("Unauthorized", { status: 401 });
  try {
    const payload = await request.json();
    // Authenticated server health check: no notification is created or sent.
    if (payload.type === "CHECK_CONFIGURATION") {
      const { projectId } = await fcmAuthorization();
      return Response.json({ configured: true, project_id: projectId });
    }
    if (payload.type !== "INSERT" || payload.schema !== "public" || payload.table !== "notifications" || !payload.record?.id) {
      return new Response("Invalid event", { status: 400 });
    }
    // Trust the current database record, never the webhook's supplied recipient.
    const { data: item, error } = await admin.from("notifications").select("id,user_id,judul,isi")
      .eq("id", payload.record.id).single();
    if (error) throw error;
    const { data: tokens, error: tokenError } = await admin.from("push_tokens").select("token").eq("user_id", item.user_id);
    if (tokenError) throw tokenError;
    if (!tokens?.length) return Response.json({ sent: 0 });
    const { projectId, accessToken } = await fcmAuthorization();
    let sent = 0;
    for (const { token } of tokens) {
      const response = await fetch(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, {
        method: "POST", headers: { "Content-Type": "application/json", Authorization: `Bearer ${accessToken}` },
        body: JSON.stringify({ message: {
          token, notification: { title: item.judul, body: item.isi },
          data: { notification_id: String(item.id), user_id: String(item.user_id) },
          android: { notification: { channel_id: "liverride_updates", icon: "ic_notification" } },
        } }),
      });
      if (response.ok) sent++;
      else {
        const result = await response.json();
        if (result.error?.details?.some((d: { errorCode?: string }) => d.errorCode === "UNREGISTERED")) {
          await admin.from("push_tokens").delete().eq("token", token);
        } else throw new Error("FCM delivery failed");
      }
    }
    return Response.json({ sent });
  } catch {
    return new Response("Push delivery failed", { status: 500 });
  }
});
