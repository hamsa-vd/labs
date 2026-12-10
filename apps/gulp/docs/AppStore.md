# Releasing Gulp on the App Store

## What it costs

Nothing here costs more than what you already pay (the Apple Developer Program, and the-dev.uk). Every service is on a free allowance, and where an allowance can run out, the app degrades instead of billing.

| Service | What Gulp uses | Free allowance | When it runs out |
| --- | --- | --- | --- |
| Apple Developer Program | Signing, TestFlight, App Store, WeatherKit | Already paid | — |
| Apple WeatherKit | Hot-day boost (≤ 8 calls per user per day) | 500,000 calls / month, included in the membership | Calls fail and the boost is skipped. Apple only charges if you buy a WeatherKit plan. |
| Cloudflare Workers | gulp.the-dev.uk site + API | 100,000 requests / day (Free plan) | Requests fail; no charge on the Free plan |
| Cloudflare Workers AI | AI reminder messages (`@cf/google/gemma-4-26b-a4b-it`) | 10,000 neurons / day (~500 batches of messages) | The Worker stops at 9,000 (`DAILY_NEURON_CAP`) and the app uses built-in messages until 00:00 UTC. |
| Cloudflare KV | Today's AI usage counter | 1,000 writes / day | One write per AI request, so it stays under the cap |
| Cloudflare Email Routing | support@the-dev.uk → your inbox | Free | — |

⚠️ **Things that *would* cost money. Don't do these without deciding to:**

- **Workers Paid plan ($5/month).** On the Free plan, everything above simply stops at the limit. On the Paid plan, Workers AI past 10,000 neurons is billed at $0.011 per 1,000. The Worker's own cap stops it before then, but check *Workers & Pages → Plans* in the Cloudflare dashboard to see which plan you're on.
- **Raising `DAILY_NEURON_CAP` above 10,000**, or removing it.
- **Charging for the app, adding ads or in-app purchases.** Apple takes 15–30%, and nothing else here changes. (This is why the app moved off Open-Meteo, which is free only for non-commercial use.)
- **Going back to Gemini.** Google allows only its *paid* tier for apps used in the UK, EEA or Switzerland.

## 1. One-time setup (you)

1. **Cloudflare → the-dev.uk → Email → Email Routing**: turn it on and forward `support@the-dev.uk` to your inbox. The support and privacy pages link to it.
2. **Deploy the updated Worker** (Workers AI instead of Gemini, plus the new support page):
   ```sh
   cd apps/gulp/backend
   npx wrangler kv namespace create gulp-usage   # paste the printed id into wrangler.jsonc (USAGE)
   npx wrangler deploy
   npx wrangler secret delete GEMINI_API_KEY      # no longer used
   ```
   Then delete the key in [Google AI Studio](https://aistudio.google.com/apikey).
3. **Apple Developer → Certificates, IDs & Profiles → Identifiers → `com.hamsa.gulp`**:
   - *Capabilities*: HealthKit, App Groups (`group.com.hamsa.gulp`), WeatherKit.
   - *App Services*: WeatherKit. This one isn't added automatically.

   Xcode's automatic signing registers the rest once you're signed in.
4. **Xcode → Settings → Accounts**: sign in with the Apple ID on the paid team (`885FNH3Y73`).

## 2. Upload a build

1. In Xcode pick **Any iOS Device (arm64)** and run **Product → Archive**. Version 1.0 (build 1) is already set.
2. In the Organizer: **Distribute App → App Store Connect → Upload**. Each later upload needs a higher build number (`CURRENT_PROJECT_VERSION`).
3. The build appears in App Store Connect → TestFlight after processing (10–30 min). Try it on your phone through TestFlight first.

## 3. App Store Connect listing

**New App**: iOS · Name below · Primary language English (UK) · Bundle ID `com.hamsa.gulp` · SKU `gulp-ios`.

| Field | Value |
| --- | --- |
| Name (≤ 30) | Gulp: Water Tracker. “Gulp” alone is very likely taken; the home-screen name stays “Gulp”. |
| Subtitle (≤ 30) | Siri water log & smart nudges |
| Category | Health & Fitness (secondary: Lifestyle) |
| Price | Free |
| Age rating | 4+ (no objectionable content). Answer “No” to everything; “Health or wellness topics” is fine to tick. |
| Support URL | https://gulp.the-dev.uk/support |
| Marketing URL | https://gulp.the-dev.uk |
| Privacy Policy URL | https://gulp.the-dev.uk/privacy |
| Copyright | 2026 Hamsa Vardhan |

**Promotional text (≤ 170)**
> Say “Hey Siri, record 500 ml of water” and you're done. Gulp works out how much you need, reminds you through the day and cheers you on.

**Description**
> Meet Gulp, the little whale who fills up with water as you drink.
>
> LOG IN A SECOND
> • “Hey Siri, record water” or “I drank water” logs your usual amount, hands-free
> • “Record 500 ml of water”, “I drank half a litre of water”, or “Record a custom amount” and Siri asks how much
> • One-tap buttons, Home Screen and Lock Screen widgets, and Apple Watch
> • Logged one by mistake? Ungulp takes it back
>
> A GOAL THAT FITS YOU
> • Your daily goal from your height, weight, age, activity and climate
> • A healthy range, not just a target: Gulp gently warns you if you go well past it
> • Goes up on hot days (Apple Weather) and after workouts (Apple Health)
> • Or set your own
> • Tap ? next to any number to see how Gulp worked it out, with your own figures
>
> REMINDERS THAT HELP, NOT NAG
> • Every 3 hours by default, each telling you exactly how much to drink
> • Mark done, type a different amount or snooze, straight from the notification
> • Smart timing skips a reminder right after you drink and goes easy before bed
> • On iOS 26, each reminder also shows in the Dynamic Island and on the Lock Screen, with a Done button
> • Optional AI-written messages, so reminders never get stale
>
> NEVER BORING
> • A playful whale with moods, bubbles you can pop and a celebratory water spout at your goal
> • Deepglow: tap the whale three times to dive from a sunlit reef into the deep sea, chaining glowing plankton to keep your light
> • Original sounds and haptics, each one easy to switch off
> • Light, dark or follow your iPhone
> • Today, week, month and year charts of how you're doing
>
> PRIVATE BY DESIGN
> No account, no ads, no tracking. Your drinks and body details stay on your iPhone.
>
> Gulp gives general guidance, not medical advice. Follow your doctor's advice if you have a health condition.

**Keywords (≤ 100, comma-separated, no spaces)**
`water,hydration,drink,reminder,tracker,siri,intake,health,bottle,watch,widget,litre,daily,goal,habit`

**What's New** (1.0: “First release.”). For 1.1:
> Meet Deepglow! Tap the whale on Today three times, then “Play a game?”, and dive with Gulp from a sunlit reef down to the midnight zone. Chain glowing plankton to keep your light, and meet pufferfish, seahorses, moon jellies, octopuses, gulper eels and anglerfish on the way.
>
> Also new:
> • Gulp says hello with a little hide-and-seek when you open the app
> • On iOS 26, reminders also pop up in the Dynamic Island and on the Lock Screen for a couple of minutes. Tap Done to log your drink, or tap the whale to pick another amount
> • Tap ? next to your goal, daily max or reminder amount to see exactly how Gulp worked it out
> • Only your latest reminder stays in Notification Center, and a missed one carries into the next
> • Gulp lets you know when a newer version is on the App Store

### Screenshots

In `docs/screenshots/`, all made with the `-seedDemoData -seedDemoYear` launch arguments (Debug builds only):

- iPhone 6.3" (1206 × 2622): `1-home.png`, `2-week.png`, `3-log.png`, `4-settings.png`, `5-home-dark.png`. As of November 2026, App Store Connect's iPhone tab is "iPhone with Dynamic Island (medium display)" and only accepts 6.1"/6.3" sizes (1179 × 2556 or 1206 × 2622). It scales them for other iPhones.
- Apple Watch, "Series 12" tab (416 × 496): `watch-1.png`.
- Screenshots must have no alpha channel, or App Store Connect may reject them.

### App Privacy (“Data Collection”)

Answer **Yes, we collect data**, then:

| Data type | Used for | Linked to user | Tracking |
| --- | --- | --- | --- |
| Location → Coarse Location | App Functionality | No | No |
| Other Data → Other Data Types | App Functionality | No | No |

- *Coarse location* is the optional hot-day boost (rounded to about 1 km, sent to Apple WeatherKit).
- *Other data* is the optional AI messages (progress %, goal, streak and reminder times, sent to the Gulp server and Cloudflare Workers AI).
- Health data is **not** collected. It's read and written on-device only and never leaves the phone.

These answers match `Shared/PrivacyInfo.xcprivacy`.

### App Review Information → Notes

> Gulp has no login. Everything works offline except two optional features, both off by default:
> 1. Hot-day boost (Settings → Adjust my goal → Hot days) uses approximate location and Apple WeatherKit.
> 2. AI-written reminder messages (Settings → Gulp AI). Turning it on shows a consent prompt that names the data sent and the AI provider (Cloudflare Workers AI). No Apple Health data, location or personal details are ever sent to the AI.
>
> Siri: say “Record water in Gulp”, “Record 500 ml of water”, “I drank 500 ml of water” or “Record a custom amount of water”.
> Reminders: long-press a reminder notification for Done / different amount / snooze.
> Live Activity (iOS 26 and later): each reminder also appears in the Dynamic Island and on the Lock Screen for two minutes. Done logs the suggested amount; tapping elsewhere opens Gulp's Add water sheet. Settings → Reminders → Schedule → Show in Dynamic Island turns it off.
> Game: on the Today tab, tap the whale three times, then tap “Play a game?” to open Deepglow, an offline dive game. Drag to swim, flick to dart, tap to glow. The ✕ at the top right returns to Today. Nothing is bought or unlocked.
> Apple Health: optional. Saves drinks as Dietary Water and reads exercise minutes, height and weight to adjust the goal.

**Export compliance** is already answered in the app (`ITSAppUsesNonExemptEncryption = NO`, standard HTTPS only).

## 4. Submit

Add the build to version 1.0, fill in the above, then **Add for Review → Submit**. Review usually takes 1–3 days.

## Before each later release

- Bump `MARKETING_VERSION` (e.g. 1.1) and/or `CURRENT_PROJECT_VERSION`.
- If what the app sends anywhere changes, update `privacy.html`, `PrivacyInfo.xcprivacy` and the App Privacy answers together.
