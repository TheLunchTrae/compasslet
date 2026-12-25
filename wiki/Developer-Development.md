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
past it, and not while walking to the car.
With Last Updated set to Elapsed (Settings › Appearance › Live Activity), confirm that the Lock
Screen, Dynamic Island and CarPlay Live Activity each show the reading with its timer counting,
centered beneath it, and that it's still whole and centered when it turns from 9:59 to 10:00
during a stop with the drive running. Look within a few seconds: the card is redrawn about once
a minute, which would hide a fault, and simulator tests can't show how the system lays it out.
Confirm that
retained activity samples preserve their time and clear on interruption or teardown.
iOS controls rendering; simulator success cannot establish in-car update cadence.

## Storage

Appearance and Live Activity settings are saved in the `group.dev.lunchbox-labs.carplay-compass`
App Group's defaults suite, which only the app reads and writes. Moving them to standard defaults
would need a one-time migration. The extension's App Group entitlement is unused but kept, since
dropping it is a provisioning change best made alongside another entitlements change.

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
