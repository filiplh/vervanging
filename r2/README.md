# Spelers · large-text sheet checks for #304

These examples accompany [PR #314](https://github.com/filiplh/vervanging/pull/314). They show Dutch text on temporary iOS 27.2 simulators. AX3, AX4 and AX5 are Accessibility XL, XXL and XXXL.

- [Before](before) shows the Duo outer display at `16b3c21a`. Annuleren and Bewaren disappear after opening Rugnummer first at AX5 or dragging up at AX4. The number pad also covers the refusal in the add sheet.
- [Intermediate](intermediate) shows why pinning the buttons alone was insufficient. After reopening the edit sheet, the bottom 29 pt of the number field remained behind the pad.
- [Duo outer](duo-outer) and [iPhone 17 Pro](phone) show the revised sheets at [b37d36fd](https://github.com/filiplh/vervanging/commit/b37d36fde83d29a23bb32da78c53c26f3a235db9). The Duo light-mode run used a scratch copy with identical app sources before the AX3 test was added.

In the edit sheet the two actions stay above the scrolling form. The heading gives the fields its space while typing and returns after Klaar. The refusal examples show the duplicate number and both typed values after the keyboard closes. The add sheet and edit sheet have different actions.

These examples cover the sheets only. They do not establish Duo inner-display, folding, physical-device or spoken VoiceOver behaviour.
