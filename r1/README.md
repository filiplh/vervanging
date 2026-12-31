# Spelers · review fixes for #304

These examples accompany [PR #314](https://github.com/filiplh/vervanging/pull/314). All were made with disposable iOS 27.2 simulators using Dutch app text. No physical device or actual fold was used.

- [Phone](phone) shows the iPhone 17 Pro. The block 3 example uses Accessibility Medium. The five-name examples include a 20-letter unbroken name. Those two probes used temporary tests against the same app sources.
- [Duo outer](duo-outer) shows the active outer display. The screenshots with a `dark-` prefix show dark mode. The edit probes use Accessibility XL, XXL and XXXL (AX3, AX4 and AX5). At AX5 the lower part of the season card can require scrolling to read in full. The first add button is above the card. The ordinary AX2 add-sheet test checks that Klaar remains tappable after a duplicate-number refusal.
- [Inner layouts](canvas) are the upright and turned debug canvases on the iPhone 17 Pro. A temporary test opened the upright preview at Accessibility XXXL. The simulator starts folded and display 3 supplies no usable screenshot.
- [Wide window](wide-window) uses a turned 17 Pro with the size thresholds lowered. The keyboard may include the simulator's first-use overlay. The test types into the new field immediately after tapping +.
- [Before](before-duo) shows the old Duo outer sheet and roster after the title change alone. The [edit-title comparison](../r1-title) includes large through XXXL before and after the dedicated title fix in `bf986ed2`.

The screenshots illustrate individual checks. The independent designer's screens record on the PR tracks the required capture set.
