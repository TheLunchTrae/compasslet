# Development

Open `Compass.xcodeproj` in Xcode 27.1 and choose the Compass scheme. Use your own
signing team for a physical device. Simulator has no heading sensor; use an iPhone
to verify real readings. The interface supports portrait orientation.

## Checks

`bash scripts/check` runs the checks the Check workflow runs and names any this machine
skipped. The app build and simulator tests (`bash scripts/test-ios`, which passes its options
to `xcodebuild`) need macOS with Xcode 27.1. Formatting and the CompassCore package need Swift
6.4 and its bundled swift-format; CI uses the `swift:6.4` container, which tracks the latest 6.4
patch release, so update to it if CI's formatting check disagrees with a local run.

`bash scripts/swift-style format` applies formatting; run `check` again afterwards.
The formatter includes tracked and nonignored untracked Swift files, excluding
symlinks. Generated and vendored output should remain ignored. Apple SDK integration still
requires native checks.

When the simulator tests fail in Check, the `native` job keeps their result bundle for 7 days
as the `check-test-results-run-<number>-attempt-<attempt>` artifact. To check whether a
simulator test is flaky, run `bash scripts/test-ios -test-iterations 20
-run-tests-until-failure -test-repetition-relaunch-enabled YES`.

## Screenshots

`AppTests/ScreenshotTests.swift` lists the app's screens and states with fixed heading and
location input. While a pull request has the `screenshots` label, each push captures its head on
the largest and smallest simulators in light and dark. For other captures, run Actions →
Screenshots: its inputs choose the ref, simulators, appearances and screens, or the
`accessibility` set (the App Store accessibility evidence) or `listing` set (the App Store
listing screenshots). Each run keeps its images for 7 days as a `screenshots-run-<number>`
artifact. `scripts/screenshots` documents how screens that scroll and iPhone Duo's two displays
are captured.

## Device validation

Before release, verify stationary phone heading, crossing north, both display
styles, foreground recovery and unavailable-sensor behavior. Check VoiceOver,
large Dynamic Type with Bold Text on the smallest supported iPhone, contrast,
light/dark appearance and Reduce Motion. Reduce Motion normally replaces the dial
with text; Keep the Dial uses discrete steps rather than continuous rotation.
Open Compasslet's page in the Settings app and confirm the location and Motion &
Fitness explanations show beneath the permission rows, with a blank line between them;
simulator tests can't show it.

CarPlay requires Apple's driving-task approval and matching external provisioning;
the checked-in entitlement and unsigned builds do not establish approval. Validate
an entitled iPhone and car while parked, including locked-phone startup, switching
to Maps, disconnect, stopped/reverse travel, poor GPS, permission/precision loss,
Live Activity dismissal, accessibility and battery/thermal behavior. After
several minutes in Maps, return to Compasslet and confirm that it shows the current
direction at once, with a recent Updated time, and keeps updating. End the drive
while in Maps, return, and confirm the old direction never shows. Start the Live
Activity from a CarPlay automation with nothing playing through the car and without
opening Compasslet on CarPlay, and confirm that it runs past the Wait Time while
driving and ends that long after parking. Play something through the car, pause it,
and check whether the Live Activity survives a standstill and a crawl under 10 mph
that each last longer than the Auto-Stop time. On a fresh install, confirm that the
Motion & Fitness prompt shows right after the location prompt is allowed, and on an
update with location already allowed, on first opening; that a Start shortcut bringing
Compasslet to the front doesn't show it; and that after leaving the app while it shows,
returning asks again without putting up a second prompt over the first. Then, with access allowed, confirm
that the Live Activity survives a stop of a few
minutes after audio stops, that after walking away from the parked car it ends once
Auto-Stop's time has passed, or about a minute after walking if the stop had already run
past it, and not while walking to the car, and note how long iOS takes to report
each change, whether it reports walking or cycling at any time in the moving car,
whether it reports standing still once parked before you get out, how soon it reports
the vehicle moving again when traffic creeps on, what confidence its walking readings
carry as you walk away, and what it reports with Fitness Tracking off for the whole
iPhone. Check whether iOS ends
the app when Motion & Fitness access changes in the Settings app during a drive, and
how far apart the CarPlay scene's disconnect and the car audio stopping arrive.
With Last Updated set to Elapsed (Settings › Appearance › Live Activity), confirm that the Lock
Screen,
Dynamic Island and CarPlay Live Activity each show the reading with its timer
counting, centered beneath it as the Time line is, and still whole and centered in the
seconds after it turns from 9:59 to 10:00 during a stop with the drive running (the
card is redrawn about once a minute, which would hide a fault soon after); the system
draws that timer, so simulator tests can't show how it lays out there.
Confirm that
retained activity samples preserve their time and clear on interruption or teardown.
iOS controls rendering; simulator success cannot establish in-car update cadence.

## Reading policies

Phone magnetic headings expire after five seconds and acquisition pauses outside
the foreground. Full-screen CarPlay samples update at most every ten seconds;
invalid or older-than-five-second input clears the bearing. Reverse travel is
travel direction, not vehicle orientation.

The Live Activity retains the last valid travel sample through stops within the
same drive. Explicit interruption clears it; permission/service loss or the
eight-hour limit clears and ends it. After a disconnect, Auto-Stop decides when it
ends. Dismissal also ends the drive unless Compasslet's CarPlay scene is connected.
A changed reading replaces the one showing no more often than Update Frequency allows;
after a minute without a write, the activity is renewed so it doesn't go stale.
When the card hides the degrees and doesn't show the time since the reading, readings that
change only the degrees aren't sent. iOS can drop an update, so a new direction is sent again
after waits that grow from the update frequency to a minute. While VoiceOver, which speaks the
degrees, is on, readings aren't skipped. No prior-drive reading is restored.

## Storage

Appearance settings are saved in the `group.dev.lunchbox-labs.carplay-compass` App Group's
defaults suite. They hold the theme and one set of values each for the In-App Compass and
the Live Activity. Earlier versions saved shared values under `global`, which a surface followed
until it saved its own; `AppearancePreferences` reads those for a surface with no values of its
own, and the next change saves the settings without them. The suite also holds the Live Activity's
Update Frequency and Auto-Stop choices. Only the app reads and writes it; the Live Activity gets
its appearance from the activity's content state, and diagnostics live in the app's Application
Support. The first time the app opens its diagnostics store, it also deletes an older diagnostics
folder from the group's container. The suite stays because moving to standard defaults would need a
one-time migration of saved settings. The extension's App Group entitlement is unused but kept,
since dropping it is a provisioning change best made alongside another entitlements change.

Earlier versions also saved a summary of the car's CarPlay screen that nothing read, in the app's
standard defaults. The app deletes it when its phone screen appears or its CarPlay scene connects,
not at launch, because iOS can launch the app before the first unlock after a restart, when saved
values can't be read or changed.

## CompassCore

CompassCore contains angle normalization, sample validation, freshness checks and
shortest-path smoothing. Keep device heading and vehicle course sources distinct,
and preserve their magnetic/true-north references and original timestamps.
Invalid input or a stale gap must not be presented as a new reading. See the public
API documentation and behavioral tests in `Sources` and `Tests` when changing these
contracts.

Release maintainers use [Publishing](Developer-Publishing).

## Editing this wiki

These pages live in the repository's
[`wiki` folder](https://github.com/TheLunchTrae/compasslet/tree/main/wiki). Change them there
in a pull request; the Wiki workflow publishes the folder when the change merges to `main`, and
replaces any edit made directly on the wiki.
