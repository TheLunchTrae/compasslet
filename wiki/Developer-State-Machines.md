# State Machines

Compasslet has no explicit state machine type. Its behaviour comes from flags, enums,
optionals, tasks and timers spread across a few controllers. This page maps each of those
implicit machines from the code on `main`, so changes can be checked against every state and
transition they touch. File and line references are to commit
[`e9cc6ee`](https://github.com/lunchbox-labs/compasslet/tree/e9cc6ee); search for the named
symbol if lines have moved. [Development](Developer-Development#reading-policies) gives the
reading policies these machines enforce.

Open failure states are listed here and under their machine, each tracked as an issue:

- [#374](https://github.com/lunchbox-labs/compasslet/issues/374): a drive started from a
  CarPlay automation, without Compasslet's CarPlay scene, can end while CarPlay is connected,
  because the audio route that shows the car isn't reported while nothing plays. Driving
  keeps such a drive, so it ends only once it has stood still, or moved slower than driving
  speed, for its whole wait. Once something has played through the car and stopped, the drive
  counts the car as gone, and that wait is the auto-stop delay, a minute by default. With
  Motion & Fitness access ([motion detection](#motion-detection)), a vehicle that motion
  activity shows gets at least five minutes for a stop. See
  [Car presence](#car-presence-and-the-absence-limit).

These are fixed:

- [#370](https://github.com/lunchbox-labs/compasslet/issues/370), fixed by
  [#371](https://github.com/lunchbox-labs/compasslet/pull/371):
  repeated input without a bearing rewrote identical Live Activity content at sensor frequency,
  and an interruption wrote the same cleared state twice.
- [#247](https://github.com/lunchbox-labs/compasslet/issues/247), fixed by
  [#250](https://github.com/lunchbox-labs/compasslet/pull/250):
  the location prompt was never shown again in the same process.
- [#248](https://github.com/lunchbox-labs/compasslet/issues/248), fixed by
  [#251](https://github.com/lunchbox-labs/compasslet/pull/251):
  a Live Activity outlived a terminated process.
- [#249](https://github.com/lunchbox-labs/compasslet/issues/249), fixed by
  [#252](https://github.com/lunchbox-labs/compasslet/pull/252):
  a background start that lost location after its start window could keep running.
- [#336](https://github.com/lunchbox-labs/compasslet/issues/336), fixed by
  [#353](https://github.com/lunchbox-labs/compasslet/pull/353):
  the CarPlay dial could keep the wrong light or dark style on an idle scene.
- [#343](https://github.com/lunchbox-labs/compasslet/issues/343), fixed by
  [#355](https://github.com/lunchbox-labs/compasslet/pull/355):
  diagnostics could split one Live Activity session in two when a beat woke late.
- [#346](https://github.com/lunchbox-labs/compasslet/issues/346), fixed by
  [#345](https://github.com/lunchbox-labs/compasslet/pull/345):
  the phone said nothing when the Live Activity couldn't start without Compasslet on CarPlay.
- [#347](https://github.com/lunchbox-labs/compasslet/issues/347), fixed by
  [#345](https://github.com/lunchbox-labs/compasslet/pull/345):
  a clock set back during a drive held back direction updates for as long as it went back.
- [#348](https://github.com/lunchbox-labs/compasslet/issues/348), fixed by
  [#354](https://github.com/lunchbox-labs/compasslet/pull/354):
  the Start shortcut could end a working drive after an earlier not-in-use report.
- [#356](https://github.com/lunchbox-labs/compasslet/issues/356), fixed by
  [#359](https://github.com/lunchbox-labs/compasslet/pull/359):
  a not-in-use report while the CarPlay scene was active never ended the drive after it resigned.
- [#357](https://github.com/lunchbox-labs/compasslet/issues/357), fixed by
  [#358](https://github.com/lunchbox-labs/compasslet/pull/358):
  the Start shortcut could announce the wrong end time when it started a kept drive's Live
  Activity again.

## Overview

One process-lifetime `DriveSessionController` (`CompassAppDelegate.sharedDrive`) is shared by
the phone UI, every CarPlay scene and the App Intents. It owns the drive, the location
eligibility and the Live Activity's lifecycle. The phone compass (`HeadingController`) and
phone location (`PhoneLocationController`) are separate and run only while the phone scene is
active.

| Machine | Owner | Persists across launches |
| --- | --- | --- |
| [Location eligibility](#location-eligibility) | `DriveSessionController.setupStatus` | No (read from Core Location) |
| [Location permission request](#location-permission-request) | `DriveSessionController.requestedPermission` | No |
| [Motion & Fitness access request](#motion--fitness-access-request) | `DriveSessionController.motionAccessRequest` | No (iOS keeps the access) |
| [Drive session](#drive-session) | `DriveSessionController.state` | No |
| [Car presence and the absence limit](#car-presence-and-the-absence-limit) | `DriveSession.car`, `DriveSessionController` | No (the auto-stop choice does, in `UserDefaults`) |
| [Motion detection](#motion-detection) | `DriveSession.motionReading` | No (iOS keeps the access) |
| [Live Activity lifecycle](#live-activity-lifecycle) | `DriveSession.liveActivity`, `CompassActivityController` | The system activity does |
| [Live Activity content](#live-activity-content) | `CompassActivityController` | The last content state and the update frequency choice do |
| [Background start intent](#background-start-intent) | `StartLiveActivityIntent` | No |
| [CarPlay scene](#carplay-scene) | `CarPlaySceneDelegate`, `CarPlayLifecycleBridge` | No |
| [CarPlay update gate](#carplay-update-gate) | `CarPlayUpdateGate`, `CarPlayTemplateUpdates`, `CarPlayStyleCheck` | No |
| [Travel course filter](#travel-course-filter) | `TravelCourseFilter` | No |
| [Phone heading](#phone-heading) | `HeadingController` | No |
| [Phone location and city](#phone-location-and-city) | `PhoneLocationController` | No |
| [Welcome tour and tip](#welcome-tour-and-tip) | `OnboardingState` | Yes (`UserDefaults`, TipKit) |
| [Diagnostics](#diagnostics) | `CompassDiagnostics` | Yes (files in Application Support) |

## Location eligibility

`DriveSessionController.refreshSetupStatus()` (`App/Driving/DriveSessionController.swift:336`)
sets `setupStatus` on every call from `SetupStatus.init(sensor:)`
(`App/Driving/SetupStatus.swift`), which derives it from Core Location, checked in this order
(`SetupStatusTests` covers each check and the order):

```mermaid
stateDiagram-v2
    direction LR
    [*] --> servicesDisabled: Location Services off
    [*] --> unavailable: no location background mode or usage string
    [*] --> permissionRequired: notDetermined
    [*] --> denied: denied
    [*] --> restricted: restricted
    [*] --> preciseLocationRequired: authorized, reduced accuracy
    [*] --> ready: authorized, full accuracy
```

It is refreshed at creation, on phone activation, when the phone asks for permissions
(`requestPhoneAuthorization`), after the permission request, on CarPlay
activation, on a manual start, on each drive heartbeat, on each sensor event, and on
`authorizationChanged` while no drive runs (`observeAuthorization`). Any state other than
`ready` ends a running drive (`phoneBecameActive`, `beat` and `receive`).
`beginDrive` sets `unavailable` directly when the sensor refuses to start, leaves the drive
plainly idle and restores the authorization observer (`observeAuthorization`), so the next
refresh or permission change replaces the status. This can't happen in practice, because the
sensor checks the same conditions the refresh checked just before.

## Location permission request

The When In Use prompt is asked for only while `setupStatus == .permissionRequired` and the
status is `notDetermined` (`askForLocationPermission`, line 111). `requestedPermission` records
that it was asked for in the current undecided period, and every refresh clears it once the
status is decided (line 337), so a later return to `notDetermined` (an Allow Once grant ending,
or the user choosing Ask Next Time in Settings) can ask again.

Phone activation asks through `requestPhoneAuthorization` (line 104): only in the foreground,
never while the welcome tour is showing (`CompassView.swift:164` and `:186`), and not when it
already asked in this period, so the inactive and active phases the prompt itself causes don't
ask twice. Allow Location on the main screen's location notice asks directly, even after a
prompt that closed without an answer.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> NotAsked
    NotAsked --> Asked: foreground activation or tour ends, notDetermined
    NotAsked --> Asked: Allow Location
    Asked --> Asked: Allow Location (activations don't ask again)
    Asked --> NotAsked: permission decided
```

Once location is allowed, the same activations ask for Motion & Fitness instead (see
[Motion & Fitness access request](#motion--fitness-access-request)).

## Motion & Fitness access request

Motion & Fitness is a permission, asked for on opening the app as location is, so the two
prompts come one after the other on first launch. iOS holds the access (`MotionAuthorization`,
read from `MotionActivitySensor.authorization`): `notDetermined`, `authorized`, `denied` or
`restricted`. `DriveSessionController.motionAccess` is the access as last read, or nil on a
phone that doesn't report motion activity, as the simulator doesn't. It is read at creation, on
each phone activation (`phoneBecameActive`, so a change in the Settings app shows on return)
and after asking.

`DriveSessionController.motionAccessRequest` (`App/Driving/DriveSessionController.swift`) is
one value: `notAsked`, `held` while a Start shortcut brings the app to the front, `asking` with
the task that waits for the answer and the request's number, or `asked`. `askForMotionAccess` asks only while access is
`notDetermined` (`DeviceMotionActivitySensor.requestAuthorization` in
`App/Driving/DeviceMotionActivitySensor.swift` reads the present moment's activity, which makes
iOS show its prompt). When Core Motion's query returns, `motionAccessAnswered` sets `asked` if
that request, by its number, is still the one `asking`, reads the access again and refreshes the
running drive's motion reading, so a drive that started while the prompt showed, as from the
Start shortcut, reads motion at once. Nothing in the app asks: `phoneEnteredBackground`, which
`CompassView` calls when the phone scene goes to the background, turns `asked` or `asking` back
into `notAsked` while access is still `notDetermined`, so the next opening asks again. That
covers a prompt left unanswered and one that may still be showing, whose query may not return
once the app has left; a late return for it doesn't end the newer request. The Settings app
changes an answered prompt.

It is asked for by `requestPhoneAuthorization`, which refreshes `setupStatus` first, while
`notAsked`, location is allowed (`ready` or `preciseLocationRequired`), no drive runs and
neither CarPlay nor car audio shows, reading the audio route itself (`refreshCarAudio`) since
its notification can be missed while the app is suspended. `CompassView` calls it on each
foreground activation without the welcome tour, when the tour ends, and when `setupStatus`
becomes `ready` or `preciseLocationRequired` while the app is active and the tour isn't showing.
iOS can report that location is allowed, after its prompt or a change in the Settings app,
either before or after the activation, so whichever comes second asks, and only ever with the
app active. So on first launch motion follows location; an update that finds location allowed
asks on first opening; location refused, restricted or off leaves motion unasked until it is
allowed; and a prompt left without an answer isn't asked again by the activations it causes, but
is on the next opening from the background. Opening the app in the car doesn't ask.

`LiveActivityShortcut.start` holds the request (`holdMotionAccessRequest`) from just before it
brings the app to the front until it has started the Live Activity again or the user declined,
since the prompt could keep the Live Activity from starting and the user may be in the car. The
drive it ended isn't running during that activation, so the drive check alone wouldn't stop it.

Nothing asks in the background: the location observer (`observeAuthorization`) only refreshes
the status. The Settings sheet's Permissions section (`CompassSettingsView`) shows the access
in its Motion & Fitness row (Allowed, Not Set, Not Allowed or Restricted), and its Open Settings
to Change Permissions row opens Compasslet's page in the Settings app.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> NotAsked
    NotAsked --> Held: Start shortcut brings the app to the front
    Held --> NotAsked: shortcut done
    NotAsked --> Asking: active, no tour, location allowed, no drive or car, notDetermined
    Asking --> Asked: the query for this request returns
    Asking --> NotAsked: app goes to the background, still notDetermined
    Asked --> NotAsked: app goes to the background, still notDetermined
```

An answered `asked` lasts for the process. Access can't return to `notDetermined` while the app
runs except through a reset of the privacy settings, which iOS ends the app for. Builds before this saved a
Motion Detection choice under `motionDetection` with the Live Activity choices;
`LiveActivityPreferences.withdrawnKeys` lists it, so the first launch saves the choices again
without it, and access alone now decides whether a drive reads motion.

`MotionAccessRequestTests` in `DriveSessionControllerTests.swift` covers, with
`TestMotionSensor` and `TestTravelSensor`: asking once location is allowed, with the answer
arriving before or after the activation, and not again on the activations the prompts cause; a
location answer alone; location refused or restricted, then allowed; an unanswered location
prompt; an update with location allowed, a motion prompt closed without an answer asked again
only after the background, an answered prompt left alone there, and leaving the app while the
prompt shows, with a late answer to the first request; nothing asking twice while the prompt
shows; the background and the tour; a drive; CarPlay or car audio without a drive; a Start
shortcut's hold, before and after asking; and decided or unavailable access.
`MotionDetectionTests` covers a drive that starts while the prompt shows.
`LiveActivityShortcutTests` covers the shortcut holding the request through a foreground start
and releasing it when the user declines. `CompassView`'s calls aren't unit tested. Device checks
([Development](Developer-Development#device-validation)): how iOS orders the two prompts, what
happens to the motion prompt when the app leaves the foreground, and what iOS reports with
Fitness Tracking off for the whole iPhone.

## Drive session

A drive is the period in which travel location runs. `DriveSessionController.state`
(`App/Driving/DriveSessionController.swift`) holds it as one value: `idle`, recording in
`liveActivityFailed` whether the last start ended because its Live Activity couldn't start,
or `driving` with one `DriveSession` object.
The session holds everything that belongs to one drive: `startedAt`, the course filter, the
last reading, `drivingReadingsInARow`,
`hasReceivedReading`, `notInUseReport`, `car` (its car presence), `sceneDisconnectedAt`,
`motionReading` (see [Motion detection](#motion-detection)),
`notInUseSince`, the background time held for that wait, its heartbeat and deadline timers, and
the drive's Live Activity status, along with `notInUseReportedAt`, a not-in-use report with no
newer reading since while Compasslet isn't active on CarPlay. Every sensor callback, timer and
Live Activity callback holds the session it was made for and does nothing once
`session === current` fails, so nothing from an earlier drive reaches the next one. State that
spans drives stays on the controller: `active`, `suppressed`,
`requestedPermission`, `setupStatus`, the CarPlay and car audio flags and `preparation`.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Driving: beginDrive (CarPlay activation, manual start, Start intent)
    Idle --> Idle: setup not ready, suppressed, already driving, or sensor start fails
    Idle --> LiveActivityUnavailable: manual start without CarPlay while Live Activities are off
    Driving --> Idle: stopDrive
    Driving --> LiveActivityUnavailable: Live Activity fails to start without CarPlay
    LiveActivityUnavailable --> Driving: beginDrive
    LiveActivityUnavailable --> Idle: sensor start fails
    LiveActivityUnavailable --> Idle: phone activation while Live Activities are allowed
    LiveActivityUnavailable --> LiveActivityUnavailable: manual start without CarPlay while Live Activities are off
```

`Idle` and `LiveActivityUnavailable` are `idle(liveActivityFailed: false)` and
`idle(liveActivityFailed: true)`. A sensor start failure needs no state of its own: it shows
as `setupStatus == .unavailable`, and `compactStatus` is `inactive` either way.

Inside a drive, each reading is classified on its own by the
[travel course filter](#travel-course-filter), so the presentation moves between any of these
statuses in any order:

| Status | When |
| --- | --- |
| `waiting` | The drive has started and no reading has been classified yet |
| `usable` | Valid course, speed and accuracy |
| `slow` | Speed under 2 m/s, invalid speed accuracy, or speed minus its accuracy under 1 m/s |
| `unreliable` | Invalid course, course accuracy over 30°, or horizontal accuracy over 50 m |
| `unavailable` | Missing, old or future reading; the last reading over 5 s old (`readingLifetime`, `expireReading`); or a location interruption |

Entry (`beginDrive`) starts a new location manager and background activity session, reads the
car audio route, sets the presentation to `waiting`, starts the 1 s heartbeat, sets the
deadline timer and starts the Live Activity.

`stopDrive` runs on any of:

- setup leaving `ready`, from a refresh, a sensor event or `authorizationLost`;
- eight hours since `startedAt`, or a clock that moved backwards (`driveLimit`, `beat`);
- the car's absence: the start window for a drive started away from the car, or the
  auto-stop delay once the car has left, either counted again from driving (`endsAtLimit`, see
  below);
- location reporting `notInUse` while Compasslet isn't active on CarPlay, or the CarPlay scene
  resigning after such a report while it was active, with no newer reading within 15 s
  (`notInUseLimit`, `endsAtLimit`; see [Background start intent](#background-start-intent));
- an explicit end from the phone button, the End intent or the Start intent's foreground
  retry (`endDrive`);
- a Live Activity dismissal or failed start while Compasslet's CarPlay scene isn't connected
  (`startActivity`).

It replaces the session with `idle`, cancels the session's timers, stops the sensor, restores
the authorization observer and queues `activity.end()`. Background time held for the
not-in-use wait is released only after the activity has ended.

`suppressed` is set when a drive is ended while the CarPlay scene is active, so the same
activation doesn't restart it. It clears when the scene resigns or disconnects. Whenever
setup is `ready` and no drive runs, CarPlay shows "Reopen Compasslet on CarPlay to show your
direction." (`CarPlayPresentation.swift:27`), whether the drive was ended, suppressed or never
started. A new drive starts on the next scene activation, the phone's Live Activity button or
the Start intent; permission returning alone never starts one.

Time comes from an injected `DriveClock` (`SystemDriveClock` in the app). Two kinds of timer
run while a drive does, both in process, so they only advance while the process runs:

- The heartbeat (`heartbeatInterval`, `beat`) runs once a second. It re-reads the car audio
  route, refreshes setup, enforces the eight-hour limit, calls `renew()` on a starting or active
  Live Activity, which keeps its diagnostics clock running (see [Live Activity
  lifecycle](#live-activity-lifecycle)) and writes a reading held by a lower update frequency or
  renews the stale date once it has gone 60 s without a write, and checks every limit again. The
  update frequency never changes the heartbeat. Each beat sets the next one an interval after it
  ran (`scheduleHeartbeat`), so beats are never under 1 s apart, which diagnostics wouldn't
  write, and a late beat brings no burst of catch-up beats.
- One deadline timer (`armDeadline`, `deadlineCame`) fires at the first moment past the
  earliest of the car's absence limit, the not-in-use limit and the reading's 5 s lifetime, so
  each takes effect on time rather than at the next heartbeat. A change that moves a limit later,
  such as a longer auto-stop chosen during the wait or driving that starts the car's absence
  again, leaves the earlier timer, which sets the next one when it fires; a shorter one chosen
  during the wait takes effect at the next heartbeat, which sets the timer again. A clock already
  before a limit's start makes it due at once, except for the car's absence, which then counts
  from the clock's new time (see [Car presence](#car-presence-and-the-absence-limit)).

## Car presence and the absence limit

With Motion & Fitness access, [motion detection](#motion-detection) changes how long an
absence lasts, as that section describes; what follows is the absence without it.

Two signals show the car: Compasslet's CarPlay scene (`isCarPlayConnected`) and the iPhone
audio route going to CarPlay (`isCarAudioConnected`, from `CarAudioRouteMonitor` and re-read
by `refreshCarAudio` on every heartbeat in `beat` and when a drive's Live Activity starts again).
A drive started from a CarPlay automation may only ever see the audio route, and not even that
while nothing plays. So a third signal, driving, doesn't show the car but starts its absence
again: readings at driving speed in a row while the car doesn't show.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Present: drive starts with CarPlay or car audio
    [*] --> Awaited: drive starts with neither
    Awaited --> Present: CarPlay connects or car audio returns
    Awaited --> Awaited: readings at driving speed start its wait again
    Awaited --> Ended: its wait passes without the car or driving (60 s, or the Wait Time the Start shortcut sets)
    Present --> Left: CarPlay disconnects without car audio, or car audio drops without CarPlay
    Left --> Present: CarPlay connects or car audio returns
    Left --> Awaited: Live Activity started again with neither
    Left --> Left: readings at driving speed start the auto-stop delay again, while the Live Activity runs
    Left --> Ended: auto-stop delay passes without driving while the Live Activity runs (never, with Never)
    Left --> Ended: 60 s while the Live Activity is dismissed or couldn't start
```

The states are `DriveSession.car`, a `CarPresence`: `present`, `awaited(since:limit:)` or
`left(since:sceneDisconnected:)`, which records whether Compasslet's CarPlay scene disconnecting
showed the car leaving (`carPlayDisconnected`) or only car audio stopping did
(`carAudioChanged`). iOS reports one disconnect to the scene and to car audio in either order, so
car audio that stops within `sceneAndAudioGap`, 5 s, of the scene disconnecting
(`DriveSession.sceneDisconnectedAt`) counts as the scene's disconnect too. Readings that show
driving make the absence a guess again (`countCarAbsenceFromNow`), since a car that is driven on
hasn't been left. Only [motion detection](#motion-detection) reads the difference.
`carAbsence(of:)` gives each its limit. A drive started away from the car gets
the wait that `startLiveActivity(carWait:)` asks for, whatever auto-stop is set to: the 60 s
start window (`carPlayAbsenceLimit`) by default, or the Wait Time on the Start shortcut, which
Shortcuts and Siri run (the `carWait` parameter of `StartLiveActivityIntent`, a
`ShortcutCarWait` passed to `LiveActivityShortcut.start` for each run: 1, 5 or 15 minutes, 15 by
default, as `ShortcutCarWait.standard` and `shortcutCarWait`, for Siri and for shortcuts saved
before the option existed). In practice a start from the app always finds the car, since the phone's
button offers Start only with it, so the minute applies only when car audio drops just before
the tap. The Start
shortcut's longer wait is there because a CarPlay automation usually runs it while CarPlay is
connected but before Compasslet's CarPlay scene does, and without the scene the drive sees the
car only through the audio route, which iOS often doesn't report to a background app while
nothing plays. The drive then counts as away from the car though it isn't, and the longer wait
gives a parked start time for the car to show. That is an open failure state
([#374](https://github.com/lunchbox-labs/compasslet/issues/374)): a parked wait past the shortcut's
Wait Time still ends the drive. No choice is unlimited, so a start away from the car doesn't
keep using location without CarPlay or driving for long, which
[#334](https://github.com/lunchbox-labs/compasslet/issues/334) holds back. The wait counts from
`startedAt` until driving starts it again, so a background start's location wait of up to 5 s
comes out of it. An awaited
drive always has a running Live Activity, since without CarPlay a dismissal or failed start ends
the drive. Once the car has shown and left, the limit is the auto-stop delay
(`LiveActivityAutoStop`: 1, 5 or 15 minutes, or never) while the drive's Live Activity is
`starting` or `active` (`LiveActivityStatus.isRunning`), which `DriveSessionController` reads
through its `autoStop` closure each time it checks or sets a limit, so a change in Settings
applies to a wait already running. A drive whose Live Activity is `dismissed` or `unavailable`
would show nothing once the car has gone, so it keeps the 60 s limit whatever auto-stop is set
to. Starting its Live Activity again during that minute with neither CarPlay nor car audio, as
from Shortcuts, moves it to `awaited` from that moment (`awaitCarIfAway`, after reading the
audio route), with the wait that start asks for, so it gets the same wait as a new drive from
there and what the Start shortcut says holds; once the car shows and leaves again, the auto-stop
delay applies ([#357](https://github.com/lunchbox-labs/compasslet/issues/357), fixed by
[#358](https://github.com/lunchbox-labs/compasslet/pull/358)). The standard choice, 1 minute, is
the same 60 s as before the setting existed. With Never and a running Live Activity, nothing
ends the drive for the car's absence: it runs until it is ended, its Live Activity is dismissed
(which ends a drive without CarPlay at once), setup leaves `ready` or the eight-hour
`driveLimit` passes.
The deadline timer ends the drive at the first moment past the limit, and every heartbeat
checks it too.

Driving starts either absence again. `receive` counts the readings in a row
(`DriveSession.drivingReadingsInARow`) that the [travel course filter](#travel-course-filter)
classes `usable`, so each is current and accurate enough to show, and whose speed is at driving
speed (`TravelReading.isAtDrivingSpeed` in `Sources/CompassCore/TravelCourse.swift`: at least
`drivingSpeedMetersPerSecond`, 4.5 m/s or about 10 mph, once its accuracy is taken off). Any
other reading, an interruption or the last reading expiring (`expireReading`) sets the count to
zero, and a reading that wasn't taken after the one before and within `readingLifetime` of it
(`follows`), such as one delivered twice or one that comes after a gap before any timer has
expired the last, starts the count at one. From the third in a row (`drivingReadingsToShowDriving`), so that one stray speed from a
parked phone doesn't keep a drive, each calls `countCarAbsenceFromNow`. It sets `since` to now and
keeps the state and its limit, so an `awaited` drive still awaits the car with the same wait, as
the Start shortcut reads it, and a `left` drive stays on auto-stop. The drive then ends once its
limit passes with neither the car nor driving, which keeps a drive whose car never shows for as
long as it is driven and through stops shorter than the limit. It does nothing while the car
shows, and nothing for a drive whose Live Activity isn't running, which shows no travel and keeps
its 60 s. A reading that comes at the limit itself still keeps the drive. One that shows driving
after the limit has passed, while the timer that ends the drive has yet to run, ends the drive
itself (`endsAtLimit`), and one sent to a drive that has ended reaches no session. Speed can't tell a car
from a train, a bus or a bicycle, so those keep a drive too, up to the eight-hour `driveLimit`.
Nothing is saved: `since` and the count live in the session, and a process that ends loses the
drive with them.

Because driving sets `since` about once a second, a clock corrected backwards by even a second
would otherwise put the absence past its limit (`hasPassed`) and end a drive that is being
driven. So `endsAtLimit` first calls `countCarAbsenceWithinTheClock`, which counts an absence
whose `since` is ahead of the clock from the clock's new time. That holds for an absence driving
hasn't touched too. A clock set back to before the drive began still ends it in `beat`.

`CarWaitTests` in `DriveSessionControllerTests.swift` covers driving during the wait and through
stops, readings that don't show driving, the run of readings it takes and what breaks it or
doesn't add to it, a
reading at the limit, after it with the timer still to run, and after the end, a clock set back,
driving after the car has left by either signal, with the Live Activity dismissed, while the car
shows, before and after the car shows, after a Live Activity starts again, with Never and a change
of auto-stop, after a not-in-use report, and up to the drive limit and a loss of location.

The choice is stored with the update frequency as `LiveActivityPreferences` (in
`Sources/CompassCore/LiveActivityPreferences.swift`) by `LiveActivitySettingsStore`
(`App/LiveActivity/LiveActivitySettingsStore.swift`), as JSON in the app group's defaults beside
the appearance. Nothing is saved until a choice changes, and a missing or unknown value reads as
the standard one, so no migration is needed, except for the withdrawn key below. The update
frequency is saved under the key `refreshRate`, its name in early test builds, and their
withdrawn 30 s choice reads as Every Second. Test builds of 1.1.0 also saved a Shortcut Wait
Time under `shortcutWait`, which the Start shortcut's Wait Time replaced. Decoding ignores it,
and `LiveActivitySettingsStore.init` saves the choices again without it when
`LiveActivityPreferences.holdsWithdrawnKeys` finds it.

## Motion detection

With Motion & Fitness access, a drive reads the iPhone's motion activity to tell a vehicle,
moving or stopped, from walking away, which speed and the audio route can't
([#391](https://github.com/lunchbox-labs/compasslet/issues/391)). Two machines meet here:
whether a drive reads motion, and what motion shows. How access is asked for is the
[Motion & Fitness access request](#motion--fitness-access-request).

**Whether a drive reads motion.** `DriveSession.motionReading` is `unread`, or `read` with what
motion last showed, so a drive that doesn't read motion can't hold a stale reading. It is `read`
while all of these hold, and `refreshMotion` in `DriveSessionController` starts or stops the
sensor when that changes:
the phone reports motion activity, access is `authorized`, and the drive's Live Activity is
`starting` or `active`. It is checked when the drive starts, whenever the Live Activity's status
changes (`setLiveActivity`), after asking for access and on every heartbeat, so a change of
access applies within a second. `stopDrive` stops the sensor (`stopReadingMotion`). An
unread drive's motion is `unknown`, so a drive that no longer reads motion behaves as one that
never did. `DeviceMotionActivitySensor` counts its starts and drops a reading that was on its way
when the updates stopped, so it can't reach the next drive.

**What motion shows.** A drive that reads motion holds a `VehicleMotion`
(`Sources/CompassCore/VehicleMotion.swift`), and `VehicleMotion.after(_:now:)` gives the next
state for each `MotionActivityReading`:

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Unknown: drive starts
    Unknown --> InVehicle: automotive
    InVehicle --> InVehicle: automotive or standing still sets whether it moves
    InVehicle --> OnFoot: walking or running, with high confidence
    OnFoot --> InVehicle: automotive
    OnFoot --> Unknown: readings at driving speed
    InVehicle --> Unknown: motion no longer read
    OnFoot --> Unknown: motion no longer read
```

A reading with low confidence changes nothing. `automotive`, with medium or high confidence,
gives `inVehicle(moving:)`: moving unless the reading is `stationary` too, which is how Core
Motion reports a vehicle stopped at a light. Standing still, without `automotive`, sets
`moving` to false and ends neither `inVehicle` nor `onFoot`. Leaving the vehicle takes walking
or running with high confidence, because a wrong reading of it would end a drive early; with
medium confidence it only sets `moving` to false. Cycling never counts, since Core Motion can
report it from a slow car. Walking while `unknown` changes nothing either: someone walking to
the car, as when wireless CarPlay connects on the way, hasn't left it. `onFoot` carries when it
began, and readings that show driving end it (`receive`, back to `unknown`), since they show that
the reading of walking was wrong or that the owner drove on; walking then takes a vehicle showing
again. Someone who leaves the car without walking, as in a wheelchair, stays `inVehicle` and
gets the times a stop gets.

A drive that reads motion says so through `DriveSessionController.readsMotion`, and
`LiveActivityShortcut.outcome(of:)` then answers `startedWithoutCarPlayReadingMotion` for a
drive that awaits the car with a wait shorter than `vehicleStopAllowance`, the one-minute
choice, whose dialog gives both times, since a stop in a vehicle lasts longer than the wait. A
longer wait covers the allowance and is stated as it is without motion (see
[Background start intent](#background-start-intent)).

`receiveMotion` first ends a drive whose limit has already passed
(`endsAtLimit`), then `setMotion` takes the new state. Motion never shows the car and never ends
a drive by itself, and it never brings an end sooner than the chosen Auto-Stop time or Wait
Time. It changes the [car's absence](#car-presence-and-the-absence-limit) while the car doesn't
show and the absence has a limit (`carAbsence(of:)`):

- Coming to be `inVehicle`, from `unknown` or `onFoot`, counts the absence from now
  (`countCarAbsenceFromNow`), as driving does. A vehicle that stops and moves on doesn't.
- While `inVehicle`, an absence that is a guess gets at least `vehicleStopAllowance`, five
  minutes, whatever its wait or auto-stop delay, since a stop at a light shouldn't end the drive.
  `awaited` is always a guess, and so is `left` when only car audio stopped
  (`sceneDisconnected` false), even on a drive the scene joined earlier, or once the car has been
  driven on since. A longer wait or delay stays as it is. A `left` that the scene's disconnect
  showed is certain and keeps its limit.
- While `inVehicle(moving: true)`, any `usable` reading counts toward the run of readings that
  shows driving, not only one at driving speed, so slow traffic starts the absence again. Once
  the vehicle has stopped, a slow speed could be anything, so it takes driving speed again.
- While `onFoot`, the vehicle and its allowance have gone. The drive ends at the absence's own
  limit, as without motion, or after `onFootGrace`, a minute, from when `onFoot` began or from
  the latest sign of the car after that, if that is later. The minute lets a vehicle showing
  again correct a wrong reading of walking, and it never runs past what the vehicle had: walking
  late in the stop allowance, or late in a delay the scene's disconnect made certain, leaves that
  end as it is. Walking away during a stop that has outlasted a short auto-stop delay so gets a
  minute; with a longer delay, the rest of that delay applies.

With auto-stop at Never the absence has no limit, and motion brings none. A vehicle that stays
stopped gets the allowance once and then ends, so a phone left still in a parked car can't keep
a drive beyond it. If motion readings stop coming while the vehicle counts as moving, slow
readings still count as driving until the drive's eight hours pass. `countCarAbsenceWithinTheClock`
moves an `onFoot` start that is ahead of the clock to the clock's time. Readings that show
driving end `onFoot`; that changes no end, since driving counts the absence from then and every
wait is at least the grace. Core Motion reports a train or a bus as a vehicle too.

iOS may end the app's process when Motion & Fitness access changes in the Settings app, as it
does for other privacy settings. The drive is then lost with its process like any other
([Live Activity lifecycle](#live-activity-lifecycle)), and the fall back to the timers within a
second applies only where the process survives the change. Which of the two happens is a device
check ([Development](Developer-Development#device-validation)).

`MotionDetectionTests` in `DriveSessionControllerTests.swift` covers, with `TestMotionSensor`:
what it takes to read motion and what stops it, including access lost or allowed during a drive,
in the Settings app or from Compasslet's Settings, and a dismissed Live Activity; the stop
allowance after car audio stops, with a
longer auto-stop, during a short wait, after the scene has gone or the car was driven on, and
not for a car the scene showed leaving, whichever of the scene and car audio reports it first;
slow traffic in a moving
and a stopped vehicle, and a vehicle that stops and moves on; walking away, which leaves a long
wait as it is, walking during the stop allowance with a short and a long auto-stop and late in
it, and late in auto-stop; an unsure reading of walking and one of cycling, walking before a
vehicle shows, a vehicle after walking, Never, and walking while the car shows; a clock set
back while on foot; a reading after the limit has passed and one for a drive that has ended;
and what the Start shortcut states. `VehicleMotionTests` in
`Tests/CompassCoreTests` covers each transition. Core Motion's own timing and accuracy can only
be checked on a phone in a car ([Development](Developer-Development#device-validation)).

## Live Activity lifecycle

The drive's view of its Live Activity is `DriveSession.liveActivity`, a
`DriveSessionController.LiveActivityStatus`: `starting`, `active`, `dismissed` or
`unavailable`. With no drive there is no status, so a drive-less `starting` can't be
represented. `compactStatus` and `isLiveActivityRunning` are computed from `state`:
`compactStatus` is `inactive` when idle, `unavailable` after a Live Activity start failed
without CarPlay, and otherwise the drive's status. `isLiveActivityRunning` is true while a
drive runs with its activity `starting` or `active`; the phone's Live Activity button reads it,
and shows while it is true even without the car (`CompassView.showsLiveActivityButton`), so a
drive started away from the car or kept by Auto-Stop can be ended there.
After a start from that button, `CompassView.toggleLiveActivity` shows the Live Activity
Couldn't Start alert whenever `compactStatus` is `unavailable` and setup is `ready`, with or
without a drive: without Compasslet's CarPlay scene the failed start leaves none.

`CompassActivityController` holds the system activity's `handle`, a `starting` flag and its
own `generation`. Its `start()`, `end()`, content writes and rewrites all run in order on its
one queue (`operation`, `enqueue`), each joining it when it is called, so a start always
follows the survivor cleanup or an earlier end, and an end always follows queued writes. An
end called while a request waits in the queue or is in flight overtakes it: a waiting request
is never made, a request in flight has its result ended, and either way `start()` throws
`cancelled`.

```mermaid
stateDiagram-v2
    [*] --> inactive
    inactive --> starting: beginDrive
    inactive --> unavailable: manual start without CarPlay while Live Activities are off
    starting --> active: Activity.request succeeds
    starting --> unavailable: request fails (drive continues only with CarPlay)
    active --> dismissed: user or system ends the activity (drive continues only with CarPlay)
    dismissed --> starting: manual start during the drive
    unavailable --> starting: manual start during the drive
    starting --> inactive: drive ends
    active --> inactive: drive ends
    dismissed --> inactive: drive ends
    unavailable --> inactive: drive ends, or the next phone activation while idle if Live Activities are allowed
```

Activities left from an earlier process are ended by `prepare()`, once per process, before the
first drive, phone activation or intent. `end()` also ends every surviving activity
(`LocalCompassActivitySystem.endSurvivors`). The End intent reports a surviving activity as
ended, not as not running (`hasLiveActivity`).

Every write sets a stale date 5 minutes ahead (`staleInterval`, `stamped`). While the drive's
status is `starting` or `active`, each heartbeat calls `renew()`, which does nothing until the
controller holds an activity, then writes a held reading whose refresh interval has passed (see
[Live Activity content](#live-activity-content)), and otherwise rewrites the last content once
nothing has been written for 60 seconds. When the process is terminated during a drive (force
quit, crash or memory pressure), nothing renews the activity, so the system marks it stale
within 5 minutes and the card shows travel as unavailable instead of the last direction. It
stays until the app next launches, the End shortcut runs, or ActivityKit's own limit ends it.

The controller is the only writer of the `activity` [diagnostics](#diagnostics) clock
(`CompassActivityController.observeDiagnostics` in
`App/LiveActivity/CompassActivityController.swift`), so the clock follows `handle`, whether an
activity exists, rather than the drive's status. It observes the surface active once a request
returns an activity and on each `renew()`, so the clock keeps running between writes, which a
lower update frequency or a stop makes further apart than its 2 s gap. It observes it inactive
on a dismissal (`dismissed`) and on every `end()`, including the one a drive's end queues. A
request that fails or that an end overtakes never observes it active, and a Live Activity
started again during a drive starts a new diagnostics session.

## Live Activity content

While the drive's status is `starting` or `active`, it hands each presentation to the
controller with `show` and each location interruption with `invalidateReading`. The controller
keeps only the newest presentation not yet written and a clear that stays pending until it is
written; a clear also drops a presentation handed over before it and the rewrites queued before
it. One queued drain (`drain`) writes the clear first and then the latest presentation, again
whenever more arrives during a write, and only while an activity shows. A successful start
drains what was handed over during the request. `CompassActivityController.write` decides what
reaches the card:

- a usable reading is written only when it is a current travel bearing
  (`CompassSample.isCurrent(at:)` in `Sources/CompassCore/TravelCourse.swift`: the vehicle's
  course against true north, a heading in 0..<360, and 0 to 5 s old) when it is handed over
  (a held reading is the one deliberate exception, below), and only when its rounded
  degrees or cardinal point change, at most once per refresh interval. The interval comes from
  the update frequency setting (`LiveActivityUpdateFrequency`, read through the controller's
  `refreshInterval` closure at each write): every second by default
  (`changedReadingInterval`), or every 5 or 15 seconds. A clock that is now before the last
  changed reading written, as after it is set back, counts as past the interval (`hasPassed`),
  so the card doesn't also wait out the time the clock went back. The CarPlay screen
  (`CarPlayPresentation.init`) shows a bearing by the same rule, with its own gate;
- at the standard rate, a changed reading that comes within the interval is passed over, as
  before the setting existed. At a slower rate it is held (`heldReading`) and written, with
  its own sample time, once the interval has passed, by the drain after the drive's next
  `renew()`. A newer changed reading replaces it, and a reading back at the direction shown, a
  write without a bearing, a clear, a dismissal or an end drops it, so a turn just before a
  stop still reaches the card. This is a deliberate exception to the 5 s rule: the reading was
  current when it was handed over, and is written up to an interval after it was recorded,
  with that sample time, so the card dates it correctly. A held reading recorded longer ago
  than the interval plus the 5 s lifetime, as when the renewal comes late, or dated after
  the clock, as when the clock was set back since, is passed over
  (`isRecentEnough`);
- at a slower rate, a changed reading while no bearing is shown, as after a clear, is written
  at once rather than waiting out the interval since the last bearing. The standard rate keeps
  its limit there, as before the setting existed;
- while a reading is retained (`retainedBearing`), slow, unreliable or unavailable input, or a
  handed-over bearing that aged past 5 s in the queue (`CompassSample.hasExpired(at:)`), leaves
  the card unchanged, so the last direction and its sample time stay visible through stops. A
  usable sample that was never current, such as one dated after the clock, clears it;
- `invalidateReading()` after a location interruption clears the retained reading and shows
  unavailable, even if the card already shows unavailable. The clear writes a new expiry,
  replacing any renewal whose queued rewrite it invalidated;
- `waiting` clears a retained reading;
- when no bearing is shown, an identical status and appearance adds no write, including a
  repeated `waiting` during startup or the unavailable presentation following a clear. Changed
  statuses and appearances are written immediately; duplicate input does not move `lastWrite`,
  so the 60-second renewal still keeps the card current. Explicit clears bypass this comparison
  and still invalidate queued work and drop held readings.

```mermaid
stateDiagram-v2
    [*] --> NoBearing: request starts with waiting
    NoBearing --> NoBearing: same status and appearance / skip write
    NoBearing --> NoBearing: changed status or appearance / write
    NoBearing --> NoBearing: renewal due / rewrite with fresh expiry
    NoBearing --> NoBearing: interruption / clear and refresh expiry
    NoBearing --> Bearing: current usable sample / write within update policy
    Bearing --> NoBearing: interruption, waiting or invalid usable sample / clear
    Bearing --> Bearing: stop or expired input / retain sample
    NoBearing --> [*]: end or dismissal
    Bearing --> [*]: end or dismissal
```

`validity` and the queue's `generation` drop queued rewrites that a later clear, dismissal or
end has overtaken. Appearance changes and stale-date renewals rewrite the last content with a new
stale date without changing its sample time. The controller follows the Live Activity's
appearance through `Observations` on `AppearanceStore.preferences` (`appearanceObservation`),
which delivers a change after the change itself, coalesces quick ones and skips values equal to
the last one it applied.

## Background start intent

`StartLiveActivityIntent` (`CompassLiveActivityIntents.swift:8`) can run in the background,
where When In Use location may not start. Its decisions, and those of `EndLiveActivityIntent`,
live in `LiveActivityShortcut` (`CompassLiveActivityIntents.swift`), which works on any
`ShortcutDrive`, so `LiveActivityShortcutTests` covers the intents' decisions without
ActivityKit or location. `DriveSessionControllerTests` covers the `Waiting` state.

```mermaid
stateDiagram-v2
    [*] --> AlreadyRunning: drive running with active or starting activity
    [*] --> Starting: otherwise, startLiveActivity()
    Starting --> Waiting: no CarPlay scene and the intent can continue in the foreground
    Starting --> Done: CarPlay scene connected, can't continue in the foreground, or no drive started
    Waiting --> Done: reading received and 1 s passed, CarPlay connected, or drive ended
    Waiting --> Foreground: notInUse reported during this start or not yet recovered from, or no reading within 5 s
    Foreground --> Done: drive ended, app foregrounded, drive started again
    Foreground --> Done: user doesn't continue (drive stays ended)
```

`needsForegroundStart` (`DriveSessionController.swift`) is the `Waiting` state. It waits for
the drive to change (`ChangeSignal.wait(until:)` in `App/Driving/ChangeSignal.swift`, woken by
the controller's `changes.signal()` on each sensor event, CarPlay connection and drive end), for
the second after a reading, or for the timeout, rather than polling. `ChangeSignalTests` covers
the signal on its own: a wait ends at the next signal, its deadline or its task's cancellation,
and leaves no waiter behind. A cancelled wait reports that no foreground start is needed.

`Waiting` reads `DriveSession.notInUseReport` (`NotInUseReport` in `DriveSessionController.swift`),
which records what location reported during the current start: `unreported`, `reported(at:)`
with no newer reading since, or `recovered` once a reading newer than the report came. `receive`
sets it on every `notInUse`, whether or not Compasslet is active on CarPlay, and moves it to
`recovered` on a newer reading. A start is the drive's `beginDrive`, or `startLiveActivity`
starting a dismissed or failed Live Activity again, which leaves location running and so drops
a `recovered` report but keeps an unrecovered one. Any report during the start sends a
background start to the foreground, `recovered` included, because a reading right after the
report doesn't show that location carries on; Core Location doesn't document whether readings
keep coming after `insufficientlyInUse` for a When In Use session started in the background. So
a Start shortcut run later in a drive that got `notInUse` and then carried on starts only its
Live Activity again ([#348](https://github.com/lunchbox-labs/compasslet/issues/348), fixed by
[#354](https://github.com/lunchbox-labs/compasslet/pull/354)). `StartShortcutAfterNotInUseTests`
in `DriveSessionControllerTests.swift` runs the shortcut on the real controller for each case.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Unreported: beginDrive
    Unreported --> Reported: notInUse
    Reported --> Reported: notInUse
    Recovered --> Reported: notInUse
    Reported --> Recovered: newer reading
    Recovered --> Unreported: Live Activity started again
    Reported --> Reported: Live Activity started again
```

Any `notInUse` report while Compasslet isn't active on CarPlay starts a wait
(`DriveSession.notInUseSince`, set by `startNotInUseWait` from `receive`). During `Waiting` the
intent ends the drive first; after `Waiting` has settled, or when it was skipped, the wait is what
ends it. A reading taken after the wait started or CarPlay activation (`clearNotInUse`) clears
it; otherwise the deadline timer ends the drive at the first moment past 15 seconds after the
wait started. The drive holds background time from the start of the wait until it clears or the
drive's Live Activity has ended, so suspension can't stop the timer first. `notInUseSince` is nil
whenever Compasslet is active on CarPlay, so `endsAtLimit` and `armDeadline` read it alone.

A report while Compasslet is active on CarPlay starts no wait, since Compasslet in use on CarPlay
keeps location running, and no new report comes if location stops once the scene resigns. So
`DriveSession.notInUseReportedAt` keeps the time of every report, active or not, until a reading
taken after it comes while the scene isn't active. Readings while it is active don't clear it,
because they don't show that location keeps running without the scene. When the scene resigns
(`carPlayResignedActive`, which `carPlayDisconnected` also calls) while it is set and no wait
runs, the wait starts then, as it does in `receive`
([#356](https://github.com/lunchbox-labs/compasslet/issues/356), fixed by
[#359](https://github.com/lunchbox-labs/compasslet/pull/359)). So after such a report, every
resignation waits, and the first reading taken after it clears the wait and the report; a
disconnect then ends the drive 15 s later without one, whatever the auto-stop choice. Activation
clears the wait but not the report, so the next resignation waits again. A reading taken before
the resignation leaves the wait running whether it is delivered before or after it. A reading
taken after a wait started but before a later report clears that wait and starts another from
then, because the later report still has no newer reading.
`NotInUseReportWhileCarPlayIsActiveTests` in `DriveSessionControllerTests.swift` covers each of
these.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Running
    Running --> NotInUse: notInUse, not active on CarPlay
    Running --> Reported: notInUse, active on CarPlay
    Reported --> Reported: notInUse or any reading
    Reported --> NotInUse: scene resigns or disconnects
    Reported --> Ended: any stopDrive
    NotInUse --> Running: reading newer than the wait's start and every report
    NotInUse --> NotInUse: reading newer than the wait's start but not a later report
    NotInUse --> Running: CarPlay activation once a reading has cleared the report
    NotInUse --> Reported: CarPlay activation while the report stands
    NotInUse --> Ended: 15 s without a newer reading, or any other stopDrive
```

`LiveActivityShortcut.start` asks for the shortcut's `carWait` on both of its starts.
`LiveActivityShortcut.outcome(of:)` answers `startedWithoutCarPlay` with the drive's wait
(`DriveSessionController.carWaitDelay`), whose dialog says the drive ends after that time
without driving unless you open Compasslet on CarPlay, only while the drive awaits the car
(`DriveSessionController.isAwaitingTheCar`, true for `awaited`), read when the run ends rather
than from the connection flags, since the car can come or go during the run. A new drive started
away from the car starts `awaited`, and a kept drive whose Live Activity the intent starts again
away from the car moves to `awaited` from then (see [Car
presence](#car-presence-and-the-absence-limit)), so the stated wait holds either way, whatever
Auto-Stop is set to ([#357](https://github.com/lunchbox-labs/compasslet/issues/357), fixed by
[#358](https://github.com/lunchbox-labs/compasslet/pull/358)). A drive that is `present`, or
`left` because CarPlay disconnected or car audio dropped during the run, answers `started`
("Live Activity started."): it ends on Auto-Stop, which no dialog states.
`StartShortcutAwayFromTheCarTests` in `LiveActivityShortcutTests.swift` runs the shortcut on the
real controller for a kept drive with Auto-Stop at 1 minute and Never, car audio found or gone
at the start, the car connecting after it, CarPlay disconnecting during the restart, car audio
dropping during the wait for location, the Live Activity dismissed again, and a new drive, each
checked to run past the app's minute to the end of the 15 minutes, driving that starts the wait
again, and starts whose shortcuts set shorter Wait Times, one after another. `CarWaitTests` in
`DriveSessionControllerTests.swift` covers the wait on the controller: the minute and the
shortcut's wait, car audio during the wait, a Live Activity started again away from the car with
the shortcut's wait, and a dismissal during it.

## CarPlay scene

`CarPlaySceneDelegate` maps scene callbacks to the drive through `CarPlayLifecycleBridge`,
whose `generation` drops an activation that a resign has overtaken.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Connected: didConnect, carPlayConnected()
    Connected --> Active: sceneDidBecomeActive, carPlayActivated()
    Active --> Connected: sceneWillResignActive, carPlayResignedActive()
    Connected --> [*]: disconnect, carPlayDisconnected()
    Active --> [*]: disconnect
```

Activation starts a drive when setup is `ready`, no drive runs and the scene isn't suppressed.
Connection alone doesn't start one. Connection also starts the template's
[updates](#carplay-update-gate), which disconnect stops, and activation starts its style check,
which resign and disconnect stop. Disconnect is reached from either
`sceneDidDisconnect` or `didDisconnectInterfaceController`; the second call finds no bridge
and no updates.

Resigning, which a disconnect does first, starts the drive's not-in-use wait when location
reported that the app isn't in use and no reading has come since while the scene wasn't active
(see [Background start intent](#background-start-intent)).

## CarPlay update gate

`CarPlayUpdateGate` (`CarPlayPresentation.swift:57`) shows a new bearing at most every 10
seconds (`CarPlayUpdateGate.slot`). Changes without a bearing (status text, drive ended) pass
at once, so a status can replace a bearing within the slot, and the next bearing then waits for
the slot to end. A clock set back before the last bearing shown ends its slot. When it holds a
value back, `heldUntil` reports when that slot ends; a value equal to the one showing isn't
held, and leaves `heldUntil` nil.

`CarPlayTemplateUpdates` (`App/CarPlay/CarPlayPresentation.swift`) feeds the gate for each
connected scene. `CarPlaySceneDelegate` creates it on connect and passes the drive through once
before setting the root template. `start()` then follows an `Observations` sequence over what
each pass reads from the drive (`presentation`, `setupStatus` and `isDriving`) and over Debug
Mode (`CompassDiagnostics.isEnabled`). The sequence's first value makes a second pass on
connect, now that the template is shown, and each later change makes one more. Apart from the
style check and the Debug Mode tick below, nothing runs while those values are unchanged. A held
bearing would otherwise wait for an unrelated change, so while the gate holds one, a single
`DriveClock` timer is set for `heldUntil`, and its pass shows the value the drive has then.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Following: didConnect, pass, start()
    Following --> Following: drive or Debug Mode change, value shown or already showing
    Following --> Holding: drive change, gate holds a bearing, timer for heldUntil
    Holding --> Holding: drive change held until the same end, timer kept
    Holding --> Following: drive change shown or already showing, timer cancelled
    Holding --> Following: timer at heldUntil, pass
    Following --> [*]: disconnect, stop()
    Holding --> [*]: disconnect, stop(), timer cancelled
```

`stop()` cancels the observation task and the timer, so neither outlives the scene, and
`isolated deinit` does the same if the delegate drops it without stopping. The observation
task holds the updates weakly and checks for cancellation after each wait, so a change
already on its way when CarPlay disconnects makes no pass. A pass also depends on the time,
because a bearing stops showing once its sample is more than 5 seconds old; the drive
publishes an `unavailable` presentation when its reading expires (`expireReading`), and that
change makes the pass that clears the bearing.

The dial's light or dark style and scale come from the car's trait collection
(`CPInterfaceController.carTraitCollection`), not the drive, and CarPlay gives a non-navigation
app no trait-change callback for it (only navigation apps get `carWindow`, and the scene isn't a
`UIWindowScene`). `contentStyleDidChange` reports the scene's content style, which Apple doesn't
document as the trait collection's style, nor whether the collection has changed by the time it
arrives; with Always Show Dark Map on, the content style can stay dark while the interface style
changes. `CarPlayCompassTemplate.refresh(traits:)` redraws the current content when those traits
differ from the ones it was drawn for, and draws nothing when they match.

`CarPlayStyleCheck` (`App/CarPlay/CarPlayPresentation.swift`) decides when `refresh(traits:)`
runs. `CarPlaySceneDelegate` creates one on connect. `check()` runs it at once: on every pass,
after any new value is drawn (so a pass that draws a value finds its style already current), and
on the main actor's turn after `contentStyleDidChange`. While the scene is active, the check also
keeps one `DriveClock` timer for `CarPlayStyleCheck.interval` (1 second) after the last check,
and every check restarts it. Passes that come at least that often, as while moving, leave it
nothing to do; on an idle scene (no drive, a drive that has ended, or a parked drive whose shown
value doesn't change), it checks once a second. Activation checks and starts the timer; resign
and disconnect cancel it, and `isolated deinit` does the same if the delegate drops the check
without resigning it. A check on an inactive scene, from a pass or a content style change, sets
no timer.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Inactive: didConnect
    [*] --> Active: didConnect on an active scene, check, timer
    Inactive --> Inactive: pass or content style change, check
    Inactive --> Active: sceneDidBecomeActive, check, timer
    Active --> Active: pass or content style change, check, timer restarted
    Active --> Active: timer after 1 s without a check, check, timer
    Active --> Inactive: sceneWillResignActive, timer cancelled
    Active --> [*]: disconnect, timer cancelled
    Inactive --> [*]: disconnect
```

Passes also observe the `fullscreen` diagnostics surface, which counts a gap over 2 seconds as
a new session. While Debug Mode is on, a drive runs and the scene is active,
`CarPlaySceneDelegate.observeDiagnostics` sets one task to observe again a second later, so
stretches with nothing new to show still count as active. It stops at the first observation
with any of those false, and on resign and disconnect. Switching Debug Mode on makes a pass,
which starts it.

## Travel course filter

`TravelCourseFilter.update` (`Sources/CompassCore/TravelCourse.swift:69`) maps each reading to
`usable`, `slow`, `unreliable` or `unavailable`. Any rejection resets the smoother; a
non-increasing timestamp starts a new smoothing sequence.

## Phone heading

`HeadingController` (`App/Heading/HeadingController.swift`) runs while the phone scene is
active.

```mermaid
stateDiagram-v2
    [*] --> inactive
    inactive --> unavailable: start, no heading hardware
    inactive --> waiting: start
    inactive --> denied: access denied while stopped
    waiting --> Sensing: first event
    state Sensing {
        live --> stale: no reading for 5 s
        live --> calibration: invalid accuracy
        live --> interrupted: sensor error
        live --> denied: access denied
        stale --> live
        calibration --> live
        interrupted --> live
        denied --> live
    }
    waiting --> inactive: scene leaves active
    live --> inactive: scene leaves active, last reading kept for the app switcher
```

The first event after `waiting` can lead to any state inside `Sensing`. When the scene leaves
active, only `waiting` and `live` become `inactive` (a `live` reading older than 5 s becomes
`stale` first); `stale`, `calibration`, `interrupted`, `denied` and `unavailable` keep their
status while stopped, and the next start resets to `waiting`.

Under Reduce Motion with the dial kept, readings within 4 degrees of the shown one keep the
shown angle.

`HeadingController.hasSample` (`App/Heading/HeadingController.swift`) is derived from `sample`
and changes only when a reading appears or clears, and `status` is set only when it changes. The
phone screen's layout reads those two, so only the dial, readout and accuracy views in
`App/Heading/CompassView.swift`, which read `sample`, redraw at the heading rate.
Within the dial, the rim's ticks don't depend on the bearing (`DialTicks` in
`App/Heading/CompassDial.swift`): the dial rotates them as one layer, so a reading changes
that rotation, the four labels and the pointer, and rebuilds no tick.

## Phone location and city

`PhoneLocationController` (`App/Heading/PhoneLocationController.swift`) acquires while active,
authorized and services are on. With approximate access it still acquires but discards every
fix and shows the approximate state. Fixes older than 30 seconds or less accurate than 100 m
are cleared. The city lookup runs at most once a minute: after 500 m of movement, while there
is no city yet, or every 10 minutes. A result is dropped if the fix has since moved 500 m or
been cleared.

## Welcome tour and tip

`OnboardingState` (`App/Onboarding/OnboardingState.swift`) steps through `compass`,
`liveActivity` and `shortcuts`. Finishing or skipping stores `onboarding.tourCompleted`; a
tour interrupted by termination starts again on the next launch. Replay from Settings starts at
`compass` and gives the Live Activity button tip a new identifier, because TipKit can't reset
one tip. The location prompt waits until the tour ends.

## Diagnostics

`CompassDiagnostics` (`App/Diagnostics/CompassDiagnostics.swift`) is off by default. Turning it
off erases all events. While on, each surface (`activity`, `fullscreen`) has a clock that is
active or paused; gaps over 2 seconds and process changes start a new session rather than adding
time. Events are kept for 30 active minutes per surface, up to 50,000. Only the app's process
writes the store, under one lock, so each call is written before it returns and events keep the
order of the calls. The store is two files in Application Support's `Diagnostics` folder:
`settings.json` holds the switch, the clocks and the next sequence number, and is saved on each
observation and switch change; `events.jsonl` holds one event per line. Recording an event
doesn't save settings, because opening the store takes the next sequence number from the last
line; disabling and clearing save it before they erase the log. Each write is applied in memory
as soon as it succeeds, so memory matches the files when a later write fails: turning Debug Mode
off erases the events first, so if saving the switch then fails, Debug Mode stays on with an
empty log. A failed append is cut back off the file, so no fragment joins the next line. Opening
the store drops lines that don't decode, including those naming a surface or kind this version
doesn't record. A settings file that doesn't decode deletes both files and starts with Debug
Mode off. Events past retention stay in the file, skipped when it's read, until enough build up
to rewrite it; a failed rewrite waits for another 1,000 lines. `isEnabled` is observable, so
Settings and the debug sample time update as it changes. `shared` is created once per process.
It first deletes the old SQLite store's `Diagnostics` folder from the App Group container, since
that log can no longer be cleared from Settings. If the folder or its files can't be read then,
diagnostics stay unavailable until relaunch. The export is a temporary file removed when its
share sheet closes or Debug Mode is turned off.

`CompassActivityController` is the only writer of the `activity` clock, so the clock follows
whether the app holds an activity (see [Live Activity lifecycle](#live-activity-lifecycle)).

A repeat of a surface's state under 1 s after the last call written isn't written, so settings
are saved at most about once a second per surface, but it still counts as seen
(`ObservedState` in `App/Diagnostics/CompassDiagnostics.swift`). The 2 s gap runs from the last
call seen, and the time counted from the clock's last write, so a beat that wakes late after a
repeat keeps the session, as when the first heartbeat after a Live Activity request lands under
1 s after it. `record` takes an event from the clock's write until 2 s after the last call
seen, or 3 s of wall time. A repeat counts only while the clock holds the call it repeats
(`State.lastSeen`), so repeats of a call whose write failed can't bridge a gap. Measuring the gap
from the last call written split such a session in two
([#343](https://github.com/lunchbox-labs/compasslet/issues/343), fixed by
[#355](https://github.com/lunchbox-labs/compasslet/pull/355)).
