import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";

type OutboxRow = {
  id: string;
  kind: "dose" | "pairing";
  event_id: string | null;
  pairing_request_id: string | null;
  attempt_count: number;
};

type ServiceAccount = {
  client_email: string;
  private_key: string;
  project_id: string;
};

const encoder = new TextEncoder();
const fcmScope = "https://www.googleapis.com/auth/firebase.messaging";
const fcmTokenUrl = "https://oauth2.googleapis.com/token";

let cachedAccessToken: { token: string; expiresAt: number } | null = null;

function reply(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

function base64Url(value: Uint8Array): string {
  let binary = "";
  for (let offset = 0; offset < value.length; offset += 0x8000) {
    binary += String.fromCharCode(...value.subarray(offset, offset + 0x8000));
  }
  return btoa(binary)
    .replace(/=/g, "")
    .replace(/\+/g, "-")
    .replace(/\//g, "_");
}

function base64UrlText(value: string): string {
  return base64Url(encoder.encode(value));
}

function decodePrivateKey(pem: string): Uint8Array {
  const body = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s/g, "");
  const binary = atob(body);
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

async function getGoogleAccessToken(account: ServiceAccount): Promise<string> {
  if (cachedAccessToken && cachedAccessToken.expiresAt > Date.now() + 60_000) {
    return cachedAccessToken.token;
  }

  const issuedAt = Math.floor(Date.now() / 1000);
  const unsigned = `${base64UrlText(JSON.stringify({ alg: "RS256", typ: "JWT" }))}.${base64UrlText(JSON.stringify({
    iss: account.client_email,
    scope: fcmScope,
    aud: fcmTokenUrl,
    iat: issuedAt,
    exp: issuedAt + 3600,
  }))}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    decodePrivateKey(account.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    encoder.encode(unsigned),
  );
  const assertion = `${unsigned}.${base64Url(new Uint8Array(signature))}`;
  const response = await fetch(fcmTokenUrl, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!response.ok) throw new Error("Google could not issue a push access token.");
  const result = await response.json();
  if (typeof result.access_token !== "string") {
    throw new Error("Google returned an invalid push access token.");
  }
  cachedAccessToken = {
    token: result.access_token,
    expiresAt: Date.now() + Number(result.expires_in ?? 3600) * 1000,
  };
  return result.access_token;
}

function notificationText(language: string, kind: OutboxRow["kind"], status: string) {
  const strings: Record<string, Record<string, string>> = {
    en: {
      doseTitle: "Medicine Buddy needs a check",
      notTaken: "A dose was marked as not taken. Please check with your family member.",
      missed: "No response was recorded 5 minutes after a scheduled reminder. Please check with your family member.",
      pairingTitle: "A phone is asking to connect",
      pairingBody: "Open Medicine Buddy to review and approve the elder phone.",
    },
    si: {
      doseTitle: "Medicine Buddy පරීක්ෂාවක් අවශ්‍යයි",
      notTaken: "මාත්‍රාවක් නොගත් බව සටහන් විය. පවුලේ සාමාජිකයා සමඟ පරීක්ෂා කරන්න.",
      missed: "නියමිත මතක් කිරීමෙන් මිනිත්තු 5කට පසුවත් ප්‍රතිචාරයක් සටහන් වී නැත. පවුලේ සාමාජිකයා සමඟ පරීක්ෂා කරන්න.",
      pairingTitle: "දුරකථනයක් සම්බන්ධ වීමට ඉල්ලයි",
      pairingBody: "වැඩිහිටි දුරකථනය පරීක්ෂා කර අනුමත කිරීමට Medicine Buddy විවෘත කරන්න.",
    },
    ta: {
      doseTitle: "Medicine Buddy கவனிக்க வேண்டும்",
      notTaken: "ஒரு மருந்தளவு எடுக்கப்படவில்லை எனப் பதிவு செய்யப்பட்டது. குடும்ப உறுப்பினரிடம் சரிபார்க்கவும்.",
      missed: "திட்டமிட்ட நினைவூட்டலுக்கு 5 நிமிடங்களுக்குப் பிறகும் பதில் பதிவாகவில்லை. குடும்ப உறுப்பினரிடம் சரிபார்க்கவும்.",
      pairingTitle: "ஒரு தொலைபேசி இணைக்கக் கோருகிறது",
      pairingBody: "மூத்தவர் தொலைபேசியைச் சரிபார்த்து அனுமதிக்க Medicine Buddy-ஐத் திறக்கவும்.",
    },
  };
  const selected = strings[language] ?? strings.en;
  if (kind === "pairing") {
    return { title: selected.pairingTitle, body: selected.pairingBody };
  }
  return {
    title: selected.doseTitle,
    body: status === "missed" ? selected.missed : selected.notTaken,
  };
}

async function sendToDevice(
  account: ServiceAccount,
  installationId: string,
  language: string,
  row: OutboxRow,
  eventKey: string,
  status: string,
): Promise<"sent" | "invalid" | "retry"> {
  const accessToken = await getGoogleAccessToken(account);
  const text = notificationText(language, row.kind, status);
  const identity = row.kind === "pairing" ? row.pairing_request_id : eventKey;
  const response = await fetch(
    `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(account.project_id)}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json; UTF-8",
      },
      body: JSON.stringify({
        message: {
          fid: installationId,
          notification: text,
          android: {
            priority: "HIGH",
            notification: {
              channel_id: "medicine_buddy_family_updates",
              tag: `medicine-buddy-${identity}`,
              priority: "PRIORITY_HIGH",
            },
          },
          data: row.kind === "pairing"
            ? { kind: "pairing", request_id: row.pairing_request_id ?? "" }
            : {
              kind: "dose",
              status,
              event_key: eventKey,
            },
        },
      }),
    },
  );
  if (response.ok) return "sent";
  const errorBody = await response.text();
  if (response.status === 404 || errorBody.includes("UNREGISTERED")) {
    return "invalid";
  }
  return "retry";
}

function retryMinutes(attempt: number): number {
  return Math.min(60, 2 ** Math.min(attempt, 6));
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return reply(405, { error: "Use POST." });

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) {
    return reply(503, { error: "Push service is not configured." });
  }

  const admin = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const suppliedSecret = request.headers.get("x-medicine-buddy-dispatch-secret");
  const { data: authorized, error: authorizationError } = await admin.rpc(
    "is_family_push_dispatch_secret",
    { p_candidate: suppliedSecret },
  );
  if (authorizationError || authorized !== true) {
    return reply(401, { error: "Unauthorized." });
  }

  const { data: serviceAccountJson, error: credentialError } = await admin.rpc(
    "get_family_push_service_account",
  );
  if (credentialError || typeof serviceAccountJson !== "string") {
    return reply(503, { error: "FCM credentials are not configured." });
  }

  let account: ServiceAccount;
  try {
    account = JSON.parse(serviceAccountJson) as ServiceAccount;
    if (!account.client_email || !account.private_key || !account.project_id) {
      return reply(503, { error: "FCM credentials are incomplete." });
    }
  } catch {
    return reply(503, { error: "FCM credentials are invalid." });
  }

  const now = new Date();
  const nowIso = now.toISOString();
  const expiry = new Date(now.getTime() - 48 * 60 * 60 * 1000).toISOString();
  await admin.from("family_notification_outbox")
    .update({ dispatched_at: nowIso })
    .is("dispatched_at", null)
    .lt("created_at", expiry);

  const { data: queue, error: queueError } = await admin
    .from("family_notification_outbox")
    .select("id,kind,event_id,pairing_request_id,attempt_count")
    .is("dispatched_at", null)
    .lte("next_attempt_at", nowIso)
    .gte("created_at", expiry)
    .order("created_at", { ascending: true })
    .limit(50);
  if (queueError) return reply(500, { error: "Could not load notification queue." });
  if (!queue?.length) return reply(200, { dispatched: 0 });

  const eventIds = queue.flatMap((row) => row.event_id ? [row.event_id] : []);
  const requestIds = queue.flatMap((row) => row.pairing_request_id ? [row.pairing_request_id] : []);
  const [eventResult, requestResult] = await Promise.all([
    eventIds.length
      ? admin.from("dose_events").select("id,elder_id,schedule_id,due_at,status").in("id", eventIds)
      : Promise.resolve({ data: [], error: null }),
    requestIds.length
      ? admin.from("pairing_requests").select("id,elder_id,family_id,status,expires_at").in("id", requestIds)
      : Promise.resolve({ data: [], error: null }),
  ]);
  if (eventResult.error || requestResult.error) {
    return reply(500, { error: "Could not load notification details." });
  }
  const events = new Map((eventResult.data ?? []).map((row) => [row.id, row]));
  const requests = new Map((requestResult.data ?? []).map((row) => [row.id, row]));
  const elderIds = [...new Set([
    ...[...events.values()].map((row) => row.elder_id),
    ...[...requests.values()].map((row) => row.elder_id),
  ])];
  const [elderResult, memberResult] = elderIds.length
    ? await Promise.all([
      admin.from("elder_profiles").select("id,owner_id").in("id", elderIds),
      admin.from("family_members").select("elder_id,member_id").in("elder_id", elderIds),
    ])
    : [{ data: [], error: null }, { data: [], error: null }];
  if (elderResult.error || memberResult.error) {
    return reply(500, { error: "Could not load family recipients." });
  }

  const recipientsByElder = new Map<string, Set<string>>();
  for (const elder of elderResult.data ?? []) {
    recipientsByElder.set(elder.id, new Set([elder.owner_id]));
  }
  for (const member of memberResult.data ?? []) {
    recipientsByElder.get(member.elder_id)?.add(member.member_id);
  }

  const requestedUsers = new Map<string, Set<string>>();
  for (const row of queue as OutboxRow[]) {
    const source = row.kind === "dose"
      ? events.get(row.event_id!)
      : requests.get(row.pairing_request_id!);
    if (!source) continue;
    if (row.kind === "dose" && !["not_taken", "missed"].includes(source.status)) continue;
    if (row.kind === "pairing" && (source.status !== "pending" || Date.parse(source.expires_at) < now.getTime())) continue;
    const userIds = recipientsByElder.get(source.elder_id) ?? new Set<string>();
    if (row.kind === "pairing") userIds.add(source.family_id);
    requestedUsers.set(row.id, userIds);
  }

  const userIds = [...new Set([...requestedUsers.values()].flatMap((ids) => [...ids]))];
  const installationResult = userIds.length
    ? await admin.from("family_push_devices").select("firebase_installation_id,user_id,language").in("user_id", userIds)
    : { data: [], error: null };
  if (installationResult.error) return reply(500, { error: "Could not load family devices." });
  const installationsByUser = new Map<string, Array<{ firebase_installation_id: string; language: string }>>();
  for (const device of installationResult.data ?? []) {
    const devices = installationsByUser.get(device.user_id) ?? [];
    devices.push({ firebase_installation_id: device.firebase_installation_id, language: device.language });
    installationsByUser.set(device.user_id, devices);
  }

  let dispatched = 0;
  for (const row of queue as OutboxRow[]) {
    const source = row.kind === "dose"
      ? events.get(row.event_id!)
      : requests.get(row.pairing_request_id!);
    const targets = [...(requestedUsers.get(row.id) ?? [])]
      .flatMap((userId) => installationsByUser.get(userId) ?? []);
    if (!source) {
      await admin.from("family_notification_outbox")
        .update({ dispatched_at: nowIso })
        .eq("id", row.id);
      continue;
    }
    if (row.kind === "dose" && !["not_taken", "missed"].includes(source.status)) {
      await admin.from("family_notification_outbox")
        .update({ dispatched_at: nowIso })
        .eq("id", row.id);
      continue;
    }
    if (row.kind === "pairing" && (source.status !== "pending" || Date.parse(source.expires_at) < now.getTime())) {
      await admin.from("family_notification_outbox")
        .update({ dispatched_at: nowIso })
        .eq("id", row.id);
      continue;
    }
    if (targets.length === 0) {
      await admin.from("family_notification_outbox")
        .update({
          attempt_count: row.attempt_count + 1,
          next_attempt_at: new Date(now.getTime() + 15 * 60 * 1000).toISOString(),
        })
        .eq("id", row.id);
      continue;
    }

    const eventKey = row.kind === "dose"
      ? `${source.schedule_id}|${Date.parse(source.due_at)}`
      : "";
    let anySent = false;
    let hasRetryableFailure = false;
    for (const target of targets) {
      const result = await sendToDevice(
        account,
        target.firebase_installation_id,
        target.language,
        row,
        eventKey,
        row.kind === "dose" ? source.status : "pairing",
      ).catch(() => "retry" as const);
      if (result === "sent") anySent = true;
      if (result === "retry") hasRetryableFailure = true;
      if (result === "invalid") {
        await admin.from("family_push_devices")
          .delete()
          .eq("firebase_installation_id", target.firebase_installation_id);
      }
    }

    if (anySent || !hasRetryableFailure) {
      await admin.from("family_notification_outbox")
        .update({ dispatched_at: nowIso, attempt_count: row.attempt_count + 1 })
        .eq("id", row.id);
      dispatched++;
    } else {
      await admin.from("family_notification_outbox")
        .update({
          attempt_count: row.attempt_count + 1,
          next_attempt_at: new Date(
            now.getTime() + retryMinutes(row.attempt_count) * 60 * 1000,
          ).toISOString(),
        })
        .eq("id", row.id);
    }
  }

  return reply(200, { dispatched });
});
