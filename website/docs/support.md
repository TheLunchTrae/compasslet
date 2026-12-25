# Support

## Get Help

Read the [User Guide](https://github.com/TheLunchTrae/compasslet/wiki/User-Guide) for
how Compasslet works on iPhone, with CarPlay and in the Live Activity.

To report a problem or ask a question, use the form below. Include your iPhone model,
iOS version and the steps that cause the problem. Don't include your location, and add
contact details only if you want a reply.

<iframe src="https://docs.google.com/forms/d/e/1FAIpQLSd8dvQVngBTSC7XOndH6JI4uzHme1XR95hCu_PJRfu_T0MOxA/viewform?embedded=true" title="Compasslet support form" width="640" height="1076" loading="lazy" style="display: block; width: 100%; max-width: 640px; border: 0;">Loading…</iframe>

If the form doesn't load, open the
[support form on Google Forms](https://docs.google.com/forms/d/e/1FAIpQLSd8dvQVngBTSC7XOndH6JI4uzHme1XR95hCu_PJRfu_T0MOxA/viewform).
If you have a GitHub account, you can also
[open an issue on GitHub](https://github.com/TheLunchTrae/compasslet/issues/new).
GitHub issues are public, so don't include your location or other personal details there.

## Common Questions

**The direction seems wrong.** The phone compass points relative to magnetic north. Move
away from magnets, metal and electronics, and follow any calibration prompt.

**CarPlay shows no direction.** Allow While Using location access with Precise Location
on iPhone, then open Compasslet from the CarPlay launcher. CarPlay shows the direction
you are travelling, so it updates once the car is moving.

**The Live Activity doesn't appear or doesn't end.** It starts when you open Compasslet on
CarPlay and ends once the Auto-Stop time has passed after CarPlay disconnects (a minute
unless you change it in Compasslet's Settings › Live Activity › Auto-Stop), and iOS
decides when to show it. If you keep driving after CarPlay disconnects, the Auto-Stop time
starts once you stop or slow to a crawl. With Motion & Fitness access, a stop in the car can
keep it running for at least 5 minutes when Compasslet can't tell that CarPlay disconnected.
Make sure Live Activities are allowed for Compasslet in the Settings app. Once you've opened
Compasslet on CarPlay, or while something plays through the car, you can also start or end it
yourself with the round play or stop button (Start Live Activity or End Live Activity) at the
bottom right of the compass screen on iPhone. The stop button also shows whenever the Live
Activity is running. The same actions are in the Shortcuts app, and you can ask Siri to "Start
Compasslet Live Activity". Starting it from Shortcuts or Siri usually doesn't open
Compasslet, and it ends after the Start Live Activity action's Wait Time, 15 minutes by
default, if Compasslet doesn't find CarPlay and you aren't driving. You can change the Wait
Time on the action in the Shortcuts app. Travelling faster than about 10 mph (16 km/h) by
other means, such as a train or bus, also keeps it running. Tap the stop button or run End
Live Activity to end it.

## Start the Live Activity

Open Compasslet on CarPlay to start the Live Activity. To start it whenever CarPlay connects and
end it when CarPlay disconnects, add the [Live Activity Shortcuts](shortcuts.md). They usually
run without unlocking your iPhone or opening Compasslet. You can also open that page from
Compasslet's Settings › Help › Live Activity Shortcuts.

## Diagnostics

If you are asked for diagnostics, follow
[Collect Diagnostics for Support](https://github.com/TheLunchTrae/compasslet/wiki/User-Diagnostics).
Diagnostics contain timing events with dates and times, not your location. See the
[Privacy Policy](privacy.md).
