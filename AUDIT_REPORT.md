# AgroFlow Project Audit — 16 Dec 2026

Scope: full repo walkthrough — secrets/security, broken code, unused code, build/CI correctness. Every critical finding below was verified by reading the file directly, not just by static scan. Secret values are partially masked here; full values are present in the repo.

---

## 1. CRITICAL — Security

### 1.1 Hardcoded API keys (committed, present in every git commit)
| Key | File(s) | Line(s) |
|---|---|---|
| Google Gemini key `AIzaSyC2qx…Cl8` | `lib/services/ai_analysis_service.dart` | 12–14 |
| Same key duplicated ×3 (Google Vision) | `lib/services/ai_crop_doctor_service.dart` | 49–51, 265–267, 388–390 |
| OpenWeatherMap key `521524a9…862a` | `lib/services/weather_service.dart` | 10 |
| Firebase web API key `AIzaSyC5Qc…YKM` | `web/firebase-config.js`, `web/index.html` | 10 / 27 |

The Gemini/Vision key and the OpenWeatherMap key are real client secrets sent as URL query parameters. They must be rotated and moved to `--dart-define`/Secret Manager (the functions code already shows the right pattern: `functions/src/genkit-sample.ts` uses `defineSecret("GOOGLE_GENAI_API_KEY")`). The Firebase web config is public-by-design, but it is only safe behind real security rules — which this project does not have (1.4).

### 1.2 Plaintext super-admin credentials in code and database
`lib/services/admin_setup_service.dart`:
- Lines 22–44: seeds two `superAdmin` accounts (`devbrian01@gmail.com`, `brianvocaldo@gmail.com`) with a shared plaintext password `'***REMOVED-ADMIN-PASSWORD***'` (comment: "Hardcoded password as requested") and `mustChangePassword: false`.
- Lines 60–66: writes those records verbatim to the public Firestore `admins` collection, so the password is stored unhashed in the database.
- Lines 87–107: `verifyAdminCredentials()` authenticates by direct string comparison (`adminData['password'] == password`); comment admits hashing is missing.
- Lines 119–127: `updateAdminPassword()` persists the new password unhashed.

Fix: move admin auth to Firebase Auth + custom claims, delete the `password` field from `admins`, rotate the password, purge it from git history.

### 1.3 Authentication bypasses (anyone can log in)
- `lib/auth/login_screen.dart` (~lines 49–53): password verification is explicitly skipped ("For demo purposes, we'll skip password verification"). Registration never stores a password (the `User` Hive model has no password field), so any registered email can be logged into with any password.
- `lib/screens/admin/admin_login_screen.dart` (~lines 221–230): comment says "Simple admin authentication - credentials removed for security", but the code accepts **any** email containing `@` plus any password of length ≥ 6 and navigates to `/admin_dashboard`. This bypasses `AdminService.authenticateAdmin()` entirely.

### 1.4 Firestore rules: test-mode template, and not even wired up
- `firestore.rules` (entire file) is Firebase's test-mode template: `allow read, write: if request.time < timestamp.date(2025, 8, 31)` — no auth check at all. That date has passed, so as deployed it now denies every client request (app silently runs on local Hive data). Before expiry it allowed anyone to read/write everything, including the plaintext admin passwords in `admins`.
- `firebase.json` contains only `hosting` and `functions` — no `firestore.rules` reference, so repo rules aren't deployed anyway. There is no `storage.rules` at all despite Firebase Storage being used (`firebase_storage` in pubspec, `getStorage` in `web/firebase-config.js`).

Fix: write real ownership-based rules (`request.auth != null && request.auth.uid == resource.data.userId`), add `firestore` and `storage` blocks to `firebase.json`, deploy.

### 1.5 Real Firebase Android config recoverable from git history
Current `android/app/google-services.json` contains placeholders only (verified), and is still git-tracked (so `.gitignore`'s entry for it is inert). The **real** file for project `agroflow-8227b` (project number `819492784366`, real `AIza…` android key) was committed in `5692074` ("Initial commit") and replaced with the dummy in `63a0ec7`. The real values remain recoverable from history. Rotate the Android and web keys, then rewrite history (git filter-repo/BFG) or treat the repo as permanently exposed.

### 1.6 Token storage hygiene
- `lib/services/meta_api_service.dart` persists Facebook/Instagram/WhatsApp access tokens in plain Hive boxes and sends them as `access_token` query/body params.
- `lib/services/hive_service.dart` opens all boxes unencrypted (no AES key). Use `flutter_secure_storage` or encrypted Hive for tokens.

### 1.7 Repo hygiene
- `node_modules/` is fully committed: **7,699 tracked files** (repo bloat + supply-chain visibility risk). Untrack it.
- `lib/services/marketplace_service.dart.bak` is tracked — delete.
- `.gitignore` ignores `lib/config/secrets.dart` — that interacts badly with 2.1 below.

---

## 2. CRITICAL — Broken code / things that cannot build or run correctly

### 2.1 Missing `lib/config/secrets.dart` breaks analyze/test/build
- `lib/config/app_config.dart` line 3 imports `package:agroflow/config/secrets.dart` and references `Secrets.openAIKey/firebaseKey/metaApiKey/makeWebhookUrl`.
- `lib/services/automation_service.dart` imports the same missing file and uses `Secrets.webhookSecret`, `Secrets.openWeatherApiKey`.
- The file does not exist, was never committed, and nothing generates it. Any `flutter analyze`, `flutter test`, or compile of those files fails. Both GitHub workflows therefore fail at their analyze/test/build steps.

Fix: provide a `secrets.dart` template + `String.fromEnvironment` loading, or delete the automation stack (see §3, it's dead code anyway).

### 2.2 Firebase initialization is broken end-to-end
- `lib/main.dart` lines 31–41: `Firebase.initializeApp()` with no `options` argument and no `lib/firebase_options.dart` anywhere. Failure is swallowed and the app continues; every later FirebaseAuth/Firestore call then throws at runtime instead of failing fast or routing to an offline shell. Also initializes Hive twice on the failure path.
- `android/app/google-services.json` is a placeholder (`your-project-id`, `YOUR_FIREBASE_API_KEY`, `YOUR_MOBILE_SDK_APP_ID`), so Android Firebase init can never succeed against the real project.
- Project-ID mismatch across configs: `.firebaserc` + `web/index.html` + `web/firebase-config.js` = `agroflow-8227b`; `firebase.json` hosting site = `agroflow-8227b-2b4a5`; google-services.json = placeholder; CI dummy = `agroflow-ci`. Nothing Android-side matches the web config.

### 2.3 Hive persistence: unregistered adapters and typeId collisions
`lib/services/hive_service.dart` registers only typeIds 0,1,2,3,6 and opens boxes crop_tasks/users/products/crop_data/settings. Consequences:
- `ProductType` (typeId 4) and `ListingType` (typeId 5) adapters are never registered, yet `Product` serializes those enums — writing/reading a Product from the local box throws once the app falls back to Hive (offline/hybrid storage path).
- `WateringSchedule` (typeId 7, `crop_data.dart`) never registered, same failure for `CropData` containing schedules.
- Inventory feature is broken end-to-end: `lib/screens/inventory_screen.dart` and `add_inventory_item_screen.dart` use `Hive.box<InventoryItem>('inventoryBox')`, but `InventoryItemAdapter` (typeId 4) is never registered and `inventoryBox` is never opened.
- Latent collisions: `Message`/`MessageType` use typeIds 6/7, colliding with live `CropData`/`WateringSchedule`; `Currency` typeId 10 collides with dead `AutomationResponse`; `InventoryItem` typeId 4 collides with `ProductType`; `admin_user.g.dart` adapters (13–18) are never registered. Registering any of these together throws "Duplicated typeId".

Fix: centralize typeId allocation, register 4/5/7 (or drop enum annotations in favor of `HiveField`-style int mapping), delete the dead model adapters.

### 2.4 CI workflows cannot succeed
`.github/workflows/main.yml` and `release.yml`:
- Both write a dummy `google-services.json` lacking required fields for google-services plugin 4.4.1 (no `mobilesdk_app_id` in client_info, no `project_number` in project_info) — the gradle parse fails before reaching the compile error from §2.1.
- Both create a GitHub Release for the same `v*` tag (main.yml tag-triggered step + release.yml workflow) — the second fails on conflict. Keep one.
- Deprecated invocation `flutter packages pub run build_runner` (use `dart run build_runner`).
- `test/widget_test.dart` tests a self-contained inline counter app and never imports `package:agroflow` — CI "tests" prove nothing about AgroFlow.

### 2.5 Android build config
- `android/app/src/main/java/com/dexterous/flutterlocalnotifications/` (`FlutterLocalNotificationsPlugin.java`, `NotificationStyle.java`) is a hand-written "fix" stub for `flutter_local_notifications` — a plugin that is **not in pubspec.yaml** (notifications use `awesome_notifications`). Nothing references these classes; `onMethodCall` returns `notImplemented()`. Delete the whole tree.
- Duplicate/conflicting plugin sources: `android/build.gradle` pins AGP 8.1.4 + google-services 4.4.1 while `android/settings.gradle.kts` resolves AGP 8.7.3 + Kotlin 2.1.0.
- Release builds fall back to the debug signing config when `android/key.properties` is absent (`android/app/build.gradle.kts` ~38–58), so CI release APKs are debug-signed — fine for artifacts, wrong for distribution.
- `applicationId`/namespace/MainActivity package are mutually consistent (`com.example.agroflow`) — not broken, but must change before Play Store release.
- `POST_NOTIFICATIONS` is not declared in the app manifest; scheduled task notifications (`notification_service.dart`) are the feature most at risk of silently not showing on Android 13+ — verify manifest merge output.

### 2.6 Data Connect + Functions are dead config that fails deploy
- `dataconnect/dataconnect.yaml` generates a dartSdk to `lib/dataconnect_generated` — that directory doesn't exist, the package isn't in pubspec, and nothing in lib/ imports it. The JS SDK outputs (`src/`, `functions/src/dataconnect-generated/`) exist but `functions/package.json` has no `@dataconnect/generated` dependency, and `functions/src/index.ts` is fully commented-out scaffolding while `genkit-sample.ts` imports genkit packages absent from package.json — `firebase deploy --only functions` fails.
- `firebase.json` has no `dataconnect` block, so `firebase deploy` never deploys the schema/connectors regardless.
- `dataconnect/example/queries.gql` mutations don't validate against `schema.gql` (e.g., `CreateTask` passes a hardcoded `farmId` while the schema models `farm: Farm!` as a relation). Nothing in the Flutter app consumes these queries.

### 2.7 Feature-level correctness gaps
- Voice input is advertised but absent: `speech_to_text` is commented out in pubspec; `ai_assistant_screen.dart` only has TTS output.
- Messaging has no entry point: `lib/screens/messaging/conversations_screen.dart` is unreachable; `ChatScreen` is reachable only from marketplace product detail.
- "Coming soon" stubs: `progress_tracker_screen.dart` (~206, 218), `admin_dashboard_screen.dart` (~299), `support_tickets_screen.dart` (~424).
- Catch-and-continue is the dominant error strategy (e.g., `main.dart`, `hive_service.dart`, all AI/weather services) — failures degrade silently to mock/fallback data, which can mask the expired rules/init breakage from ever being noticed.

---

## 3. Unused / dead code (28 of 102 lib files unreachable from `main.dart`)

Dead feature islands (never imported transitively by the entry point):
- Automation stack: `lib/screens/automation_screen.dart`, `lib/widgets/automation_widgets.dart`, `lib/services/automation_service.dart`, `lib/models/automation_response.dart` (+.g.dart)
- Traceability/blockchain: `lib/screens/traceability_screen.dart`, `lib/services/blockchain_traceability_service.dart`
- Climate adaptation: `lib/screens/climate_adaptation_screen.dart`, `lib/services/climate_adaptation_service.dart`
- Social hub: `lib/screens/social_media_hub_screen.dart` (959 lines, largest dead file)
- Inventory: `lib/screens/inventory_screen.dart`, `add_inventory_item_screen.dart`, `lib/models/inventory_item.dart` (+.g.dart)
- `lib/screens/view_tasks_screen.dart`, `lib/screens/messaging/conversations_screen.dart` (wire this one in rather than delete)

Superseded duplicates — delete:
- `lib/screens/home_screen_simple.dart` (duplicate `HomeScreen` class shadowing the real `home_screen.dart`)
- `lib/screens/dashboard_screen.dart` (+ its only dependency `lib/widgets/crop_tip_widget.dart`)
- `lib/screens/community_screen.dart` (duplicate of `screens/community/community_screen.dart`)
- `lib/services/marketplace_service.dart.bak`
- `lib/screens/marketplace/firebase_service.dart` (24-line orphan duplicating FirestoreService)
- `lib/screens/marketplace/view_marketplace_screen.dart`
- `lib/services/error_service.dart` (duplicate of live `error_handler_service.dart`)
- `lib/services/responsive_service.dart`, `lib/services/achievement_notification_service.dart`, `lib/widgets/referral_onboarding.dart` (its `show()` method is commented out)

Unused pubspec dependencies (verified against all lib/ imports): `google_generative_ai` (declared, imported nowhere — AI calls use raw http instead), `path_provider` (only transitive), `crypto` and `qr_flutter` (only used by dead files), `cupertino_icons`.

Unused imports in live files: `admin_user.dart` in `support_tickets_screen.dart:3` and `user_management_screen.dart:4`; `firebase_database` in `splash_screen.dart:8` (used only for a constructor param no caller passes).

Android leftovers: the entire `android/app/src/main/java/com/dexterous/` tree (see 2.5).

Repo-root clutter unrelated to the app: `dataconnect/`, `functions/`, `node_modules/`, `src/`, `templates/`, `scripts/`, `package.json`, and five shell scripts (`deploy_web.sh`, `run_chrome.sh`, `run_release.sh`, `serve_release.sh`, `test_navigation.sh`) plus status markdown files (`FINAL_STATUS.md`, `SUBMISSION_READY.md`, `GITHUB_ACTIONS_FIXES.md`).

Other notes: no TODO/FIXME markers exist in lib/; assets are clean (only `assets/icon/app_icon.png`, declared and used); all registered routes are actually pushed somewhere; the `/referral` route partially depends on the dead referral_onboarding push.

---

## 4. Priority fix order

1. **Rotate keys**: Gemini/Vision key (4 occurrences), OpenWeatherMap key, Firebase Android + web keys. Purge `***REMOVED-ADMIN-PASSWORD***` and the historical google-services.json from git history (filter-repo/BFG).
2. **Fix auth**: remove both login bypasses; move admin auth to Firebase Auth + custom claims; delete `admins/password` fields from Firestore; hash any locally stored credentials (or stop storing them).
3. **Deploy real Firestore/Storage rules** and wire them into `firebase.json`.
4. **Restore compilability**: create `lib/config/secrets.dart` (template + dart-define/env loading), regenerate a real `google-services.json` for `agroflow-8227b`, add `firebase_options.dart`, fail fast (or go offline-shell) when Firebase init fails instead of double-initializing Hive and continuing.
5. **Fix Hive**: register ProductType/ListingType/WateringSchedule adapters, resolve typeId collisions centrally, drop dead model adapters.
6. **Clean dead code**: delete duplicate screens/services, `.bak`, dexterous Java stubs, unused pubspec deps, and untrack `node_modules/`.
7. **Fix CI**: valid dummy google-services.json, single release workflow, real app tests, `dart run build_runner`.
8. **Decide Data Connect/Functions**: either wire them (deps, firebase.json block, valid mutations) or remove them.
