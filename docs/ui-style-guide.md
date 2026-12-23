# AsterTune UI Style

AsterTune uses a music-first style. The app shell, main tabs and standard settings
can be light or dark, with the same typography and rose accent. Playback, lyrics, albums,
and playlists let the cover art set the mood. Settings, queues, and other tools use the
same typography and accents on quiet surfaces from the active app theme. The app's
appearance applies to routes, menus and dialogs even when it overrides the OS. The
app defaults to light; the player defaults to dark. The player's "Match app"
option follows the resolved app appearance. Album-art flow samples the same sleeve
hues in both player tones, then tones down distracting highlights in dark mode
or lifts shadows in light mode for readable transport controls and lyrics.
Menus, queues and settings still follow the app theme.

| Surface | Reference | Pattern |
| --- | --- | --- |
| Settings and tools | [Player Settings](../lib/screens/screen/home_views/setting_views/player_setting.dart), [Music Haptics](../lib/screens/screen/player_views/music_haptics_view.dart) | Flat app bar, compact headings, subtle borders and dividers, control groups with clear labels and states. |
| Media browsing and queues | [Library](../lib/screens/screen/library_screen.dart), [Album](../lib/screens/screen/common_views/album_view.dart), [Separation Queue](../lib/screens/screen/player_views/stem_queue_view.dart) | Repeated rows: square artwork, title, quieter metadata, and trailing actions. Highlight only the current or selected item and keep active work distinct from the list. |
| Player and lyrics | [Player](../lib/screens/screen/player_screen.dart), [Desktop Player Layout](../lib/screens/widgets/desktop_player_layout.dart) | Give cover art, song title, and transport controls the main visual weight. Keep ambient color tied to the artwork and leave metadata and controls readable. |
| Sheets and dialogs | [Song Actions](../lib/screens/widgets/more_bottom_sheet.dart), [Bloomee Dialog](../lib/screens/widgets/bloomee_ui_kit/bloomee_dialog.dart) | Opaque raised surface in the app theme, subtle border, one obvious close or back action, safe-area spacing, and scrollable content. Show the affected item before its actions. |

## Building Blocks

- Use [AppTheme](../lib/core/theme/app_theme.dart) and its `ColorScheme` for standard surfaces: pair `surface` with `onSurface`, use `onSurfaceVariant` for secondary text, and use `primary` for rose actions and selection. Use semantic error colors for destructive actions and failures. Artwork-led surfaces may define their own contrasting foregrounds.
- Use Gilroy on tool surfaces. Follow the settings hierarchy: roughly 22 for page titles, 16 for row titles, 13 for secondary text, and 12 for section labels. Let localized labels wrap or reflow at larger system text sizes.
- Reuse [settings widgets](../lib/screens/screen/home_views/setting_views/setting_shared_widgets.dart) for grouped controls, small icon tiles and dividers. Use flat rows for long lists and one quiet frame for a compact control group or the active task.
- Use the existing rounded Material or MingCute icons. Pair a primary action with a clear label; give icon-only actions tooltips. Use tabs for views, segmented controls for modes, switches for binary settings, sliders for ranges, and trailing menus for secondary actions.
- Use `settingsPagePadding` or `kSettingsContentMaxWidth` for centered tool content on wide screens. Match existing sheet limits for contextual actions. Preserve safe areas and keep tap targets at least 48 logical pixels.
- On scroll-under pages, use [ScrollEdgeBody](../lib/screens/widgets/scroll_edge.dart) for the top fade. Keep the header outside the blur and place the leading inset in the scrollable content, so the first item clears the toolbar at rest but can scroll behind it. See [scroll-edge research](scroll-edge-effect-research.md) for platform behavior.

## Delivery Checks

1. Compare the new surface with its reference above: app bar, typography, spacing, state colors, and control placement should tell the same story.
2. Check portrait, short landscape and wide desktop layouts against long localized text and enlarged system text. Keep actions reachable by scrolling, tapping, and keyboard focus; keep a menu alternative for drag-to-reorder.
3. Cover empty, loading, active, completed, disabled, and error states where applicable. For each state, make the next action obvious without relying on color alone. Honor reduced-motion settings.
4. Test explicit light over a dark OS and explicit dark over a light OS. Check actual page, sheet and list surfaces with their text colors rather than reading brightness alone. Target at least 4.5:1 for ordinary text in both themes.
