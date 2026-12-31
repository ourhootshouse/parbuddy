const STYLE = `
  :root { color-scheme: dark; }
  body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
         background: #07140f; color: #f4f7f2; line-height: 1.5; }
  main { max-width: 720px; margin: 0 auto; padding: 48px 24px 80px; }
  h1 { font-size: 2rem; letter-spacing: -0.03em; }
  a { color: #7dffa3; }
  p, li { color: #d5ddd6; }
  .cta { display: inline-block; margin-top: 16px; padding: 12px 20px; border-radius: 12px;
         background: #2f9e66; color: #07140f; font-weight: 700; text-decoration: none; }
`;

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function page(title: string, body: string): string {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8"/>
  <meta name="viewport" content="width=device-width, initial-scale=1"/>
  <title>${escapeHtml(title)} · ParBuddy</title>
  <style>${STYLE}</style>
</head>
<body>
  <main>
    <p><a href="/">ParBuddy</a></p>
    <h1>${escapeHtml(title)}</h1>
    ${body}
  </main>
</body>
</html>`;
}

export function homePage(): string {
  return page(
    "Golf GPS for Meta Ray-Ban Display",
    `<p>ParBuddy is an on-course companion for Meta Ray-Ban Display glasses. The iPhone computes live yardages locally after a one-time course download, and lets you optionally share live rounds and shot tracer clips with friends.</p>
     <ul>
       <li><a href="/privacy">Privacy</a></li>
       <li><a href="/terms">Terms</a></li>
       <li><a href="/data-deletion">Data deletion</a></li>
     </ul>`,
  );
}

export function privacyPage(): string {
  return page(
    "Privacy Policy",
    `<p>Last updated: December 31, 2026</p>
     <p>ParBuddy keeps GPS yardage math on your iPhone. The companion Worker does not accept continuous raw GPS breadcrumbs from the phone. Location is used on-device with Core Location to compute front, center, and back yardages.</p>
     <p><strong>Optional Accounts &amp; Friends:</strong> You can use ParBuddy signed out. If you sign in with Apple, we store your Apple account identifier, chosen @handle, display name, optional handicap, friend relationships, mute/block lists, and notification preferences in Cloudflare D1.</p>
     <p><strong>Live Round Sharing &amp; Push Notifications:</strong> When you start a round with “Share live with friends” enabled, hole-by-hole scores (course name, hole number, par, strokes) are sent to our Worker so accepted friends can see your live scorecard and receive push notifications for notable moments (round started, birdie or better, round finished). If you enable push notifications, we store your Apple Push Notification service (APNs) device token to deliver friend updates.</p>
     <p><strong>Shared Shot Clips:</strong> Shot clips stay on your iPhone unless you explicitly tap “Share with friends.” Shared clips (video plus caption, hole, club, and highlight tag) are stored in Cloudflare R2 and are visible only to you and your accepted friends. You can delete any clip you uploaded at any time.</p>
     <p><strong>Glasses Diagnostics:</strong> When “Share diagnostics with developer” is on in ParBuddy Settings (it is on by default), the app automatically sends glasses diagnostics reports to our Worker when a glasses connection or glasses input setup fails, when the glasses session state changes, periodically while you use the Glasses tab or play a round with glasses, and when you tap “Send to developer” in Glasses Diagnostics. A report includes a random anonymous install ID, your @handle if you are signed in, the app version and build, iPhone model, iOS version, glasses connection, session, and input status, and the recent glasses event log. It never includes your location coordinates, photos, videos, or audio. Reports are used only to debug glasses problems and are deleted after 60 days. Turn the toggle off at any time to stop automatic uploads.</p>
     <p><strong>Safety &amp; Moderation:</strong> You can remove, mute, block, or report friends and shared clips inside the app.</p>
     <p><strong>Glasses &amp; Course Data:</strong> Meta Wearables Device Access Toolkit may communicate with Meta AI to register glasses under Meta’s terms. Course geometry may come from bundled demo maps, OpenStreetMap (ODbL), or GolfKit.</p>
     <p>Contact: inoajosh@gmail.com</p>`,
  );
}

export function termsPage(): string {
  return page(
    "Terms of Use",
    `<p>Last updated: December 31, 2026</p>
     <p>ParBuddy is provided for personal on-course yardage, scoring, friend round sharing, and shot-clip review. Yardages are estimates based on GPS and mapped green coordinates. Always confirm hazards and play the course as marked.</p>
     <p>Do not use the glasses HUD in a way that distracts you from safe play or cart operation. The HUD is designed to sleep between glances.</p>
     <p>You are responsible for obtaining permission before recording or uploading clips of other golfers. Do not upload abusive, unlawful, or non-consensual content; we may remove reported content or suspend accounts that violate these terms.</p>
     <p>The software is provided as-is without warranty of fitness for tournament scoring or handicap posting.</p>
     <p>Contact: inoajosh@gmail.com</p>`,
  );
}

export function dataDeletionPage(): string {
  return page(
    "Data Deletion",
    `<p><strong>Local data:</strong> Delete rounds from History, or delete the ParBuddy app to remove local scores, clips, and cached courses.</p>
     <p><strong>Account &amp; cloud data:</strong> If you signed in with Apple, open the Friends tab in ParBuddy, tap Settings / Account, and choose <strong>Delete Account</strong>. This immediately deletes your profile, sessions, friendships, device tokens, live rounds, events, and all shared clips from our servers (Cloudflare D1 and R2).</p>
     <p>You may also request deletion by emailing inoajosh@gmail.com with the subject “ParBuddy data deletion”.</p>
     <p>To remove glasses registration, unregister ParBuddy in the Meta AI app.</p>`,
  );
}

export function mwdatCallbackPage(): string {
  return page(
    "Open ParBuddy",
    `<p>This link returns you to ParBuddy after pairing or approving permissions in the Meta AI app.</p>
     <p>If ParBuddy did not open automatically, open ParBuddy on your iPhone and try pairing again.</p>
     <p><a class="cta" href="parbuddy://">Open ParBuddy</a></p>`,
  );
}

export function invitePage(code: string, inviter?: { displayName: string; handle: string } | null): string {
  const safeCode = encodeURIComponent(code);
  const headline = inviter
    ? `${inviter.displayName} (@${inviter.handle}) invited you on ParBuddy`
    : "You’re invited to connect on ParBuddy";
  const sub = inviter
    ? `Open this link on your iPhone with ParBuddy installed to add @${escapeHtml(inviter.handle)} as a friend, follow their live rounds, and see their best shot tracer clips.`
    : "Open this link on your iPhone with ParBuddy installed to add your friend, follow live rounds, and share shot tracer clips.";
  return page(
    headline,
    `<p>${sub}</p>
     <p><a class="cta" href="parbuddy://invite/${safeCode}">Open in ParBuddy</a></p>
     <p style="margin-top:20px;font-size:0.9rem;">Invite code: <code>${escapeHtml(code)}</code></p>`,
  );
}
