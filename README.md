# Screenshots for #180 (accessibility pass)

Simulator screenshots only (iOS 27.2 simulators, debug build); no real phone was used. Each folder is one setting on one
screen, taken by `LiveUITests.testEveryScreenAndActionWorksWithTheAccessibilitySettings`, which does every action once
(Spelers' sheets, present off and on, the basisvijf, a swap, Start, In the zone, Wissel, Uit and Terug in a row's menu,
Ongedaan maken, the whole match, Nieuwe match) and fails when an action cannot be done.

| Folder | Setting | Simulator | Head |
| --- | --- | --- | --- |
| `accessibility-l/iphone-17-pro-light` | Accessibility L (launch argument), light | iPhone 17 Pro (agent 2) | 2ef2f055 |
| `accessibility-l/iphone-17-pro-dark` | Accessibility L, dark | iPhone 17 Pro (agent 2) | 8a017897 |
| `accessibility-l/iphone-duo-outer` | Accessibility L, light | iPhone Duo (outer screen) | 2ef2f055 |
| `accessibility-l/iphone-duo-inner-upright-canvas` | Accessibility L, the inner screen upright in the debug canvas | iPhone 17 Pro (agent 2) | 2ef2f055 |
| `accessibility-l/iphone-duo-inner-turned-canvas` | Accessibility L, the inner screen turned in the debug canvas | iPhone 17 Pro (agent 2), turned | 2ef2f055 |
| `default-size/iphone-17-pro-light` | the default text size, for comparison | iPhone 17 Pro (agent 2) | 8a017897 |
| `increase-contrast/*` | Increase Contrast on (`simctl ui … increase_contrast enabled`), light and dark | iPhone 17 Pro (agent 2) | 8a017897 |
| `reduce-transparency/iphone-17-pro-light` | Reduce Transparency on (the simulator's accessibility default) | iPhone 17 Pro (agent 2) | 8a017897 |
| `reduce-motion/iphone-17-pro-light` | Reduce Motion on (the simulator's accessibility default) | iPhone 17 Pro (agent 2) | 8a017897 |
| `before-fixes/accessibility-l-duo-inner` | the inner screen at Accessibility L before the fixes in 8a017897 and 2ef2f055 | iPhone 17 Pro (agent 2) | 3df62725, 8a017897 |

In each settings pass the test read the settings the live screen saw from a debug probe and failed unless exactly the
named setting was on. The canvas folders have the test's own shots of the simulator screen (`on-the-simulator`) and
the canvas saved at its full size (`full-size`). The inner screen's canvas ran on the iPhone 17 Pro: on the Duo
simulator the outer screen does not turn, and upright its side column cuts the canvas (#263, #265).

The commits after 8a017897 change only what is drawn at the accessibility text sizes, so the default-size and
settings shots from 8a017897 still show the head.

## Fix round 1 (`fix-round-1/`)

After the review of 2ef2f055. The app code in these shots is that of 10096854, the same as the head a50db8e8 (the
commits after it change only `LiveUITests.swift`).

| Folder | What | Run, head |
| --- | --- | --- |
| `fix-round-1/accessibility-l/iphone-duo-inner-{upright,turned}-canvas` | the plan's block numbers apart at Accessibility L (`full-size-setup-block-numbers.png`), and the whole canvas pass | run 5, 10096854 |
| `fix-round-1/accessibility-l/iphone-17-pro-light`, `…/iphone-duo-outer`, `default-size/…` | Spelers: Kato #50 typed in the add sheet, the edit sheet with its title (a heading over the fields at Accessibility L) and the name changed to Kaat, the question before removing her; then setup | run 6, b37f0455 |

Run 6 stopped at setup's Ander plan step (the test compared plans, which a debug build's fixed seed keeps the same), so
it has no live-screen shots; the live screen at Accessibility L is in the folders above from 2ef2f055.
