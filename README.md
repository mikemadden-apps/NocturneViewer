# Nocturne Viewer

An iPhone version of the Glucose Patterns dashboard, reading from your
Nocturne site. Pick 3, 7, 14, 30 or 90 days and it shows:

- A one-line summary, plus time in range (70–180), tight range (70–140),
  below 70 / below 54, average glucose, GMI, estimated A1C, CV, and readings received
- Time in ranges bar (below 54, 54–69, 70–140, 141–180, 181–250, above 250)
- Daily profile (median, 25–75th and 5–95th percentiles by half hour)
- Total daily insulin: Trio basal counted in whole 0.05 U pod pulses, scheduled
  basal when no Trio temp was running, automatic boluses, and your boluses
- When lows start (episodes below 70 by starting hour)
- Time in range by day, total daily carbs
- Each day's glucose trace, and gaps of an hour or more

The calculations are a direct port of the dashboard's, so the two should agree
on the same data. Touch any chart for details. Pull down to refresh.

Your Nocturne address and token are entered on the phone. The token is stored
in this iPhone's Keychain (never synced) and is only sent to your Nocturne site.

## Install with TestFlight (GitHub Actions)

This uses the same signing setup as your Trio Browser Build: the six secrets
`TEAMID`, `GH_PAT`, `FASTLANE_KEY_ID`, `FASTLANE_ISSUER_ID`, `FASTLANE_KEY`,
`MATCH_PASSWORD`, and your existing `Match-Secrets` repository.

1. **Secrets.** Add the same six here under **Settings → Secrets and variables →
   Actions**, as repository secrets. Secrets set on your GitHub organization
   don't reach a private repo like this one on GitHub's free plan, and secrets
   on your Trio repo aren't shared. Use the same `MATCH_PASSWORD` as Trio, and
   paste the whole `.p8` file, `BEGIN` and `END` lines included, as `FASTLANE_KEY`.
2. **Actions → 1. Add identifier → Run workflow.** Registers the bundle ID
   `com.<TEAMID>.nocturneviewer` and makes its App Store profile.
3. **App Store Connect → Apps → + → New App.** Platform iOS, any name (for
   example "Nocturne Viewer"), bundle ID `com.<TEAMID>.nocturneviewer`, any SKU,
   Full Access. Same as you did once for Trio.
4. **Actions → 2. Build to TestFlight → Run workflow.** About 10 minutes. The
   build then appears in TestFlight once Apple finishes processing it.
5. In App Store Connect → the app → **TestFlight**, add yourself to an internal
   testing group (once). Install from the TestFlight app on your phone.

Run step 4 again whenever you want a new build. TestFlight builds expire after
90 days.

**0. Check build** runs on every push and compiles the app without signing, so
code errors show up without using a TestFlight build.

## Set it up on the phone

1. In Nocturne: **Settings → Connectors & Apps → API Tokens → Create token**,
   label it "iPhone viewer", read access to health data.
2. In the app, tap the gear, enter `https://your-name.nocturne.run` and the
   token, then **Save & test connection**.

### How it signs in

It isn't documented which way Nocturne accepts a token for reads, so the app
tries a SHA-1–hashed `api-secret` header (what Trio sends), then
`Authorization: Bearer`, a v2 JWT exchange, and a `?token=` URL parameter, and
remembers whichever works. "Save & test" says which one connected.

## Build locally instead (Mac with Xcode 26)

`brew install xcodegen`, then `xcodegen generate` in this folder, open
`NocturneViewer.xcodeproj`, pick your team under Signing, and run on your phone.
