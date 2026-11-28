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
  - Tap **?** in onboarding or in Settings under Goal, About you, and Schedule to see how Gulp worked out your numbers.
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
  - On iOS 26 and later, Gulp schedules a local Live Activity for the next reminder. The whale and suggested amount appear in the Dynamic Island, and the expanded view and Lock Screen show progress and a **Done** button that logs the suggested amount. Tapping anywhere else opens Gulp’s Add water sheet with that amount ready, like tapping the reminder.
  - After two minutes, the Live Activity goes quiet and hides **Done**. Gulp removes expired activities the next time it runs. Later reminders still arrive as notifications while Gulp waits for its next opportunity to schedule an activity.
  - On iOS 18–25, the Live Activity starts only if the reminder arrives while Gulp is in the foreground. It goes quiet after two minutes and Gulp dismisses it if the app is still running.
  - **Settings → Reminders → Schedule → Show in Dynamic Island** controls the Live Activity on iOS 26 and later. It’s on by default.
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
- **Deepglow** (`Gulp/Deepglow/`), a one-thumb dive game. Tap the whale on Today three times, then "Play a game?".
  - Gulp dives from a sunlit reef through the twilight into the midnight zone. Drag to swim, flick to dart, tap to glow. Chains of sea sparkle keep its light up; pufferfish, seahorses, moon jellies, octopuses, gulper eels and anglerfish each react to it. The pitch is `docs/deepglow/1-pitch.md`.
  - It's 3D (RealityKit), with photoscanned rocks and models in `Gulp/Deepglow/Art` (about 24 MB). Every sound is synthesised in code.
  - It's offline and gives nothing in the water tracker. Glowseeds brought home and creatures met are kept in `UserDefaults` (`deepglow.*`) for the home reef, which is still to come.
  - The ✕ leaves the dive and the speaker turns its sound off. A reminder's log sheet pauses it.
  - On the way in, the sea rises slowly up Today and darkens into the dive's own blue, with its light rays (`Gulp/Views/DiveCurtain.swift`). A little whale in the middle fills with water as each of the ten models loads, over "Diving in…" and a percentage. When all are in, the sea clears and the little whale glides into Gulp's place. Each model load holds the main thread for a few hundred milliseconds (RealityKit loads on it), so the little whale is Core Animation (`Gulp/Views/DiveLoader.swift`) and keeps moving through those stalls, the sound cues are synthesised off the main thread, and the dive starts only once it's all in. A ✕ on the sea, where the game's own ✕ sits, leaves at any point on the way in. The loaded models and the synthesised sounds are kept for the rest of the session (and let go on a memory warning), so a second dive is in within about a second; only the first one after launch waits for them.
  - Debug builds only: a tuning sheet (the sliders button), the end-of-dive details, and launch arguments for testing:
    - `-openGame 1` opens the game at launch.
    - `-startZone 1` or `2` starts in the twilight or the midnight zone.
    - `-chunk <name>` puts that chunk first in the midnight zone (with `-startZone 2`); the names are in `Course.swift`.
    - `-autopilot 1` plays whole dives by itself in fast-forward (`-autopilotSpeed 1` to watch at normal speed) and prints an `[Autopilot]` line per dive; `-autopilot 2` only swims.
    - `-checkCourses 200` builds 200 random dives and checks each has a safe way down.
  - It replaced Sunbreak Run.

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

Add `-liveActivityTestIn60` in a Debug build to queue a 250 ml reminder for one minute after launch. Allow notifications if prompted.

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
| `Gulp/Deepglow/` | Deepglow, the dive game: simulation, RealityKit stage, sound, and its 3D art |
| `GulpWidget/` | WidgetKit extension with interactive add buttons |
| `GulpWatch/` | watchOS app |
| `Config/` | Info.plists, entitlements, xcconfigs (secrets gitignored) |
| `backend/` | Cloudflare Worker and static site |
| `docs/` | App Store release guide and screenshots |

The launch screen (`UILaunchScreen` in `Config/Gulp-Info.plist`) is just Today's background (`LaunchBackground`), so a cold start never flashes white. Over the same colour, the app opens with `Gulp/Views/OpeningWhale.swift`: a little whale peeks up from the bottom, darts across, peeks down from the top right, then swims into its place on Today, growing to full size, and Today fades in round it. It plays once per cold start (not over a reminder's log sheet, nor with Reduce Motion), takes about three seconds, and a tap skips it. It's Core Animation, so it stays smooth while the app finishes starting.
