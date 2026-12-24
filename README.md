# Mnesa

Mnesa is an iPhone reminder app design. Each reminder has its own interval, lifetime, editable text and alert style.

## Start here

Download or clone this repository and open [Mnesa-Prototype.html](Mnesa-Prototype.html) in a browser. No build, server, accounts or downloads are required. Use a fresh browser profile to see the four sample reminders. Tap a card to edit it, use the switch to pause it, or tap New reminder. The sliders open settings and notification history.

This is a design handoff. The browser simulates notifications while open. It does not schedule iOS notifications. No native app has been built yet.

## Prompt for the implementation agent

> Build Mnesa as a native SwiftUI iPhone app in this repository. Read AGENTS.md, DESIGN.md and IMPLEMENTATION.md first. Render Mnesa-Prototype.html and inspect its CSS, SVG and interaction states. Use assets/ for the original vector artwork. Preserve the approved design. Plan the implementation and identify iOS limits before coding. Keep the reference files intact. Verify each screen against the prototype, test independent schedules on device, and report what you actually ran, any differences and outstanding limits. Do not claim background delivery from a preview or simulator test.

The prototype is the visual reference. [Design](DESIGN.md) explains how to translate it to iPhone. [Implementation](IMPLEMENTATION.md) covers behavior, platform constraints and acceptance tests.

## Reference screens

<img src="reference/home.png" alt="home" width="205"> <img src="reference/editor.png" alt="editor" width="205"> <img src="reference/preview.png" alt="preview" width="205"> <img src="reference/settings.png" alt="settings" width="205">

Captured at 393 × 852 in Edge with the sample clock fixed at 09:41. System typography will differ on iOS. Run `node tests/smoke.cjs` to check the prototype model.
