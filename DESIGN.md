# Mnesa visual reference

Render Mnesa-Prototype.html at 393 × 852 CSS pixels with a clean profile. At widths above 450 the outer 393 px mock phone has a 7 px border. Match the borderless mobile viewport on device. Use CSS pixels as the starting point for iOS points, with system safe areas and Dynamic Type. The status bar, island, frame and home indicator belong to the browser presentation.

## Main screen

| Element | Approved treatment |
| --- | --- |
| Canvas | #111416, foreground #F3F5F4, muted #969FA2. System sans. Scroll content inset 21 horizontally and 113 below. |
| Header | 14 top, 24 bottom. assets/mark.svg at 30 square in #B2E7D1. Gap 9 to lowercase mnesa at 26, weight 550, tracking -1.3. Settings circle 39 with 20 sliders. |
| Countdown | Radius 26, minimum height 183, vertical padding 23, horizontal 21. CSS 120° gradient #253B36 to #1C302D. Border #B2E7D116. Clip assets/waves.svg to the full card, stretch independently on each axis. |
| Type | Mint uppercase label 11/600 tracking 1.7, luminous 6 dot. Countdown #EDFFF6 tabular 51/350 tracking -2.8 line height 1.15 with 11 above, 16 below. Title 17/550 tracking -0.35. Secondary time 13 #A6BEB6, gap 5. |
| Reminders | Gap 28, heading 20/550 tracking -0.55. Count and sort 13. Filter row 15 below, gap 6, pills radius 20 padding 8 by 15. Selected mint over #B2E7D11B. |
| Cards | Gap 16 after filters, 11 between cards. #1C2023 radius 21, padding 16. Icon tile 42 radius 14, glyph 23. Gap 12, title 16/550 tracking -0.25, interval 13 with gap 5. |
| Switch | 44 × 26, inset 3, thumb 20. Active mint with #203B32 thumb, inactive #41474A with #F4F6F5 thumb. Slide 18 in 200 ms. Dim inactive title and tile to 55%. |
| Footer | Top margin 15, 1 divider #FFFFFF10, top padding 12. Type 12 #9DA6A8. Duration, alert style and trailing next time #C7D1CE. Allow wrapping on narrow screens. |
| Fixed action | Side inset 22, height 53, radius 18. Mint with #18332B type 15/600 and plus 24. Canvas fade behind action. Maintain bottom safe area and let the last card scroll clear. |

## Vector inventory

All artwork is embedded in the HTML. Standalone copies are under assets/. Use icons as tintable templates with round caps and joins, 1.65 stroke on a 24 square viewBox. Use the supplied curves for the mark and the 27 contour paths. The wordmark is live system text. There is no custom font file, approved App Store icon or sound recording.

| Icon | Tint |
| --- | --- |
| water | #89C6ED |
| move | #B4E3C6 |
| eye | #C8B6ED |
| book | #EFC28F |
| heart | #ECAAA9 |
| bell | #C5CDD0 |

Tile fill uses the tint at 22/255 opacity. The remaining icons are clock, infinity, sliders, sort, trash, silent and repeat. Repeat is a spare path from the original prototype.

## Sheets and alerts

Use a bottom sheet at most 94% tall with scroll and keyboard avoidance. Scrim #0008, blur 5. Sheet #191D20, top radius 30, sides 20, grabber 35 × 4. Slide up from 20% offset with fade over 220 ms ease out. Cancel and Save flank a centered 17 semibold heading. Six paired icon and color options, selected outline 1.5 offset 3. Inputs #252A2E radius 14 padding 14 type 16. Selected segment #3B4346 radius 11. Error #FFAAA0. Delete #F19991. Confirmation names the reminder.

In-app banner has 12 side insets, 16 padding, radius 24 and #343B3CF5 translucent fill. Enter from 30 above over 220 ms. Keep text readable at large sizes. Use separate accessibility targets for opening and toggling each card, hit areas at least 44 square, meaningful VoiceOver labels and reduced motion. Avoid announcing every countdown tick.

## Comparison sequence

Use the four demo records only in previews and tests. Freeze at 09:41 local time with 14:30 remaining for Drink water. Order is Drink water, Rest your eyes, Stand & stretch, Read a chapter. Capture home, scrolled list, each filter, no reminders, all quiet, new and edit sheets, both duration states, invalid input, preview, delete confirmation, settings and history. Compare at 375 × 667, 393 × 852 and 430 × 932. Check for clipped text, overlaps and unwanted horizontal scrolling. The browser may use different system fonts than iOS.
