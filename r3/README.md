# Spelers · duplicate-number warnings

These screenshots accompany [PR #314](https://github.com/filiplh/vervanging/pull/314). All show Dutch on disposable iOS 27.2 simulators. AX1 through AX5 are the five accessibility text sizes, from Accessibility Medium to Accessibility XXXL.

- [Before](before) shows the Duo outer screen with the app at [b37d36fd](https://github.com/filiplh/vervanging/commit/b37d36fde83d29a23bb32da78c53c26f3a235db9). On add at AX1 and AX2 and edit at AX2, controls above the number pad hide part of the warning.
- [Duo outer, light](duo/light) and [dark](duo/dark), [17 Pro, light](pro/light) and [dark](pro/dark) show [e4289494](https://github.com/filiplh/vervanging/commit/e428949437ec6def809fda60d0b28a7558d5c3cd). At AX1 and AX2 both forms show the whole warning with the 20-character name and retain the draft. The AX2 add screenshot is named `spelers-add-sheet-message-axl.png`. The AX3 edit and AX5 add examples use a short name.
- The tests also exercise cancelling a rejected edit, correcting a number, saving the corrected entry and keeping quick entry available for the next player.

[Issue #318](https://github.com/filiplh/vervanging/issues/318) tracks the longer warnings that still need scrolling at the largest sizes. These examples cover phone sheets only. Native inner-display rendering, hardware, a physical fold and spoken VoiceOver were not tested.

## Additional Duo checks

[These light-mode screenshots](duo/probes) use the same app sources and temporary tests in a scratch copy. The AX1 and AX2 probes use a short name. The other sizes use Marie-Charlotte Anne. XXXL is the largest standard size and keeps the keyboard open. In the accessibility sizes the keyboard closes. An AX5 add with the long name still needs a scroll to read the end of the message.

Ten supplementary checks passed and two failed. On the 678 pt display, the AX5 warning ended at 758 pt on add and 817 pt on edit. The AX4 edit warning fit for this name. The reviewer previously saw the AX4 edit warning extend below the screen. Both AX5 failures are recorded in #318.
