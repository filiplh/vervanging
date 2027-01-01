# Spelers · storage warnings on the add sheet

These captures accompany [PR #314](https://github.com/filiplh/vervanging/pull/314). They show a simulated write failure in isolated test storage, in Dutch at Accessibility Large (AX2) on iOS 27.2.

[Before the fix on the Duo outer screen](before/add-save-failed-ax2.png), the keyboard and its Klaar button cover part of the only warning that the player is still in memory but has not been saved. The app code is [e4289494](https://github.com/filiplh/vervanging/commit/e428949437ec6def809fda60d0b28a7558d5c3cd).

At [57da5bfd](https://github.com/filiplh/vervanging/commit/57da5bfd3ee8857f38af30185f6b8e29310d5a85), each folder shows the failed write, the sheet reopened with that warning still visible, then a successful save after storage becomes writable. The keyboard returns to Voornaam for the next player.

- Duo outer in [light](duo/light) and [dark](duo/dark)
- iPhone 17 Pro in [light](pro/light) and [dark](pro/dark)

The tests create a file in place of the test storage directory. No real roster data is involved. These phone sheet captures do not establish native inner-display, fold, physical-device or spoken VoiceOver behaviour.

## Additional [Duo outer probes](duo/probes)

These ran on a scratch copy of the same app sources with temporary tests. At standard XXXL the keyboard stays up. At AX1 and AX3 the warning, reopening and recovery checks passed. At AX4 the warning fits, but the list must be scrolled to find the player after closing the sheet. The first test missed the row and a scroll-aware retry passed.

At AX5 the keyboard is gone, but the message still ends at 758 pt on a 678 pt display. A scroll reveals the full warning. That scroll takes Klaar out of view. Returning to the top restores Klaar, and the retry with both scrolls passed through reopening and recovery. The original no-scroll check still fails, as recorded on [#318](https://github.com/filiplh/vervanging/issues/318).

## Dutch alone

With Dutch alone (`-AppleLanguages (nl)`, `nl_BE`), both AX2 and AX5 storage tests passed in Duo outer light and 17 Pro dark, 4 of 4. The full AX5 message fit after the write failed and after reopening on both devices. The app sources matched this tree.

Compare [Duo outer with Dutch alone](duo/dutch/add-save-failed-AX5.png) with [Duo outer using the simulator's language list](duo/probes/add-save-failed-AX5.png) and [17 Pro with Dutch alone](pro/dutch/add-save-failed-AX5.png). The inherited list produced taller lines in the Duo examples. ⚠ The cause of the line height difference is unconfirmed.
