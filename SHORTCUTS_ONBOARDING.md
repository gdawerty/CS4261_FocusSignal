# FocusSignal Shortcuts onboarding

FocusSignal cannot automatically identify installed apps, create iOS Personal Automations, or inspect whether an automation remains enabled. iOS requires one user-created **App → Is Opened** automation for every real distracting app. Configure each app once; select the saved profiles you want to count separately for each focus session.

## 1. Add and prepare a profile

1. Open FocusSignal → **Manage Distracting Apps**.
2. Add a preset (Instagram, TikTok, YouTube, Reddit, Snapchat) or a custom profile.
3. Enable the profile. Keep its stable alias as-is; changing the display name does not change the identifier.
4. Open that profile's **Automation setup** guide. FocusSignal remembers the selected setup method and local verification status for that profile.

Profiles are local configuration only. Presets do not correspond to an app installation and do not create automation rules. New presets include editable return-link suggestions: Instagram `instagram://app`, TikTok `https://www.tiktok.com/`, YouTube `https://www.youtube.com/`, Reddit `https://www.reddit.com/`, and Snapchat `https://www.snapchat.com/`. YouTube's Universal Links are documented by Google; the other destinations are best-effort and may open a website or fail to route into the app. Older saved presets remain unchanged unless you tap **Use suggested return URL** in the profile editor. These URLs are only used after **Continue**.

## 2. Recommended automation on iOS 26 and later

Apple's App Intents `supportedModes` can let an intent start in the background and request a later foreground transition. The request is conditional: iOS may require confirmation or decline it. FocusSignal therefore retains the fallback below.

For Instagram (repeat for every app profile you want to report):

1. In Shortcuts, open **Automation** → **+** → **App**.
2. Choose **Instagram**, select **Is Opened**, choose **Run Immediately**, and continue.
3. Add the **Activate FocusSignal** action.
4. Tap the action's **Distracting app** parameter and choose the matching **Instagram** profile (or its renamed display name).
5. Save the automation.

The action reads the current profile by its stable identifier and loads the optional return URL locally. You do not add the alias, Return URL, If statement, or FocusSignal URL to this automation. On a non-triggering event, the action remains in the background. At the assigned condition's threshold, it requests that FocusSignal come forward with the pending intervention already saved.

### Verification

1. In that profile's **Automation setup** guide, tap **Start Verification**.
2. Within ten minutes, leave FocusSignal and open the real app from its Home Screen icon.
3. Return to FocusSignal. The status changes to **Event received** if a matching app-profile event arrived.

Verification events are consumed before session processing, so they do not create attempts, interventions, or uploads. The app cannot determine whether the event came from a Personal Automation or a manually run Shortcut and cannot inspect the automation's enabled state. Start verification again after editing the automation.

The verification badge confirms receipt only. FocusSignal does not time setup because the user completes most setup in Shortcuts, outside the app; an in-app timer would not measure the real setup duration.

## 3. Conditional-URL fallback (iOS 17.4+, or when foreground transition is unreliable)

Create an **App → Is Opened → Run Immediately** automation for each target app. For Instagram:

1. Add **Record FocusSignal App Open**.
2. Set **FocusSignal app alias** to the exact alias shown in the Instagram profile (use **Copy alias**). Do not leave it set to `feed` unless the profile you selected in the session is the legacy **Social Feed** profile.
3. Optionally enter a Return URL in the profile in FocusSignal. A profile URL takes precedence over the action's Return URL; otherwise the action value is the fallback.
4. Add **If** and set the condition to the result of **Record FocusSignal App Open** being **true**.
5. Inside the If branch, add **Open URLs** with `focussignal-shortcuts://intervention`. Leave **Otherwise** empty.
6. Save the automation.

The built-in verification action is also consumed by this fallback: while verification is pending, the matching event returns false and is not counted in a study session. Then switch back to FocusSignal to see the status.

## 4. Start a study session

1. Sign in and provide study-upload consent. The server-assigned experiment condition is fixed for the account.
2. Tap **Set Up Focus Session**, select the enabled distracting profiles that should count, and start a **Shortcuts** session.
3. Every Open triggers on one matching open. Behavior Triggered triggers on three matching opens within five minutes. Both conditions share the 60-second cooldown.
4. A **Continue** decision attempts the saved Return URL for that intervention. A **Go Back** decision stays in FocusSignal. The next app-open event during cooldown will not produce another intervention, preventing an immediate redirect loop.
5. At the results screen, feedback is saved locally automatically when a response changes. For consented study sessions, each edit advances the existing upload revision and retries the Azure sync; the results screen displays the current upload status. Offline edits remain local and are retried when connected.

Shortcuts does not provide a reliable source marker for an app-open event. Therefore, a return-URL opening caused by Continue can be indistinguishable from a separate user-opened app event. The cooldown prevents an immediate repeat intervention, but FocusSignal does not label the event's source.

An event only counts when the automation sends it with the alias selected in the active session. With no session, the event is ignored and FocusSignal does not come forward. FocusSignal does not block the opened app.

For newly instrumented, assigned study sessions, each valid selected-app report increments the session's total once and is classified as one of: **intervention-triggering**, **below threshold**, or **suppressed by cooldown/pending intervention**. The counts are saved in the existing session record and uploaded as part of its revisioned snapshot; retries do not add events a second time. Older sessions without these fields display as unknown. App names, stable aliases, and return URLs remain local and are not uploaded.

The dashboard compares total reported openings, intervention-causing openings per reported opening, and interventions per recorded hour in ended measured sessions (including early endings). It also groups usage by pseudonymous participant across study days. These are configured Shortcut reports only—not full device activity, app time, or total screen time. An app reopening caused by Continue is indistinguishable from a separate app open and may be counted. The local **Send sample event** convenience link is unavailable during assigned participant sessions and must not be used as study data.

## 5. Troubleshooting

- **Nothing happens:** confirm the automation's app trigger is the real target app, is set to **Run Immediately**, and uses the intended action. Confirm the matching profile is enabled and selected in the active session.
- **The wrong app is counted:** use the profile's copied stable alias. `feed`, `instagram`, and other aliases are distinct even if the display names look similar.
- **FocusSignal does not open at the threshold:** check the automation verification state, then try the conditional-URL fallback. iOS controls whether a background App Intent may enter the foreground.
- **Continue does not reopen the target app:** verify the optional URL on-device. A syntactically valid URL is not proof the target app registers that scheme. Continue remains recorded; switch back manually if iOS reports failure.
- **Verification stays unverified:** confirm the verification window is still open, then launch the actual app from its icon. A manual run of the App Intent may look the same to FocusSignal, so use the real app for this test.

## Platform boundary

The Shortcut prototype reports user-configured app-open events. Apple's Family Controls/Device Activity implementation is separate and needs Family Controls provisioning for the app and extensions; a free Personal Team may not support those profiles. Device Activity reports aggregate usage thresholds with system-scheduled callbacks, not a timestamp for every app open. It cannot directly reproduce the one-open and three-opens-in-five-minutes experimental conditions.

For the App Intents foreground behavior, see Apple's [runtime behavior guide](https://developer.apple.com/documentation/appintents/configuring-the-runtime-behavior-of-your-app-intents), [`supportedModes`](https://developer.apple.com/documentation/appintents/appintent/supportedmodes), and [`continueInForeground`](https://developer.apple.com/documentation/appintents/appintent/continueinforeground(_:alwaysconfirm:)).
