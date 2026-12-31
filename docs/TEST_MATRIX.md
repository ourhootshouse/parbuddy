# ParBuddy Feature Test Matrix

Last updated: 2026-12-31

| Feature | Unit / Worker Tests | XCUITest (Simulator) | Live Worker Integration | Hardware-Only Notes | Status |
|---|---|---|---|---|---|
| Onboarding / Intro | `HistoryDeletionAndOnboardingTests` | `test01_OnboardingIntroAndCoursePicker` (`01_intro`) | — | — | Automated |
| Course Search & Picker | `CourseSearch`, `worker.test.ts`, `overpass.test.ts` | `test01_OnboardingIntroAndCoursePicker` (`02_course_picker`) | `GET /v1/courses?q=Pebble` | — | Automated |
| Per-Tee Yardages | `TeeYardageTests`, `tees.test.ts` | `test02_OffCourseRoundScoringSpeakClipAndHistoryDelete` (`03_round_setup_tees`) | `GET /v1/courses/pebble-beach` | — | Automated |
| Off-Course Tee Preview Round | `GeoMathTests`, `Build2Tests` | `test02_...` (`04_round_offcourse_tee_preview`) | — | — | Automated |
| On-Course GPS Yardages & Map | `GeoMathTests`, `HoleAdvanceTests` | `test03_OnCourseSimulatedLocationRound` (`05_round_oncourse_gps`) | — | Real outdoor GPS drift / course walk requires physical iPhone on course | Automated (Simulated GPS) |
| Plays-Like Distance, Club Recs, Hazards & Layups | `SmartYardagesTests`, `conditions.test.ts` | Verified during active round (`04`, `05`) | `GET /v1/conditions`, `GET /v1/hazards` | — | Automated |
| Score Entry, Scorecard & Hole Navigation | `ScoreAndDeepLinkTests`, `ScorePromptBinderTests` | `test02_...` (`06_score_entry`, `07_scorecard`) | — | — | Automated |
| Speak Yardage (Phrase & Audio Session) | `YardagePhraseTests` | `test02_...` (`08_speak_listen`) | — | Bluetooth HFP/A2DP routing to real Meta Ray-Ban speakers requires real glasses | Automated (Phrase + Sim Audio) |
| Listen / Voice Scoring ("ParBuddy" Wake) | `GlassesVoiceAndRecapTests` | `test02_...` (`08_speak_listen`) | — | Live microphone + Speech Recognition on-device requires physical iPhone / glasses mic | Automated (Parser + UI State) |
| POV Clips, Shot Tracer & Recap Reel | `ShotTracerMathTests`, `ShotTracerPhysicsTests`, `ShotTracerExportTests`, `GlassesVoiceAndRecapTests` | `test02_...` (`09_shot_clip_tracer` via synthetic demo clip) | — | Real Meta glasses camera stream requires paired Ray-Ban Display hardware | Automated (Synthetic Video) |
| Friends, Live Feed, Push & Sign in with Apple | `SocialTests`, `social.test.ts` | Tab navigation verified | Worker unit tests | Sign in with Apple sheet & APNs delivery require physical iOS device | Unit + Worker Verified |
| Group Play & Side Games (Skins, Nassau, Stableford, Match Play) | `GroupPlayScoringTests`, `group.test.ts` | `test05_GroupPlaySettingsAndOfflineCourses` (`12_group_play_setup`) | Worker unit tests | Multi-device live group sync requires 2 physical phones | Automated (Engine + UI) |
| Apple Watch App, Complication, Live Activity & Widgets | `WatchSyncCodecTests` | Targets built in CI (`ParBuddyWatch`, `ParBuddyWidgets`, `ParBuddyWatchWidgets`) | — | WatchConnectivity live sync & Lock Screen Live Activity require physical iPhone + Apple Watch | Build + Codec Verified |
| Offline Course Download | `OfflineCourseStoreTests` | `test05_...` (`13_offline_courses`) | — | Airplane-mode field test requires physical iPhone | Automated |
| Glasses Controls, Mock HUD, Sleep/Wake & Fallback Buttons | `GlassesInputMappingTests`, `GlassesDisplayPolicyTests` | `test04_GlassesTabMockHUDAndDiagnostics` (`10_glasses_tab_hud`) | — | Real Meta DAT Display + Inputs + Neural Band require physical Ray-Ban Display glasses (Corey's device) | Automated (Mock Bridge) |
| Remote Diagnostics, Instant Logs, Streaming, Crash Breadcrumbs & Checklist | `DiagnosticsUploadTests`, `PairingDiagnosticsTests`, `diagnostics.test.ts` | `test02_...` (overflow menu), `test04_...` (`11_glasses_diagnostics`), `test05_...` (`14_settings`) | `POST /v1/diagnostics`, `GET /v1/admin/diagnostics`, `DELETE /v1/admin/diagnostics/:id` | Shake gesture & MetricKit OS crash payloads require physical iPhone | Automated |
| History Delete & Settings | `HistoryDeletionAndOnboardingTests`, `RoundStoreTests` | `test02_...` (`15_history_delete`), `test05_...` (`14_settings`) | — | — | Automated |
