# CodePhantom App

The CodePhantom Technologies mobile platform — Android-first, iOS-ready
Flutter app for Scanner setups, Signals, EA monitoring, Client
administration, Licence management and Notifications.

## Current state

Sign-in and account flows, scanner, signals and read-only EA monitoring use the
real backend. Notifications, client administration and licence administration
still use mock services. See [`CURRENT_STATE.md`](CURRENT_STATE.md) for the
status of each module (dated 27 September 2026).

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

## Mock login accounts (mock mode only)

For tests and demos in mock mode; these are not real accounts.
Shown in-app on the login screen too. **Never use this pattern for real
credentials.**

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
