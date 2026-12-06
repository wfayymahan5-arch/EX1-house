import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.119.0";

const PROJECT_ID = "ex1-legend-2026";
const OAUTH_URL = "https://oauth2.googleapis.com/token";
const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
const FCM_URL = `https://fcm.googleapis.com/v1/projects/${PROJECT_ID}/messages:send`;

const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });

const base64Url = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes))
    .replace(/=/g, "")
    .replace(/\+/g, "-")
    .replace(/\//g, "_");

const encodeJson = (value: unknown) =>
  base64Url(new TextEncoder().encode(JSON.stringify(value)));

const pemToBytes = (pem: string) => {
  const clean = pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  const binary = atob(clean);
  return Uint8Array.from(binary, (char) => char.charCodeAt(0));
};

let cachedAccessToken = "";
let cachedAccessTokenExpiry = 0;

async function getGoogleAccessToken(serviceAccount: {
  client_email: string;
  private_key: string;
  token_uri?: string;
}) {
  if (cachedAccessToken && Date.now() < cachedAccessTokenExpiry - 60_000) {
    return cachedAccessToken;
  }

  const now = Math.floor(Date.now() / 1000);
  const header = encodeJson({ alg: "RS256", typ: "JWT" });
  const claim = encodeJson({
    iss: serviceAccount.client_email,
    scope: FCM_SCOPE,
    aud: serviceAccount.token_uri || OAUTH_URL,
    iat: now,
    exp: now + 3600,
  });
  const unsigned = `${header}.${claim}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToBytes(serviceAccount.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(
    await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned)),
  );
  const assertion = `${unsigned}.${base64Url(signature)}`;

  const response = await fetch(serviceAccount.token_uri || OAUTH_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  const result = await response.json();
  if (!response.ok || !result.access_token) {
    console.error("Google OAuth token exchange failed:", response.status, result.error || "unknown");
    throw new Error("دریافت مجوز امن از Google انجام نشد.");
  }

  cachedAccessToken = String(result.access_token);
  cachedAccessTokenExpiry = Date.now() + Number(result.expires_in || 3600) * 1000;
  return cachedAccessToken;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json(405, { error: "روش درخواست مجاز نیست." });

  const serviceRole = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  const authorization = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  if (!serviceRole || !authorization || authorization !== serviceRole) {
    return json(403, { error: "این سرویس فقط برای فراخوانی داخلی مجاز است." });
  }

  const firebaseJson = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON") || "";
  if (!firebaseJson) {
    return json(503, { configured: false, error: "اعتبارنامه ارسال Firebase هنوز تنظیم نشده است." });
  }

  let serviceAccount: { project_id?: string; client_email?: string; private_key?: string; token_uri?: string };
  try {
    serviceAccount = JSON.parse(firebaseJson);
  } catch {
    return json(503, { configured: false, error: "ساختار اعتبارنامه Firebase معتبر نیست." });
  }
  if (
    serviceAccount.project_id !== PROJECT_ID ||
    !serviceAccount.client_email ||
    !serviceAccount.private_key
  ) {
    return json(503, { configured: false, error: "اعتبارنامه به پروژه Firebase مورد انتظار تعلق ندارد یا ناقص است." });
  }

  let input: { user_id?: string; title?: string; body?: string; notification_id?: string; data?: Record<string, unknown> };
  try {
    input = await req.json();
  } catch {
    return json(400, { error: "بدنه درخواست معتبر نیست." });
  }

  const userId = String(input.user_id || "");
  const title = String(input.title || "").trim();
  const body = String(input.body || "").trim();
  if (
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(userId) ||
    !title || title.length > 100 || !body || body.length > 1000
  ) {
    return json(400, { error: "شناسه کاربر، عنوان یا متن اعلان معتبر نیست." });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
  const supabaseService = createClient(supabaseUrl, serviceRole, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: devices, error: devicesError } = await supabaseService
    .from("ex1_push_devices")
    .select("id,fcm_token")
    .eq("user_id", userId)
    .eq("platform", "android")
    .eq("package_name", "com.ex1legend.app.player")
    .is("disabled_at", null);

  if (devicesError) {
    console.error("FCM device lookup failed:", devicesError.message);
    return json(500, { error: "دستگاه‌های فعال کاربر دریافت نشدند." });
  }
  if (!devices?.length) return json(200, { success: true, sent: 0, failed: 0, message: "دستگاه فعالی برای دریافت اعلان پیدا نشد." });

  let accessToken: string;
  try {
    accessToken = await getGoogleAccessToken(serviceAccount as Required<typeof serviceAccount>);
  } catch (error) {
    const errorName = error instanceof Error ? error.name : "UnknownError";
    const errorMessage = error instanceof Error ? error.message : String(error);
    // Never log credentials, JWTs, tokens, or request payloads.
    console.error("FCM_OAUTH_STAGE_FAILED", {
      name: errorName,
      message: errorMessage.slice(0, 240),
    });
    return json(502, { error: "اتصال امن به Firebase ناموفق بود.", stage: "google_oauth", code: errorName });
  }

  const safeData: Record<string, string> = {};
  if (input.notification_id) safeData.notification_id = String(input.notification_id).slice(0, 100);
  if (input.data && typeof input.data === "object" && !Array.isArray(input.data)) {
    for (const [key, value] of Object.entries(input.data).slice(0, 15)) {
      if (/^[a-zA-Z0-9_]{1,40}$/.test(key) && value !== null && value !== undefined) {
        safeData[key] = String(value).slice(0, 500);
      }
    }
  }

  let sent = 0;
  let failed = 0;
  let disabled = 0;

  for (const device of devices) {
    const response = await fetch(FCM_URL, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: {
          token: device.fcm_token,
          notification: { title, body },
          data: safeData,
          android: {
            priority: "HIGH",
            notification: { channel_id: "ex1_updates", sound: "default" },
          },
        },
      }),
    });

    if (response.ok) {
      sent++;
      continue;
    }

    const errorBody = await response.text();
    failed++;
    if (response.status === 404 || errorBody.includes("UNREGISTERED")) {
      const { error: disableError } = await supabaseService
        .from("ex1_push_devices")
        .update({ disabled_at: new Date().toISOString(), updated_at: new Date().toISOString() })
        .eq("id", device.id);
      if (!disableError) disabled++;
    }
    console.error("FCM send failed for device row:", device.id, response.status, errorBody.slice(0, 500));
  }

  return json(200, { success: failed === 0, sent, failed, disabled });
});
