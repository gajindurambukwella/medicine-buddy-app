import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function reply(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function sameHash(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let difference = 0;
  for (let i = 0; i < a.length; i++) difference |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return difference === 0;
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return reply(405, { error: "Use POST." });

  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const authorization = request.headers.get("Authorization");
  if (!url || !anonKey || !serviceKey || !authorization) return reply(401, { error: "Sign in to continue." });

  const userClient = createClient(url, anonKey, { global: { headers: { Authorization: authorization } } });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  if (authError || !authData.user) return reply(401, { error: "Sign in to continue." });

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  let input: { action?: string; elder_code?: string; request_id?: string; code?: string };
  try {
    input = await request.json();
  } catch {
    return reply(400, { error: "Invalid request." });
  }

  if (input.action === "request") {
    const elderCode = (input.elder_code ?? "").trim().toUpperCase();
    if (!/^[A-HJ-NP-Z2-9]{12}$/.test(elderCode)) return reply(400, { error: "Enter the 12-character Elder ID." });
    const { data: elder, error } = await admin.from("elder_profiles")
      .select("id, owner_id").eq("elder_code", elderCode).maybeSingle();
    if (error || !elder) return reply(404, { error: "We could not find that Elder ID. Check it and try again." });

    const recentWindow = new Date(Date.now() - 60 * 60 * 1000).toISOString();
    const { count } = await admin.from("pairing_requests").select("id", { count: "exact", head: true })
      .eq("device_user_id", authData.user.id).gte("created_at", recentWindow);
    if ((count ?? 0) >= 5) return reply(429, { error: "Too many requests. Wait an hour before trying again." });

    const expiresAt = new Date(Date.now() + 60 * 60 * 1000).toISOString();
    const { data: created, error: insertError } = await admin.from("pairing_requests").insert({
      family_id: elder.owner_id,
      elder_id: elder.id,
      device_user_id: authData.user.id,
      status: "pending",
      expires_at: expiresAt,
    }).select("id").single();
    if (insertError || !created) return reply(500, { error: "Could not start pairing. Please try again." });
    return reply(200, { request_id: created.id, expires_at: expiresAt });
  }

  if (input.action === "approve") {
    const { data: pairing } = await admin.from("pairing_requests")
      .select("id, family_id, elder_id, status, expires_at")
      .eq("id", input.request_id ?? "").maybeSingle();
    if (!pairing) return reply(404, { error: "Pairing request not found." });
    if (pairing.family_id !== authData.user.id) {
      const { data: member } = await admin.from("family_members")
        .select("id")
        .eq("elder_id", pairing.elder_id)
        .eq("member_id", authData.user.id)
        .maybeSingle();
      if (!member) return reply(404, { error: "Pairing request not found." });
    }
    if (pairing.status !== "pending" || Date.parse(pairing.expires_at) < Date.now()) {
      return reply(409, { error: "This request has expired. Ask the elder to request again." });
    }

    const random = new Uint32Array(1);
    crypto.getRandomValues(random);
    const code = String(random[0] % 1000000).padStart(6, "0");
    const validUntil = new Date(Date.now() + 10 * 60 * 1000).toISOString();
    const { data: updated, error: updateError } = await admin.from("pairing_requests")
      .update({ status: "approved", approved_at: new Date().toISOString() })
      .eq("id", pairing.id).eq("status", "pending").select("id").maybeSingle();
    if (updateError || !updated) return reply(409, { error: "This request has already changed. Refresh and try again." });

    const { error: secretError } = await admin.from("pairing_secrets").upsert({
      request_id: pairing.id,
      code_hash: await sha256(code),
      attempts: 0,
      valid_until: validUntil,
    });
    if (secretError) {
      await admin.from("pairing_requests").update({ status: "pending", approved_at: null }).eq("id", pairing.id);
      return reply(500, { error: "Could not create the approval code." });
    }
    return reply(200, { code, valid_until: validUntil });
  }

  if (input.action === "complete") {
    const code = (input.code ?? "").replace(/\s/g, "");
    if (!/^\d{6}$/.test(code)) return reply(400, { error: "Enter the 6-digit approval code." });
    const { data: pairing } = await admin.from("pairing_requests")
      .select("id, family_id, elder_id, device_user_id, status, expires_at")
      .eq("id", input.request_id ?? "").maybeSingle();
    if (!pairing || pairing.device_user_id !== authData.user.id) return reply(404, { error: "Pairing request not found on this phone." });
    if (pairing.status !== "approved" || Date.parse(pairing.expires_at) < Date.now()) {
      return reply(409, { error: "Wait for family approval or request a new code." });
    }

    const { data: secret } = await admin.from("pairing_secrets")
      .select("code_hash, attempts, valid_until").eq("request_id", pairing.id).maybeSingle();
    if (!secret || Date.parse(secret.valid_until) < Date.now() || secret.attempts >= 5) {
      return reply(410, { error: "The code expired. Ask the family member to approve a new request." });
    }

    const suppliedHash = await sha256(code);
    if (!sameHash(secret.code_hash, suppliedHash)) {
      await admin.from("pairing_secrets").update({ attempts: secret.attempts + 1 })
        .eq("request_id", pairing.id).eq("attempts", secret.attempts);
      return reply(401, { error: "That code did not match. Check with your family member." });
    }

    const { error: deviceError } = await admin.from("elder_devices").upsert({
      auth_user_id: authData.user.id,
      family_id: pairing.family_id,
      elder_id: pairing.elder_id,
    }, { onConflict: "auth_user_id" });
    if (deviceError) return reply(500, { error: "Could not connect this phone." });
    await admin.from("pairing_requests").update({ status: "paired", paired_at: new Date().toISOString() }).eq("id", pairing.id);
    await admin.from("pairing_secrets").delete().eq("request_id", pairing.id);
    return reply(200, { elder_id: pairing.elder_id });
  }

  return reply(400, { error: "Unknown pairing action." });
});
