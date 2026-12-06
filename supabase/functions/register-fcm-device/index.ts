import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.119.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, { error: "روش درخواست مجاز نیست." });

  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const anon = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const bearer = req.headers.get("Authorization") ?? "";
  const token = bearer.replace(/^Bearer\s+/i, "");
  if (!url || !anon || !service || !token) return reply(401, { error: "نشست ورود معتبر نیست." });

  const caller = createClient(url, anon, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: auth, error: authError } = await caller.auth.getUser(token);
  if (authError || !auth.user) return reply(401, { error: "ورود معتبر نیست." });

  let input: { fcm_token?: string; package_name?: string; app_version?: string };
  try { input = await req.json(); }
  catch { return reply(400, { error: "درخواست معتبر نیست." }); }

  const fcmToken = String(input.fcm_token ?? "").trim();
  const packageName = String(input.package_name ?? "");
  const appVersion = String(input.app_version ?? "").trim().slice(0, 40) || null;

  if (fcmToken.length < 40 || fcmToken.length > 4096 || /\s/.test(fcmToken)) {
    return reply(400, { error: "توکن دستگاه معتبر نیست." });
  }
  if (!["com.ex1legend.app.player", "com.ex1legend.app.admin"].includes(packageName)) {
    return reply(400, { error: "شناسه برنامه معتبر نیست." });
  }

  const admin = createClient(url, service, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const now = new Date().toISOString();
  const { error } = await admin.from("ex1_push_devices").upsert({
    user_id: auth.user.id,
    fcm_token: fcmToken,
    platform: "android",
    package_name: packageName,
    app_version: appVersion,
    last_seen_at: now,
    updated_at: now,
    disabled_at: null,
  }, { onConflict: "fcm_token" });

  if (error) {
    console.error("FCM device registration failed:", error);
    return reply(500, { error: "ثبت دستگاه انجام نشد." });
  }
  return reply(200, { success: true, registered: true });
});