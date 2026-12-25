# Compasslet

See your direction on iPhone and while driving with CarPlay.

- A phone compass that works while stationary, with dial and text displays.
- A CarPlay app showing your travel direction.
- A compact Live Activity that shows your travel direction, and when it was recorded,
  keeping it visible through stops.
- Support for VoiceOver, larger text and Reduce Motion.

Requires iOS 27 or later. The phone compass points relative to magnetic north;
nearby magnets and metal can affect accuracy. CarPlay shows travel relative to
true north, including reverse movement, rather than where a stationary car points.
While you're moving, CarPlay shows a new direction every 10 seconds; iOS controls
when the Live Activity is displayed. Ordinary Home Screen and Lock Screen widgets
are not included.

## Using CarPlay

While parked, open Compasslet on iPhone and allow While Using location access with Precise
Location. Use Settings to repair permissions if needed; Always access is not required. Open
Compasslet from the CarPlay launcher to start the Live Activity; connecting to CarPlay alone
doesn't start it. Settings › Help › Live Activity Shortcuts opens the website's page of
shortcuts that start it when CarPlay connects and end it when CarPlay disconnects.

Switching to Maps keeps the Live Activity running with the background location indicator. If
Compasslet can't keep reading location after you switch, the Live Activity ends about 15 seconds
later. It ends when you tap or run End Live Activity, when location access or Precise Location
is turned off, or after 8 hours. It also ends a minute after CarPlay disconnects (change this in
Settings › Live Activity › Auto-Stop; see [Live Activity Settings](#live-activity-settings)),
and after the Start Live Activity action's Wait Time, 15 minutes by default, when you start the
Live Activity from Shortcuts or Siri unless Compasslet finds CarPlay (change this on the action
in the Shortcuts app; see [Start Live Activity Wait Time](#start-live-activity-wait-time)).
Compasslet finds CarPlay once you've opened it on CarPlay, or while something plays through the
car. For drives where neither happens, the Live Activity also keeps running
[while you drive](#while-you-drive), and a parked start from a CarPlay automation gets the full
wait. While the Live Activity runs without CarPlay, the compass screen's stop button ends it.
Dismissing the Live Activity stops location use unless Compasslet is connected on CarPlay. To
show it again, run the Start Live Activity shortcut, or tap the compass screen's play button,
which shows while Compasslet finds CarPlay. Opening Compasslet on CarPlay also starts it again,
unless you dismissed it while Compasslet was connected there.

### While You Drive

When Compasslet doesn't find CarPlay, driving keeps the Live Activity running. Each time your
iPhone's location shows you moving faster than about 10 mph (16 km/h) for a few seconds, the
Wait Time or Auto-Stop time starts again, so the Live Activity ends only once that time passes
with neither CarPlay nor driving. A stop shorter than that time, as at a traffic light with
Auto-Stop at 1 Minute, doesn't end it. Slow traffic and places without a good location signal,
such as a tunnel, count as a stop.

If something played through the car and then stopped, Compasslet may count CarPlay as
disconnected, and the Auto-Stop time, a minute by default, applies in place of the Wait Time.
Choose a longer Auto-Stop time if the Live Activity ends at long stops.

Compasslet can't tell a car from a train, a bus or a bicycle by speed, so the Live
Activity keeps running on those too. Tap or run End Live Activity to end it. Driving doesn't
start a Live Activity, and it doesn't keep one you dismissed.

With [Motion & Fitness access](#motion-activity), Compasslet can keep the Live Activity running
through a stop in the car.

### Motion Activity

Compasslet asks for Motion & Fitness access when you open it, once you've allowed location,
while CarPlay isn't connected and the Live Activity isn't running. With it, Compasslet reads
your iPhone's motion activity while the Live Activity runs, so it can tell a stop in the car
from leaving it. Motion never ends the Live Activity sooner than the Wait Time or Auto-Stop time
you chose. When it can't find CarPlay:

- While you're in a vehicle, if you haven't opened Compasslet on CarPlay during the drive, the
  Live Activity keeps running for at least 5 minutes at a stop, or for the Wait Time or
  Auto-Stop time if that is longer. Compasslet keeps using your location until it ends. Slow
  traffic that still moves faster than a walk counts as driving.
- Once you walk away from the car, those 5 minutes no longer apply, and the Live Activity ends
  when the Wait Time or Auto-Stop time does, counted from when you stopped driving. If a stop
  has already run past that time, it ends about a minute after you walk away.

With a Wait Time of 1 minute, the Start Live Activity shortcut says that, unless you open
Compasslet on CarPlay, the Live Activity ends after a minute without driving, or 5 minutes if
you're stopped in a vehicle.

iOS can take a little while to notice that you've stopped or started walking, and it reads a
train or a bus as a vehicle too. It has to be sure that you're walking, so if you leave the car
another way, as in a wheelchair, or it isn't sure, the times in the first point apply, as for a
stop. When motion shows nothing clear, the Wait Time and Auto-Stop time apply as described
above.

Compasslet's Settings › Permissions shows whether Compasslet has Motion & Fitness access. If you
haven't answered the prompt, Compasslet asks again the next time you open it away from the car.
Until you allow it, the Wait Time and Auto-Stop time apply as described above. Access can be off
for Compasslet or, under Privacy & Security › Motion & Fitness in the Settings app, for the
whole iPhone. Motion activity isn't saved. To turn location or Motion & Fitness on or off, tap
Open Settings to Change Permissions there. Compasslet's page in the Settings app also explains what each
permission is for.

### Live Activity Settings

In Compasslet's Settings › Live Activity:

- **Update Frequency** sets how often, at most, the Live Activity gets a new direction:
  Every Second (the default), Every 5 Seconds or Every 15 Seconds. iOS doesn't always show
  each update right away.
- **Auto-Stop** sets how long the Live Activity continues after CarPlay disconnects: 1 Minute
  (the default), 5 Minutes, 15 Minutes or Never. If you keep driving, the time starts once you
  stop or slow to a crawl. Until it ends, Compasslet keeps using your location. This uses more
  battery. Live Activities always end automatically 8 hours after they start. If you dismissed
  the Live Activity, or it couldn't start, Compasslet stops using your location a minute after
  CarPlay disconnects whatever Auto-Stop is set to, and a Live Activity started from Shortcuts
  or Siri away from the car still ends after the Start Live Activity action's Wait Time passes
  without driving unless Compasslet finds CarPlay. The same goes for a Live Activity started
  again away from the car from Shortcuts or Siri. With Motion & Fitness access, a stop in the
  car can keep it running longer than Auto-Stop, but never shorter. See
  [Motion Activity](#motion-activity).

### Start Live Activity Wait Time

Compasslet's Start Live Activity action in the Shortcuts app has a Wait Time option: how long
a Live Activity it starts waits for Compasslet to find CarPlay before it ends. Choose 1 minute,
5 minutes or 15 minutes (the default) on the action itself, so each shortcut or automation can
have its own. Shortcuts made before the option existed, and asking Siri, use 15 minutes.
Opening Compasslet on CarPlay keeps the Live Activity running, and [driving](#while-you-drive)
starts the wait again. A shorter Wait Time ends the Live Activity sooner after you park, and
also at any stop longer than it, or longer than 5 minutes with
[Motion & Fitness access](#motion-activity). Until it ends, Compasslet keeps using your location,
which uses more battery.
