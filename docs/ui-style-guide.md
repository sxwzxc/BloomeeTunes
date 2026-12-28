# AsterTune UI Style

AsterTune uses a music-first style. The app shell, standard settings and dialogs
use [AsterTuneTheme](../lib/core/theme/astertune_theme.dart) in the resolved app
appearance, even when it overrides the OS. The app defaults to Liquid Frost;
Twilight Nebula is the dark mode. The full player and lyrics keep their original
artwork-led palette, including when the player's "Match app" setting follows
app brightness. Settings routes still use the app palette.

| Theme | Canvas | Main accent | Secondary |
| --- | --- | --- | --- |
| Liquid Frost | `#F2F5FA` | Indigo `#4F46E5` | Prism pink |
| Twilight Nebula | `#0E0A1F` | Violet to pink `#A855F7` to `#EC4899` | Sky blue `#60A5FA` |

Use stronger ink colors for small labels over translucent surfaces. Reserve
the exact saturated gradient for fills, the progress line, and visual detail.
The mobile footer uses a clipped blur for full-width navigation (24 px). The
floating mini player defaults to liquid glass: native on iOS and a refractive
lens with a 20 px blur where supported, with a frosted fallback otherwise.
The mini player glass has no added surface tint.
Player Theme Settings can switch the mini player to an opaque surface. High
contrast uses opaque fills; static settings cards use tint, a hairline and a
shadow without backdrop filtering. Use opaque raised surfaces for modal content and keep labels and
controls outside any blur. Desktop keeps the side rail.

| Surface | Reference | Pattern |
| --- | --- | --- |
| Settings and tools | [Player Settings](../lib/screens/screen/home_views/setting_views/player_setting.dart), [Music Haptics](../lib/screens/screen/player_views/music_haptics_view.dart) | Flat app bar, compact headings, subtle borders and dividers, control groups with clear labels and states. |
| Media browsing and queues | [Library](../lib/screens/screen/library_screen.dart), [Album](../lib/screens/screen/common_views/album_view.dart), [Separation Queue](../lib/screens/screen/player_views/stem_queue_view.dart) | Repeated rows: square artwork, title, quieter metadata, and trailing actions. Highlight only the current or selected item and keep active work distinct from the list. |
| Player and lyrics | [Player](../lib/screens/screen/player_screen.dart), [Desktop Player Layout](../lib/screens/widgets/desktop_player_layout.dart) | Give cover art, song title, and transport controls the main visual weight. Keep ambient color tied to the artwork and leave metadata and controls readable. |
| Sheets and dialogs | [Song Actions](../lib/screens/widgets/more_bottom_sheet.dart), [Bloomee Dialog](../lib/screens/widgets/bloomee_ui_kit/bloomee_dialog.dart) | Opaque raised surface in the app theme, subtle border, one obvious close or back action, safe-area spacing, and scrollable content. Show the affected item before its actions. |

## Building Blocks

- Use [AppTheme](../lib/core/theme/app_theme.dart) and its `ColorScheme` for standard surfaces: pair `surface` with `onSurface`, use `onSurfaceVariant` for secondary text, and use `primary` for actions and selection. Use semantic error colors for destructive actions and failures. Artwork-led surfaces keep their own contrasting foregrounds.
- Use Gilroy on tool surfaces. Follow the settings hierarchy: roughly 22 for page titles, 16 for row titles, 13 for secondary text, and 12 for section labels. Let localized labels wrap or reflow at larger system text sizes.
- Reuse [settings widgets](../lib/screens/screen/home_views/setting_views/setting_shared_widgets.dart) for grouped controls, small icon tiles and dividers. Use flat rows for long lists and one quiet frame for a compact control group or the active task.
- Use the existing rounded Material or MingCute icons. Pair a primary action with a clear label; give icon-only actions tooltips. Use tabs for views, segmented controls for modes, switches for binary settings, sliders for ranges, and trailing menus for secondary actions.
- Use `settingsPagePadding` or `kSettingsContentMaxWidth` for centered tool content on wide screens. Match existing sheet limits for contextual actions. Preserve safe areas and keep tap targets at least 48 logical pixels.
- On scroll-under pages, use [ScrollEdgeBody](../lib/screens/widgets/scroll_edge.dart) for the top fade. Keep the header outside the blur and place the leading inset in the scrollable content, so the first item clears the toolbar at rest but can scroll behind it. See [scroll-edge research](scroll-edge-effect-research.md) for platform behavior.
- Lyrics controls can be hidden, use the existing liquid glass panel, or use the minimal text-aligned rail and three keys. In minimal mode only the play key has glass. Its halo and the rail share the backdrop's playback ramp; neither starts a new clock. Use the same scrubber gesture, keyboard and seek rules in both visible styles.
- When lyrics controls are hidden, an enabled visualizer takes the bottom slot above the system safe area. If it is disabled or cannot fit without crowding the lyrics, the lyrics reclaim that space. Pure lyrics and timing edits still suppress the visualizer.
- In minimal mode an enabled visualizer uses a compact, transparent strip aligned with the scrubber. Keep the controls at the bottom and let the lyrics reclaim the strip on short screens or when it is disabled.
- In synced lyrics, center the active group around 31% of the readable viewport, shifting only as needed for tall groups. Leave 34 dp between groups, or 42 dp if either group has a translation. Keep the active group sharp and scale it to 1.08 from the text's leading edge. Fade and blur non-active groups by distance, from a sigma of 1 for adjacent rows to 5.6 for distant rows. Disable blur and scale while browsing or with reduced motion or high contrast. During normal sequential playback, start the active group's movement first; upcoming rows follow at 44 ms intervals (up to five delays). [Apple Support describes time-synced lyrics](https://support.apple.com/en-us/105076); the delays and 480 ms travel are AsterTune design choices. Reduced motion snaps to the reading anchor.
- The word-by-word switch changes the original's highlighting only. Use authored word timing where available. When only a line is timed, sweep across its actual text from its start to the authored end, next line, or known track end for the last line. Keep untimed lyrics and lines with no usable range readable without inventing word timestamps.
- The lyrics menu uses the player action sheet's frame, handle, close button and track header. Use an opaque surface in high contrast. Its lyric text-size slider saves an 80% to 140% scale (default 100%) for plain and synced fullscreen lyrics, in addition to system text scaling.
- Keep supplemental lyrics attached to the original row. Display Japanese kana pronunciation as romaji without changing the source. Position ruby readings over their corresponding text at 40% of its font size. Put line-level pronunciation and translations just below the original, with translations at 16 sp on phones and 19 sp at large sizes.
- The lyric pronunciation setting is shared by the lyric sheet and player theme settings. It hides both authored and automatic readings without hiding translations. Preserve authored readings, fill uncovered kana (including kana-only lines), and use the local dictionary for recognized kanji in Japanese lyrics. Leave uncertain kanji unchanged. Generate readings only while the lyrics view is visible and treat them as display data, never as changes to the source or its timing.

## Gestures and Motion

Use the [interaction rules](gesture-motion.md) for swipes, back navigation,
panel handoffs, scrolling and precision controls. In the [gesture rollout](gesture-rollout.md#workflow),
implement the selected scenarios and optional [motion storyboards](motion-stories.md)
first. Run the applicable delivery checks below once in [G13](gesture-rollout.md#checks).

## Delivery Checks

For list, artwork and transition budgets, including what must stop when a
surface is hidden, follow the [performance and energy rules](performance-guide.md).
During the performance rollout, include applicable UI and gesture checks in
[P12](performance-rollout.md#acceptance) instead of running a second acceptance pass.

1. Compare the new surface with its reference above: app bar, typography, spacing, state colors, and control placement should tell the same story.
2. Check portrait, short landscape and wide desktop layouts against long localized text and enlarged system text. Keep actions reachable by scrolling, tapping, and keyboard focus; keep a menu alternative for drag-to-reorder.
3. Cover empty, loading, active, completed, disabled, and error states where applicable. For each state, make the next action obvious without relying on color alone. Honor reduced-motion settings.
4. Test explicit light over a dark OS and explicit dark over a light OS. Check actual page, sheet and list surfaces with their text colors rather than reading brightness alone. Target at least 4.5:1 for ordinary text in both themes.
