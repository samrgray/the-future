# The Future

A month-view calendar for iOS that reads Google Calendar.

- Continuous vertical scroll through months, with alternating month shading
- Event titles shown in each day; multi-day and all-day events drawn as bars across their days
- Pinch to make weeks taller or shorter (remembered between launches); taller weeks show more events, and any that don’t fit become “+N more”
- Tap an event for a details pane: time, calendar, location (opens Maps), video link, guests and responses, notes, and a link to the event in Google Calendar
- Tap a day or “+N more” for that day’s full list
- Choose which calendars to show (defaults to the ones checked in Google Calendar)
- Events are cached on the device, so the app opens instantly and works offline

Requires iOS 18. Signs in with read/write Calendar access; creating and editing events is next.

## Setup

### 1. Google Cloud (about 5 minutes)

1. Go to https://console.cloud.google.com and create a project (or reuse one).
2. **APIs & Services → Library**: enable **Google Calendar API**.
3. **Google Auth Platform → Branding / Audience**: set up the consent screen as **External**.
   - While the app is in **Testing**, add your Google account under **Test users**. Google expires sign-ins for Testing apps after 7 days.
   - To stay signed in, click **Publish app** to move it to **In production**. Without verification you’ll see an “unverified app” warning once when signing in, which is fine for personal use.
4. **Data Access**: add the scope `https://www.googleapis.com/auth/calendar` (read and write).
5. **Clients → Create client** → type **iOS**, bundle ID `com.samrgray.thefuture`. Copy the client ID (ends in `.apps.googleusercontent.com`).

### 2. The client ID

Put the client ID in `Config.xcconfig`:

```
GOOGLE_CLIENT_ID = 1234-abcd.apps.googleusercontent.com
```

An iOS client ID isn’t a secret (it ships inside the app), so it’s fine to commit.

### 3. TestFlight

Every push to `main` builds on GitHub’s Macs (`.github/workflows/ios.yml`). It always compiles; it uploads to TestFlight once these are in place:

1. In App Store Connect, create an app with the bundle ID `com.samrgray.thefuture`.
2. In this repo’s **Settings → Secrets and variables → Actions**, add the same four secrets Ligatures uses: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (the whole .p8 file) and `APPLE_TEAM_ID`.

Build logs are pushed to the `ci-logs` branch.

### Building locally

The Xcode project is generated from `project.yml`:

```
brew install xcodegen
xcodegen
open TheFuture.xcodeproj
```

## How it works

| File | Role |
| --- | --- |
| `GoogleAuth.swift` | OAuth with PKCE via `ASWebAuthenticationSession`; refresh token in the Keychain |
| `GoogleCalendarAPI.swift` | Calendar list, event colors, and events (recurring events expanded) |
| `EventStore.swift` | Fetches events in three-month chunks around the scroll position, indexes them by week, caches to disk |
| `MonthScrollView.swift` | The scrolling month, toolbar, sheets |
| `PinchRecognizer.swift` | UIKit pinch, so pinching doesn’t block scrolling |
| `WeekRow.swift` | Lays out one week: lanes, bars, “+N more” |
| `EventDetailView.swift` | The event details pane |
