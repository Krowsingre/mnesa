# Mnesa implementation instructions

The owner approved the iPhone interface in Mnesa-Prototype.html. Implement it in native SwiftUI. Preserve this reference, its assets and the handoff as the baseline. Build the app in a separate source directory. Keep user data local. No web wrapper or external services.

1. Read README.md, DESIGN.md and IMPLEMENTATION.md. Run the HTML, inspect its SVG paths and CSS, use every control and record any platform differences before coding.
2. Plan the native model, persistence, notification scheduling and views. Resolve constraints with the owner before changing approved behavior or design. Flag unsupported promises immediately.
3. Match the hierarchy, spacing, type, colors, wordmark, contour art, interaction states and animation timings. Reuse the vectors. Preserve the single screen and sheet flow. No tabs, stats, streaks, dashboards, extra themes, marketing copy or new features without approval.
4. Use real system chrome and safe areas. Do not draw the mock phone frame or ship example data, web preview instructions, placeholder buttons or simulated delivery as production features.
5. Verify each screen against the rendered reference at matching viewport sizes. Compare screenshots side by side and correct differences. Test on compact and large iPhones, check accessibility sizes, then verify background scheduling on a physical device.
6. Report build and test commands, device and OS, screenshots, observed failures and deviations. Separate verified results from assumptions. Never mark a feature complete solely because its UI exists.

The HTML controls appearance. IMPLEMENTATION.md explains platform-specific behavior. Ask before substituting a different design. No generated assets or alternate logos are needed to reproduce the approved screens.
