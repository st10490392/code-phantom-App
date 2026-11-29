# CodePhantom App

The CodePhantom Technologies mobile platform — Android-first, iOS-ready
Flutter app for Scanner setups, Signals, EA monitoring, Client
administration, Licence management and Notifications.

**Current state:** the app talks to the real CodePhantom backend
(`code-phantom-backend`, Railway) — real auth, licensing, device binding,
Scanner, Signals, EA monitoring/control and Notifications — plus the native
Android/iOS platform projects. Environment selection comes from the build
(`--dart-define=APP_ENV=…`), never from a customer-visible switch; staging
builds point at the staging deployment and staging's paper signals gateway.
See [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for the module map and the
phase roadmap.

## Owner-invited access and the EA Control Centre

- **Owner License Key Generator** (`/licences`) issues ADMIN-sourced keys from
  the real plan catalog — `signals_starter` ("Signals Only · Friends &
  Family"), `ea_only`, `signals_standard`, and the non-sold `internal_full`
  ("Full Access · internal"). ADMIN issuance involves no payment, so an
  invited friend/family device activates exactly like a paid customer's:
  server-side entitlement + device checks stay authoritative, and the app never
  grants itself anything. Keys are copyable/shareable and shown once; the
  server stores only a hash.
- **EA Control Centre** (`/ea/trading`) enrols an EA-tracked MT5 account
  (label, account ID, broker server, risk mode/%) and issues audited commands
  (`RESUME_TRADING`, `PAUSE_TRADING`, `EMERGENCY_STOP`) that the VPS-side EA
  executes. The app never contacts MT5 or a broker directly, and every call
  still requires the `EA` entitlement plus `ea.control` authorization.
  `/ea` is the read-only monitor (heartbeat, balance/equity/floating P&L, open
  trades). Daily-loss and max-drawdown caps are advisory in-app values; the
  backend registration schema has no cap columns yet.

## Verified build status

Every commit on this branch is verified against Flutter 3.47.5 stable:

- `flutter pub get` — resolves cleanly.
- `flutter analyze` — **0 issues.**
- `flutter test` — **257 passing, 1 skipped** (permissions, mock auth,
  scanner/signal workflows, licence logic, gateway DTO fail-closed parsing,
  EA control commands, owner key issuance, navigation/route guards).
- `android/` and `ios/` platform projects are committed.

Release builds are signed only when CI supplies `android/key.properties` from
the GitHub Environment secrets; a local release build falls back to the debug
key and is therefore installable but never publishable.

## First-time setup

1. Install Flutter (stable channel) — see
   [flutter.dev/docs/get-started/install](https://docs.flutter.dev/get-started/install).
   Verify with:
   ```bash
   flutter doctor
   ```
2. From the repo root, fetch dependencies:
   ```bash
   flutter pub get
   ```
3. Run static analysis:
   ```bash
   flutter analyze
   ```
4. Run the test suite:
   ```bash
   flutter test
   ```
5. Run the app (with an emulator/device connected, or `-d chrome` for a
   quick UI check):
   ```bash
   flutter run
   ```

## Mock login accounts (development only)

Shown in-app on the login screen too. **Never use this pattern for real
credentials** — Phase 2 replaces `MockAuthService` with a real backend.

| Role | Email | Password |
|---|---|---|
| OWNER | `owner@codephantom.dev` | `owner123` |
| ADMIN | `admin@codephantom.dev` | `admin123` |
| TRADER | `trader@codephantom.dev` | `trader123` |
| SCANNER_CLIENT | `scanner.client@codephantom.dev` | `client123` |
| SIGNAL_CLIENT | `signal.client@codephantom.dev` | `client123` |
| EA_CLIENT | `ea.client@codephantom.dev` | `client123` |
| INTERNAL (sample tester) | `friend@codephantom.dev` | `internal123` |

## Available roles

`OWNER`, `ADMIN`, `TRADER`, `SCANNER_CLIENT`, `SIGNAL_CLIENT`, `EA_CLIENT`,
`INTERNAL`. Roles set a **default** permission set only — actual access is
governed per-user by an independent `PermissionSet` (see
[`docs/ARCHITECTURE.md` §5](docs/ARCHITECTURE.md#5-role--permission-model)).
This is what lets two users with the same role have different module access.

## Project structure

```
lib/
  core/        theme, routing, storage, permissions, shared widgets, utilities
  features/    auth, dashboard, scanner, signals, ea, clients, licences,
               notifications, settings — each with data/domain/presentation
test/          unit + widget tests mirroring lib/'s structure
docs/          ARCHITECTURE.md (the full Phase 1 proposal)
assets/brand/  logo.png, mark.png (copied from code-phantom-website)
android/, ios/ native platform projects (generated via `flutter create .`)
```

See [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) for the full rationale,
data models, and service interfaces.

## How mock services work

Every module talks to an **interface** (e.g. `ScannerService`,
`SignalService`, `EAService`, `ClientService`, `LicenceService`,
`NotificationService`, `AuthService`), never to JSON or a mock class
directly. Widgets depend on Riverpod providers (`lib/features/*/presentation/
*_providers.dart`), which currently resolve to a `Mock*Service`
implementation seeded with realistic in-memory data and simulated network
delay.

Scanner setups, signals, EA account data, clients, licences and
notifications are all backed by `StreamController`-based mocks, so the UI
already behaves like it's receiving live updates (approve a setup, watch it
move out of the Pending tab; generate a licence, watch it appear in the
list).

## Where future API integrations go

Nothing in `lib/features/*/presentation/` or `lib/features/*/data/*_service.dart`
(the interfaces) should need to change. Phase 2+ work is:

1. Implement `Api<X>Service implements <X>Service` per module using `dio`
   (not yet a dependency — add it when this work starts) inside each
   module's `data/` folder, next to the existing mock.
2. Swap exactly one line per module — the `Provider<XService>` in
   `*_providers.dart` — from `MockXService()` to `ApiXService(apiClient)`.
3. Everything above the service layer (repositories, if introduced, and all
   presentation code) is untouched.

Roadmap from the brief:
- **Phase 2** — real CodePhantom backend (auth, clients, licences, notifications).
- **Phase 3** — connect CPT Scanner (external engine; strategy logic stays in that product, never here).
- **Phase 4** — connect CodePhantom EA (external engine on a VPS; no execution logic here).
- **Phase 5** — WhatsApp Business publishing (`WhatsAppSignalPublisher` placeholder already exists in `lib/features/signals/publishing/`).

## Building an Android debug APK

```bash
flutter build apk --debug
```
Output: `build/app/outputs/flutter-apk/app-debug.apk`

## Building an Android release APK (later)

Requires a signing config first (`android/key.properties` + a keystore —
**never commit either**; both are already covered by `.gitignore`). Once
configured:

```bash
flutter build apk --release
```
Output: `build/app/outputs/flutter-apk/app-release.apk`

For Play Store distribution, prefer an app bundle instead:
```bash
flutter build appbundle --release
```

## Known gaps / explicitly out of scope for Phase 1

- No real network layer (`dio`) is wired in yet — see "Where future API
  integrations go" above.
- No push notifications (FCM) — `NotificationService` is stream-based
  specifically so this is additive later.
- Launcher icons are still Flutter's default asset — swapping in
  `assets/brand/mark.png` needs per-density icon generation
  (`flutter_launcher_icons` or manual export), not done yet.
- No tablet nav rail — `AppShell` currently renders the phone bottom-nav
  bar at every width; a `NavigationRail` breakpoint for tablets (mentioned
  in `docs/ARCHITECTURE.md` §6) is deferred.
- Not run in this environment: `flutter run` / `flutter build apk` against
  a real device or emulator — no Android SDK or Chrome installed in this
  sandbox. `flutter analyze` and `flutter test` **have** been run and pass
  (see "Verified build status" above).
- Licence keys are **visual mocks only** (`CPT-SCN-7F4K-92MQ-X81P` format) —
  never treat them as secure. Real key generation/validation must happen
  server-side.

## Security principles (see `docs/ARCHITECTURE.md` §8 for detail)

- No API secrets, licence-generation secrets, or broker credentials live in
  this codebase.
- Tokens (once real auth exists) go through `flutter_secure_storage`
  (`lib/core/storage/secure_storage.dart`), never `shared_preferences`.
- Permission checks in the UI (`PermissionGate`, route guards) are a UX
  convenience, not authorization. A real backend must always be the final
  authority — this is stated directly in code comments so it isn't
  mistakenly relied upon later.

---

## Project status update — 13 October 2026

Android RC15 (`1.0.1-rc2`, code 15) signed privately, [draft PR #22](https://github.com/st10490392/code-phantom-App/pull/22), 272 Flutter tests reported passing. Staging OWNER login and persistent phone-alert setting verified; one active Android push registration exists. **Real FCM delivery not yet verified.** A later staging test-button build was started, but final signing not confirmed. This default-branch README documents an early baseline, not all later draft-branch features.

## Mobile identity and licensing (Phase 1)

First launch selects Staging. Sign in through Railway at
`https://code-phantom-backend-staging.up.railway.app/api/v1`. New customers can
register, verify their email, and open **Licence & Access** from the dashboard or
Settings. Redeeming a Railway activation key binds the current installation.
The access screen shows the server's licence status, expiry, device authorization,
and effective entitlements. A server outage requires reconnection.

Owners use the **Owner License Key Generator** with a valid Railway plan code.
The API returns the activation key once. Issuance requires the owner role and
`licences.manage` on the updated Railway backend. Deploying that server change
requires separate approval. Existing licences and bindings remain in their
original stores.

To change identity environments, sign out, choose the destination on the
sign-in screen, then authenticate again. A trusted release configuration can
supply the public `PRODUCTION_IDENTITY_API_URL` as an HTTPS base ending in
`/api/v1`. With no approved production identity URL, production sign-in is
unavailable. The Android verification callback is `codephantom://auth-callback`
for staging and carries `?environment=production` for production. Check both
the Railway redirect allowlist and email-provider configuration before rollout.

The only staging trading account mapping is `verification_lab`. Production
trading assignments and the authorized Render integration are pending Phase 2.
The Phase 1 mobile paths perform no EA registration or broker dispatch.
Run `flutter analyze` and `flutter test` from this repository.
