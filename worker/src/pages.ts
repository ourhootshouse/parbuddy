const STYLE = `
  :root { color-scheme: dark; }
  body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
         background: #07140f; color: #f4f7f2; line-height: 1.5; }
  main { max-width: 720px; margin: 0 auto; padding: 48px 24px 80px; }
  h1 { font-size: 2rem; letter-spacing: -0.03em; }
  a { color: #7dffa3; }
  p, li { color: #d5ddd6; }
`;

function page(title: string, body: string): string {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8"/>
  <meta name="viewport" content="width=device-width, initial-scale=1"/>
  <title>${title} · ParBuddy</title>
  <style>${STYLE}</style>
</head>
<body>
  <main>
    <p><a href="/">ParBuddy</a></p>
    <h1>${title}</h1>
    ${body}
  </main>
</body>
</html>`;
}

export function homePage(): string {
  return page(
    "Golf GPS for Meta Ray-Ban Display",
    `<p>ParBuddy is an on-course companion for Meta Ray-Ban Display glasses. The iPhone computes live yardages locally after a one-time course download.</p>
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
    `<p>Last updated: December 30, 2026</p>
     <p>ParBuddy keeps round scores, GPS yardage math, shot clips, and tracer overlays on your iPhone. The companion Worker receives only course search text or a course identifier so it can return hole par and green coordinates.</p>
     <p>The Worker does not accept continuous raw GPS breadcrumbs from the phone. Location is used on-device with Core Location to compute front, center, and back yardages.</p>
     <p>Shot clips are recorded only after an explicit tap or glasses gesture. Clips stay in the round gallery unless you save them to Photos.</p>
     <p>Meta Wearables Device Access Toolkit may communicate with Meta AI to register glasses. That flow is governed by Meta’s developer terms and privacy policy.</p>
     <p>Course geometry may come from bundled demo maps, OpenStreetMap (ODbL), or GolfKit when a Worker secret is configured.</p>
     <p>Contact: inoajosh@gmail.com</p>`,
  );
}

export function termsPage(): string {
  return page(
    "Terms of Use",
    `<p>ParBuddy is provided for personal on-course yardage, scoring, and shot-clip review. Yardages are estimates based on GPS and mapped green coordinates. Always confirm hazards and play the course as marked.</p>
     <p>Do not use the glasses HUD in a way that distracts you from safe play or cart operation. The HUD is designed to sleep between glances.</p>
     <p>You are responsible for obtaining permission before recording other golfers.</p>
     <p>The software is provided as-is without warranty of fitness for tournament scoring or handicap posting.</p>`,
  );
}

export function dataDeletionPage(): string {
  return page(
    "Data Deletion",
    `<p>ParBuddy stores rounds on your iPhone. Delete a round from History, or delete the app to remove local scores, clips, and cached courses.</p>
     <p>The Worker does not keep a user account or GPS trail. Cached course geometry expires automatically.</p>
     <p>To request deletion of any support email you sent us, write to inoajosh@gmail.com with the subject “ParBuddy data deletion”.</p>
     <p>To remove glasses registration, unregister ParBuddy in the Meta AI app.</p>`,
  );
}

export function mwdatCallbackPage(): string {
  return page(
    "Open ParBuddy",
    `<p>This link returns you to ParBuddy after pairing or approving permissions in the Meta AI app.</p>
     <p>If ParBuddy did not open automatically, open ParBuddy on your iPhone and try pairing again.</p>
     <p><a href="parbuddy://">Open ParBuddy</a></p>`,
  );
}
