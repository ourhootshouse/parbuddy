const APPLE_JWKS_URL = "https://appleid.apple.com/auth/keys";
const APPLE_ISSUER = "https://appleid.apple.com";
const DEFAULT_AUDIENCE = "com.ourhootshouse.parbuddy";

interface AppleJwk extends JsonWebKey {
  kid: string;
  alg?: string;
}

export interface VerifiedAppleIdentity {
  sub: string;
  email?: string;
}

export type AppleTokenVerifier = (
  identityToken: string,
  expectedAudience: string,
) => Promise<VerifiedAppleIdentity>;

let jwksCache: { keys: AppleJwk[]; fetchedAt: number } | null = null;
const JWKS_TTL_MS = 60 * 60 * 1000;

function base64UrlToBytes(input: string): Uint8Array {
  const padded = input.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((input.length + 3) % 4);
  const bin = atob(padded);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i += 1) out[i] = bin.charCodeAt(i);
  return out;
}

function decodeJsonSegment<T>(segment: string): T {
  const bytes = base64UrlToBytes(segment);
  return JSON.parse(new TextDecoder().decode(bytes)) as T;
}

async function fetchAppleJwks(forceRefresh = false): Promise<AppleJwk[]> {
  const now = Date.now();
  if (!forceRefresh && jwksCache && now - jwksCache.fetchedAt < JWKS_TTL_MS) {
    return jwksCache.keys;
  }
  const resp = await fetch(APPLE_JWKS_URL, { headers: { accept: "application/json" } });
  if (!resp.ok) {
    throw new Error(`apple_jwks_fetch_failed:${resp.status}`);
  }
  const body = (await resp.json()) as { keys?: AppleJwk[] };
  const keys = body.keys ?? [];
  jwksCache = { keys, fetchedAt: now };
  return keys;
}

export async function verifyAppleIdentityToken(
  identityToken: string,
  expectedAudience = DEFAULT_AUDIENCE,
): Promise<VerifiedAppleIdentity> {
  const parts = identityToken.split(".");
  if (parts.length !== 3) throw new Error("invalid_apple_token");
  const [headerB64, payloadB64, sigB64] = parts;

  const header = decodeJsonSegment<{ alg?: string; kid?: string }>(headerB64);
  const payload = decodeJsonSegment<{
    iss?: string;
    aud?: string | string[];
    exp?: number;
    sub?: string;
    email?: string;
  }>(payloadB64);

  if (header.alg !== "RS256" || !header.kid) throw new Error("unsupported_apple_alg");
  if (payload.iss !== APPLE_ISSUER) throw new Error("invalid_apple_issuer");
  const audMatch = Array.isArray(payload.aud)
    ? payload.aud.includes(expectedAudience)
    : payload.aud === expectedAudience;
  if (!audMatch) throw new Error("invalid_apple_audience");
  if (!payload.sub || typeof payload.sub !== "string") throw new Error("missing_apple_sub");
  const nowSec = Math.floor(Date.now() / 1000);
  if (!payload.exp || payload.exp < nowSec - 60) throw new Error("expired_apple_token");

  let keys = await fetchAppleJwks(false);
  let jwk = keys.find((k) => k.kid === header.kid);
  if (!jwk) {
    keys = await fetchAppleJwks(true);
    jwk = keys.find((k) => k.kid === header.kid);
  }
  if (!jwk) throw new Error("unknown_apple_key");

  const cryptoKey = await crypto.subtle.importKey(
    "jwk",
    jwk,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["verify"],
  );
  const signingInput = new TextEncoder().encode(`${headerB64}.${payloadB64}`);
  const signature = base64UrlToBytes(sigB64);
  const valid = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", cryptoKey, signature, signingInput);
  if (!valid) throw new Error("invalid_apple_signature");

  return { sub: payload.sub, email: payload.email };
}

export function generateOpaqueToken(byteLength = 32): string {
  const bytes = new Uint8Array(byteLength);
  crypto.getRandomValues(bytes);
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

export async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export function generateInviteCode(): string {
  const alphabet = "abcdefghjkmnpqrstuvwxyz23456789";
  const bytes = new Uint8Array(8);
  crypto.getRandomValues(bytes);
  let out = "";
  for (const b of bytes) out += alphabet[b % alphabet.length];
  return out;
}
