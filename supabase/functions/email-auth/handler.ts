export type EmailAuthDependencies = {
  firebaseExists(email: string): Promise<boolean>;
  legacySignIn(email: string, password: string): Promise<{ refresh_token: string } | null>;
  firebaseReset(email: string, userIp?: string): Promise<void>;
  legacyReset(email: string): Promise<void>;
  allow(request: Request, email: string): Promise<boolean>;
};

const headers = { "Content-Type": "application/json", "Cache-Control": "no-store" };
const reply = (data: object, status = 200) => new Response(JSON.stringify(data), { status, headers });

// No account/provider lookup result is exposed to unauthenticated clients.
export function emailAuthHandler(deps: EmailAuthDependencies) {
  return async (request: Request): Promise<Response> => {
    if (request.method !== "POST") return reply({ error: "METHOD_NOT_ALLOWED" }, 405);
    if (Number(request.headers.get("content-length") ?? 0) > 8192) return reply({ error: "INVALID_REQUEST" }, 400);
    try {
      const body = await request.json();
      const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
      if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ||
        !["legacy-sign-in", "reset"].includes(body.action)) return reply({ error: "INVALID_REQUEST" }, 400);
      if (!await deps.allow(request, email)) return reply({ error: "TOO_MANY_REQUESTS" }, 429);
      if (body.action === "legacy-sign-in" &&
        (typeof body.password !== "string" || body.password.length === 0 || body.password.length > 4096)) {
        return reply({ error: "INVALID_CREDENTIALS" }, 401);
      }
      const firebase = await deps.firebaseExists(email);
      if (body.action === "reset") {
        const userIp = request.headers.get("x-forwarded-for")?.split(",")[0]?.trim();
        if (firebase) await deps.firebaseReset(email, userIp);
        else await deps.legacyReset(email);
        return reply({ accepted: true });
      }
      // Never accept an older Supabase password for a Firebase-owned email,
      // even if the Firebase password was reset, the user is disabled/unverified,
      // or the bridge is unavailable.
      if (firebase) return reply({ error: "INVALID_CREDENTIALS" }, 401);
      const session = await deps.legacySignIn(email, body.password);
      if (!session) return reply({ error: "INVALID_CREDENTIALS" }, 401);
      return reply({ refresh_token: session.refresh_token });
    } catch {
      // Do not log requests, passwords, email addresses, or provider responses.
      return reply({ error: "AUTH_SERVICE_UNAVAILABLE" }, 503);
    }
  };
}
