# Support

## Get Help

Read the [User Guide](user-guide.md) for how Compasslet works on iPhone, with CarPlay and in
the Live Activity.

To report a problem or ask a question, use the form below. Include your iPhone model,
iOS version and the steps that cause the problem. Don't include your location, and add
contact details only if you want a reply.

<iframe src="https://docs.google.com/forms/d/e/1FAIpQLSd8dvQVngBTSC7XOndH6JI4uzHme1XR95hCu_PJRfu_T0MOxA/viewform?embedded=true" title="Compasslet support form" width="640" height="1076" loading="lazy" style="display: block; width: 100%; max-width: 640px; border: 0;">Loading…</iframe>

If the form doesn't load, open the
[support form on Google Forms](https://docs.google.com/forms/d/e/1FAIpQLSd8dvQVngBTSC7XOndH6JI4uzHme1XR95hCu_PJRfu_T0MOxA/viewform).
If you have a GitHub account, you can also
[open an issue on GitHub](https://github.com/lunchbox-labs/compasslet/issues/new).
GitHub issues are public, so don't include your location or other personal details there.

## Common Questions

**The direction seems wrong.** The phone compass points relative to magnetic north. Move
away from magnets, metal and electronics, and follow any calibration prompt.

**CarPlay shows no direction.** Allow While Using location access with Precise Location
on iPhone, then open Compasslet from the CarPlay launcher. CarPlay shows the direction
you are traveling, so it updates once the car is moving.

**The Live Activity doesn't appear or doesn't end.** Open Compasslet on CarPlay to start it, and
make sure Live Activities are allowed for Compasslet in the Settings app. iOS decides when to
show it. You can also ask Siri to "Start Compasslet Live Activity", or add the
[Live Activity Shortcuts](shortcuts.md) to start it when CarPlay connects and end it when CarPlay
disconnects. That page also opens from Compasslet's Settings › Help › Live Activity Shortcuts.
Without the shortcuts, the Live Activity ends a minute after CarPlay disconnects, or a minute
after you stop driving if you drive on. You can change the time in Compasslet's Settings ›
Live Activity › Auto-Stop. Started from Siri or Shortcuts when Compasslet doesn't find CarPlay,
it ends after 15 minutes without driving by default. With Motion & Fitness access, a stop in the
car can keep it running for at least 5 minutes. To end it yourself, tap the stop button on the
compass screen or run End Live Activity in the Shortcuts app. The
[User Guide](user-guide.md#using-carplay) covers the other ways it ends.

## Diagnostics

If you are asked for diagnostics:

1. In Compasslet's Settings › Diagnostics, turn on **Debug Mode**.
2. Reproduce the problem.
3. Go back to Settings › Diagnostics and tap **Export Diagnostics**. The share sheet opens with
   a JSON log.

**Clear Logs** deletes the current log without turning Debug Mode off. Turning Debug Mode off
stops collection, clears stored logs and hides both buttons, so export first if you want to keep
a copy.

Logs stay on your iPhone until you export them. They contain timing events, with dates and times,
for the Live Activity and Compasslet on CarPlay, not your location or direction. Compasslet
deletes its own copy of an exported log when the share sheet closes. Files already saved or
shared elsewhere are outside the app's control. See the [Privacy Policy](privacy.md).
