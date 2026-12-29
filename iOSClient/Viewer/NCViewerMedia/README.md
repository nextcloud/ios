<!--
  SPDX-FileCopyrightText: Nextcloud GmbH
  SPDX-FileCopyrightText: 2026 Marino Faggiana
  SPDX-License-Identifier: GPL-3.0-or-later
-->

# Media viewer

The viewer displays images, Live Photos, audio and video with AVPlayer or VLC.
It shares paging and loading state between the normal layout and the adaptive
(DUO) layout. The sections below describe the data boundary, original-file
buffer, component ownership and manual regression checks.

## Adaptive layout

The viewer has independent normal and adaptive controls. In adaptive mode, the
media occupies the area above an active horizontal fold, while standalone buttons and
controls occupy the area below it. Unfolding restores the normal layout.

The adaptive layout is always available: paged images, audio, video covers and
both fullscreen video engines (AVPlayer and VLC) use it whenever a suitable
horizontal fold is active. There is no feature switch and no user-facing setting.
Without a fold, every device shows the normal layout.

### Normal-layout regression checks

On iPhone and iPad, check light/dark appearance and portrait/landscape:

- Images: local and remote previews, zoom, swipe, thumbnails, navigation visibility
  after tapping, and the Live Photo badge/playback.
- Information: EXIF date versus file-date fallback, GPS location, missing EXIF and
  offline use; delete an image while its information is open and then change pages.
- Audio: Play/Pause, −10/+10 at the beginning/end, slider, repeat, automatic advance
  and switching to another media type while playing.
- Audio Now Playing: lock the device while playing and check the Lock Screen and
  Control Center player (title/artist/artwork, Play/Pause, −10/+10, scrubbing);
  the controls disappear after closing the viewer or swiping to a non-audio page.
  Stream to an AirPlay receiver from the AirPlay button and from Control Center.
  Interrupt playback (phone call, Siri, disconnected headphones): the app and the
  Lock Screen both show it paused, and one press on Play resumes it.
- Video: both AVPlayer and VLC, local/remote cover and loading/cancel states,
  Play/Pause, seeking, repeat, automatic advance, VLC tracks and subtitle import.
  Check PiP/AirPlay on a device where they are supported.
- Lifecycle: close/reopen the viewer, background/foreground during playback and
  confirm normal auto-hide and teardown still work.

Static inspection and SwiftLint do not replace this device pass. Build and run
unit tests manually in Xcode; the adaptive layout tests explicitly enable their
containers where needed.

`NCMediaAdaptiveLayoutView.isLayoutEnabled` is the container's operating state.
Video containers keep it enabled. The
paging bridge enables it only for supported media types, returning to the
normal layout when an unsupported page is selected in the pager.

Shared background and control-color rules live in
`Helpers/NCMediaViewerAppearance.swift`: background resolution, control surfaces,
foreground/relief colors and contrast appearance. Image/audio controls consume
these rules; the common lower panel applies the resolved appearance once.
Presented folded video uses black across both regions with light controls;
normal playback retains its existing appearance policy.

## Previewing the adaptive graphics

Open `Views/Controls/NCMediaAdaptiveControlsView.swift` in Xcode's canvas.
Its previews show the complete lower region, including actions, Previous/Next and
the rounded thumbnail island:

- Image, Audio and Video Cover in light and dark appearance.
- Video Cover while loading.
- Video AVPlayer/VLC Controls, including their header options and persistent footer.

These previews are independent of an active fold and use the current layout and
color settings. `Helpers/NCMediaViewerPreviewLoader.swift` supplies DEBUG-only
local sample metadata and the bundled `testimage` for thumbnails. No server,
download, audio playback or video engine is started. Interaction is disabled so
canvas exploration does not change saved playback preferences. These are graphics
previews, not verification of playback or navigation. Xcode still compiles preview
code; running/installing the complete app is unnecessary.

## Viewer data boundary

The model accepts an account identifier rather than the app session. The host
also supplies its playback progress tint; app session lookup and branding stay
outside the core.

Pages, thumbnails, details and playback use `NCMediaViewerItem`, a `Sendable`
value snapshot. `NCMediaViewerLoading` accepts and returns these values and also
handles VLC track preferences. The protocol lives beside the common implementation
in `Core/NCMediaViewerLoader.swift`; it also allows preview and test loaders to
replace the complete pipeline. To reuse the common loader with another database,
implement `NCMediaViewerServices` instead.

The current app still opens the viewer with `tableMetadata`. The overload in
`AppIntegration/NCMediaViewerModel+App.swift` converts it through `NCMediaViewerLoader`.
`Core/NCMediaViewerLoader.swift` is the common loader: it validates local files,
downloads previews through NextcloudKit, coordinates original downloads and owns
cancellation. Its `NCMediaViewerServices` dependency supplies the host app calls.
`AppIntegration/NCMediaViewerAppAdapter.swift` implements those calls using the
current database, networking, storage paths and EXIF helpers. A GRDB host supplies
its own services implementation without replacing the loader.
The `AppIntegration/` directory groups these app services and conversion extensions.
The app adapter retains detached full records for the lifetime of the viewer so app
menus and EXIF helpers keep all their fields, including permissions and metadata
that is not persisted yet. Do not rebuild database records from the reduced item.

Image details request placeholder hydration and EXIF through the loader. The
app adapter keeps the existing metadata fallback, local file reading
and location lookup. `Core/NCExifData.swift` is the public, `Sendable` data container
shared with the host app; reading EXIF remains an app service. EXIF reads alone do
not download the original image.

This is the data boundary, not the library extraction: the hosting controller,
player menus, subtitle picker and other Nextcloud app services still need app
integration when extracting the viewer. Shared preferences, transfer coordination,
certificate handling, rendering helpers and resources also need explicit placement
before the folder can build as a separate library. Verify rename, sharing, EXIF, Live Photos
and VLC track selection alongside the playback checks above.

## Original image, Live Photo and audio buffer

The prefetch radius is five pages on either side of the current page.
Image originals and their Live Photo companion videos load inside this window.
Audio files download only for the selected page; neighbors and thumbnails use
the server preview (embedded cover art) and never download the audio. Downloaded
audio follows the same buffer as image originals. Standalone videos retain their
existing loading rules. During thumbnail
dragging and deceleration, the original buffer
stays fixed while previews follow the selection. Once scrolling ends, the buffer
moves once to the final selection. Already-started downloads can finish; they are
not repeatedly cancelled and restarted for intermediate thumbnails. Leaving the
window releases image and audio originals and decoded image state, preserving
previews. Closing the viewer releases the remaining buffered originals.
On metered networks (cellular, personal hotspot or Low Data Mode) neighboring
pages keep their previews: only the selected page downloads its original and
Live Photo companion. The app supplies this rule through
`NCMediaViewerLoadingPolicy.app`, which reads `NCMediaViewerNetworkMonitor`
(`AppIntegration/`); the core policy defaults to downloading neighbors. The check
runs on every prefetch, so moving to an unmetered network resumes neighbor
originals at the next page change.
Files explicitly available offline, including descendants of offline folders,
are protected. Only files the viewer downloaded during the current session are
eligible for eviction: originals that were already local when they were loaded stay
on the device, while their decoded state is still dropped. For Live Photos the image
and the companion video are tracked separately.

Live Photo images and companion videos follow the same original-file buffer.
The HD image appears as soon as it is ready; playback waits for the companion.
Leaving a page stops playback without cancelling buffered downloads. Eviction
removes whichever of the two originals the viewer downloaded, checking offline
protection independently for each file.

In-flight image and companion loads are cancelled and awaited before removal.
Re-entry waits
for that removal before starting another load; opening Info shares the active
page load. Verify fast forward/backward paging, closure during a download, and
both individual-file and ancestor-folder offline protection on a device.

## State and ownership

Keep these responsibilities separate when editing the viewer:

| Data/state | Owner | Purpose |
| --- | --- | --- |
| Host database, original downloads and storage paths | `NCMediaViewerAppAdapter` | Implements `NCMediaViewerServices`; retains full app records and forwards calls to existing app services. |
| Shared file loading and cancellation | `NCMediaViewerLoader` | Validates local files, retrieves previews through NextcloudKit and coordinates image/Live Photo downloads. |
| File list, selected page and thumbnails | `NCMediaViewerModel` | One model shared by the pager and adaptive player footer. Video receives it as `mediaViewerModel`; no model is created for folding. |
| Metadata of a specific page | `NCMediaViewerPageModel` / content view `metadata` | Identifies that page's file, including neighboring pages; do not replace it with `selectedMetadata`. |
| Audio playback | `NCAudioViewerPlaybackRegistry` / `NCAudioViewerModel` | Existing audio player and position, observed by both normal and adaptive controls. |
| Lock Screen / Control Center audio controls | `NCAudioNowPlayingController` | Owned by the audio model that started playing; other models cannot update or clear it. Released by `stop()`, but kept (paused) when `load()` replaces the page's file. |
| Video playback | Prepared AVPlayer/VLC playback and their controllers | Existing player engine; the adaptive footer adds paging data and selection callbacks only. |
| Currently folded | `NCMediaAdaptiveLayoutView` | Geometry determines the active mode; SwiftUI content receives it through `mediaViewerIsFoldedLayout`. |
| Lower control heights and spacing | `NCMediaAdaptiveControlsLayout` | One set of unchanged geometry rules for image/audio/video. |
| Colors and appearance | `NCMediaViewerAppearance.swift` | Background and control palettes, independent of playback and geometry. |

The legacy `NCVideoAdaptiveLayoutView` and its excluded tests have been removed.
Images, audio and both video engines use the shared container. Normal control
compositions remain separate. Cleanup must preserve player lifecycle, selection
ordering and dismissal callbacks; graphical changes belong in the lower views.

## Changing colors and appearance

Start in [Helpers/NCMediaViewerAppearance.swift](Helpers/NCMediaViewerAppearance.swift).
The file separates three choices: content background, adaptive lower-panel
background and adaptive control colors. The lower panel follows content by
default, but has its own customization entry.

| What to change | Entry point | Used by |
| --- | --- | --- |
| Default content background | `ncViewerBackgroundStyle(for:)` | Normal and folded pages, paging collection backgrounds; the adaptive panel inherits it by default. |
| Background when controls are hidden | `ncViewerBackgroundStyle(for:isChromeHidden:)` | The same consumers; folding does not itself change `isChromeHidden`. |
| Adaptive lower-panel background | `ncViewerAdaptivePanelBackgroundStyle(contentStyle:)` | Common paged-media lower panel only, which has the color of its controls; upper content and normal mode remain independent. |
| Presented adaptive video background | `ncViewerVideoPlaybackBackgroundStyle(for:isChromeHidden:isFoldedLayout:)` | AVPlayer/VLC root and rendering surface: folded playback stays black; its lower controls region has the dark color of its controls. |
| Mapping a background style to a color | `UIColor.ncViewerBackground(_:)` | UIKit backgrounds and the SwiftUI `Color` wrapper. |
| Panel and control island/button fill | `UIColor.ncViewerAdaptiveControlBackground` | The lower panel, adaptive image/audio islands, video-cover status controls, presented video controls and shared Close/More buttons. |
| Control text and icon color | `UIColor.ncViewerAdaptiveControlForeground` | Adaptive image/audio and video-cover controls, the common lower panel and shared action buttons. |
| Control relief colors and size | `UIColor.ncViewerAdaptiveControlHighlight` / `ncViewerAdaptiveControlShadow`, `ncViewerAdaptiveControlReliefRadius` / `ncViewerAdaptiveControlReliefOffset` for the shadow (the offset gives the height), `ncViewerAdaptiveControlHighlightRadius` / `ncViewerAdaptiveControlHighlightOffset` for the highlight, kept tighter so it does not spread | All adaptive control islands and buttons, including thumbnails and video playback controls. |
| Line on the fold | `ncViewerShowsFoldSeparator` | `NCMediaAdaptiveLayoutView`; off, because the panel color and its rounded corners already mark the edge. |
| Corner radii | `UIColor.ncViewerAdaptivePanelCornerRadius` / `ncViewerAdaptiveButtonCornerRadius` / `ncViewerAdaptiveIslandCornerRadius` | Top corners of the lower panel, square buttons and file name, islands. SwiftUI uses the `.ncAdaptivePanel`, `.ncAdaptiveButton` and `.ncAdaptiveIsland` shapes. |
| Press feedback | `UIColor.ncViewerAdaptiveControlPressedRelief` / `ncViewerAdaptiveControlPressedShift` / `ncViewerAdaptiveControlPressDuration` | Every adaptive button: `.buttonStyle(.ncAdaptiveControl)` in SwiftUI, `ncApplyAdaptiveControlPressFeedback()` in UIKit. |
| Enabled option (Repeat, Auto-advance) | `UIColor.ncViewerAdaptiveControlSelectedRelief` / `ncViewerAdaptiveControlInsetDepth`; the icon takes `playbackProgressTint` | `ncAdaptiveControlSurface(shape:isSelected:)` in SwiftUI, `isSelected` on the UIKit button. |
| Progress slider | `UIColor.ncViewerAdaptiveSliderThumb` / `ncViewerAdaptiveSliderThumbSize` / `ncViewerAdaptiveSliderTrackHeight` | `NCAdaptiveControlSlider` in the adaptive audio and video controls. |
| Thumbnail lane | `UIColor.ncViewerAdaptiveThumbnailRelief` / `ncViewerAdaptiveThumbnailRim` / `ncViewerAdaptiveThumbnailInsetDepth` | `NCMediaViewerThumbnailStrip(usesAdaptiveRelief: true)` in the common lower panel and the presented video footer; the normal strip is unchanged. |
| Previous/Next and thumbnails with a single file | `NCMediaAdaptiveControlsLayout.showsPaging(numberOfPages:)` | The common lower panel, the image/audio controls and the presented video footer. |
| Disabled control opacity | `UIColor.ncViewerAdaptiveControlDisabledOpacity` | `ncAdaptiveControlOpacity(isEnabled:)` on every adaptive control. |
| Gap between controls | `NCMediaAdaptiveControlsLayout.spacing` | All adaptive rows and the outer margin. |
| Control contrast in light/dark appearance | `ncViewerAdaptiveControlsColorScheme(for:inherited:)` | The common lower panel: black uses dark appearance, white uses light, system/custom inherit. |
| Audio/video played-track tint, both layouts | `NCMediaViewerModel.playbackProgressTint` | Supplied by the app for the selected file account; defaults to the host accent color. The app integration retains the current account branding. |
| Loading indicator tint | `Color.ncViewerProgressTint(_:)` | Media loading indicators. |

For example, changing an island fill requires editing only
`UIColor.ncViewerAdaptiveControlBackground`. Its SwiftUI counterpart forwards to that
same entry, so image/audio islands and UIKit action buttons stay consistent.
SwiftUI controls use `ncAdaptiveControlSurface(shape:)` for the shared fill and
relief; UIKit action buttons read the same palette and call
`ncApplyAdaptiveControlRelief()` from `layoutSubviews`. Circular and
capsule video controls use this surface too, rather than a separate glass style.
The controls look raised: they have the color of the panel, a highlight towards the
top leading corner and a shadow towards the bottom trailing one. This needs a panel
that is neither white nor black, so the panel is pearl grey in light appearance and
graphite in dark appearance. Adjust the two colors and the radius/offset in the
`ncViewerAdaptiveControl…` entries to tune the relief for every adaptive control.
A pressed button loses its relief, as a key pushed towards the panel (`ncViewerAdaptiveControlPressedRelief` is the share it keeps): the SwiftUI
button style passes the pressed state to the surface of its label through the
environment, and UIKit buttons redraw their relief from a `configurationUpdateHandler`.
The label of a pressed button also moves towards its shadow by `ncViewerAdaptiveControlPressedShift`.
An enabled option stays pressed in: it has no relief, inner shadows mirrored from it, and its icon keeps its
symbol and takes the played-track tint, so its state does not depend on the relief alone. SwiftUI buttons add
the `isSelected` accessibility trait themselves; a UIKit button has it through `isSelected`.
The progress row uses `NCAdaptiveControlSlider`, because the system slider cannot draw a sunken track or a
raised thumb; it takes the arguments of `Slider` and VoiceOver gets a real `Slider`.
In the thumbnail lane the current thumbnail is raised and the others sit in a well with a carved rim, like the
slider thumb on its track; the rim is taken inside the cell, so the inner shadows never cover a picture.
While the strip is dragged, in both layouts, the items keep one width so the offset stays stable, and the centered
thumbnail is drawn larger over its neighbours; in the flat strip of the normal layout it is drawn a little smaller
than on release, so it keeps a gap to them.
A container that clips its controls uses `ncAdaptiveControlReliefClipped(_:)` instead of
`clipped()`, which leaves room for the relief. Do not write radii, opacities or relief
paddings in a control: every such value lives in `NCMediaViewerAppearance.swift`
(the surface modifier, button style and slider that read them are in `Helpers/NCAdaptiveControl….swift`). Keep dynamic colors unresolved until rendering, so appearance
changes continue to work. A custom background must contrast with its inherited controls.

To make only the lower paged-media panel orange, change its dedicated resolver:

```swift
func ncViewerAdaptivePanelBackgroundStyle(contentStyle: NCViewerBackgroundStyle) -> NCViewerBackgroundStyle {
    .custom(.systemOrange)
}
```

This does not change the upper content or normal mode, and the relief of the controls
is tuned for the default panel color. Returning `contentStyle` follows the standard
viewer background. `.black` and `.white` also select the
matching control appearance; custom colors inherit appearance unless you change
`ncViewerAdaptiveControlsColorScheme(for:inherited:)`.

The common lower panel first resolves content from the selected media and
`model.isChromeHidden`, then passes that style through the dedicated panel resolver
for its fill. The control appearance follows the content style, not the panel fill:
when the media is on black (hidden chrome, a video loading after auto-advance) the
panel is dark too. Its host view is clear, so the viewer background shows behind
its rounded corners. Auto-advance hides the chrome on its own
(`hideChromeForAutoAdvance()`); the next manual page change, by swipe or thumbnail,
gives it back, while chrome hidden by a tap stays hidden.
Image/audio controls consume the shared palette rather than forcing dark mode.
Inline information uses a clear background so the containing island/panel owns
its fill; normal information sheets retain their system background. The UIKit
action host synchronizes its appearance with the SwiftUI panel on updates.
The folded upper audio artwork uses the background passed by its page, just as
normal audio does. The folded-layout environment value controls composition and
gestures; it must not become a second color switch.

These entries cover shared backgrounds and adaptive control colors. Normal
navigation, normal playback controls, thumbnail artwork, maps and fullscreen
AVPlayer/VLC presentation retain their existing styling. Do not change player
lifecycle or layout geometry to experiment with this palette. Spacing, corner
radii and island sizes remain in the corresponding controls views.

After changing colors, manually check light/dark appearance, tap-to-hide chrome,
fold/unfold, local and remote image information, audio controls and video-cover
loading. Verify readable text/icons in both regions and the existing fullscreen
video playback behavior. Local builds and tests remain user-run in Xcode.

## Components

| Component | Responsibility |
| --- | --- |
| `Core/NCMediaViewerModel.swift` | Selection, page cache and original-file buffer. Selected-page and prefetch paths share metadata preparation while retaining distinct loading rules. |
| `Core/NCMediaViewerLoader.swift` | Loading and host-service contracts, common loader and private download cancellation registry. |
| `Core/NCMediaViewerItem.swift` / `Core/NCExifData.swift` | Persistence-independent media and EXIF values. |
| `AppIntegration/NCMediaViewerAppAdapter.swift` | App database, networking, storage paths and EXIF operations. |
| `AppIntegration/NCMediaViewerModel+App.swift` / `AppIntegration/NCMediaViewerItem+App.swift` | Default app construction, full-record access, metadata conversion and account branding injection. |
| `Helpers/NCMediaAdaptiveControlsLayout.swift` | Shared spacing, middle-area budget and navigation/footer heights for all adaptive media. |
| `Helpers/NCAdaptiveControlSurface.swift` / `Helpers/NCAdaptiveControlButtonStyle.swift` / `Helpers/NCAdaptiveControlSlider.swift` | Raised surface, press feedback and progress slider of the adaptive controls; their values are in `NCMediaViewerAppearance.swift`. |
| `Views/NCMediaAdaptiveLayoutView.swift` | Shared UIKit geometry, normal/adaptive visibility and layout change callback. Keeps the media view in place. |
| `Content/Image/Controls/NCImageControlsView.swift` | Normal thumbnail overlay, with the existing visibility, spacing and selection actions. Normal navigation and the information sheet remain in the hosting controller. |
| `Content/Image/Controls/NCImageAdaptiveControlsView.swift` | Always hosts the shared information view inside its fixed island, plus previous/next buttons; the shared panel owns actions and thumbnails. |
| `Views/Controls/NCMediaAdaptivePagingFooterView.swift` | Presented adaptive video footer: persistent previous/next and thumbnails sharing the viewer model, with dismissal-aware selection. |
| `Views/Controls/NCMediaAdaptiveControlsView.swift` | Lower composition for paged images, audio and video covers: standalone buttons, image-only inline information, playback/cover actions and thumbnails. Also contains the SwiftUI/UIKit bridge and its hosting support types. |
| `Views/Controls/NCAirPlayRoutePickerView.swift` | System AirPlay button shared by the audio and video controls. |
| `Content/Audio/NCAudioNowPlayingController.swift` | Publishes the playing audio file to `MPNowPlayingInfoCenter` and forwards `MPRemoteCommandCenter` commands (play, pause, ±10 s, scrubbing) to the owning `NCAudioViewerModel` on the main actor. Artwork is decoded once per image, off the main thread; seeking only republishes the playback state. |
| `Content/Audio/NCAudioNowPlayingMetadata.swift` | Lock Screen title/artist/album/artwork: file-name and preview fallback, overridden by tags embedded in the audio file. |
| `Content/Audio/Controls/NCAudioAdaptiveControlsView.swift` | Independent lower audio controls: ±10 seconds, Play/Pause, seeking and Previous/Next; Repeat/Auto-advance belong to the shared top row, with no information island. Observes the existing playback model. |
| `NCMediaViewerHostingController.swift` | Owns paged-media navigation actions, title updates and information loading. Hides the upper navigation bar when folded and routes information into the lower controls. |
| `Views/NCMediaViewerView.swift` | Selects the normal composition, or the adaptive paging bridge when the host supplies adaptive controls. |
| `Views/NCMediaViewerThumbnail.swift` | Shared thumbnail strip and collection implementation for all media; callers own normal/adaptive visibility and spacing. |
| `Content/Video/NCVideoPlaybackCoverView.swift` | Preview surface, shared cover presentation data/actions and the normal cover controls renderer. |
| `Content/Video/Controls/NCVideoAdaptivePlaybackCoverControlsView.swift` | Exclusive adaptive cover controls renderer, with the same playback/download actions as normal mode. |
| `Content/Video/Controls/NCVideoControlsView.swift` | Normal video controls and shared playback state. |
| `Content/Video/Controls/NCVideoAdaptiveControlsView.swift` | Independent adaptive video controls and standalone action buttons, observing the same playback state. |

The paging bridge retains its paging host across fold changes. The normal controls
host passes image gestures through outside the thumbnail strip. The video
controllers retain their existing AVPlayer/VLC instances and rendering surfaces;
layout changes do not recreate a player.

The image paging host disables its own safe-area regions to match the normal
pager's `ignoresSafeArea()`. This lets the media cover the area behind the
transparent navigation bar when no fold is active.
The controls hosts retain their own safe-area handling. The adaptive lower panel
extends through the bottom container safe area so its thumbnail lane stays near
the lower edge with the current 39-point bottom margin (14-point outer spacing
plus `thumbnailBottomInset`, currently 25 points); top and side safe areas remain
in effect for actions. The lower host is created
only for a suitable active fold, retained across subsequent transitions and
clipped to its region. If its factory cannot supply controls, the normal layout
remains usable and the next layout pass may retry.

Video covers use the same split as images before fullscreen playback starts.
`NCVideoPlaybackCoverView` keeps the preview and image tap action in the upper
area. While folded, its preview is fitted and explicitly centered within the
upper region, without ignoring that region's safe-area edges. Its Play button, loading indicator, download message and Cancel action
move into the lower composition while folded and return to the normal overlay
when unfolded. Paging cells receive the shared adaptive context explicitly,
because each cell has its own SwiftUI hosting controller. Cover presentation data and actions (not SwiftUI control views) are
registered by media ID and owner, preventing neighboring or reused pages from
replacing or removing the selected cover's controls. The existing playback
and download actions are reused. Each registration keeps its owner and presentation
in one entry, so updates and removals cannot leave two separate registries out of
sync. Lower view construction is shared by initial creation and subsequent updates;
its controller forwards updates to the existing host without replacing that host.

## Editing the layout safely

### Normal/adaptive boundaries

The normal image overlay (`NCImageControlsView`) and the adaptive lower panel
(`NCMediaAdaptiveControlsView`) own separate compositions. Fullscreen video also
has separate visual implementations (`NCVideoControlsView` and
`NCVideoAdaptiveControlsView`). Video cover buttons have independent renderers:
`NCVideoPlaybackCoverControlsView` for normal mode and
`NCVideoAdaptivePlaybackCoverControlsView` for adaptive mode. Change adaptive
spacing, backgrounds and button graphics in those adaptive components.

Share media state and action callbacks, rather than normal/adaptive rendered
views. Keep the paging and playback hosts stable across layout changes. The
thumbnail renderer is still shared: layout-specific styling belongs in the
adaptive composition; editing its internal graphics affects both modes.
Adaptive images use `NCImageAdaptiveControlsView` as their independent layout,
but reuse the existing `NCMediaViewerDetailView` for the Info contents, just like
normal mode and other media. Changes inside that information view affect both
modes; its hosting island, buttons and thumbnail placement remain independent.

The adaptive image island always uses the same scrollable information panel.
It starts with available file metadata (including dimensions and coordinates).
The existing five-neighbor buffer downloads image originals in both layouts;
when an original arrives it replaces the preview in HD. DUO reads its EXIF
automatically and has no Info button. Reads are deduplicated by media ID/etag;
callbacks from another page/version are ignored. Normal-mode Info opens the
sheet and waits for the same download if the original is not ready yet.
Only the visible image's EXIF is retained in the panel. The adaptive caller
sets `showsOnlyAvailableData` to omit missing camera/lens/exposure fields; the
default remains false for normal sheets. The filename is displayed by the viewer
header, not repeated inside the information panel. Both information presentations
prefer the EXIF date and use the file date when it is unavailable. The normal
viewer header uses the file date, which may differ from the EXIF capture date.
EXIF loading delivers one result after reading the original and resolving any
location, so the normal sheet cannot retain an earlier incomplete result. Previous/next buttons
remain outside the fixed island and work while information is open. Map taps
retain the existing Maps action.
Deleted pages omit adaptive information and playback controls but keep Previous/Next
and thumbnails. Deletion closes an open information sheet, clears cached EXIF and
rejects late EXIF callbacks; retained file metadata is not rendered as live information.
The two `Adaptive Image` canvas previews isolate these visual states. The adaptive
image panel uses the standard viewer background and system-colored control
islands, text and symbols. Previous/next buttons use a compact icon/text row and
match the top action row at 60 points, using the same `actionsHeight` setting;
in very small regions navigation shrinks to fit. The
remaining space is a bounded information island. Both sizes depend only on the
available region, not Info visibility or metadata length. Details scroll inside
the island without moving the buttons or thumbnails. Both regions follow the standard appearance/chrome rule: system background
when chrome is visible, black with contrasting controls when chrome is hidden.
Folding itself does not change that rule. Fullscreen video retains its black
playback background. Each retained page
host observes fold changes and passes that state to its content; the image zoom
surface and UIKit paging backgrounds use the same resolution rule. Unfolding
retains the same appearance/chrome rule without replacing the page host.

Fullscreen video currently uses fixed proxy frames to exclude control touches
from player gestures. When repositioning those controls, update the proxy frames
in `NCVideoAdaptiveControlsView` together with its SwiftUI layout. In the paged
lower panel, horizontal swipes belong to the middle area: future sliders or
other horizontal controls need their own gesture area so scrubbing cannot also
change pages. These are interaction requirements, not dependencies on normal
mode graphics.

The adaptive paging panel is shared, not an image-specific container. In
`Views/Controls/NCMediaAdaptiveControlsView.swift`, edit the top-level `VStack`
to arrange standalone buttons, the flexible `mediaControls` area and thumbnails.
There is no adaptive `UINavigationBar`, navigation item or title.
`NCMediaAdaptiveActionsView` contains standalone Close and
More buttons; rearrange or replace them independently of the normal navigation.
The deferred More menu uses the button itself as its popover anchor.
The same row contains a filename island for every media type, including presented
video. Buttons are square (`actionsHeight` wide/high), while the filename uses
the remaining width: a leading-aligned filename on up to two lines, truncated at the end,
with 12-point horizontal insets and no logo. Image: Close, Name, More. Audio:
Close, Name, Repeat, Auto-advance, More. Playing video uses the same order,
with player-specific options between Close and Name. All top buttons are square,
using the shared 60-point `actionsHeight` for both width and height. The row height
and the lower thumbnail/navigation positions are unchanged.
`NCMediaAdaptiveActionsView.preferredHeight` supplies the shared button height for
paged media and fullscreen video. Buttons and thumbnails have priority over the
flexible middle content when the lower panel shrinks; check very small windows
manually because fixed controls cannot fit every possible region.
Edit `mediaControls` to add or change media-specific lower content. Keep the
thumbnail strip outside that content and the information panel: with multiple
pages it remains visible in adaptive mode, even when the user hides normal
chrome or opens information. Its height matches the normal thumbnail lane.
With a single page there is nothing to go to: Previous/Next and the thumbnail lane
are left out (`NCMediaAdaptiveControlsLayout.showsPaging(numberOfPages:)`) and the
media controls take their room. The lane retains its preferred height with additional bottom clearance
configured by `NCMediaAdaptiveControlsLayout.thumbnailBottomInset` (currently 25 points).
`ncAdaptiveThumbnailIsland()` in `NCMediaViewerThumbnail.swift` supplies the shared
rounded preview island, with the adaptive button background and a small horizontal
inset. Both adaptive containers use it; normal thumbnails keep their existing
appearance. The island adds no vertical height or new tap action. Adaptive sections and
buttons use 14-point gaps, which leave room for their relief; standalone actions are separate equally sized buttons
with 60-point height, configured by `NCMediaAdaptiveControlsLayout.actionsHeight`. The middle content is clipped and scrolls independently. This shared
area covers paged images, audio and video covers. Presented adaptive video uses
`NCMediaAdaptivePagingFooterView` for the same fixed thumbnail lane and previous/next
position. Normal fullscreen video does not create this footer.

Page swipes remain available on the upper media surface. In the folded layout,
horizontal swipes in the middle controls area also select the previous/next page,
using the same selection flow as the thumbnail strip. This excludes the action
row and thumbnail strip. When information is open, lower page swipes are ignored
to preserve vertical scrolling and map gestures. Page swipes are also ignored
while another page transition is in progress. Swipe-to-dismiss starts only in
the upper media region while folded, leaving the lower information panel's scroll
and map gestures independent. Audio handles lower swipes locally
on the playback island's free background, button/time rows and previous/next row.
The seek slider is excluded so its horizontal drags only seek within the current
audio. Local swipes call the same previous/next actions, with the same page-boundary
and transition guards; upper swipes and thumbnails remain available.

`NCMediaViewerThumbnailStrip` holds the same metadata, loading and selection
bindings for both layouts. The normal overlay retains its existing visibility,
bottom spacing and gestures. Cover presentation holds playback/download state
and actions; it does not own or create a player.

The UIKit paging bridge remains in the same file under `Stable paging bridge`.
Do not rebuild its media host to rearrange lower controls. Fullscreen AVPlayer/VLC
controls retain their separate implementations. Both presenters receive the same
viewer model for their adaptive footer. Selecting a thumbnail or previous/next
stops and dismisses the current player before selecting the target page, using
the existing paging flow without auto-starting another video. Selecting the current
thumbnail leaves playback running. Repeated selections are gated during dismissal.
`selectPageFromPlayback` owns the common guards/reset/selection sequence; the
engine extensions only choose which presenter to dismiss. Close forwards the
existing `onClose` callback directly.
Footer selection does not invoke the viewer's Close action. Folding retains the
player and footer host; resizing only updates the footer geometry. The video content
view receives no navigation bar: each player controller owns its navigation.
The visible-page callback carries metadata only; background rendering stays
in the appearance/paging layers rather than being passed into title updates. Player gestures
exclude the footer as well as the existing control hit frames.

Audio keeps its `@StateObject` and playback lifecycle modifiers above the visual
layout switch in `NCAudioViewerContentView`. The upper folded region shows only
artwork (or the waveform fallback) on the standard viewer background. The lower panel obtains the same
model from `NCAudioViewerPlaybackRegistry`, without loading or creating a player.
Folding changes the composition, preserving playback position and repeat/advance
options. Normal audio geometry and playback lifecycle remain unchanged.

Audio and video do not reserve an inline information island in adaptive mode.
Audio uses the middle area for playback and previous/next controls.
Its top action row is Close, Name, Repeat, Auto-advance and More. Presented
video also exposes repeat/auto-advance in its header; the audio middle playback
row is −10 seconds, Play/Pause and
+10 seconds, each in its own button island directly below the header. These three
buttons fill the remaining middle area and absorb changes in available height.
A separate 60-point island above Previous/Next contains the seek slider and a
remaining-time countdown on its right. Normal audio/video also show only the
remaining-time countdown at the right and use the same account branding tint. There is no empty spacer between the
rows. The slider island shrinks only when the region cannot accommodate it. The header observes the existing playback options for icon updates. Video covers
keep their playback/download controls visible. DUO has no Info button: image
details are always visible, and audio/video keep their playback controls.
Normal mode shows Info only for images. Its navigation items update when
paging between media types, keeping More available for audio/video. Image
information sheets retain their existing behavior.

Adaptive video playback matches the audio middle layout: three independent,
flexible-height islands for −10 seconds, Play/Pause and +10 seconds, followed by
a 60-point progress island with the remaining time at the right and the account's
brand color on the seek bar. Previous/Next and thumbnails retain their shared
footer positions. Repeat and auto-advance are in the header together with
PiP/AirPlay for AVPlayer or subtitle/audio-track menus for VLC. The header host
remains stable while progress and menu items update; the existing delegates and
shared playback state still drive both normal and adaptive controls. Hit-test
proxy frames match the new layout so player gestures exclude these controls.

## Layout and compatibility

With the switch `false`, images use the normal SwiftUI pager and thumbnail overlay.
Video containers retain the original eight edge constraints. Adaptive controls
and image hosting support are not created, and fold regions are not queried.

When enabled, the shared container reads `reservedRegions(kind: .division)` in
`layoutSubviews`, guarded by `#available(iOS 27.1, *)`. It accepts an active,
horizontal region spanning the viewer width, with usable space above and below.
It does not measure the hinge angle or enforce an exact 90-degree position.
Without a suitable region, the normal layout remains visible.

The fold API requires an SDK that includes the iOS 27.1 reserved-region APIs;
CI currently selects Xcode 27.2 in `.github/workflows/xcode.yml`. Runtime access is
guarded by `#available(iOS 27.1, *)`; earlier supported systems use the normal layout.
The viewer follows the host target's deployment settings.

When paged media enters or leaves the folded layout, its open information panel is
closed. Folded images automatically display `NCMediaViewerDetailView` below the
image and refresh its EXIF when the buffered original becomes ready; there is no
Info button to reopen a sheet in DUO.
Live Photo badges and image-analysis interactions still belong to the image
content; they have not been relocated into the lower controls.
The LIVE badge uses the owning viewer's actual safe area in normal mode, including
side bars after rotation, with 8-point top and 12-point leading clearance. In
folded mode it keeps 12-point upper/leading margins without navbar clearance.
The legacy inset remains only a fallback when no owning viewer is attached,
such as an isolated canvas preview. Verify both rotations and tap-to-hide chrome.

## Verification

Preview selection resolves and caches the destination metadata before publishing
the new selected index. This prevents an uncached image from temporarily losing
its adaptive controls or switching to normal layout while its type is unknown.
A metadata lookup superseded by another selection cannot commit a stale page.
Check previous/next and thumbnail selection with uncached images and delayed
metadata responses; missing metadata still follows the existing fallback.

Shared viewer optimizations keep the existing loading and playback policies:
the viewer model normalizes its source identifiers once during initialization,
and updates cached pages without searching the full identifier list. Thumbnail
loading stays explicitly on the main actor for UI/cache updates; only image
decoding runs in the background. Missing previews and failed image decoding use
the same placeholder path. Recheck duplicate/missing initial identifiers,
thumbnail failures, audio artwork and page deletion while previews are loading.

[NCMediaAdaptiveLayoutViewTests.swift](../../../Tests/NextcloudUnitTests/NCMediaAdaptiveLayoutViewTests.swift)
covers disabled mode, retained image hosting, independent controls, standalone action callbacks, video-cover
action ownership, fold geometry,
unfolding, initial adaptive constraints, deferred creation of lower controls and
recovery when lower controls are unavailable. These tests do not establish runtime
zoom or playback continuity on a folded device.
The no-fold resizing case covers portrait, landscape, tablet-sized and narrow
window bounds while preserving hidden normal controls and avoiding lower-host
creation. It does not simulate a particular device or system reserved regions.

[NCImageZoomViewTests.swift](../../../Tests/NextcloudUnitTests/NCImageZoomViewTests.swift)
also covers centering of horizontal, vertical and square images through a full /
upper-region / full resize, and zoom/focal-point preservation through the same
transition.

[NCMediaViewerModelTests.swift](../../../Tests/NextcloudUnitTests/NCMediaViewerModelTests.swift)
covers value snapshots, app record preservation,
buffer eviction and re-entry, shared original downloads, selection ordering,
thumbnail scrubbing, deferred audio loading and injected loader services.
The thumbnail coordinator shares metadata lookup, preview decoding and cache
updates; audio still waits for its page load before resolving artwork and does
not mark deferred loads as completed.

SwiftLint and project-reference checks cover source consistency, not runtime
behavior. Run builds and tests manually in Xcode, following the repository
instructions; the coverage described here is not a claim that a particular CI
run or device pass has succeeded.

Verify in Xcode:

- Without a fold: image zoom, paging, thumbnails, information sheets and AVPlayer/VLC playback.
- With a fold: folding/unfolding, retained zoom, playback continuity, lower buttons and information, video-cover Play/loading/Cancel actions, and selection of other media types.
- On the oldest supported iOS version: normal layout without accessing unavailable fold APIs.

### Incremental regression checks

Start with the normal layout before testing the fold:

1. With the switch `false`, verify image zoom/paging, thumbnail selection, audio
   playback, video-cover Play/loading/Cancel, information and AVPlayer/VLC playback.
2. With `true` and no active fold, repeat the same flows, especially the transparent
   navigation bar, tap-to-hide controls and the thumbnail selection gestures.
3. With an active fold, verify images and video covers: upper media only, lower
   actions and thumbnails, information without losing the strip, and selecting
   pages by swiping both the upper surface and the middle controls area. Check
   that vertical drags do not change pages and map gestures in information do
   not select another page. Also check selecting
   neighboring pages during a download. Verify Close and More buttons, automatic
   image information in DUO and normal-mode Info, including share popovers on iPad.
   Check horizontal and vertical video covers
   for centering in the upper region before/after loading and unfolding. The
   `Video Playback Cover - Folded Upper Region` canvas preview isolates that area.
   For audio, verify artwork above, playback controls below without an information island, and
   the same fixed thumbnail lane. Check seeking, ±10-second jumps, repeat, auto-advance and
   previous/next; dragging the seek bar must not change pages. Fold/unfold during
   playback and check that sound and position continue without restarting.
   In folded mode, compare a local original with a preview-only image: local EXIF
   should appear without tapping Info; preview-only images should download
   automatically inside the buffer and switch to HD. There is no DUO Info button.
   Page changes must not apply EXIF from the previous image.
4. Fold/unfold repeatedly while loading or playing; check position and playback
   continuity with each engine. In folded playback, check that previous/next and
   thumbnails keep the same bottom position as images/audio, including a single
   page's reserved lane. Select image, audio and video thumbnails and verify the
   player stops before the target page appears. Tapping the current thumbnail must
   leave playback running. Check rapid selections, dragging thumbnails, seeking,
   subtitle/audio-track menus, pause, close and folding/unfolding. Normal playback
   must not show the footer.
5. Repeat on the oldest supported iOS version to verify the normal fallback.
6. With the switch `true`, repeat normal flows on iPhone and iPad without a fold.
   Rotate the device and resize iPad windows, with controls both visible and
   hidden. Verify thumbnail selection, zoom, navigation, information sheets,
   playback and iPad menu/share popover anchors. On Duo, also check the outer
   display, fully open inner display and a vertical book-like fold: these use
   the normal composition. Only a suitable active horizontal division enables
   the upper-media/lower-controls composition.

A successful build and these checks do not establish readiness on a physical
foldable device. Validate actual reserved regions, window resizing and transitions
on supported hardware when available.
