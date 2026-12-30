# ParBuddy

ParBuddy is an on-course companion for Meta Ray-Ban Display glasses. Glance at front / center / back yardage, keep a classic scorecard, record a short shot clip, and trace the ball on-device.

## What you get

- **Glasses HUD:** `H7 · Par 4`, huge center yardage, back/front, running to-par. The HUD sleeps between glances and wakes on Neural Band / temple input.
- **iPhone round:** full-bleed satellite hole map, draggable fairway target, front/center/back color coding, one-thumb score sheet, GPS accuracy pill, simulated glasses HUD preview, and an 18-hole card with circle/square notation.
- **Play:** search-as-you-type course cards, Quick Start, and recent rounds.
- **Round setup:** visual tee cards, 18 / Front 9 / Back 9 / shotgun start, tracking toggles, yards or meters, keep-screen-on, glasses HUD mode, and voice yardage.
- **Glasses:** Through-the-Lens fairway HUD preview for testing without hardware. Pairing asks before opening Meta AI.
- **Shot clips:** film a swing with the iPhone camera or import one from Photos, optional Meta glasses camera when hardware is connected, per-hole gallery, Shot Tracer overlay, Photos save.
- **Offline:** rounds persist locally through force-kill and airplane mode. Live yardages are computed on the phone with Core Location.
- **Worker:** course search + green coordinates. Demo maps work with zero paid keys, including Overpeck, Mosholu, and Van Cortlandt. Optional `GOLFKIT_API_KEY`. OSM fallback. No GPS breadcrumb uploads.

## iOS

Requires Xcode 26+, iOS 17.2+, and [XcodeGen 2.49.1](https://github.com/yonaskolb/XcodeGen).

```bash
cd ios
xcodegen generate
open ParBuddy.xcodeproj
```

Simulator builds use Mock Device Kit / a mock glasses bridge so you can play a demo round before pairing hardware.

Developer Mode placeholders live in `ios/Config/Shared.xcconfig` (`META_APP_ID`, `CLIENT_TOKEN`). Replace them with Wearables Developer Center values for attested builds. Callback scheme: `parbuddy://`.

## Worker

```bash
cd worker
npm ci
npm test
npx wrangler dev
```

Public pages: `/privacy`, `/terms`, `/data-deletion`.

## TestFlight

`.github/workflows/ios-release.yml` archives `ParBuddy` on `macos-26` and uploads with the same signing secrets as LIDOM Live. Dispatch it on `main` after the App Store profile is named `ParBuddy App Store`.
