# Gulp

An iPhone water tracker. Its mascot is an animated droplet that fills up and gets happier as you drink.

Releasing it: see [docs/AppStore.md](docs/AppStore.md). It covers costs, listing text, privacy answers and steps.

## Features

- **Siri**
  - "Hey Siri, **Record Water**" logs your default amount (1 L out of the box; change it in Settings → Siri). "Record water in Gulp" works too.
  - "**Record 500 ml of water**", "Record half a litre of water", "Log 1.5 L of water": common amounts from 100 ml to 2 L, said in ml or litres.
  - "**Record a custom amount of water**": Siri asks how much and understands any volume ("330 ml", "1.5 litres").
  - "Hey Siri, **Check Gulp**" reads back today's total.
  - None of these open the app.
  - "Water" is registered as an alternative app name (`INAlternativeAppNames` in `Config/Gulp-Info.plist`), so "…of water" matches a `\(.applicationName)` phrase.
  - App Shortcut phrases can only contain enum or entity parameters, so the spoken amounts are the `WaterAmount` enum. Anything else goes through the custom-amount shortcut.
- **Personal goal**
  - Built from height, weight, age, sex, activity, climate and pregnancy.
  - Roughly 33 ml/kg (30 ml/kg if 65+), using adjusted body weight when BMI > 30, plus extras. Clamped to 1.5–5 L.
  - You can also set the goal manually. It's a general estimate, not medical advice.
- **Smart goal**
  - *Hot-day boost*: today's maximum "feels like" temperature from Apple WeatherKit, at most every 3 hours, using approximate location rounded to about 1 km. Adds +250 / +500 / +750 ml at 26 / 30 / 35 °C. The Apple Weather mark and legal link are shown wherever the temperature is.
  - *Apple Health*: each drink is saved as Dietary Water. Height and weight can be imported. Exercise minutes add about 12 ml per minute, capped at 1.5 L.
- **Reminders**
  - Every 3 hours from 8 AM to 10 PM by default; interval and hours are configurable.
  - Each reminder says how much to drink: what's left of today's goal split across the remaining reminders.
  - A reminder nobody acted on counts as not drunk, so the next one asks for a bit more (never over 1 L, and still less before bed).
  - Only the latest reminder stays in Notification Center. iOS doesn't run the app when a reminder fires, so older ones go the next time Gulp or its widget gets to run. Opening Gulp, logging a drink or answering a reminder clears them all.
  - *Smart timing* skips a reminder if you drank in the last 45 minutes. It adds a catch-up nudge when you fall behind and asks for less in the two hours before bed.
  - Long-press a reminder for **Done**, **I drank a different amount…**, **Open Gulp** or **Snooze 30 min**.
  - Tapping a reminder opens the "How much did you drink?" sheet.
- **Gulp AI** (optional, off until the user agrees to a consent prompt)
  - Cloudflare Workers AI writes fresh reminder messages a few times a day, through the Gulp server.
  - Only the day, reminder times, progress %, goal, streak and a hot-day flag are sent. Never Health data, location or body details.
  - When it's off, or the day's free AI allowance is used up, Gulp uses its built-in messages.
- **Update toast**
  - Opening Gulp when the App Store has a newer version shows "A new Gulp is out · Update", at most once a day. Up to date or offline, nothing shows.
  - It compares the version number (MARKETING_VERSION), not the build number, using Apple's public lookup. Only the bundle ID and region are sent.
- **Widgets**
  - Small and Medium Home Screen widgets, with interactive "+ amount" buttons.
  - Lock Screen widgets: circular, rectangular and inline.
- **Apple Watch**
  - Mascot, today's progress and quick-add buttons, plus a Digital Crown custom amount.
  - Syncs with the phone via WatchConnectivity.
- **Fun bits**
  - One or two slow bubbles drift up the home screen, scroll with it, and magnify whatever they pass over (`Gulp/Views/BubbleLens.swift`). They're turned off with Reduce Motion.
  - Mascot moods, confetti at the goal, a streak counter and a weekly chart (tap a day to see its total).

Requires iOS 18+ and watchOS 11+. There are no accounts. Drinks and body details stay on the device, in the `group.com.hamsa.gulp` App Group. `Shared/PrivacyInfo.xcprivacy` is the privacy manifest; it ships in the app, widget and watch app.

## Run on your iPhone

1. Copy `Config/Secrets.example.xcconfig` to `Config/Secrets.xcconfig` and set `GULP_API_TOKEN`.
   - It must match the Worker's `APP_TOKEN`.
   - The file is gitignored.
   - Leave it empty to build without Gulp AI.
2. Open `Gulp.xcodeproj` in Xcode, signed in with your Apple ID (team `885FNH3Y73`).
3. Pick your iPhone as the run destination and press ⌘R.

WeatherKit needs the WeatherKit capability *and* App Service on the App ID; see [docs/AppStore.md](docs/AppStore.md). Without them the hot-day boost quietly does nothing.

## Simulator

```sh
xcodebuild -project Gulp.xcodeproj -scheme Gulp \
  -destination "platform=iOS Simulator,name=iPhone 18 Pro" \
  -derivedDataPath build/dd build
```

To fill the app with a believable week (Debug builds only): `xcrun simctl launch booted com.hamsa.gulp -seedDemoData`.

## Backend: gulp.the-dev.uk

`backend/` is a Cloudflare Worker. It does two things:

- Serves the public website from `backend/public`: landing, privacy, support and 404 pages.
- Serves `POST /api/reminder-copy`:
  - Checks the app's bearer token.
  - Rate-limits requests.
  - Asks Workers AI (`AI_MODEL`) for reminder messages, returned as JSON.
  - Drops any message without `{amount}`.

**It never bills.** Workers AI includes 10,000 neurons a day for free. The Worker records each request's neurons (from token usage) in KV and stops at `DAILY_NEURON_CAP` (9,000) until 00:00 UTC. If you change `AI_MODEL`, update `NEURONS_PER_M_INPUT` and `NEURONS_PER_M_OUTPUT` from `npx wrangler ai models list`.

Deploy:

```sh
cd backend
npx wrangler kv namespace create gulp-usage   # once; paste the id into wrangler.jsonc
npx wrangler secret put APP_TOKEN            # same value as GULP_API_TOKEN
npx wrangler deploy
```

## Layout

| Path | What |
| --- | --- |
| `Shared/` | Models, `WaterStore` (App Group, shared by app, widget, Siri, Watch), `HydrationCalculator`, theme, mascot illustrations, privacy manifest |
| `Gulp/` | iOS app: views, App Intents, reminders, services (Health, WeatherKit boost, Gulp server, Watch sync) |
| `GulpWidget/` | WidgetKit extension with interactive add buttons |
| `GulpWatch/` | watchOS app |
| `Config/` | Info.plists, entitlements, xcconfigs (secrets gitignored) |
| `backend/` | Cloudflare Worker and static site |
| `docs/` | App Store release guide and screenshots |
