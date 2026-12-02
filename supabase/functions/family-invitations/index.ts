import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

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

function newInviteCode(): string {
  const code = new Uint8Array(12);
  const cutoff = Math.floor(256 / alphabet.length) * alphabet.length;
  let result = "";
  while (result.length < code.length) {
    crypto.getRandomValues(code);
    for (const byte of code) {
      if (byte < cutoff) result += alphabet[byte % alphabet.length];
      if (result.length === 12) break;
    }
  }
  return result;
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return reply(405, { error: "Use POST." });

  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const authorization = request.headers.get("Authorization");
  if (!url || !anonKey || !serviceKey || !authorization) {
    return reply(401, { error: "Sign in to continue." });
  }

  const userClient = createClient(url, anonKey, {
    global: { headers: { Authorization: authorization } },
  });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  if (authError || !authData.user || !authData.user.email) {
    return reply(401, { error: "Sign in with a family account to continue." });
  }

  const admin = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
let input: { action?: string; elder_id?: string; code?: string; member_id?: string };
  try {
    input = await request.json();
  } catch {
    return reply(400, { error: "Invalid request." });
  }

  if (input.action === "create") {
    const { data: elder, error: elderError } = await admin
      .from("elder_profiles")
      .select("id, owner_id, display_name")
      .eq("id", input.elder_id ?? "")
      .eq("owner_id", authData.user.id)
      .maybeSingle();
    if (elderError || !elder) return reply(404, { error: "Elder profile not found." });

    const { count, error: countError } = await admin
      .from("family_members")
      .select("id", { count: "exact", head: true })
      .eq("elder_id", elder.id);
    if (countError) return reply(500, { error: "Could not check family access." });
    if ((count ?? 0) >= 4) {
      return reply(409, { error: "This elder already has four invited family members." });
    }

    for (let attempt = 0; attempt < 3; attempt++) {
      const code = newInviteCode();
      const expiresAt = new Date(Date.now() + 48 * 60 * 60 * 1000).toISOString();
      const { error: insertError } = await admin.from("family_invites").insert({
        elder_id: elder.id,
        owner_id: elder.owner_id,
        code_hash: await sha256(code),
        expires_at: expiresAt,
      });
      if (!insertError) return reply(200, { code, expires_at: expiresAt });
      if (insertError.code !== "23505" || attempt === 2) {
        return reply(500, { error: "Could not create an invitation. Try again." });
      }
    }
    return reply(500, { error: "Could not create an invitation. Try again." });
  }

  if (input.action === "remove") {
    const { data: elder } = await admin
      .from("elder_profiles")
      .select("id")
      .eq("id", input.elder_id ?? "")
      .eq("owner_id", authData.user.id)
      .maybeSingle();
    if (!elder) return reply(404, { error: "Elder profile not found." });
    if (!input.member_id || input.member_id === authData.user.id) {
      return reply(400, { error: "Select a family member to remove." });
    }

    const { data: removed, error: removeError } = await admin
      .from("family_members")
      .delete()
      .eq("elder_id", elder.id)
      .eq("member_id", input.member_id)
      .select("id")
      .maybeSingle();
    if (removeError) return reply(500, { error: "Could not remove family access." });
    if (!removed) return reply(404, { error: "Family member not found." });
    return reply(200, { removed: true });
  }

  if (input.action === "join") {
    const code = (input.code ?? "").replace(/\s/g, "").toUpperCase();
    if (!/^[A-HJ-NP-Z2-9]{12}$/.test(code)) {
      return reply(400, { error: "Enter the 12-character family invitation code." });
    }

    const now = new Date().toISOString();
    const { data: invitation, error: inviteError } = await admin
      .from("family_invites")
      .select("id, elder_id, owner_id")
      .eq("code_hash", await sha256(code))
      .is("used_at", null)
      .gt("expires_at", now)
      .maybeSingle();
    if (inviteError || !invitation) {
      return reply(404, { error: "This invitation is invalid, expired, or already used." });
    }
    if (invitation.owner_id === authData.user.id) {
      return reply(400, { error: "You already own this elder profile." });
    }

    const { data: elder } = await admin
      .from("elder_profiles")
      .select("display_name")
      .eq("id", invitation.elder_id)
      .maybeSingle();
    if (!elder) return reply(404, { error: "This elder profile is no longer available." });

    const { data: existing } = await admin
      .from("family_members")
      .select("id")
      .eq("elder_id", invitation.elder_id)
      .eq("member_id", authData.user.id)
      .maybeSingle();
    if (existing) return reply(409, { error: "You already joined this family." });

    const { count, error: countError } = await admin
      .from("family_members")
      .select("id", { count: "exact", head: true })
      .eq("elder_id", invitation.elder_id);
    if (countError) return reply(500, { error: "Could not check family access." });
    if ((count ?? 0) >= 4) {
      return reply(409, { error: "This elder already has four invited family members." });
    }

    const { error: memberError } = await admin.from("family_members").insert({
      elder_id: invitation.elder_id,
      owner_id: invitation.owner_id,
      member_id: authData.user.id,
    });
    if (memberError) {
      return reply(
        memberError.code === "23514" ? 409 : 500,
        { error: memberError.code === "23514" ? "This elder already has four invited family members." : "Could not join this family." },
      );
    }

    const usedAt = new Date().toISOString();
    const { data: consumed, error: consumeError } = await admin
      .from("family_invites")
      .update({ used_by: authData.user.id, used_at: usedAt })
      .eq("id", invitation.id)
      .is("used_at", null)
      .gt("expires_at", usedAt)
      .select("id")
      .maybeSingle();
    if (consumeError || !consumed) {
      await admin
        .from("family_members")
        .delete()
        .eq("elder_id", invitation.elder_id)
        .eq("member_id", authData.user.id);
      return reply(409, { error: "This invitation was just used. Ask for a new code." });
    }

    return reply(200, {
      elder_id: invitation.elder_id,
      display_name: elder.display_name,
    });
  }

  return reply(400, { error: "Unknown action." });
});
