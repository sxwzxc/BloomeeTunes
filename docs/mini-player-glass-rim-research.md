# Android mini-player glass rim

Scope: the bright strip along the floating Now Playing player's top rim, not the status bar. These are upstream findings, not a diagnosis of AsterTune's capture.

## Confirmed upstream reports

- `flutter_liquid_glass` [#135][reflection] reports an aggressive, moving dialog-edge reflection; [#130][intensity] reports rendering artifacts with `lightIntensity: 2.0` and gives a configuration. Neither establishes the cause of a static white strip on Android.
- [#57][precision] reports a button-edge artifact that changed with scroll position. The reporter removed it with zero lighting or `mediump` to `highp`; a [contributor asked for a reproduction][precision-comment]. The [pinned real-glass shader][highp] now uses `highp` for global filter coordinates, but that is not proof of a fix for this strip.

## Code patterns, not issue reports

- **`liquid_glass_widgets`: separate rim from lens.** Its [lightweight shader][widgets-rim] replaces a sharp specular bar with a soft directional lobe, a coverage-filtered hairline, and a clamped edge-distance profile. Its [intensity setup][widgets-intensity] also subtracts a fallback lighting boost when the dedicated rim is active, avoiding two contributions for the same effect.
- **`flutter_liquid_glass`: give the glint finite reach.** Its [real-glass core][glint-profile] uses a narrow inward SDF ramp plus a weak tail that reaches zero at four widths. It weights the glint by normal direction and mixes toward a [face-dependent target][glint-mix] rather than adding white. The upstream target intentionally allows values above SDR white; borrow the bounded profile, not that brightness target.
- **Kyant `AndroidLiquidGlass`: clip the highlight and localize it explicitly.** The [highlight layer][kyant-stroke] clips its independently blended stroke to the outline; the [default shader][kyant-normal] is normal-based, so a straight side can still light uniformly. The [catalog press effect][kyant-local] separately shows a smooth, finite-radius position mask. That mask is a spatial example, not a proposed press interaction for the mini player.

## Apply to the capture

1. Compare the same Android frame with all rim lighting off, leaving refraction, blur, and clip unchanged. If the strip survives, isolate refraction displacement next; do not tune the glint to hide a sampling or compositing artifact.
2. If rim lighting is responsible, start with a coverage-filtered 0.5-1 logical px edge profile and a soft **along-edge** position mask near a shoulder. A normal-only lobe cannot vary along the straight top. Use a low-weight mix toward an SDR-bounded highlight instead of stacking additive white terms. Keep the 20 px blur and no added surface tint from the [UI style guide](ui-style-guide.md).
3. Compare peak brightness and the length and thickness of the bright span over the same light and dark backdrops. Check another Android density for broken or thickened hairlines; try a precision-only A/B if the edge changes with position and still uses `mediump`.

## AsterTune adjustment

The clear-glass shader alone reproduced a white rim on a uniform Liquid Frost
background: the red channel went from 242 in the center to 255 at the top. It
now uses a bounded reflection, concentrated on curved shoulders, and drops
the second inset highlight for clear glass. The fallback uses one quiet
hairline instead of two bright strokes. Blur, displacement, tinted glass,
and the native iOS material are unchanged. The [shader pixel test][test] is
host-side; it does not verify Impeller's live composition on an Android phone.

[test]: ../test/glass_sampling_test.dart
[reflection]: https://github.com/whynotmake-it/flutter_liquid_glass/issues/135
[intensity]: https://github.com/whynotmake-it/flutter_liquid_glass/issues/130
[precision]: https://github.com/whynotmake-it/flutter_liquid_glass/issues/57
[precision-comment]: https://github.com/whynotmake-it/flutter_liquid_glass/issues/57#issuecomment-3139192791
[highp]: https://github.com/whynotmake-it/flutter_liquid_glass/blob/9292da98aa1b07953cab098b725a988546f22414/packages/liquid_glass_renderer/lib/assets/shaders/liquid_glass_final_render_core.glsl#L7-L10
[widgets-rim]: https://github.com/sdegenaar/liquid_glass_widgets/blob/674f301cf58ec25d9a174c10b590ac5749226861/shaders/lightweight_glass.frag#L410-L475
[widgets-intensity]: https://github.com/sdegenaar/liquid_glass_widgets/blob/674f301cf58ec25d9a174c10b590ac5749226861/shaders/lightweight_glass.frag#L182-L193
[glint-profile]: https://github.com/whynotmake-it/flutter_liquid_glass/blob/9292da98aa1b07953cab098b725a988546f22414/packages/liquid_glass_renderer/lib/assets/shaders/liquid_glass_final_render_core.glsl#L372-L416
[glint-mix]: https://github.com/whynotmake-it/flutter_liquid_glass/blob/9292da98aa1b07953cab098b725a988546f22414/packages/liquid_glass_renderer/lib/assets/shaders/liquid_glass_final_render_core.glsl#L500-L510
[kyant-stroke]: https://github.com/Kyant0/AndroidLiquidGlass/blob/28df770f7a7b4e5aec58b3a27e4e242c72739625/backdrop/src/commonMain/kotlin/com/kyant/backdrop/highlight/HighlightModifier.kt#L115-L130
[kyant-normal]: https://github.com/Kyant0/AndroidLiquidGlass/blob/28df770f7a7b4e5aec58b3a27e4e242c72739625/backdrop/src/commonMain/kotlin/com/kyant/backdrop/internal/Shaders.kt#L161-L181
[kyant-local]: https://github.com/Kyant0/AndroidLiquidGlass/blob/28df770f7a7b4e5aec58b3a27e4e242c72739625/app/src/commonMain/kotlin/com/kyant/backdrop/catalog/utils/InteractiveHighlight.kt#L45-L54
