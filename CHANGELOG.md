## [6.5.13] - 2026-12-31

### Changed
- **Windows visualizer**: The player visualizer uses more of the remaining stage height. Artwork stays anchored so a larger strip does not push the cover toward the top on short windows. Compact Windows layouts keep a taller canvas beside the metadata.
- **Windows action sheets**: Edge-to-edge sheets keep a static translucent surface while the modal route is moving, then enable a lighter glass pass after the route settles.
- **Windows stem selector**: The inline stem selector sits lower on the Windows player.

### Fixed
- **Track menu**: Opening a track menu waits until after the first frame before looking up stem availability, so the lookup does not compete with the sheet animation on Windows.
- **Windows vocal separation**: The bundled stem model loads from Flutter assets. Stem benchmarks can run without the mobile bridge.

## [6.5.12] - 2026-12-31

### Fixed
- **Playlist tracks**: Loading a playlist's tracks waits for the saved list, so a failed read is caught and the caller receives no tracks instead of an unhandled error.
- **Windows vocal separation**: Release packages always include the pinned ONNX Runtime and DirectML DLLs, and package verification fails instead of publishing a build with separation disabled.

## [6.5.11] - 2026-12-30

### Changed
- **Windows inline lyrics**: Synced lyrics use a Windows presentation: larger type, tighter row gaps, the active group around 36% of the viewport, depth blur, and inactive rows scaled to 93%. Word-by-word highlighting follows the lyrics setting, and the lyric clock advances on Windows. Plain inline lyrics use a 24 dp inset, tighter line height, and a top and bottom fade.
- **Artwork decode**: Library cards and player artwork decode at a deterministic cache size. Thumbnails with an explicit width and height keep both decode dimensions bounded.
- **Unfocused window**: Decorative backdrop and visualizer motion pause while the desktop window is visible but unfocused. Audio playback continues.

### Fixed
- **Modal sheets**: Opening an action sheet keeps the immersive caption inset, so the player page does not reflow while the sheet is open.

## [6.5.10] - 2026-12-30

### Added
- **Windows release build**: `setup_windows_build.ps1` installs the Flutter and MSYS2 toolchain. `run_windows_release.ps1` builds the native audio runtime and launches the release app.

### Changed
- **Playback clock**: Duplicate native position samples and short backwards corrections while playing are ignored. Visual play state stays active through a brief native pause or deck handoff when play intent is still on.
- **Windows player**: A settled Windows player stays out of the lift and snapshot layers. The transport no longer uses a second lift opacity layer. The flow backdrop stays still. The visualizer runs at 30 Hz and skips the edge ShaderMask.
- **Windows inline lyrics**: Line changes scroll once over 180 ms. The word clock stays frozen between transitions. Lyrics keep one long-lived track subscription.
- **Progress rail**: Position and buffer ticks repaint the rail without rebuilding the surrounding controls. Windows skips the moving lighting sheen.
- **Play controls**: The play button stays mounted across loading, completion, and error. Mini-player play state ignores unrelated track metadata changes.
- **Library data**: App-wide DAOs and repositories are created once. Library playlist cards watch headers instead of full playlist rows.
- **Synced lyrics**: Minimizing or hiding the window pauses the follow animation and jumps to the current row after restore. Lyric clock interpolation is capped at 64 ms.

### Fixed
- **Windows quit**: Closing hides the window first and bounds cleanup to 350 ms. Tray-menu quit avoids platform-channel calls while the native menu is still open.
- **Windows caption**: Minimizing keeps the immersive caption inset. A brief route-cover flicker waits 250 ms before restoring the caption.
- **Local MPV prepare**: Re-running prepare-mpv keeps an already patched tree and uses the Python path format that the selected interpreter understands.

## [6.5.9] - 2026-12-28

### Fixed
- **Tab bar**: The liquid tab bar builds again after the 6.5.7 glass change. Extra closing parentheses no longer break the widget tree.

## [6.5.8] - 2026-12-28

### Changed
- **Windows player open**: Decorative backdrop and visualizer pause while the player is opening or closing. Playback progress still updates. Artwork and glow colors warm up before the player settles.

### Fixed
- **Windows inline lyrics**: Hidden or covered player lyrics stop watching track and lyric updates.
- **Desktop queue**: Closing the queue keeps its updates through the hide animation, then releases them.
- **Visualizer pause**: A hidden visualizer stops its ticker without clearing the last motion sample.

## [6.5.7] - 2026-12-28

### Changed
- **iOS glass**: The tab bar and mini player use native glass. The mini player keeps that glass while a list is scrolling.
- **Android scrolling**: The mini player and tab bar keep a translucent tint and rim while a page is scrolling, without sampling the moving backdrop.

## [6.5.6] - 2026-12-28

### Changed
- **Inline stem mode**: The three segments sit on the time-label row as a compact outlined pill. Width follows the localized labels. The selected mode uses blue ink without a filled background.
- **Player haptics**: The active vibration control uses the player accent color.

### Fixed
- **Covered player**: Continuous player view work stops while another route covers the player, and resumes when the player is current again.
- **Windows transport**: The bottom transport height follows the compact stem row when stems are available.

## [6.5.5] - 2026-12-28

### Fixed
- **Karaoke highlighting**: Completed words stay highlighted even when the sung path reports empty, so word-by-word lyrics keep painting the finished portion of the line.

## [6.5.4] - 2026-12-28

### Changed
- **Inline stem mode**: The time bar shows original, instrumental, and vocals as three segments. Choosing a cached source switches immediately. While separation is running, the right two segments become a processing label with progress, and original stays available.
- **Mini player and tabs**: Liquid glass and the tab-bar blur pause while a page is scrolling, then return when the scroll ends.

### Fixed
- **Karaoke highlighting**: Word-by-word lyrics paint the line once and mask the current word, including overlapping timings. The lyric clock interpolates across the full interval between nearby playback samples.
- **Progress lighting**: The rail tip light stays centered on the thumb. When the stem selector is present, the time labels scale down so the three segments keep their width.

## [6.5.3] - 2026-12-28

### Changed
- **Synced lyrics**: The active group stays sharp and scales to 1.08 from the leading edge. Nearby groups fade and blur by distance, from a light blur on adjacent rows to a stronger blur farther away. Browsing, reduced motion, and high contrast keep the rows sharp. Windows inline lyrics skip the blur, scale, and follow wave.
- **Windows lyrics**: Opening lyrics on the Windows player goes to the lyrics page directly, without sliding two live players through each other.
- **Windows volume**: The slider follows the pointer immediately. Native volume writes keep only the newest pending value.

### Fixed
- **Windows player motion**: Artwork and the visualizer keep their destination layout while the queue or lyrics move, and only the composited transform changes. Side time labels keep a reserved width so the seek rail does not shift when the minute rolls over. The Windows rail skips glow and shadow on each progress tick.
- **Windows quit**: Closing the window hides it immediately and waits at most two seconds for the final save. A clean queue is not rewritten on quit.

## [6.5.2] - 2026-12-28

### Added
- **Lyric text size**: The lyrics menu can save an 80% to 140% scale for plain and synced fullscreen lyrics, in addition to system text scaling.
- **Inline stem mode**: When a track can use stems, the time bar shows a control that cycles original, instrumental, and vocals, and reports separation progress.
- **Line karaoke**: When a synced line has no word timing, highlighting sweeps across the line from its start to the authored end, the next line, or the track end.

### Changed
- **Mini player tracks**: Swiping the mini player moves the whole card, including the play button. The next or previous song enters as a preview card. A short load keeps the current play glyph instead of flashing a spinner.
- **Synced lyrics**: The active group sits around 31% of the readable area. Nearby lines fade by distance. During sequential playback, later rows follow at short intervals. Reduced motion snaps to the reading position.
- **Lyrics menu**: The menu uses the player action sheet frame, close button, and track header.
- **Japanese pronunciation**: Authored readings stay in place. Uncovered kana, including kana-only lines, are filled locally. Recognized kanji still use the local dictionary.
- **Aurora visualizer**: The ribbons follow a smoother spectrum curve and keep a continuous drift.
- **Playlists**: An open playlist follows membership and order changes. Playlist info uses the same sheet as playlist actions. Removing a song waits for the saved result.
- **Player controls**: Repeat uses the filled MingCute icons and a selected state when repeat is on.

### Fixed
- **Windows player jitter**: Resting artwork, titles, lyrics, and the queue snap to physical pixels. The lyric column no longer keeps an extra opacity layer when fully open. Progress updates repaint the rail without rebuilding the surrounding controls, and time labels use tabular figures so the bar does not shift each second. The play button, transport row, and player foreground stay out of the backdrop and halo repaint layers. Classic background grain stays stable at fractional display scaling.

## [6.5.1] - 2026-12-24

### Changed
- **Japanese pronunciation**: Kana readings, including authored ruby and generated readings, appear as romaji. Existing Latin readings, punctuation, and the source lyrics stay unchanged.
- **Synced lyrics**: Groups keep 34 dp between them, or 42 dp when either group has a translation. The active group scales from the text's leading edge.
- **Minimal lyrics visualizer**: Minimal controls keep a compact, transparent visualizer strip aligned with the scrubber. The strip is 48–64 logical pixels tall. On a short screen, the lyrics reclaim that space when the strip cannot fit.

## [6.5.0] - 2026-12-24

### Added
- **Windows player**: The timeline and transport stay at the bottom while the artwork and lyrics share the stage. The bottom lyrics button hides or restores the inline lyrics. The toolbar and artwork still open full-screen lyrics. The queue docks beside the stage at 1100 logical pixels and slides over it below that width. Below 820, the artwork and track information sit above the lyrics. Both mode places the selected visualization below the track info. Escape closes the queue before closing the player.
- **Windows settings**: Settings uses a left category list and a right editing pane. Related pages open in the same pane. In a narrow window, the selected page fills the settings area. Back or Escape returns to the category list after dismissing any deeper page first.
- **Lyric pronunciation**: Lyrics settings and Player Theme Settings can hide pronunciation. Authored ruby readings sit over the matching text. Missing Japanese readings are generated locally for visible lyrics. Translations stay visible when pronunciation is hidden.
- **Synced lyrics focus**: The active lyric group sits around 36% of the readable area. Groups keep a gap between them. Browsing, reduced motion, and high contrast drop the blur and scale.

### Changed
- **Languages**: The pronunciation label is translated.

## [6.4.1] - 2026-12-24

### Added
- **TTML lyrics**: Local songs can load a matching `.ttml` file. When both a `.ttml` file and an `.lrc` file exist, the TTML file is used.
- **Word-by-word lyrics**: Synced lyrics can highlight each word as it is sung. Lyrics settings can turn this off. Line timing, seeking, and extra text stay the same.
- **Pronunciation and translation**: When the lyrics include them, pronunciation appears first and translation below in smaller text.

### Changed
- **Bilingual LRC**: A repeated cue time is treated as a translation of the original line.
- **Languages**: The word-by-word label is translated.

## [6.4.0] - 2026-12-24

### Added
- **Lyrics controls**: Lyrics settings can hide the controls, keep the liquid glass panel, or use a minimal rail. Minimal mode aligns the time bar with the lyrics and keeps previous, play, and next. Only the play key uses glass.
- **Hidden lyrics controls**: When the controls are hidden, an enabled visualizer can sit above the system safe area. If it cannot fit without crowding the lyrics, the lyrics use that space.

### Changed
- **Visualizer**: In Both mode, Corona uses a round cover, the pulse tunnel uses an octagon, Kaleidoscope uses a faceted cover, and Black hole places a round cover slightly above center. Other styles keep the rounded cover.
- **Progress rail**: The time bar colors follow the artwork palette. After a seek, the bar stays at the requested time until playback reports that position.
- **Lyrics settings**: The menu keeps timing, the visualizer, and the controls style. Save offline and delete saved lyrics are no longer on that menu. A failed timing save stays on the timing controls.
- **Minimal lyrics**: The lyrics fade toward the bottom rail.
- **Languages**: The new labels are translated.

## [6.3.0] - 2026-12-23

### Changed
- **Mini player glass**: The clear glass rim is quieter. The reflection is stronger on the curved corners than along the straight top. The fallback uses one quiet hairline.
- **Local Music**: Sorting, search, and the letter index reuse cached results. Play-count sort updates when play counts change.
- **Artwork**: Song covers load without checking the disk while the list is building. A missing cover can appear again after a scan or import.
- **Hidden playback UI**: When the player, lyrics, or mini player is hidden, progress and the playing wave stop updating until that surface is visible again. Playback continues.
- **Windows stage**: The desktop visualizer draws while there is live audio or a fade, then stops when idle.
- **iOS scan**: Returning to the app no longer starts overlapping automatic music scans.
- **Separation**: After a background separation finishes, the idle session is released.

## [6.2.0] - 2026-12-23

### Added
- **Player lift**: On phones, opening the player grows the mini player into the full player. The same cover moves with the surface. Reduced motion or a missing cover uses the simpler open and close.
- **Mini player tracks**: Swiping the mini player info slides the current song out and the next or previous song in. The card and play button stay in place.
- **Cover to lyrics**: Moving between the cover and lyrics keeps the song identity. The cover or title stays as the anchor.
- **Artwork flight**: Opening an album or playlist can carry that cover from the list into the detail page.
- **Seek lyric preview**: Dragging the time bar can show the candidate lyric line when space allows. The real playback position stays marked.
- **Letter preview**: The letter index preview stays in the middle of the index, away from the finger.
- **Equalizer and volume**: Dragging an equalizer band shows the current gain and a mark for the starting value. Volume shows a mark for the starting level.
- **Favorite**: The favorite button waits for the result, then briefly emphasizes a successful like.
- **Visualizer stage**: Opening the stage from the player or settings can expand the current visual into the stage.
- **Desktop queue**: The desktop queue opens by revealing a fixed-width panel. Closing it returns focus to the queue button.

### Changed
- **Queue**: The queue header shows a handle and the song count. Passing the remove distance emphasizes the remove action.
- **Navigation**: The tab indicator stays visible and follows a tab drag.
- **Lyrics follow**: Follow shows whether the current line is above or below. A nearby line returns with a short move. A far line jumps.
- **Search**: Leaving Library or Local Music search returns to the previous browse position. Back first closes the keyboard, then search.
- **Songs**: On non-iOS, the indexed Songs page uses one continuous backdrop, and the top blur fades earlier.
- **Reorder**: Dragging a song or playlist lifts that row.
- **Action sheets**: Opening more briefly emphasizes the button. Closing a sheet returns focus to the button that opened it.

## [6.1.0] - 2026-12-23

### Added
- **Player drag**: On phones, drag up on the mini player to open the full player, and drag down on the player to collapse it. The page follows the finger. Playback continues, and a cancelled drag returns to the previous page.
- **Mini player tracks**: Swipe left or right on the mini player info to preview the next or previous song. The card and play button stay in place. The song changes only after a completed swipe.
- **Main tabs**: On phones, drag sideways between Local Music, Library, and Settings. Adjacent pages move together, and the tab indicator follows the drag.
- **Back swipe**: Returnable pages can be dragged back from the content area. Android predictive back is on.
- **Lyrics swipe**: Swipe the cover to open lyrics. Drag back from the lyrics title area to return.
- **Queue drag**: Drag the queue title or handle to close the queue, even when the list is not at the top. Pulling past the top of the list hands the remaining drag to the panel.
- **Queue remove**: Swipe a queue row far enough to remove it from the queue. A fast flick alone does not remove the song.
- **Seek preview**: Dragging the time bar shows the candidate time. The song seeks when you release.
- **Letter index**: Dragging the letter index shows the current letter and jumps as the finger moves.
- **Action sheets**: Song, playlist, lyrics, and similar sheets follow the finger when you drag them closed.

### Changed
- **Lyrics**: Manual scrolling keeps the reading position until you use Follow.
- **Sliders**: Volume, equalizer, and settings sliders follow the finger without extra fling.
- **Desktop**: The side rail and desktop queue keep their existing controls.

## [6.0.3] - 2026-12-23

### Added
- **Local song sort**: Local Music can sort by date modified, song title, filename, artist, play count, or a custom order. Title and filename sorts can jump by letter. Custom order can be edited.
- **Playback stats**: The Local Music menu opens playback stats: total plays, shuffled plays, completed plays, direct plays, skipped plays, listening time, and share of plays.
- **Bundled HRTF profiles**: Steam Audio includes MIT KEMAR with a normal or large pinna, and SADIE II KU100. These work offline.

### Changed
- **Visualizer**: In Both mode, the cover keeps the same rounded sleeve as cover-only playback.
- **Queue**: Opening the queue aligns to the current song.
- **Mini player**: Liquid glass on the mini player is a clear lens without the extra tint.
- **Navigation**: The tab bar is a little shorter. The selected label uses stronger ink, and the glass is a bit more transparent.
- **Play button**: The glow around play and pause uses the button color and moves more clearly around the rim.
- **Library**: Playlist cards show the song count.
- **Storage**: The page is titled Storage and keeps history and cache. Backup and restore are no longer on that page.
- **Languages**: The KEMAR labels are translated. Sort and playback stats labels are in English and Chinese.

## [6.0.2] - 2026-12-23

### Added
- **Mini player liquid glass**: Player Theme Settings can turn mini player liquid glass on or off. It is on by default. Off uses an opaque surface.

### Changed
- **Mini player**: The mini player uses liquid glass again: native on iOS, and a refractive lens on other platforms when supported.
- **Library and Local Music**: The top bars stay transparent over the ambient background.
- **Play button**: The glow around play and pause is softer on the dark player.
- **Android back**: Predictive back applies to the current page. Hidden tabs and the player no longer take that gesture.
- **Languages**: The new labels are translated.

## [6.0.1] - 2026-12-23

### Fixed
- **iOS Steam Audio**: The iOS build checks the Steam Audio archive architecture in the order Xcode 26 expects.

## [6.0.0] - 2026-12-23

### Changed
- **App appearance**: Light mode uses Liquid Frost with an indigo accent. Dark mode uses Twilight Nebula with a violet-to-pink accent. The player and lyrics keep the artwork-led palette.
- **Navigation**: Phone tabs span the full width with a frosted bar. Selected tabs use a filled icon. iOS uses the same bar as other platforms.
- **Mini player**: The mini player is a floating frosted card with a gradient play button and a progress line.
- **iOS**: The app now supports iOS 26 and later.

## [5.7.0] - 2026-12-23

### Changed
- **AsterTune**: The app is now named AsterTune. The launcher icon, tray icon, and in-app name follow the new branding. Existing Bloomee backups still import.
- **Search playback**: Tapping a library playlist search result or a local music search result plays that song without replacing the current queue. Next and previous return to the interrupted queue.
- **Back**: Back from a settings subpage no longer hides the player first.
- **Cover bloom**: Cover bloom spills color from the sleeve edges and draws a rim. Player covers cast a shadow except on Obsidian glass.
- **Languages**: The updated labels are translated.

## [5.6.3] - 2026-12-23

### Added
- **Player flow styles**: Theme settings can choose Classic, Fluid aurora, Obsidian glass, or Cover bloom. Wallpaper keeps the classic flow.
- **Steam Audio dual sources and HRTF**: Dual Stereo Sources places left and right as separate emitters, 5° to 180° apart. You can import a SimpleFreeFieldHRIR SOFA profile up to 32 MiB, or keep Steam Audio's default HRTF.
- **Auto-separate**: Vocal separation settings can automatically separate the instrumental of the song playing now. Auto-separate next song appears only while this switch is on.
- **Queue actions**: Queue rows have Play next, drag, and move up or down. Dragging starts from the handle.

### Changed
- **Bottom tabs**: The phone tab bar uses a liquid glass surface with a sliding selection. On iOS it uses the system tab bar.
- **Default appearance**: The app starts in light appearance. The player starts dark.
- **Player layout**: Portrait cover and controls are sized for the screen. Obsidian glass puts the transport on a glass panel. The player overflow menu uses a full-width glass sheet.
- **Visualizer**: In Both mode, the cover stays under the effects while styles crossfade. The full-window stage also shows the page background.
- **Languages**: The new labels are translated.

## [5.6.2] - 2026-12-22

### Added
- **Delete separated stems**: The Separated tab in the AI separation queue can delete all saved vocal and instrumental files after confirmation. Original songs and active or pending separation jobs are kept.

## [5.6.1] - 2026-12-22

### Added
- **Steam Audio distance and rendering**: Steam Audio 360 has its own page. You can set source distance from 0.25 m to 40 m, optional distance attenuation, air absorption, source spread, spatial mix, spatial gain, and Ambisonics order. Fixed positions and custom waypoints can use a separate distance.

### Changed
- **Audio effects**: Settings now lists General Settings, Steam Audio, ViPER, the equalizer, and the effect libraries as separate pages. Crossfade lives under General Settings.
- **Liquid glass**: The mini player, bottom navigation, and lyrics controls use a stronger blur. The glass no longer splits colors along the rim.
- **Visualizer**: On the player and lyrics pages, the visualizer shows the page background. The full-window stage and settings preview stay dark.
- **Play button**: The glow around play and pause follows the button color.
- **System volume**: The volume meter is taller and stays clear of the screen edge.
- **Languages**: The new labels are translated.

## [5.6.0] - 2026-12-22

### Added
- **Cosmic visualizer**: Six new looks: 2D pulse tunnel, kaleidoscope fractal, liquid plasma, hyperspace warp, black hole accretion, and constellation web. They can use deep space ice, cyber neon, molten gold, or violet nebula, or follow the album cover.
- **Player visualizer modes**: On the player, choose album cover, visualizer, or both. Both keeps the cover and draws the visualizer around it.
- **Scroll edge**: Library, local music, settings, and lyrics pages scroll under a transparent top bar. Content fades and blurs at the top edge.

### Changed
- **Visualizer intensity**: A global intensity from 40% to 200% applies to every visualizer page and style. Cosmic styles can share one color set, or keep each style's default colors.
- **Languages**: The new labels are translated.

## [5.5.1] - 2026-12-22

### Changed
- **Light appearance**: Albums, playlists, settings, queues and dialogs follow the light or dark app appearance. Player theme Appearance can match the app, or stay light or dark on the playback surface.
- **System volume**: On phones, drag up or down along the right edge of the player to change the device media volume. Dragging the artwork no longer changes volume.
- **Visualizer**: On the player, the visualizer fills the artwork row instead of sitting inside a square crop.
- **Languages**: The updated labels are translated.

## [5.5.0] - 2026-12-22

### Added
- **Liquid Glass**: The mini player, bottom navigation and lyrics controls use a glass surface. iOS 26 uses the system glass effect. Other platforms use a shader when the renderer supports it, and a lighter blur otherwise.
- **System volume**: On iPhone and Android, drag up or down on the player artwork to change the device media volume. A meter shows the level while you drag.

### Changed
- **Player controls**: Play, pause and the progress bar pick up the moving background colors.
- **Mobile volume**: iPhone and Android no longer restore an in-app volume. The device volume stays in charge.

## [5.4.1] - 2026-12-22

### Added
- **App appearance**: Settings can follow the system, or use light or dark for the main pages and settings. Player theme appearance stays separate.
- **Play separated songs**: In the Separated list, tap a song to play the original, or use the vocal and instrumental buttons. Later songs keep the preferred playback mode.

### Changed
- **Settings and lists**: Main pages and settings follow the chosen appearance. The local-music settings entry is named Scan local music.
- **Steam Audio**: After the mix is placed as one point, its loudness is brought closer to the original stereo.
- **Languages**: The updated labels are translated.

### Fixed
- **Audio interruptions**: If a lowered volume turns into a pause, playback volume returns when the interruption ends.

## [5.4.0] - 2026-12-21

### Added
- **Local artwork and lyrics**: Read embedded artwork and lyrics from local audio on iPhone, Android and desktop. Use a same-folder album image when embedded artwork is missing; a valid same-name LRC takes priority over embedded lyrics. Folder copies on iPhone preserve accessible companion files. On Android, selecting a music folder grants read access to those files.
- **Mobile navigation**: Swipe left or right on the main Songs, Playlists and Settings pages to switch tabs without losing your scroll position.
- **Player gestures**: Swipe up on Up Next to expand the queue and down to collapse it. Long-press an artist or album name to copy that text separately.

### Changed
- **Playlists**: The Library tab and page are now called Playlists, with updated labels and empty-state text across supported languages.
- **Mini player**: The bottom player uses a rounded, translucent frosted surface. Only the area inside its rounded outline blurs the page behind it.
- **Now Playing**: Remove the playback-source heading and the buffering stripe on local playback. The position, duration and seeking controls remain.
- **Dynamic backgrounds**: Color bands move more visibly during playback without affecting wallpaper mode or reduced-motion preferences.

### Fixed
- **iPhone linked folders**: Scan Now can restore missing cover art for existing tracks without changing their IDs, playlist entries or favorites.

## [5.3.0] - 2026-12-21

### Added
- **Player theme**: In Player Settings, choose the player and lyrics background from the album cover, the default flow, three custom colors, or a wallpaper under 32 MB. Missing or grayscale covers use the default colors. Appearance can follow the system, or stay light or dark. Color motion pauses with playback, and can be turned off for a still gradient.

### Fixed
- **Update page**: When no newer version is available, the page can still open the releases list.

### Changed
- **Languages**: The theme labels are translated.

## [5.2.0] - 2026-12-21

### Added
- **Windows audio output**: In Player Settings, choose the playback device, shared or exclusive WASAPI, sample rate, format, buffer and ReplayGain. Settings are remembered per device. Exclusive mode and processing bypass turn off preloading and crossfade. Bypass skips effects, speed, ReplayGain and crossfade, and does not guarantee bit-perfect audio. Stop playback before changing the mode.
- **Restore playback**: Remember the playback position, volume and mute. A restored queue does not start playing by itself.
- **Windows library**: Open audio files, import M3U, M3U8 or CUE, watch folders, and cancel a scan. Drag files from Explorer, or pass them to the app. `--enqueue` adds them to the queue instead of playing them. The Windows package lists local audio and playlist types without taking over the default app.
- **Library tools**: Filter the local library, save a live query as a smart list, play or queue a selection, and find identical files. Duplicate search does not delete anything. M3U8 export includes available local recordings.
- **File tools**: Show a recording in File Explorer, relink or rename it, hide it from the local library, or move it to the Recycle Bin. FLAC tags can be edited for files up to 256 MiB, including a batch. MP3 and M4A tags are not edited.
- **Audio presets**: Save, apply, import and export named presets for the effect rack and equalizer. Replacing a preset with the same name asks first.
- **Windows windows**: Keep the main window on top, minimize to the tray, start at sign-in, and bind global Ctrl+Alt shortcuts. Startup and shortcuts stay off until you turn them on. Floating lyrics, a mini player and a stage window can open from Window Settings. Click-through lyrics can be turned off from the same page. The stage can use a chosen display, and Escape closes it.
- **Windows separation**: When the Windows build includes the separation runtime, vocal separation can run on CPU, with DirectML when that runtime is present. Finished vocals and instrumentals can be exported together as FLAC files.

### Changed
- **Languages**: The new Windows labels are in English and Chinese.

## [5.1.0] - 2026-12-21

### Added
- **Music visualizer**: Replace the player artwork, add a strip below the lyrics, or open a dedicated stage with optional lyrics, playback controls and fullscreen. The album cover and lyrics-only view are still available. Settings has a Music visualizer page for all three views.
- **Six looks**: Retro spectrum, Corona, Aurora, Oscilloscope, Mountain range and Star tunnel react to the playing audio. Choose a palette or follow the cover colors. Each view remembers its own settings for each style.
- **Retro spectrum**: Switch between segments and solid bars, adjust 12–48 frequency bands, fall speed and peak hold, and toggle the unlit grid and glow. Bars and peaks settle on pause and mute. No microphone, haptics or audio effects are required.

### Changed
- **Languages**: The visualizer labels are translated.

## [5.0.3] - 2026-12-21

### Changed
- **Player controls**: The player button now opens Audio effects, including crossfade. Player settings moved to the song menu and now covers music haptics and vocal separation.
- **Steam Audio motion**: Moving paths blend between nearby directions over about 100 ms, so the sound changes more smoothly as it travels.
- **Languages**: The player settings labels are translated.

## [5.0.2] - 2026-12-21

### Changed
- **Nonlinear oversampling**: The existing 2× or 4× setting now also covers selected DaisySP and Airwindows waveshapers. Adjacent eligible effects share one conversion. Other library effects, and settings that do no shaping, stay at the original rate.

## [5.0.1] - 2026-12-21

### Added
- **Export audio with effects**: From Audio effects, export the current song or another local song as a WAV with the saved equalizer, tempo, effects, and Steam Audio. The original file, queue, and playback position stay unchanged. Device volume, crossfades, and temporary previews are not included. iPhone system Music library tracks cannot be exported; a linked song must already be downloaded. Leaving the app stops the export. Closing the save picker keeps the WAV so you can save it again.

### Changed
- **Languages**: English and Chinese include the export labels.

## [5.0.0] - 2026-12-18

### Added
- **DaisySP and Airwindows effects**: Browse 24 DaisySP and 567 Airwindows processors in builds with the new playback runtime. The effects process the player's own audio and do not require system plugins.
- **Effect chain**: Enable and reorder up to eight library effects. Adjust and save their parameters independently, even when an effect is turned off.

### Changed
- **Audio Effects settings**: Effects and the equalizer now live in a separate Settings page. Browse DaisySP and Airwindows by category or search both libraries from the same page. Existing audio settings are kept.

## [4.3.0] - 2026-12-18

### Added
- **Steam Audio preview**: While editing a fixed position or a custom waypoint, the current song moves there immediately. Preset paths keep their motion. Leaving the editor without applying restores the saved path.

### Changed
- **Music haptics**: New setups use Rust: Enhanced. A saved engine choice stays as it is.
- **Android separation**: New setups use XNNPACK with 4 threads. A compatible Snapdragon phone uses Hexagon HTP first and XNNPACK as the fallback. A saved engine choice stays as it is. iPhone still defaults to Core ML (CPU + GPU).
- **iPhone playback**: Stopping tells other apps they can resume. Changing songs no longer releases the audio session from inside the playback engine.

## [4.2.4] - 2026-12-18

### Added
- **Separation engine**: Player settings now includes Expert settings for the vocal-separation engine and a fallback. Android can use CPU, XNNPACK, or WebGPU, and a compatible Snapdragon phone can also use QNN on the Adreno GPU or Hexagon HTP. iPhone can use Core ML or CPU. The default is 2 CPU threads on Android and Core ML (CPU + GPU) on iPhone, with 4 CPU threads as the fallback. If the chosen engine cannot separate the song, the fallback runs instead. A partial result is not saved.

### Changed
- **Separation benchmark**: The report says whether a run started a new engine session or reused one.
- **Languages**: The new engine labels are translated. Backend names stay in English.

## [4.2.3] - 2026-12-18

### Changed
- **Steam Audio 360**: Android and iPhone release builds now include it. It stays off until you turn it on in Audio Effects. iPhone system Music library tracks still bypass it; linked local folders can use it.

## [4.2.2] - 2026-12-18

### Changed
- **Automated checks**: Release and pull-request jobs still analyze the app. The full Flutter test suite now runs from its own manual workflow, so those jobs no longer wait for every test.

## [4.2.1] - 2026-12-18

### Changed
- **Songs**: The local library is titled Songs. Add, scan, and folder actions share one menu. Folders appear as a list, and an empty library offers those actions directly. Playback follows the songs currently on screen, including search results.
- **Side Ambience**: The older side-ambience control is gone. A saved setting for it no longer changes the sound. ViPER Differential Surround is unchanged.
- **Steam Audio status**: While Steam Audio is being checked, or when this build or a system Music library track cannot use it, the player explains why.
- **Separation lists**: Waiting and finished songs use the same artwork rows as the rest of the library.
- **Languages**: Songs and the Steam Audio messages are translated.

## [4.2.0] - 2026-12-18

### Added
- **Separation benchmark**: Pick a local song from a playlist and compare CPU thread counts and supported inference backends in the foreground. Export a JSON report with device, timing and runtime information without changing the playback cache.
- **Snapdragon benchmark modes**: Compatible Android ARM64 phones can try Qualcomm QNN on the Adreno GPU or Hexagon HTP. The report shows whether ONNX Runtime actually ran QNN kernels. Ordinary separation still uses CPU.

### Changed
- **Android separation scheduling**: When Android exposes the processor topology and permits affinity changes, separator workers use the fastest available core for a single thread and prefer faster cores for multiple threads. The rest of the app keeps its usual scheduling.

## [4.1.0] - 2026-12-18

### Added
- **Separation queue**: Open a queue that is separate from playback. Add songs, keep the current song first, and move or remove the others while they wait. Finished songs stay in a Separated list.
- **Save separated audio**: Save the vocals or instrumental of a finished song as its own audio file on Android or iPhone. The original stays in the library.

### Changed
- **Languages**: The separation queue and save labels are translated.

## [4.0.2] - 2026-12-18

### Added
- **Steam Audio 360**: When the playback runtime includes it, place the whole mix at a fixed point or move it on a clockwise, counterclockwise, left–right, rising, or custom path of up to 12 waypoints. It is off by default, follows rendered audio, and restarts after a seek. iPhone system-library playback does not use it.
- **Nonlinear oversampling**: On a runtime that includes it, choose 2× or 4× oversampling for nonlinear effects. It stays off until selected.
- **Word-timed lyrics**: Fullscreen lyrics fill each word as it is sung when the file includes word timings. Tap a line to jump there.

### Changed
- **iPhone linked folders**: Vocal separation can read a linked folder in place when the song is already on the device. iCloud-only songs and the system music library stay playback-only.
- **Languages**: The new spatial-audio labels are translated.

## [4.0.1] - 2026-12-18

### Added
- **ViPER correction**: Import a VDC profile or a parametric EQ text file, and edit up to 32 bands on each channel. No curve library is bundled or downloaded.
- **ViPER dynamics**: Automatic gain, FET compression, transient shaping, dynamic EQ, a maximizer, loudness normalization, and loudness compensation. The maximizer estimates peaks between samples. Loudness uses a recent window rather than scanning the whole song.
- **ViPER space and tone**: Multiband stereo imaging, channel balance, mono, left-right swap, and echo. Low-end shaping, a bass exciter, subharmonics, a harmonic exciter, tape and vinyl color, and multiband distortion.
- **ViPER output**: Choose peak limiting, soft clipping, off, or classic lookahead limiting, then set a fine volume after the limiter. Optional 32-bit float processing and a global input gain.

### Fixed
- **iOS packaging**: Check the playback framework graph before bundling, and link ONNX Runtime only in the final iOS app.

### Changed
- **Languages**: The new ViPER labels are translated.

## [4.0.0] - 2026-12-17

### Added
- **Offline AI vocal separation (Android and iOS)**: Generate synchronized vocals and instrumental FLACs from imported music. The embedded MDX-Net model runs locally and never changes the original file.
- **Three playback modes**: Switch between Original, Vocals, and Instrumental in the player without losing position, pause state, queue, or audio effects. The next song can be prepared after choosing a separated mode, without delaying playback.
- **Separation cache**: View real progress, cancel or retry jobs, and manage saved audio per song or all at once. In-use files are released safely. iPhone system-library tracks and linked folders remain playback-only.

## [3.4.1] - 2026-12-17

### Fixed
- **iOS playback libraries**: The Apple build no longer treats the 509 in `libmbedx509` as a version number. The TLS libraries keep their names, so the iOS playback package can finish linking.

## [3.4.0] - 2026-12-17

### Added
- **ViPER effects**: Audio Effects adds a ViPER section. Each effect can be turned on and adjusted: reverb, bass, clarity, dynamic bass, headphone surround, Cure+ crossfeed, field surround, differential surround, spectrum extension, analog color, tube simulation, and speaker optimization. The choices are saved with the other audio settings.

### Changed
- **Unavailable effects**: When the current playback path cannot process the audio, the sheet says DSP effects are unavailable.
- **Languages**: The ViPER labels are translated.

## [3.3.5] - 2026-12-17

### Added
- **Spatial audio**: Five-band soundstage width, BS2B headphone crossfeed (Weak and Strong), and differential surround can be used on their own or together. Soundstage width is neutral at 50.
- **Playback effects**: More JamesDSP reverb presets, including rooms, halls, and plates, plus adjustable dynamic bass and dynamic range compression.
- **Local track details**: Track information shows the file format, codec, bitrate, sample rate, bit depth, and channels when available.

### Changed
- **Player controls**: Audio Effects moved to Player Settings. Saved Wide Stereo and Headphone Space choices carry over to the new spatial controls.

### Fixed
- **Local audio effects on mobile**: Android and iOS release builds bundle the same DSP for ordinary local audio, including FLAC. Playback through the separate iPhone Music library backend remains outside this processing path.
- **Unsigned iOS IPA**: The release package removes embedded Mach-O signatures, signing resources, and provisioning profiles so that SideStore or LiveContainer can apply its own signature.

## [3.3.4] - 2026-12-17

### Added
- **Audio effects**: A tune button on the player opens playback speed, reverb, and virtual surround. Reverb can be Off, Studio, Concert Hall, or Cathedral, with mix and room size. Surround can be Off, Wide Stereo, or Headphone Space, with a strength control. The choices are saved, and Reset restores the defaults. Reverb and surround are unavailable for some sources, including protected iPhone Music library items. Speed remains available when that source supports it.

### Changed
- **Volume gesture**: Dragging on the player artwork changes the volume.
- **Languages**: The audio effect labels are translated.

### Developer Notes
- Reverb and surround run in `packages/bloomee_dsp`. Without the packaged Rust filter runtime, those effects stay off. Speed, the existing equalizer, and playback continue.

## [3.3.3] - 2026-12-17

### Added
- **Freeze haptic charts**: The haptic monitor can pause the live waveform and spectrum so you can inspect them, then resume. On a wide screen the two charts sit side by side.

### Changed
- **iPhone monitor**: The monitor shows the intended vibration and audio spectrum on iPhone as well as Android.
- **Languages**: The freeze and resume labels are translated.

## [3.3.2] - 2026-12-16

### Changed
- **Local playback only**: Bloomee opens on Local Music and plays audio files on this device, including downloads that are still stored here. Home, Search, online streaming, plugin sources, new downloads, smart replace, and online lyric search are no longer in the app. Playlist files that point to a network stream are not played. Existing music files and playlists are left in place.
- **Navigation**: The bar shows Local, Library, and Settings. App updates can still be checked from Settings.

## [3.3.1] - 2026-12-16

### Changed
- **Crisp beat hits**: With a Rust engine and Smart Adaptive beat style, selected drum and cymbal attacks are short taps instead of a fading vibration. iPhone uses a sharp tap. Android uses a short tick. This applies to Rust, Reaccent, and Enhanced. Saved Rust analyses are rebuilt.
- **Rust enhanced on iPhone**: Frequency Analysis on iPhone can use Rust: Enhanced. Beat mode still includes the short pause between closely spaced strong beats.
- **Languages**: The haptic engine explanations are updated in every translation.

## [3.3.0] - 2026-12-16

### Added
- **iPhone haptic engines**: Music Haptics > Frequency Analysis can use the shared Rust analysis, Rust: Reaccent, or Rust: Crisp Hits. Crisp Hits, in Smart Adaptive beat mode, makes sharp short taps on selected drum and cymbal attacks. Reaccent keeps a short pause between closely spaced strong beats.

### Changed
- **Languages**: The new engine name and explanation are translated.

## [3.2.3] - 2026-12-16

### Added
- **Add songs on iPhone**: Local can copy one or more selected audio files without linking their folder. Copies with the same content are recognized, and deleting a managed copy still asks for confirmation.
- **Import from Inbox**: If the Files picker does not return a selection, open Local once, copy audio files into `Documents/Bloomee Imports`, then choose Local > More Options > Import from Inbox. Bloomee reports imported, duplicate, and failed files and leaves the staged copies in place.

### Changed
- **Languages**: The new iPhone import labels are translated.

## [3.2.2] - 2026-12-16

### Added
- **Rust enhanced**: On Android, Music Haptics > Frequency Analysis adds Rust: Enhanced. In Smart Adaptive it refines the start of each hit, follows low melodies, and gives a little extra emphasis to an accent that repeats for several bars. Beat mode also keeps the short pause between closely spaced strong beats.

### Changed
- **Languages**: The new engine name and explanation are translated.

## [3.2.1] - 2026-12-16

### Added
- **Local lyrics**: Bloomee can show lyrics without a lyrics plugin. Put a UTF-8 `Song.lrc` next to `Song.mp3`, or store the lyrics in the audio file. Lines with timestamps scroll with the song. Plain lyrics are shown as text. On iPhone, link the music folder to use a lyric file beside the song. Importing one audio file copies the audio only, including lyrics stored in its tag.

### Changed
- **Rust reaccent**: The brief pause before an overlapping strong beat is a little longer, so the next hit is easier to separate.

## [3.2.0] - 2026-12-16

### Added
- **iPhone music folders**: In Local, Add Music Folder authorizes the folder you open. Bloomee scans that folder and its subfolders immediately without copying the files. Scan Now checks imported music and linked folders; it does not scan the rest of the iPhone. Download cloud files in Files before scanning them. With automatic scanning on, linked folders are checked at startup, when Bloomee returns to the foreground, and about once a minute while it stays open. Those automatic checks do not replace the library with a scanning screen.

### Changed
- **Rust music haptics**: On iPhone, and on Android when a Rust engine is selected, a new note is distinguished from sound still ringing in the same range. Saved Rust analyses are rebuilt.

## [3.1.15] - 2026-12-16

### Added
- **Rust reaccent**: On Android, Music Haptics > Frequency Analysis adds Rust: Reaccent. In beat mode, when a strong beat overlaps the tail of the previous strong beat, vibration pauses briefly before the next hit. The attack and strength settings stay the same.

### Changed
- **Languages**: The new engine name and explanation are translated.

## [3.1.14] - 2026-12-16

### Changed
- **Rust music haptics**: On iPhone, and on Android when Rust (experimental) is selected, beats and melody are judged against each recording rather than a fixed loudness. A track that starts on a beat can vibrate immediately, a quiet kick stays present, and a fast hi-hat roll no longer feels like a series of downbeats. A louder beat that follows a pickup is kept. Changing sensitivity changes the vibration strength without analyzing the file again. Saved Rust analyses are rebuilt.

## [3.1.13] - 2026-12-16

### Fixed
- **iPhone Rust library**: Bloomee loads its Rust code from the iPhone app itself. Local music scanning and music haptics no longer look for a separate Rust library.

### Developer Notes
- The iOS build checks that the app executable exports the Rust bridge symbols.

## [3.1.12] - 2026-12-16

### Changed
- **Melody haptics**: With Rust (experimental) selected, vibration follows note loudness more closely. A quiet note after a loud accent stays audible, and steady bass is less likely to fill the gaps between lead notes. Saved Rust melody analyses are rebuilt automatically. Kotlin remains the default analyzer.

### Developer Notes
- The Compare Android Haptics workflow measures both analyzers on the same clips without building an APK. See `docs/android-haptics-comparison.md`.

## [3.1.11] - 2026-12-16

### Added
- **Haptic analysis engine**: On Android, Music Haptics > Frequency Analysis can switch between the original Kotlin analyzer and Rust (experimental) in the same app. Switching restarts analysis without stopping playback, and the choice is saved. If Rust cannot analyze the current track, Bloomee uses Kotlin for that track and says so.

### Changed
- **Languages**: The analysis engine name, description, and fallback message are translated.

### Developer Notes
- Android no longer needs a separate build flag to include Rust haptics. A manual Android APK build can still skip publishing a GitHub Release. The Rust JNI entry points have a keep rule for release shrinking.

## [3.1.10] - 2026-12-16

### Changed
- **iPhone music languages**: The iPhone import, folder link, Music library, and haptics messages are now translated in German, Spanish, French, Hindi, Japanese, Korean, Portuguese, and Turkish.

### Developer Notes
- Added the track-matching score fixture used when the native library is built.

## [3.1.9] - 2026-12-16

### Added
- **iPhone local music**: Local Music can import files, import a folder copy, or link a folder without copying it. Linking keeps a folder authorization and can be granted again if access is lost. The iPhone Music library can be included from Local Music settings. Cloud-only, protected, and unreadable songs are counted separately and skipped.
- **iPhone music haptics**: Local tracks can vibrate the phone while Bloomee is on screen. Audio continues when the screen locks, and haptics stop outside the foreground. The haptic monitor shows the intended vibration signal.
- **Removing references**: Removing a linked item, an iPhone Music item, or an existing download from Local Music leaves the original file unchanged. Imported copies are still deleted only after confirmation.

### Changed
- **iPhone playback**: Songs from the iPhone Music library play through the system player. Imported and linked files keep the existing player. Lock-screen controls stay in one place.
- **Languages**: The new iPhone music and haptics messages are written in English and Chinese.

### Developer Notes
- GitHub Actions can build an unsigned iOS IPA for SideStore, or a signed IPA for ad hoc testing, development, or App Store Connect. See `docs/ios-music-build.md`.
- Android haptics still use the existing Kotlin analyzer. A manual Android build can try the shared Rust analyzer with `shared_haptics`.

## [3.1.8] - 2026-12-15

### Changed
- **Music Haptics**: A local track's vibration pattern is remembered, so playing it again does not analyze the file again. Bloomee also prepares the next local track in the background once the current one is ready. Changing the file, the app version, or the haptic style starts a fresh analysis.

## [3.1.7] - 2026-12-15

### Added
- **Excluded music folders**: Local Music settings can skip chosen folders. A rule covers that folder and everything inside it, and it does not skip a neighboring folder that only shares the start of the name. On Android, the rules use the original file locations from the system music index.

### Changed
- **Local library scanning**: Opening Local Music reads the saved library. Bloomee scans at startup only when automatic scanning is on, and an empty library no longer starts a scan by itself.
- **Haptic Monitor**: The vibration waveform and spectrogram stay aligned with playback. Small timing drift is eased, a seek jumps the charts to the new position, and the charts show a time axis.

## [3.1.6] - 2026-12-15

### Changed
- **Haptic Monitor languages**: The monitor title, waveform, spectrum, and status messages are now translated in German, Spanish, French, Hindi, Japanese, Korean, Portuguese, and Turkish.

## [3.1.5] - 2026-12-15

### Added
- **Haptic Monitor**: On Android, a heartbeat button on the player opens a live view of the vibration drive and the current track's audio spectrum. Switch between a spectrogram and frequency bars. The view pauses when it is covered or Bloomee is in the background, and it explains when haptics are off, no local track is playing, or the device has no vibration motor.

## [3.1.4] - 2026-12-15

### Added
- **Music Haptics**: On Android, local tracks can vibrate the phone in time with the music. Player settings offer beat or melody style, strength, and output engine. Online streams are skipped, and the analysis stays on the device.

### Changed
- **Local playback by default**: Bloomee opens on Local Music. It does not fetch plugin repositories, install or update online plugins, or load existing plugins. Existing music and plugin files are left untouched.
- **Online sources are opt-in**: Home, Search, online import, plugin settings, smart replace, metadata refresh, and online downloads are included when the app is built with `--dart-define=BLOOMEE_ONLINE_MUSIC=true`. Without that flag, Explore and Search open Local Music, and songs without a local file are not resolved through plugins.
- **Local Music**: Opening Local Music refreshes the library when automatic scanning is on. With online sources off, navigation shows Library, Local, and Offline, and Settings is available from Local Music.

### Developer Notes
- Online features are gated by `BLOOMEE_ONLINE_MUSIC` in `lib/core/constants/app_features.dart`. Leave it unset for the local playback build.

## [3.1.2] - 2026-11-23

### Added
- **Custom Desktop Title Bar**: A new title bar with round minimize, maximize, and close buttons looks the same on Windows, Linux, and macOS, while keeping native snapping, resizing, window animations, and the taskbar.
- **Close Button Options**: Choose whether closing the window keeps music playing in the system tray (menu bar on macOS), minimizes the window, or quits Bloomee, in Settings > Window & Tray.
- **System Tray Controls**: The tray icon shows the current song and offers Play/Pause, Next, Previous, Show/Hide, and Quit. On Windows, clicking it brings Bloomee back.
- **Microsoft Store Package**: Bloomee can now be packaged for the Microsoft Store. Store installs are updated by the Store and skip the in-app update check.
- **Last.fm Scrobble Queue**: Scrobbles are saved while offline and sent automatically later, with sync status, a pending count, Sync Now, and Clear Queue in Last.fm settings.
- **Windows Media Controls**: The Windows media overlay now shows the song's position and cover art and can seek.
- **News & Announcements**: The bell on Home now shows news, our other apps, sign-up links, and important notices published on the Bloomee website, plus any available update. New entries are marked, can be dismissed, and work offline. One small card can appear on Home; turn it off in Settings > Updates & news.

### Changed
- **Home Page**: Faster and smoother with the same look. Sections load only as you scroll to them, artwork is decoded at the size shown, and loading placeholders keep the page from jumping.
- **Discord Rich Presence**: Rebuilt on a dedicated background connection with live connection status, your Discord account, a presence preview, and options for artwork, progress, links, local files, and paused behavior.
- **Up Next on Desktop**: The queue panel takes a soft glow from the current artwork. Queue rows show actions only on hover, use one subtle hover highlight, and lift neutrally while dragging.
- **Queue Reordering**: Moving or removing songs no longer reloads every row and its artwork. On mobile, long-press a song to drag it or swipe it away to remove it.
- **Library Reordering**: Reorder mode now shows a short hint, a Done button, and neutral drag handles. Back or Escape exits it, and pinned playlists stay grouped.
- **Playlist Play Button**: Playing a playlist that is already queued resumes it instead of restarting it, and adding a whole playlist to the queue skips songs already queued.
- **Navigation Layout**: Phones always use the bottom navigation bar, tablets use the side rail, and desktop windows switch by width.
- **Search and Sheets**: Faster search, lyrics search, and option sheets with less rendering work.
- **Window Name**: The window and Start menu now show Bloomee🌸.
- **Update Checks**: Bloomee checks for updates once per launch instead of up to three times, and the update dialog appears once per new version instead of on every launch.
- **Plugin Requests**: Home sections, search, charts and suggestions load faster. All plugins and downloads now share one compressed network connection pool, and Bloomee runs on fewer background threads.
- **Track Matching**: Matching songs across plugins for charts, imports and replacements now runs in native code, about five times faster, with the same results.

### Fixed
- Fixed the full player's progress bar freezing at the start of a song after opening the player.
- Fixed the chart carousel slowing down or freezing Home at startup. It starts sliding a few seconds after Home appears and pauses while you touch it, while Home is covered or scrolled away, and while Bloomee is minimized or in the tray. On desktop, arrows appear when you hover over it.
- Fixed songs being skipped silently when their stream stopped early.
- Fixed playback errors from a preloaded song being blamed on the wrong track.
- Fixed queue changes made in quick succession sometimes not being saved.
- Opening Bloomee again while it is running, including from the tray, now brings the existing window back instead of starting a second copy.
- Tray and window menus on Windows now use the dark theme.
- Notifications are no longer deleted when you leave the notifications screen.
- The "Update alerts" switch now shows its real state; it appeared off while alerts were on.

### Developer Notes
- Added window_manager 0.5.2, tray_manager 0.5.3, and msix. Linux builds now need libayatana-appindicator3-dev.
- Release builds also produce an unsigned Microsoft Store MSIX as a separate artifact.
- Added tests for the desktop title bar, close options, scrobble queue, and playback session tracking.
- Rust: one shared async `reqwest` client (gzip, zstd) replaces six blocking clients; the bridge runs on a custom handler with 2 to 4 workers and at most 16 blocking threads; downloads are async. Removed the unused `host_funcs` module.
- Track matching moved to `rust/src/api/matching.rs`; `fuzzywuzzy` and the unused `string_similarity` were removed. `test/track_matching_test.dart` checks it against the previous Dart scores (`rust/tests/fixtures/match_scores.json`) when the native library is built.
- Plugin benchmark: `cargo test --release --lib bench -- --ignored --nocapture --test-threads 1` in rust/.
- Announcements are published from the git-ignored `ghpage/feed.json` straight to the `ghpage` branch by `deploy_page.py --feed`, which rejects an invalid feed. See docs/announcements.md. Preview with `flutter run --dart-define=BLOOMEE_FEED=ghpage/feed.json`, or render `test/feed_preview_test.dart` to PNG.

## [3.1.0+207] - 2026-10-21

### Added
- **New Languages**: Added Turkish, Portuguese, and French translations.
- **Portable JSON Backups**: Save and share playlists, likes, saved collections, playback and search histories, and portable preferences.
- **Import Preview and Options**: Preview backup contents before importing as new playlists, merging with existing data, or replacing selected sections. Older JSON backups can be imported as new playlists or merged.
- **Library Recovery**: Recover missing playlists and download records from retained v3 databases and recovery copies through Storage settings or the empty Offline tab.
- **Recovery Copies**: Browse private recovery snapshots, with automatic daily checks and protection copies before imports and database resets.
- **Android Download Folder Selection**: Choose a download folder through the system picker with persistent access permissions.

### Changed
- **Translations**: Completed existing translations, refined Spanish wording, and improved terminology and message context across languages.
- **Localization Cleanup**: Removed 90 unused translation entries.
- **Player Redesign**: Improved desktop space usage with larger artwork and a collapsible queue, and unified ambient artwork backgrounds across desktop, mobile, and lyrics views.
- **Lyrics Experience**: Refined fullscreen lyrics, scrolling, timing adjustments, and shared playback progress styling.
- **Backup File Handling**: Unified file import previews across Settings, Library, Android Open With and Share, and desktop file arguments.
- **Content Imports**: Allow more time to fetch collection details and tracks, and retry the failed step while reusing requests already in progress.
- **Playback Efficiency**: Reduced background network traffic by bounding audio buffering and removing bulk chart prefetching, and reduced player transition jank and unnecessary rendering.
- **About and Release Notes**: Refined the warm gradient styling, reduced animation rebuilds, and loaded release-note entries on demand for more responsive pages after updates and first launch.
- **Mobile Up Next**: Reduced rendering work when opening, closing, and scrolling the queue, including long queues, while preserving the panel's visual depth.
- **Discord Rich Presence**: Improved per-track artwork, album information, playback timing, and play/pause indicators.
- **Cancelable Database Resets**: Schedule database resets for the next startup and cancel them before restarting.

### Fixed
- Fixed About page overflow on small screens and respected reduced-motion preferences for its background animations.
- Prevented repeated version loading and changelog settings writes during page rebuilds.
- Preserved duplicate songs in Up Next and corrected their playback, removal, and reorder indices.
- Fixed the blank Portuguese language selection and mapped older regional preferences to the single Português option.
- Corrected text encoding, plural counts, and missing song and plugin names in translated messages.
- Fixed overflowing navigation labels on small screens and improved wrapping for longer translated controls.
- Ensured setup screens and keyboard shortcut messages follow the selected language, and clarified backup import explanations.
- Preserved download records and playlist membership when audio files are temporarily missing or inaccessible, with improved recovery of relocated files.
- Improved playback interruption recovery and refreshed rejected stream URLs when servers return HTTP 401, 403, or 410.
- Fixed local music scanning on Android 8.1 and improved playback, deletion, and recovery of files accessed through Android document URIs.
- Improved plugin setup verification and restored providers after failed plugin updates.
- Fixed lyrics timestamp parsing, scrolling edge cases, cache failure handling, and requests completing after the lyrics view closes.
- Prevented outdated content import results from affecting a new or canceled import.
- Fixed Android build compatibility and icon dependency issues.
- Show a clear startup error when initialization fails while preserving existing database files.
- Clear saved queue state when the queue becomes empty and protect queued tracks from metadata cleanup.
- Prevent older playlist loads from replacing the currently selected playlist and reuse pending page requests during Play All.
- Let active desktop screens handle Escape and Backspace before closing the player.
- Retry saving completed downloads to the library without downloading the files again.

### Upgrade Notes
- Removed automatic migration of pre-v3 databases. Library recovery supports retained v3 databases and recovery snapshots; it does not import pre-v3 databases.

### Developer Notes
- Added regression tests for translation coverage, placeholders, text encoding, language switching, and translated layouts.
- Upgraded Isar from a prerelease to stable 3.4.1 and updated compatible dependencies.
- Run release builds in parallel, move Android release builds to Linux, cache dependencies and native build outputs, and publish release artifacts together.
- Pin Windows release builds to Visual Studio 2022 for native plugin compatibility.
- Expanded automated test coverage and configured Linux tests to find the Isar native library in worker isolates.

## [3.0.4] - 2026-05-29

### Fixed
- Fixed plugin auto updated and few other bugs.

## [3.0.3] - 2026-05-16

### Fixed
- Fixed playlist tap misalignment by remapping track index
- Fixed linear stacking of repeated listned songs.
- Fixed shared url resolver early stage
- search suggestion enhancements
- stabilize playback startup and plugin.
- some localizations completion


## [3.0.1] - 2026-03-24

### Fixed
- Fixed equalizer range to around - 15db.
- Fixed linear stacking of repeated listned songs.
- Fixed Some migration related problems.
- Fixed only 40 songs persisted after a reordering applied to the playlist.


## [3.0.0] - 2026-03-18

### Added
- **Local Music Support Available Now**: Introduced the local music playing in the device.
- **New Plugin Runtime [bex]**: Introduced a Rust-backed plugin system built with waclay + wasmi, loading, unloading, execution, and updates.
- **Lyrics Viewer + Lyrics Offset**: You can now offset lyrics if lyrics are not syncing up.
- **Equalizer support now available**: Equalizer support is now available for all devices😊.
- **Languages support is expanding**: Strings are localized so soon you will have bloomee in your own languages.
- **Karaoke style Lyrics**: Bydefault we will now have karaoke style lyrics player.
- **Playlist ordering and pinning**: Playlists in library can now be pinned or reordered as user wants.
- **Crossfade support**: Crossfade is now supported for all device.
- **Smart Replace**: Sometimes some remote song may get dead to revive them using differnt song and replace in your playlist this feature will help you to replace the songs inside your playlist with working tracks.
- **Refresh Metadata**: Can now refresh the old metadata if the track metadata is fuzzy.
- **Plugin Types**:
    - `contentResolver`: search, details, media resolution, home/discover sections.
    - `chartProvider`: chart listings and chart detail feeds.
    - `lyricsProvider`: synced and plain lyrics providers.
    - `searchSuggestionProvider`: query suggestions/autocomplete.
    - `contentImporter`: plugin-driven import flows for external collections.
- **Plugin Repository Bootstrap**: Added hosted repository bootstrap, one-time setup flow, repository syncing, and install-on-bootstrap logic.
- **Plugin Auto-Update Pipeline**: Added background repository sync with semantic version comparison and automatic plugin updates.
- **Country-Aware Plugin Distribution**: Added `country_allowlist` support in repository manifests and packed plugin install validation.
- **Country Detection Service**: Added normalized country detection with caching and fallback strategy for first-run reliability.
- **Plugin Response Caching**: Added in-memory + persisted cache flow for plugin data (discover/charts/details).
- **Plugin Priority Controls**: Added resolver/lyrics priority settings and plugin default auto-selection.
- **Richer Plugin Commands**: Expanded plugin command surface (track/album/artist/playlist details, suggestions, lyrics, segments, import operations, collection metadata).
- **Plugin Importer Improvements**: Refactored importer flow to integrate plugin-backed source parsing and internal collection mapping.
- **Cross-Plugin Resolution**: Added fallback and replacement logic for unavailable tracks and dead source links.
- **Smart Playback Recovery**: Added stronger recovery and fallback paths for interrupted/failed streaming operations.
- **Local + Remote Unified Playback**: Added improved local content pathing and plugin-backed remote resolution coexistence.
- **Keyboard Shortcut Enhancements**: Added desktop-focused shortcut improvements and shortcut feedback indicator improvements.
- **UI/UX Refreshes**:
    - Redesigned mini-player and player settings surfaces.
    - Enhanced chart, search, and playlist browsing experiences.
    - Improved context actions and visual transitions.
- **Localization Expansion**: Added/updated large batches of localized strings for plugin and setup workflows.

### Changed
- **Architecture Migration (v3 line)**: Shifted from tightly coupled source integrations to a plugin-first modular architecture.
- **Data/Storage Refactors**: Large refactor across repository/DAO/state boundaries to support plugin-native IDs and content abstractions.
- **Downloader Evolution**: Moved major parts of downloading workflow toward Rust-backed internals and improved tracking pipeline.
- **Player Engine Stability**: Refactored queue, transitions, crossfade flow, and error handling to reduce edge-case dead states.
- **Settings Defaults & Normalization**:
    - Crossfade default aligned to `2s` across UI + runtime restore paths.
    - Streaming quality default aligned to `High` across settings + resolver usage.
    - Country default standardized to `US` with one-time normalization and persistence.
- **Bootstrap Reliability**: Removed fragile reachability gate that could produce false "offline" setup failures.
- **Manifest Compatibility**: Improved manifest-version parsing and compatibility handling in update checks.
- **Theme/Style Modernization**: Completed broad `withOpacity` migration to `withValues` and related visual consistency cleanups.

### Fixed
- Fixed plugin setup stalls around early bootstrap progress caused by strict network/country resolution paths.
- Fixed auto-update gating that skipped valid plugin updates under older manifest value formats.
- Fixed defaults mismatch where settings UI values could differ from runtime player behavior until manual toggle.
- Fixed crossfade runtime restore fallback inconsistency that could disable crossfade on first launch.
- Fixed stream quality fallback inconsistency causing startup playback to prefer lower quality than settings state.
- Fixed multiple queue/player edge cases: skip/advance races, dead loading states, and stale resolver transitions.
- Fixed repository/bootstrap failure handling and improved retry resilience for plugin setup/update flows.
- Fixed numerous UI state sync issues in search, playlist, and details surfaces.

### Developer Notes
- Legacy source-specific identifiers are retained only where required for migration compatibility and old data mapping.
- The recommended integration path is now fully plugin-based through repository manifests and `.bex` package installation.

## [2.13.3] - 2025-12-01

### Added
- **Shortcut Pressed Indicator for Desktop**: Added visual indicator for pressed keyboard shortcuts on desktop platforms.
- **New Flavor Dev[Android]**: Introduced a new development flavor for Android builds.

### Fixed
- **What's New Font Family**: Fixed font family issues in the "What's New" section.
- **Keyboard Shortcut**: Resolved issues with keyboard shortcuts functionality.
- **Add to Playlist**: Fixed bugs in the add to playlist feature.
- **Player Disposer Problem**: Addressed player disposer issues on Realme, Oppo, and similar devices.

## [2.13.2] - 2025-11-30

### Added
- **Library Item Search Box**: Added search functionality for library items to improve navigation and discovery.
- **New Search in Playlist Database Function**: Implemented enhanced search capabilities within playlist databases.
- **DNS Checker**: Added DNS connectivity checking feature for better network diagnostics.
- **Touch Device Support**: Improved support for touch-based interactions across the application.
- **Redesigned Up Next Panel**: Completely redesigned the "Up Next" panel with modern UI elements.
- **Full Screen Lyrics Viewer**: Introduced a new full-screen lyrics viewing mode with enhanced display options.
- **Auto Scroll in Queue**: Automatic scroll to every song changed in the queue.

### Changed
- **New Progress Bar for Player**: Implemented a new progress bar design for the media player.
- **Up Next Panel and Song Tile Improvements**: Enhanced the "Up Next" panel and song tiles for better usability and appearance.
- **Ambient Background Enhancement**: Improved ambient background effects throughout the application.
- **Song Info UI Updates**: Updated the song information display interface for better readability.
- **Add to Playlist UI**: Redesigned the "Add to Playlist" feature with circular stacked avatars and improved layout.
- **Player Enhancements**: Various improvements to the media player functionality and user experience.
- **Custom Animated List**: Implemented custom animated lists for smoother UI transitions.
- **Subtitle Override in Song Model**: Added ability to override subtitles in song metadata.
- **Fullscreen Up Next Panel**: Made the fullscreen "Up Next" panel translucent for better visual integration.
- **Lyric Widget Enhancements**: Improved colors and icons in the lyrics widget.
- **Player UI Optimizations**: Optimized player interface for better performance and usability.
- **Gradient Adjustments**: Fine-tuned gradient effects in the player interface.
- **Media Kit Integration**: Switched to MediaKit for Android platform for improved media handling.

### Fixed
- **Font Fixes**: Resolved font rendering issues across the application.
- **Mini Player Fixes**: Fixed bleed and progress bar issues in the mini player.
- **Warning Fixes**: Addressed various deprecation warnings, including `.withOpacity` usage.
- **Full Screen Lyric View**: Corrected display issues in full-screen lyrics mode.
- **Auto Wake Controls**: Fixed auto-scroll behavior in wake controls.
- **Up Next Panel**: Resolved various issues with the "Up Next" panel functionality.
- **Desktop Handle Fix**: Fixed panel handle behavior on desktop platforms.
- **Player Reconfiguration**: Corrected player reconfiguration issues on Android.
- **JSON File Opening**: Partially addressed issues with JSON file handling (ongoing).

## [2.12.5] - 2025-10-25
- **Flutter Version Upgrade**: Updated Flutter version to 3.35.4 with CI/CD pipeline improvements.
- **Package Upgrades**: Updated various dependencies and packages for better performance and security.
- **Connectivity Improvements**: Enhanced connectivity handling after package upgrades.
- **provider source Shared Music**: Added support for playing provider source shared music links.
- **Audio Source Optimization**: Removed concatenating audio source usage for improved performance.
- **Network Failure Handling**: Added maximum limit of 10 retries before shifting to next song on network failures.
- **Track Recovery**: Improved track recovery when lost during network interruptions.
- **About Page Refactor**: Refactored the about section for better maintainability.
- **Color Analyzer**: Added new color analyzer functionality from URLs.
- **Chart Widget Fixes**: Fixed image display issues in chart widgets.
- **Billboard Image Fixes**: Resolved image loading issues in Billboard charts.

### Fixed
- **Isar Version Compatibility**: Fixed Isar database version compatibility issues.
- **Code Reverts**: Reverted problematic code changes to maintain stability.

## [2.12.4] - 2025-09-28

### Added
- **Bulk Download Feature**: Added the ability to select and download multiple songs from playlists at once.
- **Enhanced Queue Management**: Added `showPlayNext` and `showAddtoQueue` boolean controls for better UI customization.
- **Song Options in Up Next Panel**: Added song options menu in the "Up Next" panel for better track management.
- **Recently Played Tracking**: Implemented recently played tracking with configurable thresholds (40% playback or 15 seconds).
- **Trendshift Badge**: Added Trendshift badge to the project.

### Changed
- **Audio Service Updates**: Updated audio service configuration and handling.
- **Bulk Download UI Enhancements**: Improved the bulk download progress dialog and user experience.
- **Queue Title Broadcasting**: Fixed queue title override to properly broadcast updated queue titles.
- **Button Renaming**: Changed "Play Now" button to "Play with Mix" for clarity.
- **Player Error Handling**: Enhanced error handling for network-related playback issues.
- **Snackbar Improvements**: Enhanced snackbar notifications throughout the app.
- **Volume Control**: Fixed volume sliding on cover art for manual control.
- **provider source Download Fix**: Temporary fix for provider source downloading (requires future maintenance for legacy extractor package).
- **Restore Warning**: Clarified warning messages for restore operations.
- **Code Cleanup**: General code cleanup and optimizations.
- **Documentation Updates**: Updated README, GitHub Pages, and fastlane changelog.
- **Workflow Improvements**: Enhanced GitHub Actions workflows for better CI/CD.
- **Funding Information**: Updated funding URLs and configuration.

### Fixed
- **Bulk Download Snackbars**: Fixed snackbar notifications to show only one message for bulk downloads instead of individual messages per song.

## [2.12.3] - 2025-08-17

### Added
- **Windows Media Controls**: Implemented native media controls for Windows for a better desktop experience with `audio_service_win`.
- **Search in Downloads**: Added search functionality to the offline/downloads screen.
- **Changelog**: Added `CHANGELOG.md` for release notes and version history.
- **Changelog viewer**: In-app viewer that shows "what's new" after updates so users see release notes on first run after an update.
- **Global event notifier**: New global event cubit used for app-wide notifications and to drive the updated updater popup logic.
 - **Android: Backup sharing**: Added Android-specific sharing for backup JSON files so users can easily export/share backups from the app.

### Changed
- **Downloader Overhaul**: The download manager has been completely rewritten from the ground up, removing the `flutter_downloader` dependency. This new implementation enables downloads on desktop platforms and shows live progress on the downloads screen.
- **Backup & Restore Rework**: The backup and restore functionality has been completely rewritten to use a more reliable JSON format.
- **UI/UX Enhancements**:
    - Updated the app logo and various icons.
    - Improved themes and color schemes.
    - Redesigned and updated the "About" page to include the build number and small layout/text refinements.
    - Enhanced the Android notification thumbnail to a medium quality for better visuals.
- **Library Management**: Implemented a playlist watcher to keep the library in sync.
- **Player Modularization**: Refactored the core audio player code for better state management and maintainability.
- **Dependencies**: Upgraded Flutter, `flutter_bloc`, and the Android Gradle Plugin to their latest versions.
- **App updater**: Updated popup logic to use the new global event cubit and applied several updater fixes.
- **CI / Workflow**: Automatic version reading from `package.json` is enabled; Linux build number offset adjusted (+121) to align with Windows/Android.
- **Deploy script**: The deploy script now copies the changelog into the GitHub Pages build directory before force-pushes.
- **Docs & README**: Small README and documentation updates.
 - **Global footer animation**: Page animation in the global footer changed to a soft zoom-in transition for smoother navigation.
 - **provider source service improvements**: Enhanced the provider source service/provider for better reliability and performance (provider enhancements and multiple bug fixes).

### Fixed
- Resolved a bug with the 'like' button on album views.
- Fixed an issue preventing clicks on media items in the "Recently Played" section.
- Addressed loading problems on provider music source artist pages.
- Corrected the app updater logic and fixed a SourceForge header issue affecting Android updater requests.
- Fixed various UI bugs, including carousel alignment and button states.
 - Fixed play/pause not responding on first-time button press.
 - Fixed several UI issues: contrast adjustments, gradient box rendering, button state fixes, and small About-page fixes including back-pop navigation behavior.
 - Corrected Liberapay naming.

### Removed
- Removed the `flutter_downloader` package.
- Removed the `legacy stream adapter` script.

## [2.11.6] - 2025-05-05

### Changed
- Refactored import/export functionality.
- General code cleanups and optimizations.

### Fixed
- Resolved issues with provider source streaming.
- Addressed bugs related to provider source playlists.

## [2.11.5] - 2025-03-17

### Changed
- Updated provider source client and carousel functionality.
- Upgraded libraries and packages.

## [2.11.4] - 2025-03-16

### Changed
- Enhanced the "check related item" feature.
- User interface improvements for playlist and artist views.

### Fixed
- Addressed a bug in the provider music source API.
- Fixed an issue with the provider source audio stream.

## [2.11.3] - 2025-03-08

### Added
- **Discord Rich Presence**: Show your current listening activity on Discord.

### Changed
- Updated Billboard charts integration.

### Removed
- Discontinued support for TikTok Top 50 chart from Billboard.

### Fixed
- Resolved issues with Discord Rich Presence integration.

## [2.11.2] - 2025-02-27

### Changed
- Redefined search suggestions for better accuracy.
- Upgraded the BLoC library.

### Fixed
- Corrected a bug in the `putSearchHistory` function.
- Fixed a bug related to spaces in search queries.

## [2.11.1] - 2025-02-25

### Added
- Implemented a setting for enabling/disabling autoplay.

### Fixed
- Resolved a bug preventing adding tracks to the queue.
- Fixed an issue with shuffle functionality in playlists.
- Corrected an app updater issue for ABI `versionCode`.

## [2.11.0] - 2025-02-24

### Added
- Implemented `provider audio source` for improved provider source audio handling.
- Added new queue management functions.

### Changed
- Refactored the "Up Next" panel and player for better performance.
- Shifted to `media_kit` for Windows audio playback.

### Fixed
- Addressed bugs in the mini-player and "Up Next" animations.
- Re-enabled cleartext traffic for provider source streams to resolve playback issues.

## [2.10.16] - 2025-02-17

### Changed
- Updated the `legacy extractor package` package.

## [2.10.15] - 2025-02-05

### Fixed
- Corrected formatting issues on the provider music source home screen.

## [2.10.14] - 2025-01-24

### Fixed
- Addressed a bug causing provider source stream failures.

## [2.10.13] - 2025-01-16

### Changed
- Improved error handling to stop playback on player exceptions.
- Added a development "flavor" for better testing.

### Fixed
- Resolved a mini-player issue where it would show infinite loading on playback failure.

## [2.10.11] - 2024-12-26

### Changed
- Switched to `legacy stream adapter` for handling provider source streams.
- Improved caching mechanisms.

## [2.10.10] - 2024-12-23

### Changed
- Updated the provider source API implementation.
- Refactored provider source background link refreshing to run in a separate isolate for better performance.

## [2.10.9] - 2024-11-09

### Added
- Implemented an option to manually save lyrics.
- Added a settings option to auto-save lyrics.

### Changed
- Enhanced the lyrics search dialog.

## [2.10.8] - 2024-10-16

### Added
- Implemented mouse scrolling support for the volume bar on desktop.

### Changed
- Decreased the volume increment/decrement speed for finer control.

## [2.10.7] - 2024-10-11

### Fixed
- Addressed various bugs in the legacy source adapter API integration.

## [2.10.6] - 2024-10-09

### Added
- Implemented swipe gestures (next/previous) on the mini-player.

### Changed
- Upgraded the `legacy extractor package` package.

## [2.10.5] - 2024-10-05

### Added
- Introduced a "Last.fm Picks" widget on the home screen.
- Implemented Last.fm authentication.

### Changed
- Enhanced the app updater functionality.

## [2.10.1] - 2024-10-04

### Added
- **Last.fm Scrobbling**: Automatically scrobble your played tracks to Last.fm, with offline caching for network failures.

### Changed
- Enabled seek controls in Android notifications.

## [2.9.13] - 2024-09-25

### Fixed
- Addressed a bug with provider source links.
- Updated `legacy extractor package` to fix a critical bug.

## [2.9.12] - 2024-09-22

### Changed
- Ensured the same `versionCode` is used for all ABIs in APK builds.
- Added tooltips for better user experience.

### Fixed
- Disabled the download button on platforms other than Android.

## [2.9.11] - 2024-09-11

### Changed
- Moved the "get related songs" API call to a compute function to prevent UI blocking.

### Fixed
- Addressed a bug preventing songs from being added to playlists.

## [2.9.10] - 2024-09-11

### Changed
- Migrated the Isar database to a community fork (`isar_community`).

## [2.9.9] - 2024-09-03

### Fixed
- Addressed a database restoration issue for versions prior to 2.9.8.

## [2.9.8] - 2024-09-02

### Added
- Implemented a SourceForge version checker for app updates.
- **Save Online Media**: Added the ability to save online playlists, artists, and albums to your library.

### Changed
- Migrated the database path from `appDocumentPath` to `appSupportPath`.

## [2.9.6] - 2024-08-29

### Added
- Support for searching and viewing provider music source artists, albums, and playlists.
- Added a "more options" menu to song cards.

### Fixed
- Resolved bugs in the chart and artist views.

## [2.9.5] - 2024-08-16

### Changed
- Updated workflows to build split APKs per ABI for smaller app sizes.
- Improved image formatting and loading across the app.

### Fixed
- Addressed a bug in playlist editing.

## [2.9.3] - 2024-08-11

### Changed
- Migrated Flutter version from 3.19.x to 3.24.0.
- Improved the library screen UI and mini-player blur effect.
- Updated the playlist screen to use `SliverReorderableList` for a smoother experience.

## [2.9.2] - 2024-08-08

### Added
- Introduced a "view info" feature for playlists.
- Added a playing indicator to playlist tiles.

### Changed
- UI enhancements for the "like" button and player screen.

## [2.9.1] - 2024-08-06

### Added
- Implemented a settings option to select and manage external charts.
- **provider music source Importer**: Added the ability to import single tracks, albums, and playlists from provider music source.

## [2.8.3] - 2024-08-02

### Added
- **Lyrics**: Implemented a lyrics feature to view song lyrics within the app.
- **Linux Support**: Added experimental support for Linux using `media_kit` bindings.

## [2.8.2] - 2024-07-21

### Changed
- The update source has been shifted from GitHub to SourceForge.
- UI improvements for cover art and chart widgets.

### Fixed
- Resolved an issue with offline song downloads on Android 13 and 14.

## [2.8.0] - 2024-07-06

### Added
- **Windows Support**: Enabled official support for Windows desktop.

### Changed
- Made the player and navigation bar responsive for different screen sizes.

## [2.7.13] - 2024-05-14

### Fixed
- Addressed an issue where the mixed API search returned no results.

## [2.7.10] - 2024-04-26

### Added
- Implemented country-based music recommendations on the home page.
- Added a refresh indicator to the home page.

### Changed
- Implemented a volume slider.

## [2.7.7] - 2024-04-24

### Added
- Implemented a song information screen.

## [2.7.6] - 2024-04-21

### Added
- Implemented an "Up Next" sliding panel in the player screen.

## [2.7.5] - 2024-04-16

### Added
- Implemented shuffle and repeat modes.

## [2.7.2] - 2024-04-14

### Changed
- Re-implemented the mini-player using BLoC to fix bugs.

### Fixed
- Implemented a check for app updates and provided notifications.

## [2.7.0] - 2024-04-12

### Added
- **provider source Home**: Integrated the provider music source homepage into the "Explore" tab.
