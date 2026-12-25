# Live Activity Shortcuts

Compasslet starts its Live Activity when you open it on CarPlay. These two shortcuts start it
when CarPlay connects and end it when CarPlay disconnects, usually without unlocking your iPhone
or opening Compasslet.

Install Compasslet before you add the shortcuts.

<div class="compasslet-downloads" markdown>

[Download Start Compass](downloads/start-compass.shortcut){ .md-button .md-button--primary download="Start Compass.shortcut" }
[Download End Compass](downloads/end-compass.shortcut){ .md-button download="End Compass.shortcut" }

</div>

Start Compass runs Compasslet's Start Live Activity action, and End Compass runs its End
Live Activity action.

## Add the Shortcuts

1. On your iPhone, open this page in Safari and tap **Download Start Compass**.
2. If Safari asks whether to download the file, tap **Download**, then open it from
   Downloads in Safari or in the Files app.
3. The Shortcuts app opens and shows the shortcut. Tap **Add Shortcut**.
4. Repeat these steps for **Download End Compass**.

## Run Them with CarPlay

Each shortcut comes with its CarPlay automation already set up: Start Compass runs when
CarPlay connects, and End Compass runs when it disconnects. The automations arrive turned
off, so turn them on:

1. In the Shortcuts app, tap **Automation**. If you don't see it, tap the Back button first.
2. Start Compass and End Compass are in the list, turned off. If you don't see them, tap the
   Filter button and choose **Turned Off**. Tap **Start Compass** and turn its automation on.
3. So it runs while your iPhone is locked, go back to your shortcuts, tap **Start Compass**,
   tap **Edit**, tap the Info button, tap **Privacy**, then turn on **Allow Running When
   Locked**.
4. Repeat these steps for **End Compass**.

Automations stay on the iPhone where you turn them on, so repeat these steps on each iPhone
you drive with.

## Make Your Own

If you'd rather make the automations yourself, create two in the Shortcuts app instead of
downloading them:

- **Start:** when CarPlay **Is Connected**, run Compasslet's **Start Live Activity**.
- **End:** when CarPlay **Is Disconnected**, run Compasslet's **End Live Activity**.

Match the settings in these samples. Start Live Activity also shows its Wait Time, as in
"Start Live Activity and wait up to 15 minutes for you to open Compasslet on CarPlay", which
the sample leaves out. Keep **Open When Run** on for Start Live Activity, so Compasslet can ask
you to unlock your iPhone if it needs to.

<div class="compasslet-samples" markdown>

![Sample Start automation. When CarPlay Is Connected, with Automation on and Notify off, runs Compasslet's Start Live Activity, with Show When Run off and Open When Run on.](images/start-compass-automation.png){ width="402" height="394" loading="lazy" }

![Sample End automation. When CarPlay Is Disconnected, with Automation on and Notify off, runs Compasslet's End Live Activity, with Show When Run off.](images/end-compass-automation.png){ width="402" height="345" loading="lazy" }

</div>

## While You Drive

- The Live Activity stays on while you drive and through stops shorter than the times below,
  whether or not you open Compasslet on CarPlay. Dismissing it also stops location use unless
  Compasslet is connected on CarPlay.
- If your iPhone asks you to unlock it, unlock it when you're parked.
- Compasslet finds CarPlay when you open it on CarPlay or something plays through the car. If
  it doesn't find CarPlay, a Live Activity started by Start Live Activity ends after the
  action's Wait Time, 15 minutes unless you change it. Driving faster than about 10 mph
  (16 km/h) starts that time again, so it runs out only while you're stopped or moving slower
  than that. To change it, edit the shortcut or automation in the Shortcuts app and tap the
  time in Start Live Activity: 1 minute, 5 minutes or 15 minutes. A shorter Wait Time ends the
  Live Activity sooner after you park, and also at any stop longer than it, or longer than
  5 minutes with Motion & Fitness access.
- If something played through the car and then stopped, Compasslet may count CarPlay as
  disconnected, and the Auto-Stop time, a minute unless you change it, applies in place of the
  Wait Time. If the Live Activity ends at long stops, allow Motion & Fitness access in
  Compasslet's Settings › Permissions, which keeps it running for at least 5 minutes at a stop
  while you're in a vehicle, or choose a longer Auto-Stop time in Settings › Live Activity.
- Add the End Compass shortcut to end the Live Activity as soon as CarPlay disconnects.
  Without it, the Live Activity ends once the Auto-Stop time has passed after CarPlay
  disconnects, and stays on through brief disconnects. If Compasslet never found CarPlay, it
  ends once the Wait Time has passed after you stop driving.
  Travelling on by train or bus keeps it running.

If the shortcuts don't help, use the [support form](support.md#get-help).
