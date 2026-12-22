# Android liquid glass: blur, refraction, and ghosting

Source review for BloomeeTunes' Android build ([Flutter 3.47.7](../.github/workflows/build-android-apk.yml)). This is not a device diagnosis or a performance measurement.

## Evidence

- **Blur before refraction.** `BackdropFilter` filters already-painted content within the ancestor clip, then paints its child. `ImageFilter.compose` evaluates `outer(inner(source))`: set `inner` to `ImageFilter.blur` and `outer` to `ImageFilter.shader` so the lens reads a Gaussian-filtered backdrop. The pinned Impeller engine has tests for that backdrop filter order, including a clipped small-sigma case. This is different from blurring the finished lens output. [BackdropFilter][backdrop], [composition][compose], [Impeller tests][compose-tests].
- **`liquid_glass_renderer` (`9292da9`).** For positive frost sigma it composes a mirror-tiled Gaussian inside the lens shader; at zero sigma it uses the shader alone. The shader reads displaced UVs and skips the separate RGB reads when its bound on dispersion is subpixel. The renderer budgets capture reach for blur, displacement, dispersion, and backdrop scaling. [Filter construction][renderer-filter], [lens sampling][renderer-shader], [capture reach][renderer-bounds].
- **Implicit sampling on Impeller.** `ImageFilter.shader` requires Impeller and populates the first `vec2` with the input texture size and the first sampler with that texture. In the 3.47.7 engine, an unset sampler 0 gets `ToSamplerDescriptor({})`: enum value zero is nearest-neighbor, mapped to nearest min/mag. The runtime filter may re-rasterize a transformed input, but replacing the slot's texture does not replace its sampler descriptor. Thus neither `texture()` nor an inner blur requests bilinear lens reads. Upstream [PR 188544][sampling-pr] adds `filterQuality` to this constructor (default `none`); the [3.47.7 signature][shader-347] has no such parameter. [Shader API][shader], [default descriptor][sampler-default], [enum][sampler-enum], [conversion][sampler-convert], [snapshot binding][snapshot], [sampler binding][sampler-bind].
- **`liquid_glass_widgets` (`debe8f0`).** Its live path can paint a native blur pass before a separate lens pass. It requests `FilterQuality.low` when the SDK exposes that argument; otherwise its shader reconstructs bilinear sampling from four neighboring texel-center reads. This is a resampling fix for fractional UVs, not a Gaussian frost filter. [Blur pass][widgets-blur], [shader pass][widgets-lens], [API probe][widgets-probe], [bilinear shader][widgets-bilinear].

## Tradeoffs and pixel checks

- The baseline shader (`git show c4cef4ae:shaders/liquid_glass.frag`) reads a center plus four spaced taps around each displaced RGB coordinate when softening is on. Those taps can preserve multiple low-contrast copies of a sharp stroke; RGB separation can add colored fringes. Nearest sampling instead predicts stepped edges or shimmer in motion. These are distinct hypotheses, not evidence of a device defect.
- Compare the baseline against a Gaussian preblur with the spaced taps off, at matched refraction. Toggle dispersion separately, then compare nearest against manual bilinear at matched blur. Preblur can reduce legible duplicate detail but softens the glass and can add offscreen work; manual bilinear costs four reads per lookup and addresses subpixel steps, not a second displaced sample or pass. Keep undistorted regions on a single read where possible. [Impeller snapshot path][rasterize], [bilinear shader][widgets-bilinear].
- Verify the center and the clipped rim on the same high-contrast text or line fixture, still and scrolling at the target DPR. Use the actual input texture size and check its origin and available margin; the shader filter reports the output limit as its source coverage, not a custom displacement radius. Also check pass ordering and do not reuse a backdrop key for overlapping filters. These checks distinguish a sampling artifact from reading the wrong region or an already-filtered surface. [Source coverage][source-coverage], [capture reach][renderer-bounds], [BackdropFilter][backdrop].

## BloomeeTunes change

The baseline passed a thin stroke through both shaders at 3x pixel density.
One stroke produced three separated peaks under the bottom material and five
under the top edge. Both materials now apply the engine's Gaussian first. The
bottom lens uses mild, interpolated refraction at its rim without RGB split;
the top edge fades an aligned blurred image over the original. The iOS UIKit
surface is unchanged. [Pixel regression](../test/glass_sampling_test.dart)
checks the two passes on the host; it does not validate Android compositing
or frame time on-device.

[backdrop]: https://api.flutter.dev/flutter/widgets/BackdropFilter-class.html
[compose]: https://api.flutter.dev/flutter/dart-ui/ImageFilter/ImageFilter.compose.html
[shader]: https://api.flutter.dev/flutter/dart-ui/ImageFilter/ImageFilter.shader.html
[shader-347]: https://github.com/flutter/flutter/blob/deb287481e3ce9468f3434937ced4240a70539ca/engine/src/flutter/lib/ui/painting.dart#L4426-L4466
[compose-tests]: https://github.com/flutter/flutter/blob/deb287481e3ce9468f3434937ced4240a70539ca/engine/src/flutter/impeller/display_list/aiks_dl_runtime_effect_unittests.cc#L298-L485
[sampler-default]: https://github.com/flutter/flutter/blob/deb287481e3ce9468f3434937ced4240a70539ca/engine/src/flutter/impeller/display_list/image_filter.cc#L119-L128
[sampler-enum]: https://github.com/flutter/flutter/blob/deb287481e3ce9468f3434937ced4240a70539ca/engine/src/flutter/display_list/dl_sampling_options.h#L17-L22
[sampler-convert]: https://github.com/flutter/flutter/blob/deb287481e3ce9468f3434937ced4240a70539ca/engine/src/flutter/impeller/display_list/skia_conversions.cc#L24-L36
[sampler-bind]: https://github.com/flutter/flutter/blob/deb287481e3ce9468f3434937ced4240a70539ca/engine/src/flutter/impeller/entity/contents/runtime_effect_contents.cc#L300-L317
[snapshot]: https://github.com/flutter/flutter/blob/deb287481e3ce9468f3434937ced4240a70539ca/engine/src/flutter/impeller/entity/contents/filters/runtime_effect_filter_contents.cc#L128-L160
[rasterize]: https://github.com/flutter/flutter/blob/deb287481e3ce9468f3434937ced4240a70539ca/engine/src/flutter/impeller/entity/contents/filters/runtime_effect_filter_contents.cc#L57-L89
[source-coverage]: https://github.com/flutter/flutter/blob/deb287481e3ce9468f3434937ced4240a70539ca/engine/src/flutter/impeller/entity/contents/filters/runtime_effect_filter_contents.cc#L182-L187
[sampling-pr]: https://github.com/flutter/flutter/pull/188544
[renderer-filter]: https://github.com/whynotmake-it/flutter_liquid_glass/blob/9292da98aa1b07953cab098b725a988546f22414/packages/liquid_glass_renderer/lib/src/rendering/liquid_glass_layer.dart#L1442-L1468
[renderer-shader]: https://github.com/whynotmake-it/flutter_liquid_glass/blob/9292da98aa1b07953cab098b725a988546f22414/packages/liquid_glass_renderer/lib/assets/shaders/liquid_glass_final_render_core.glsl#L794-L862
[renderer-bounds]: https://github.com/whynotmake-it/flutter_liquid_glass/blob/9292da98aa1b07953cab098b725a988546f22414/packages/liquid_glass_renderer/lib/src/rendering/liquid_glass_layer.dart#L1667-L1680
[widgets-blur]: https://github.com/sdegenaar/liquid_glass_widgets/blob/debe8f07b68d54d5b35072fc89c33dd2f411971f/lib/src/engine/liquid_glass_layer.dart#L1669-L1711
[widgets-lens]: https://github.com/sdegenaar/liquid_glass_widgets/blob/debe8f07b68d54d5b35072fc89c33dd2f411971f/lib/src/engine/liquid_glass_layer.dart#L1849-L1928
[widgets-probe]: https://github.com/sdegenaar/liquid_glass_widgets/blob/debe8f07b68d54d5b35072fc89c33dd2f411971f/lib/src/engine/shader_image_filter.dart#L24-L79
[widgets-bilinear]: https://github.com/sdegenaar/liquid_glass_widgets/blob/debe8f07b68d54d5b35072fc89c33dd2f411971f/shaders/liquid_glass_render.frag#L213-L236
