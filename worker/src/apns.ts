import type { Env } from "./types";

const encoder = new TextEncoder();

export interface ApnsPayload {
  aps: {
    alert: { title: string; subtitle?: string; body: string };
    sound?: string;
    "thread-id"?: string;
  };
  kind: string;
  roundId?: string;
  clipId?: string;
  userId?: string;
}

export interface ApnsSendResult {
  ok: boolean;
  status: number;
  reason?: string;
  invalidToken?: boolean;
}

export type ApnsFetcher = (url: string, init: RequestInit) => Promise<Response>;

function base64UrlEncode(data: ArrayBuffer | Uint8Array | string): string {
  const bytes =
    typeof data === "string"
      ? encoder.encode(data)
      : data instanceof Uint8Array
        ? data
        : new Uint8Array(data);
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

export function pemToPkcs8(pem: string): ArrayBuffer {
  const normalized = pem.replace(/\\n/g, "\n").trim();
  const body = normalized
    .replace(/-----BEGIN [^-]+-----/g, "")
    .replace(/-----END [^-]+-----/g, "")
    .replace(/\s+/g, "");
  const binary = atob(body);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}

export async function signApnsJwt(options: {
  privateKeyPem: string;
  keyId: string;
  teamId: string;
  issuedAt?: number;
}): Promise<string> {
  const header = { alg: "ES256", kid: options.keyId };
  const iat = options.issuedAt ?? Math.floor(Date.now() / 1000);
  const payload = { iss: options.teamId, iat };
  const signingInput = `${base64UrlEncode(JSON.stringify(header))}.${base64UrlEncode(JSON.stringify(payload))}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToPkcs8(options.privateKeyPem),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    encoder.encode(signingInput),
  );
  return `${signingInput}.${base64UrlEncode(signature)}`;
}

export function isApnsConfigured(env: Env): boolean {
  return Boolean(env.APNS_KEY && env.APNS_KEY_ID && env.APNS_TEAM_ID);
}

export async function sendApnsAlert(
  env: Env,
  deviceToken: string,
  sandbox: boolean,
  payload: ApnsPayload,
  fetcher: ApnsFetcher = (url, init) => fetch(url, init),
): Promise<ApnsSendResult> {
  if (!env.APNS_KEY || !env.APNS_KEY_ID || !env.APNS_TEAM_ID) {
    return { ok: false, status: 0, reason: "apns_not_configured" };
  }
  const jwt = await signApnsJwt({
    privateKeyPem: env.APNS_KEY,
    keyId: env.APNS_KEY_ID,
    teamId: env.APNS_TEAM_ID,
  });
  const host = sandbox ? "https://api.sandbox.push.apple.com" : "https://api.push.apple.com";
  const topic = env.APNS_BUNDLE_ID || "com.ourhootshouse.parbuddy";
  const response = await fetcher(`${host}/3/device/${encodeURIComponent(deviceToken)}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${jwt}`,
      "apns-topic": topic,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    },
    body: JSON.stringify(payload),
  });
  if (response.ok) {
    return { ok: true, status: response.status };
  }
  let reason: string | undefined;
  try {
    const err = (await response.json()) as { reason?: string };
    reason = err.reason;
  } catch {
    reason = undefined;
  }
  const invalidToken =
    response.status === 410 || reason === "BadDeviceToken" || reason === "Unregistered";
  return { ok: false, status: response.status, reason, invalidToken };
}
