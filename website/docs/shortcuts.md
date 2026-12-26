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

- The Live Activity stays on while you drive and through short stops, whether or not you open
  Compasslet on CarPlay. Dismissing it also stops location use unless Compasslet is connected on
  CarPlay.
- If your iPhone asks you to unlock it, unlock it when you're parked.
- If the Live Activity ends at long stops, allow Motion & Fitness access in Compasslet's
  Settings › Permissions. If you open Compasslet on CarPlay or play anything through the car, a
  longer Auto-Stop time in Settings › Live Activity also helps.
- Add the End Compass shortcut to end the Live Activity as soon as CarPlay disconnects. Without
  it, the Live Activity ends a minute after CarPlay disconnects, or a minute after you stop
  driving if you drive on, unless you change the Auto-Stop time. With Motion & Fitness access, a
  stop in the car can keep it running for at least 5 minutes.
- If you never open Compasslet on CarPlay or play anything through the car, the Live Activity ends
  15 minutes after you stop driving, even while CarPlay is still connected. To change that, edit
  the shortcut or automation in the Shortcuts app and tap the time in Start Live Activity.

The User Guide explains
[these times](https://github.com/lunchbox-labs/compasslet/wiki/User-Guide#while-you-drive).

If the shortcuts don't help, use the [support form](support.md#get-help).
