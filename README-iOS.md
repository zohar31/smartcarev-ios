# SmartCarEV — iOS app

Native WKWebView wrapper for the SmartCarEV web app, built **without a Mac** on a
GitHub Actions macOS runner and uploaded to TestFlight / the App Store via an
App Store Connect **API key** (no Apple ID password in CI).

- Bundle ID: `com.smartcarev.app`  ·  Display name: **SmartCarEV**
- Loads: `https://app.smartcarev.com/m/?platform=ios` (login-only)
- Native: phone-GPS geolocation bridge, external links (Waze/Maps/tel) open outside,
  pull-to-refresh, offline page. (Push/APNs is a planned v1.1 — not in this build.)
- Build system: **XcodeGen** (`project.yml`) → the `.xcodeproj` is generated on CI, not committed.

## Mirrors the Android wrapper
Same host, same `AppBridge` surface (`version()`, `platform()`, `requestLocationPermission()`),
same external-link handling, same offline screen. The web app serves the identical UI.

---

## One-time setup AFTER the Developer Program membership is ACTIVE

Enrollment is paid/submitted (ID `6QZ6B66R3B`); wait for Apple's activation email, then:

### 1. Create the app record (App Store Connect → Apps → +)
- Platform: iOS · Name: **SmartCarEV** · Primary language: English (U.S.)
- Bundle ID: `com.smartcarev.app` (register it first under Certificates, IDs & Profiles → Identifiers if not offered)
- SKU: `smartcarev-001`

### 2. Create an App Store Connect API key
Users and Access → **Integrations** → App Store Connect API → **Generate API Key**
- Access: **Admin** (needed so CI can create the distribution certificate/profile)
- Download the **`.p8`** (shown once!) and note the **Key ID** and **Issuer ID**.

### 3. Find your Team ID
Membership page (developer.apple.com/account) → the 10-character Team ID.

### 4. Add the GitHub repo secrets
Repo → Settings → Secrets and variables → Actions → New repository secret:
| Secret | Value |
|---|---|
| `ASC_KEY_ID` | the API Key ID |
| `ASC_ISSUER_ID` | the Issuer ID |
| `ASC_KEY_P8` | the full contents of the `.p8` file (paste `-----BEGIN PRIVATE KEY----- …`) |
| `DEVELOPMENT_TEAM` | the 10-char Team ID |

### 5. Build → TestFlight
Actions tab → **iOS TestFlight** → Run workflow. The runner generates the project,
builds, signs via the API key, and uploads to TestFlight (processing ~5–15 min).

### 6. App Store listing & submit
- Screenshots: iPhone 6.7" (from the live app).
- Description HE+EN (reuse the Google Play copy).
- Privacy policy URL: `https://smartcarev.com/privacy.html`
- **Demo account for the reviewer:** `demo@smartcarev.com` / `z1234567`
- **Review notes (App Review):**
  > SmartCarEV is a companion app for a cellular OBD-II telematics device installed in the
  > user's electric vehicle. After signing in, the app shows live battery %, range, charging
  > status/ETA, trips and the vehicle's location (using the phone's GPS for nearby features).
  > Accounts and any purchase are handled on our website, not in the app. Use the demo
  > account above to review all features without hardware.

---

## ⚠️ Web-app TODO (Apple 3.1.1 — login-only)
The app loads `…/m/?platform=ios`. The web app MUST hide every **signup / pricing / payment /
"buy a dongle"** link when `platform=ios` (or `window.SCEV_PLATFORM === "ios"`), leaving only
sign-in. Apple rejects apps that link out to external purchase flows. (Handled server-side in
`appsite` — do before the first submission.)

## Build locally on a Mac (optional alternative)
```bash
brew install xcodegen fastlane
xcodegen generate
open SmartCarEV.xcodeproj   # set your team, Product > Archive
```

## Files
- `project.yml` — XcodeGen spec
- `App/` — Swift sources, `Info.plist`, `Bridge.js`, assets, launch screen
- `fastlane/Fastfile` — build + TestFlight upload
- `.github/workflows/ios.yml` — CI (manual trigger)
