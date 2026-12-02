# FocusSignal — CS4261 MVP

Azure backend setup and current integration limitations: [backend/README.md](backend/README.md).

An iOS study-session prototype with two clearly labeled modes:

- **Demo:** three simulated selected-app attempts within five minutes show an in-app intervention. Productive apps and unselected apps do not count. Includes configurable attempt/window/cooldown settings.
- **Shortcuts experiment:** personal automations report selected-app opens. Choose **Every Open** (one reported open) or **Behavior Triggered** (three reported opens within five minutes); both arms use the same 60-second cooldown after a decision. FocusSignal does not display an overlay on top of, or block, the opened app.
- **Real device:** combined usage of individually selected apps reaches a configurable threshold (default 60 seconds) during a focus session (default 30 minutes). A Device Activity extension applies an Apple Managed Settings shield.

**Go Back** records the choice, closes the attempted app, and keeps the shield applied. On iOS 26.4 and later, **Continue** first asks for a reason through the shield’s submenu, then exempts only that app until the session ends. Older supported OS versions omit Continue rather than allow access without a reason; end the session in FocusSignal to lift the shield. The prototype registers one usage-threshold event per real session; it does not re-arm a five-minute allowance or detect real app switches. The system determines callback and shield timing; a shield may appear over an app already in use.

## Run the demo

1. Open `FocusSignal.xcodeproj` in Xcode 26.4 or newer with an installed iOS 17.4+ simulator. The shared sources use Screen Time authorization APIs introduced in the iOS 26.4 SDK behind availability checks. This implementation was built with Xcode 27.
2. Select the **FocusSignal** scheme and an iPhone **Simulator** destination (for example, iPhone 18 Pro), not a connected physical iPhone, then Run. The simulator demo does not require a development team or Family Controls signing.
3. Tap **Set Up Focus Session**, keep **Demo**, and start.
4. Open **Testing Panel**. Simulate the selected app profiles; the third attempt opens the intervention.
5. Choose Go Back or Continue; Continue asks for a brief reason before recording the choice. Return and end the session to see decision counts and save ratings. The self-report question is part of the Shortcuts experiment, not Demo mode.

**Simulate productive app** verifies that an unselected app has no effect. **Trigger Intervention Now** bypasses the demo attempt threshold/cooldown for a quick presentation. Demo mode never blocks another app.

## Run the Shortcuts prototype on an iPhone

1. In Xcode, choose the **FocusSignalShortcutDemo** scheme and your iPhone. This is a separate app target with no Family Controls or App Group entitlement; select your Personal Team under Signing & Capabilities if Xcode asks. It uses a separate `.shortcutdemo` bundle identifier.
2. Install and open it. Sign in and consent to study uploads; FocusSignal enrolls the account and assigns its participant code and experiment condition. To test locally without sign-in, run the **FocusSignal** scheme and use **Demo**; it is never uploaded.
3. In FocusSignal, open **Manage Distracting Apps**. Add a preset (Instagram, TikTok, YouTube, Reddit, Snapchat) or a custom profile. Presets include editable, best-effort return-link suggestions (YouTube uses its documented Universal Link; other apps may route differently). Older saved presets can apply a suggestion from their profile editor. Profiles are user-managed labels—not a scan of installed apps. Each has a stable identifier; renaming does not change it. Existing installations keep the aliases `video`, `feed`, and `forum` so old automations remain compatible. Open **Automation setup** beside each profile for version-specific steps, then use **Verify** after setting up the automation.
4. **Recommended on iOS 26 and later:** create one Personal Automation per real distracting app: Shortcuts → Automation → App → select the app → **Is Opened** → **Run Immediately** → add **Activate FocusSignal** → choose the matching named profile. No alias, return URL, If statement, or intervention URL is entered in this automation. iOS still requires the user to create it; FocusSignal cannot create or inspect Personal Automations. The action begins in the background and asks to foreground FocusSignal only when the intervention threshold is reached. Apple describes this transition as conditional: the system can require confirmation or decline it. If it does not open FocusSignal reliably, select the conditional-URL method in the in-app guide.
5. **Fallback for iOS 17.4–25, or if dynamic foreground is unreliable:** create the same App → Is Opened automation, add **Record FocusSignal App Open**, set its alias to the profile's stable identifier, then add **If result is true → Open URLs → `focussignal-shortcuts://intervention`** and leave Otherwise empty. A profile return URL is optional and is used only after Continue. The app's saved URL takes precedence over the fallback action's Return URL field. Existing automations need no changes unless you want to switch from `feed` to the Instagram profile's distinct alias.
6. Verification is local and available separately for every profile. Tap **Start Verification**, leave FocusSignal, open the real target app, then return to FocusSignal. A verified state means a matching event arrived within ten minutes; it does not prove that the Personal Automation is enabled, and iOS does not tell FocusSignal which shortcut or automation produced the event. The matching verification event is consumed and excluded from sessions and research uploads. With no active session, ordinary app-open events stay quiet.
7. Select enabled profiles in **Set Up Focus Session**. Every Open intervenes after one reported open; Behavior Triggered intervenes after three reported opens within five minutes. Both use the same 60-second post-decision cooldown. Before a decision, report whether the open felt distracting, intentional, or unsure; Continue asks for a reason and attempts the saved return URL. Go Back remains in FocusSignal. A return URL can fail or be undocumented, in which case Continue is still recorded and the user can switch back manually. Test preset suggestions on the physical iPhone. This proof of concept counts only events sent by the user-configured automation. It does not detect app opens system-wide or block the target app.
8. At session results, feedback is saved locally automatically when a response changes; consented study sessions upload the updated revision when online. The results screen shows the current upload status. Use **Export This Session (CSV)**, or export all sessions from the home screen. The CSV has one row per intervention and a summary row for sessions with no interventions. It includes participant code, condition, self-reported intent, decision/reason, follow-up status, session-level app-opening counters, and outcome/feedback metrics. The app generates the file locally and opens the iOS share sheet so it can be saved to Files or AirDropped.

See the [Shortcuts onboarding guide](SHORTCUTS_ONBOARDING.md) for the complete walkthrough. A **Send sample event (test; opens FocusSignal)** link is available only for local Shortcut sessions without a participant code; it is not shown or accepted during assigned study sessions.

## Run real Screen Time on an iPhone

A US Apple account can use the standard token-based Screen Time APIs. This app does not request the region-limited non-tokenized usage-data capability. Family Controls device enforcement is a separate target from the Shortcuts MVP: a free Personal Team may not provision the Family Controls development capability, and the native app plus each extension need matching signed entitlements/profiles. TestFlight/App Store distribution also needs Apple's approval for the app and extensions. Device Activity reports aggregate selected-app usage thresholds and callbacks; it is not a per-open event stream and cannot replace the Shortcuts experiment's timestamped app-open reports or 1-versus-3-open conditions.

1. Use an Apple Developer Program team that can provision **Family Controls (Development)**. A free Personal Team may not support the required capabilities.
2. Create `Config/Local.xcconfig` using `Config/Local.xcconfig.example`. Set your team, a unique bundle prefix, and registered App Group. This local file is ignored by Git.
3. Enable **Family Controls** and the same **App Group** for the app, monitor, shield configuration, and shield action targets/App IDs. Automatic signing must include the capabilities in every device provisioning profile. See [Config/README.md](Config/README.md).
4. Pair your iPhone, enable Developer Mode, select it in Xcode, and Run. No distribution is required for this local development path.
5. Select **Real device**, allow Screen Time access, and choose **individual applications**. Whole categories and websites are rejected to avoid unintentionally shielding productive apps or leaving a category rule active after Continue.
6. Start a 30-minute session with a 60-second threshold. Background FocusSignal and use selected apps. After the system threshold callback, the extension shields the selected apps. Test Go Back (the app closes and remains shielded), each Continue reason (that app is allowed), and session cleanup.

TestFlight/App Store distribution requires Apple's separate Family Controls approval for the app **and each extension**. Device signing, authorization, and enforcement cannot be established by simulator tests alone. Follow [TESTING.md](TESTING.md) for the physical-device acceptance checklist.

## Implementation parts

| Part | Location | Responsibility |
|---|---|---|
| 1. Session rules and persistence | `Sources/FocusSignalCore/` | Selection filtering, triggers, decisions, expiry, metrics, cross-process transactions |
| 2. SwiftUI app | `App/` | Setup, active session, demo intervention, developer panel, results, participant feedback, history |
| 3. Screen Time integration | `Shared/ScreenTimeRuntime.swift` | Individual authorization checks, token encoding, absolute schedules, registration and cleanup |
| 4. Extensions | `Extensions/` | Threshold callback, shield appearance, Go Back/Continue |
| 5. Shortcuts bridge | `App/`, `Sources/FocusSignalCore/`, `Config/FocusSignalShortcutDemo-Info.plist` | Validated alias URLs, event counting, and a no-Family-Controls app target |
| 6. Verification and configuration | `Tests/`, `UITests/`, `Config/`, `Scripts/` | Regression tests, entitlements, privacy declarations and build settings |

The core package is shared with extensions. `BehaviorTriggerEngine` separates monitoring registration from simulation; the actual Device Activity callbacks run in an extension, not in the main process.

## Tests

```sh
swift test
bash Scripts/check-project.sh
bash Scripts/test-ui.sh
```

`test-ui.sh` selects an installed iPhone simulator. Set `SIMULATOR_UDID` to choose another device. UI tests use a separate local store; their reset flag cannot erase normal app data.

For Desktop/iCloud/File Provider workspaces where Xcode signing reports resource-fork/Finder metadata errors, keep build products outside the synced directory:

```sh
swift test --scratch-path /tmp/focussignal-core-build
FOCUSSIGNAL_DERIVED_DATA=/tmp/focussignal-ios-build bash Scripts/test-ui.sh
```

To compile the device-specific implementation without signing or installing it:

```sh
xcodebuild build -project FocusSignal.xcodeproj -scheme FocusSignal \
  -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/focussignal-device-build CODE_SIGNING_ALLOWED=NO
```

The GitHub Actions workflow runs project validation, core tests, and simulator UI tests on pushes/PRs. An unsigned compile is not physical-device validation.

## Local data and privacy

The app stores up to 50 sessions in a JSON file in the App Group container. Simulator/demo fallback storage uses the app's Application Support container. Neither path is inside this repository. The store serializes complete read/modify/write transactions with a separate `flock` lock file and replaces data atomically. Shield updates run under the same lock so a session-end operation cannot race with an old callback and leave stale restrictions.

The storage directory is excluded from device backups, and on iOS files use protection until the first device unlock after restart. Completed sessions retain app aliases, decisions, ratings, optional reasons for early ending, and optional task-return feedback; opaque application tokens are discarded. App profile display names, aliases, enable/selection settings and return URLs are stored separately in `shortcut-app-profiles.json`; automation setup method and verification status are stored separately in `shortcut-automation-setup.json`. These profile and setup files are local only and are not copied into study session uploads. No app content, bundle identifiers, or token bytes are displayed in event logs. The iOS app uses Supabase Auth for sign-in and sends consented study sessions through the authenticated Azure API, with a persistent local upload queue. The API stores sanitized records in Supabase and serves an authenticated team dashboard. See `backend/README.md` for the required migration, cloud settings, rollout and live verification steps.

**Delete All Local Data** removes session history and clears FocusSignal restrictions. Corrupt data is reported and preserved until an explicit reset. This is local prototype storage, not a claim of cryptographic anonymity.

`.gitignore` excludes build products, private signing material, personal configuration, database artifacts, and export directories. Keep `.entitlements`, project files, and example configuration tracked: they declare capabilities and do not contain private signing keys. Never put server secrets into the app binary, even through an ignored config file.

## What the results mean

Results distinguish **trigger episodes** from **recorded decisions**, show the pre-decision self-report, and show the selected reason for Continue. The **false-positive estimate** is the fraction of answered intervention-fit reports marked intentional among reports marked intentional or distracting; unsure and unanswered reports are excluded. It is a self-report estimate, not an objective classifier. In Shortcut mode, each Go Back decision has a fixed 3-minute follow-up window. A later selected-app event reported by a configured automation is labeled **Reopened (reported)**. If no event arrives, results say **No reopen observed** only after the full window was observable; if the session ends sooner, it says **Incomplete follow-up**. The event log shows the reported reopen time.

For newly instrumented, assigned Shortcut sessions, FocusSignal records total selected-app openings reported during the session and classifies each as intervention-triggering, below threshold, or suppressed by cooldown/pending intervention. Dashboard and CSV rates include interventions per reported opening and interventions per completed session hour. Older sessions without counters remain unknown; missing values are not converted to zero. These reports do not represent complete device activity or total screen time. Shortcuts cannot reliably identify why an app opened, so a return-URL redirect after Continue can generate another report and is included in the counts. Upload retries resend the same versioned session snapshot rather than adding opening events.

This is an observed-event metric, not proof that Go Back stopped use or that the user studied. Automations can be disabled, fail, or omit events, so **No reopen observed** means only that FocusSignal received no qualifying Shortcut event. The initial app open that caused the intervention is before Go Back and does not count. Demo events are simulated; Device Activity provides aggregate usage rather than a per-open event stream, so per-open measurements are available only in Shortcut mode. A threshold callback likewise does not prove a shield was viewed. More than one Go Back/Continue decision may follow a single usage threshold. Percentages use answered decisions and show no percentage when there are none.

This is a proof of concept for evaluating aggregate distraction during a study session. Delayed friction alone is not commercially unique: one sec also documents delayed interventions and re-interventions. See the [implementation plan](FOCUSSIGNAL_MVP_IMPLEMENTATION_PLAN.md) for context.

## API references

- [Configuring Family Controls](https://developer.apple.com/documentation/xcode/configuring-family-controls)
- [Distribution entitlements](https://developer.apple.com/documentation/familycontrols/requesting-the-family-controls-entitlement)
- [DeviceActivityEvent and past-activity handling](https://developer.apple.com/documentation/deviceactivity/deviceactivityevent)
- [15-minute schedule minimum](https://developer.apple.com/documentation/deviceactivity/deviceactivitycenter/monitoringerror/intervaltooshort)
- [Shield action responses](https://developer.apple.com/documentation/managedsettings/shieldactionresponse)
- [one sec intervention modes](https://feedback.one-sec.app/en/help/articles/1693386-immediate-vs-delayed-vs-always-ask-which-one-is-the)
