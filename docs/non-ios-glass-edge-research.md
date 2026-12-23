# Non-iOS Songs: glass edge research

**Keep the Songs edge blur-only.** A scroll edge should progressively reveal
the same unshifted list, not paint a white surface. Refraction and rim lighting
belong on a bounded floating control such as the mini player, not across the
top of Songs. This is a source review, not a device observation.

## Where the band came from

- **Alphabet-indexed:** The [indexed scaffold][songs-indexed] had a transparent
  app bar, but its [ambient gradient][ambient] started in the body below it.
  The chrome exposed the flat, pale Liquid Frost scaffold surface instead. Both
  Songs variants omit `tint`, so the [helper's optional scrim][edge] is not the
  source of that color discontinuity.
- **Ordinary list:** The [scrolling layout][songs-list] paints the ambient
  backdrop continuously. Previously its `fadeLength: 12` and the helper's
  shoulder (up to 12 logical pixels above the inset) gave the
  [shader's coverage ramp][shader] at most 24 logical pixels. It crossfades a
  fixed Gaussian into the unchanged backdrop with `srcOver`; it does not vary
  the blur radius or add white tint.

## Upstream comparisons

- **Haze:** The [progressive kernel][haze-kernel] uses mask alpha to vary the
  Gaussian radius per pixel. It tracks mask origin separately from capture
  bounds and clamps samples within the crop while allowing fade into an expanded
  margin outside it. The [Android fallback][haze-fallback] can use a fixed blur
  with an alpha mask and retain the original input underneath. Tint is
  [composited separately][haze-tint]. Takeaway: an aligned crossfade is a valid
  approximation; mask placement, sample bounds, and tint are separate choices.
- **AndroidLiquidGlass:** Its [edge sample][kyant-edge] masks a fixed blur, but
  mixes in white at `tintIntensity: 0.8` in light mode. Borrow the fade, not the
  white mix. The [floating button][kyant-button] instead applies a lens after
  blur within a capsule, and paints tint only when requested. Its
  [lens effect][kyant-lens] uses rounded-shape geometry for refraction. That
  optical edge is intentional on a discrete control, not on a scrolling list.

## Relevance to Songs

On non-iOS, one continuous ambient backdrop now spans the indexed app bar and
list. Where a blur-only edge is active, the feather can start earlier and
still reaches zero at the same output clip. A [backdrop filter][flutter] can
only read already-painted content; it cannot fill a gap in the backdrop. The
fallback without shader filtering stays clear, and the iOS path is unchanged.
No lens or dependency change is needed.

[songs-indexed]: ../lib/screens/screen/local_music_screen.dart#L673-L706
[songs-list]: ../lib/screens/screen/local_music_screen.dart#L422-L438
[ambient]: ../lib/screens/widgets/astertune_surface.dart#L6-L23
[edge]: ../lib/screens/widgets/scroll_edge.dart#L159-L199
[shader]: ../shaders/scroll_edge.frag#L20-L26
[haze-kernel]: https://github.com/chrisbanes/haze/blob/e580f84496eb441340fa765a9e993cfca4bdb259/haze-utils/src/commonMain/kotlin/dev/chrisbanes/haze/ProgressiveBlurRenderEffect.kt#L103-L198
[haze-fallback]: https://github.com/chrisbanes/haze/blob/e580f84496eb441340fa765a9e993cfca4bdb259/haze-blur/src/androidMain/kotlin/dev/chrisbanes/haze/blur/RenderEffectBlurVisualEffectDelegate.android.kt#L44-L95
[haze-tint]: https://github.com/chrisbanes/haze/blob/e580f84496eb441340fa765a9e993cfca4bdb259/haze-blur/src/commonMain/kotlin/dev/chrisbanes/haze/blur/BlurRenderEffect.kt#L86-L159
[kyant-edge]: https://github.com/Kyant0/AndroidLiquidGlass/blob/28df770f7a7b4e5aec58b3a27e4e242c72739625/app/src/commonMain/kotlin/com/kyant/backdrop/catalog/destinations/ProgressiveBlurContent.kt#L23-L67
[kyant-button]: https://github.com/Kyant0/AndroidLiquidGlass/blob/28df770f7a7b4e5aec58b3a27e4e242c72739625/app/src/commonMain/kotlin/com/kyant/backdrop/catalog/components/LiquidButton.kt#L35-L99
[kyant-lens]: https://github.com/Kyant0/AndroidLiquidGlass/blob/28df770f7a7b4e5aec58b3a27e4e242c72739625/backdrop/src/commonMain/kotlin/com/kyant/backdrop/effects/Lens.kt#L16-L59
[flutter]: https://api.flutter.dev/flutter/widgets/BackdropFilter-class.html
