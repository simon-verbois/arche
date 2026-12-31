# Changelog

## [Unreleased]

## [2026.53.7] - 2026-12-31

### Changed
- The project moved to a new GitHub address. Arche 2026.53.6 and earlier cannot install this update by themselves: download it once from GitHub and install it.

## [2026.53.6] - 2026-12-30

### Added
- Arche is now distributed under the MIT license.

### Changed
- The website and README show the new glass interface and describe more of what Arche does.

## [2026.53.5] - 2026-12-30

### Changed
- The glass now looks as in Shokz Filler: a lit edge, a deeper shadow, a stronger blur, bolder labels and an accent add button. Menus and sheets are opaque.
- Pages and their title slide along with the bottom bar when changing tabs.
- The tabs of the Shared page use the same sliding highlight as the bottom bar, and tuck away while scrolling down.

### Fixed
- Long-pressing a file at the bottom of a list no longer makes the list jump.

## [2026.53.4] - 2026-12-30

### Changed
- The bottom bar now always spans the full width, with the add button above its right end.

## [2026.53.3] - 2026-12-30

### Changed
- Changing tabs now slides a pill around the current tab, and shows the new page at once.
- The colored lights behind the glass are softer.

## [2026.53.2] - 2026-12-30

### Changed
- Pages now sit on soft lights of color, which the glass bars pick up.
- The bottom bar and the "+" button are smaller.
- The bottom bar stays in full while scrolling, instead of folding to the left.

### Fixed
- A folder's README no longer starts right against the top bar.

## [2026.53.1] - 2026-12-29

### Added
- Uploads in a folder now sit on their own card with a gradient progress bar.

### Changed
- New liquid glass look: floating navigation, title and action capsules that the content scrolls behind, in deep navy and cyan.
- New application icon: the cloud in dark glass.
- Adding files and folders moved to a “+” button beside the navigation; sorting and the list/grid switch moved to the top bar.
- The current tab is shown in color; holding it raises a drop of glass that you can drag to another tab, and that stretches as it travels.
- The navigation shrinks to the current tab while you scroll down a list, and comes back when you scroll up.
- Buttons now grow into their menus, and glass swells and lights up under your finger.
- On Android, the app now runs at the screen's highest refresh rate (120 Hz where available).

## [2026.52.10] - 2026-12-22

### Added

- Text and Markdown files reopen where you stopped reading, like PDFs. A message tells you the reading was resumed, with "Start over" to go back to the beginning. PDFs show the same message with the page number.

### Fixed

- A PDF or video that has been replaced by a new version opens from the start again, instead of at the page or time where you stopped in the previous version.

## [2026.52.9] - 2026-12-22

### Changed

- The bottom navigation highlights the active tab with an expanding pill. Content slides horizontally when switching tabs or browsing into and out of folders.
- On Android, the image reader slides into view, while PDFs, Settings and Trash fade in and out. These transitions follow the system's reduced-motion setting.

## [2026.52.8] - 2026-12-22

### Changed

- Favorite files and folders use the same outlined star as the Favorites tab, on a small badge that follows the light or dark theme.
- The empty share illustrations use slimmer arrows beside the document, with a transparent background.

## [2026.52.7] - 2026-12-22

### Changed

- The empty states for received and sent shares use matching SVG illustrations with colors that adapt to light and dark themes. The empty-folder illustration has been simplified.
- File and folder information uses the same icons, colors and spacing as the rest of the app.

### Fixed

- The ZIP file menu offers "Extract archive" again. Choose a destination folder and select "Extract here" to unpack the ZIP there.
- The sort arrow is vertically aligned with its label in the file list.

## [2026.52.6] - 2026-12-21

### Fixed

- File and folder rows show how long ago an item changed again ("Modified: 27 min ago", "yesterday", "4 d ago") for the last week, instead of only the date, and the text keeps counting while the list is open.

## [2026.52.5] - 2026-12-21

### Fixed

- The first page of a PDF is no longer cut off by the toolbar when the document opens, and the last page is no longer cut off by the navigation bar at the end: the document leaves room for them, also when jumping to a page.

## [2026.52.4] - 2026-12-21

### Changed

- The storage block of the side menu is now a single card: the amount used in large type with "used" or "used of …", plus the percentage and a bar when the account has a quota (red when nearly full). The redundant title and the empty space for an unlimited account are gone.

### Fixed

- A PDF made of a single page, or of landscape pages, no longer opens zoomed in beyond the screen width: the first page opens fitted to the screen.
- In a file's Activity, an entry the server does not attribute to anyone no longer shows a raw `{user}` and a "?" avatar: it reads "Someone" with a neutral icon.

## [2026.52.3] - 2026-12-21

### Added

- A "Default home tab" setting: the app opens on Files, Spaces, Shares or Favorites.
- Tags: add, remove and see them on files and folders (More actions > Tags), and filter a search by tag. The tag that matched is marked in the results.
- Search filters and sorting: by type, modification date and tag, ordered by relevance, name, date or size. Results show the text around the match when the server provides it.
- Guest invitations: when the server allows it, typing an e-mail address in Invite offers to share with a person who has no account.
- Received shares can be accepted, declined, hidden or shown again, and marked as a favorite. Spaces can be marked as a favorite too.
- Live updates: new and removed shares, changes to spaces, files locked or unlocked elsewhere and renamed or moved items appear without reloading. The connection only runs while the app is open.
- Notifications: a page in the side menu lists new shares, federated share requests (with Accept and Decline) and access changes, with a badge on the menu button.
- Quick create: Add > Create a document also offers the office documents, spreadsheets and presentations of the server.
- A lock icon on files that are being edited elsewhere, and the name of who locked them in the file details.
- File and folder activity: who shared, changed or restored them (More actions > Activity).
- A space's picture can be changed from its menu.
- The creator and date of a sharing link are shown in Manage access.

### Changed

- Settings follow the reference app: Accounts and Security come first, Theme and Language choices open in a centred dialog with radio buttons, and the home tab choice opens a full page with icons. Switches have a short description.

### Fixed

- Every screen is now translated in German, Spanish, Italian, Dutch and Portuguese (about 50 texts were still in English), and the usage and expiry texts can be translated.
- Portuguese uses European spelling and vocabulary throughout (ficheiro, partilha, ligação, ecrã…).
- Reloading the list of shares after changing access no longer raises an error in debug builds.
- A search result in the root of a space no longer leaves an empty line under its name.
- In the PDF reader, a landscape page no longer makes the whole document wider than the portrait pages: every page is as wide as the screen.

## [2026.52.2] - 2026-12-21

### Changed

- The PDF and image readers have an Open in button and the same file actions as the file list. Renaming a file updates the title while keeping the reader open.
- PDFs show a page counter. The reader does less work on offscreen pages and waits for scrolling to settle before sharpening zoomed content.
- Favorites use an outlined star over the file or folder icon in both list and grid views.

## [2026.52.1] - 2026-12-21

### Changed

- The interface follows the reference app: violet accent and deep gray-violet dark theme, orange folders, a side menu (account, My files, Trash, Available offline, Tasks, Settings, storage used) opened from the menu button, a bottom bar with labels, and a "Last modified" sort row with a grid/list switch. Search, New folder and Add sit in the header.
- Lists use roomier rows, dates read "Modification : 20 déc.", sizes show two decimals, and folders no longer show an item count. Without a saved choice, files are sorted by last modification, newest first.
- Menus (Add, file actions, Sort by) are flat bottom sheets without a handle or close button; messages appear at the bottom, in green, with Undo. Shares has two tabs (Shared with me, Shared by me), Trash and Settings use the same section style, and empty pages show an illustration.
- On Android the app uses the phone's own typeface (Roboto) instead of Inter.
- While an update downloads, a single notification shows the release name and the download progress.

## [2026.51.10] - 2026-12-20

### Changed

- Moving a file to the trash is immediate: a message offers to put it back with Undo, instead of asking first. Moving a file also ends with a message and an Undo that moves it back.
- Pending uploads appear under "Uploads in progress" in their folder, with their progress, and the message that follows an import tells how many files are being uploaded.
- The sort menu lists Name, Last modified, Size and File type, with an arrow on the active criterion; choosing it again reverses the order.
- The destination picker is titled "Move to …" with the name of what is being moved above the folders, and its buttons read Cancel and Move.

## [2026.51.9] - 2026-12-20

### Added

- Scan one or more pages into a PDF and upload it to the current folder. On Android, Arche detects the page edges on the device and lets you adjust the crop before saving.
- Import an entire folder, take a photo, or create a text or Markdown document from the Add menu.
- View pending uploads in their destination folder and open a newly created folder from the confirmation.

### Changed

- Files, Spaces, Shares, and Favorites use a fixed bottom bar, with Tasks accessible from the header. Search opens on its own screen.
- Start multiple selection by holding a file or folder. The header shows the count, Select all, and the available actions.
- File actions open from the bottom with a preview and file details. Grid previews sit above their names, and the video reader shows progress while preparing the video.
- The updated light and dark themes extend to account screens, the destination picker, the trash, settings, and readers.

## [2026.51.8] - 2026-12-17

### Changed

- In the file list, a long name now wraps on two lines instead of being cut after one, so the end of the name (the part that tells similar files apart) stays readable.
- A file's modification date is now relative and keeps counting while the list is open: "Just now", "27 min ago", "3 h ago", "Yesterday, 07:17", "4 d ago", then a calendar date (with the year when it is not the current one). The grid view uses a shorter form. The file details and the version history show the full date with the time.

## [2026.51.7] - 2026-12-16

### Added

- A double tap in the PDF, picture and Office preview readers zooms in on the tapped point (×2.5); a second double tap fits the page or picture again. A single tap on a picture, a PDF or an Office preview shows or hides the bar at once, without waiting to see whether a double tap follows.

## [2026.51.6] - 2026-12-16

### Added

- Markdown files (`.md`, `.markdown`) can be edited in the built-in editor, like text files.
- In a Markdown file, the editor's "Insert an image" button picks a photo from the gallery and embeds it at the cursor as a `data:` image. It is reduced first (up to 1200 px, JPEG or PNG) so that it adds at most about 300 KB of text.

### Fixed

- Markdown files are read with a light interpretation of HTML: `<br>` (notably in table cells), bold, italics, strikethrough, code, links, images, `<h1>`–`<h6>`, `<hr>` and comments are shown as intended, and wrapper tags such as `<p>`, `<div>` and `<center>` no longer appear as text. Other HTML stays as text.
- Images embedded in a Markdown file as `data:image/...;base64,...` are displayed.
- The source view shows an embedded image's size instead of its whole base64 text.

## [2026.51.5] - 2026-12-16

### Changed

- The update screen is now a window that can be closed. Closing it leaves the download running in the background, kept alive by a foreground service.
- The update notification is shown even when the Notifications setting is off. Once the download is complete, tapping it opens the installer directly.
- A downloaded update offers "Install" instead of downloading it again.

### Fixed

- Hiding the keyboard with the system back gesture no longer closes the search panel; a second back closes it.

## [2026.51.4] - 2026-12-16

### Changed

- The page title shows the name of the folder being browsed instead of the tab name, with an arrow before it to go up one folder.
- The header is more compact: a smaller wordmark and less space around the title.
- Search results show the folder each file is in (with the space name for project spaces), including in the destination picker.

## [2026.51.3] - 2026-12-15

### Changed

- Folder contents appear in place when opening a folder or going back. Search and Add keep their positions while the folder loads.
- Favorites show a small gold star badge on the file or folder icon in list and grid views.

## [2026.51.2] - 2026-12-15

### Changed

- Move, copy and extract open the destination picker in the source folder. The picker uses the usual file rows, keeps files visible for context and puts the destination action at the bottom.
- Files shared from Android use the same picker, starting in My files. After a move or copy, the confirmation can open the destination folder.
- Action menus unfold from their buttons as one panel. The button stays in place as a close icon, and tapping outside still dismisses the menu. Floating action buttons share the Add button’s gradient.
- Folder transitions take a little longer, starting as soon as the new listing is ready.

### Fixed

- Entering or leaving multiple selection keeps the list or grid in place, including in folders with a README.

## [2026.51.1] - 2026-12-15

### Changed

- The dark theme now uses near-black backgrounds and silver controls. The Add button keeps the turquoise-to-green gradient.
- Reader controls fade over the document in full screen, so the page keeps its position and zoom when the controls or system bars appear.
- Opening an Office preview fetches the preview image first. The original downloads when you choose to open it.

### Fixed

- File counts appear together with the folder contents and stay visible while the folder refreshes in the background.
- Short lists stay still when their contents fit above the navigation bar. Pulling down still refreshes the folder.
- Search shows a loading indicator while it waits for results. The destination picker shows permissions for the folder currently open.

### Performance

- Background indexing reuses the initial folder listing. Shares and Tasks build rows as needed, and transfer progress updates the task rows without rebuilding the home screen.

## [2026.50.8] - 2026-12-12

### Changed

- Folder contents slide gently into view once the new list is ready. Going back reverses the direction, and the transition respects the system's reduced-motion setting.

### Fixed

- Android shows a checkmark when a download or transfer finishes.
- Pinch zoom stays anchored under your fingers in photos and Office previews. Photos, Office previews and PDFs now limit how far the zoom continues after you lift your fingers.
- File rows no longer stay highlighted after scrolling with a stylus. Mouse hover still highlights the row.

## [2026.50.7] - 2026-12-11

### Changed

- Reader menus now show tools for the current format directly. In a PDF, search and page navigation are one tap away in the menu.
- Add, sort, selection, transfer and shared-access actions now open next to their controls. Compact filters and settings with two or three choices use the same menu and mark the current choice.
- Folder sorting and paginated search reuse earlier results. Long pinned READMEs load a short preview first.

### Fixed

- Android keeps document edits queued when an upload is interrupted and can recover a photo import after the system recreates the app.
- File and thumbnail caches are isolated by account. Concurrent session updates preserve account changes.
- Offline search skips entries that have disappeared from their indexed parent folder.

## [2026.50.6] - 2026-12-11

### Added

- Arche keeps an index of your folders (refreshed in the background, whenever the network comes back and every few minutes) so you can browse them offline: folders you have already seen open instantly from the cache, and opening a file that is not downloaded while offline now says so.
- Search looks in that index first and only asks the server as a fallback, so it keeps working offline.
- READMEs are stored on the device with the index and shown immediately, even offline.
- In the tile view, the number of columns follows the width of the screen (two on a phone, up to six on a tablet) and the tiles are a little more compact.

### Changed

- Messages ("Import added to transfers", errors, progress) now appear at the top of the screen, stacked up to three, instead of over the navigation bar. They can be swiped away and disappear when Arche goes to the background.
- Every reader replaces the three-dot menu of its bar with a floating button at the bottom right that unfolds into the actions menu.
- A long press on a file or folder starts the multiple selection (the actions of a single item stay behind its "more" button).
- Rename opens a popup, like New folder.
- Folders you open again show their content right away while the list refreshes, which makes navigation much faster.

### Fixed

- The PDF reader now hides its bar in full screen when you tap the document, and keeps the document centred when it is smaller than the screen.
- A colour overlay no longer stays on a row of the Move screen after entering a folder.
- The rows of a list no longer shift when the selection starts.

## [2026.50.5] - 2026-12-10

### Fixed

- Add > Import a photo now opens the system photo picker (Android Photo Picker, iOS photo library) with your gallery and multiple selection, instead of the files browser.

## [2026.50.4] - 2026-12-09

### Added

- The update download now has its own notification, in a new "Updates" notification category (progress while downloading, then "Update downloaded" if Arche is in the background, or the failure). It follows the Notifications setting.

### Changed

- Self-update (the check at launch, the Updates settings and the install permission) is now only part of the APK published on GitHub. Builds made from source without `--dart-define=ARCHE_SELF_UPDATE=true`, such as F-Droid or Play Store builds, no longer contain it and rely on the store to update.

## [2026.50.3] - 2026-12-09

### Changed

- The destination screen (Move, Copy, Extract, Import) is redesigned like the rest of the app: spaces and folders in rounded cards with icon tiles, and a bottom bar with a New folder button and a full-width action named after what you are doing (Move here, Copy here, Extract here, Import here) instead of a truncated "Choose this fol…". An empty folder says so, and a folder you cannot add to disables the button with an explanation (it was enough to be allowed to add files, not only folders, to drop into a folder).

- The text editor uses the same header as the readers (back arrow, file name and size) and its Save button floats at the bottom right over the text, greyed out until something changes.

### Fixed

- Destination screen: when the keyboard of the New folder dialog was up, the page behind shrank and its buttons jumped to the middle of the screen. The page now keeps its size. The same fix applies to the document reader (a keyboard opened by Go to page or the search field cut the page to the top half of the screen), Settings, Default apps, Manage access and Trash, none of which has a text field of its own.

## [2026.50.2] - 2026-12-09

### Changed

- Manage access is redesigned to match the rest of the app: a header card with the item, a filled Invite button next to Create link, separate People and groups and Links sections with round icons, and the link type, password and expiry shown under each link. Actions no longer flash a full-screen spinner (a thin bar shows instead), and the Invite and Create link screens follow the same style.

### Fixed

- Searching for people or groups to invite showed no results in debug builds because of a `setState` returning a Future.
- The revoke confirmation and the role choice no longer open while the page is already greyed out as busy.

## [2026.50.1] - 2026-12-09

### Added

- Update check on Android: at launch Arche looks for a newer release on the project's GitHub page and, once per new version, offers it in a dialog. A new Updates section in Settings checks on demand, shows the release notes, downloads the APK, verifies its SHA-256 and opens the system installer (Android first asks you to allow Arche to install apps). The launch check can be turned off in Settings.

### Changed

- The logo colors (cyan, green, navy) are now used across the app: the light theme's accent is a darker cyan instead of blue, and the main actions (add, clear tasks, restore) use the logo gradient with navy icons.
- One UI floating navigation is now the default. The bar and its buttons take the top bar's color, lose their shadow, and the bar is more translucent.
- Less space under the wordmark, and the selected tab pill is evenly spaced from the bar's edge.
- The app icon's cloud is about 5 % smaller.

## [2026.49.22] - 2026-12-06

### Changed

- Faster start: the last known folder content, the profile picture, thumbnails and space illustrations are now shown immediately from a disk cache while the server is asked in the background, instead of appearing after two network round trips. The cache keys carry the file's etag, so a thumbnail never goes stale, and it is bounded to 96 MB (cleared with Settings → Cache).
- Bottom drawers: the handle stays fixed at the top while the content scrolls, the drawer grows with its content up to the full screen height before it scrolls, and it can be dragged down to close. It can now reach the very top of the screen (the handle stays below the status bar) and its top corners become square when it does.
- PDF reader: pages are now rendered at the size of the screen instead of 200 dpi. On a 50-page document of full-resolution photos a page took 29 MB (and reserved ~90 MB while rendering, out of a 100 MB budget, so pages were rendered one at a time and evicted at once); it now takes 7 MB, and the cache holds about 20 pages, so scrolling back no longer re-renders them, the page position is saved once scrolling pauses, and scrolling no longer rebuilds the viewer.

## [2026.49.21] - 2026-12-06

### Changed

- Rework the file menu (the ⋮ button): one drawer with a large preview, the name and the size and date on top, then grouped actions: Share and Manage access, an Available offline switch, Favorite, Save to device, Rename, Duplicate, Move, Open in… and Version history, and Delete in red at the bottom. The old Share and More actions sub-menus are gone; creating a sharing link is now done from Manage access.
- In multi-select mode, the selection checkbox is now on the right of each row (top right of the tile in grid view).
- Profile picture: add a hairline outline, and move the status dot lower on the circle and make it a little bigger.
- Give the wordmark and the profile picture the same side margin (17.5 dp), and center the profile picture above the toolbar's last button and the row action buttons.

### Fixed

- Opening a folder no longer flashes a highlight on the entry that takes the place of the one you tapped.

## [2026.49.20] - 2026-12-06

### Changed

- Give the One UI navigation pill, the search and add buttons, and the selection and clear-tasks buttons the same 48 dp size, with a light translucent, blurred glass background.
- Trash: the select-all control is now a floating button at the bottom right, next to Restore and Delete.
- Search: the panel grows with its results up to the space left above the keyboard, and validating with the keyboard's search key keeps the results open (the keyboard just hides).

## [2026.49.19] - 2026-12-06

### Changed

- Remove the divider under the page header and tighten the side margins in grid view.
- In multi-select mode, replace the row of action chips with a temporary actions button above the search and add buttons, shown once something is selected.
- Keep the One UI bottom bar the same size on every page by reserving the space of the search and add buttons.
- Rework the Trash: the select-all control is now a button in the app bar, and Restore and Delete sit on a single row at the bottom of the screen, only while something is selected. Deleting still asks for confirmation. The empty-trash button is gone: select all, then delete.

### Fixed

- Show the account's real profile photo in the accounts menu, and align the name, server and check mark properly.

## [2026.49.18] - 2026-12-06

### Added

- Add a Navigation bar setting (Appearance) to choose between the Material bar and a floating One UI style pill with icons only. The One UI bar has two layouts: the search and add buttons next to the bar, or above a full-width bar.

### Changed

- Make the closed README preview a bit shorter, and build only the head of long READMEs while they are closed.
- Start faster by loading the saved settings and translations in parallel, and decode the avatar at its displayed size.

### Fixed

- Open big folders without freezing the screen: the folder listing is now parsed and its cache decoded off the UI thread, the files are sorted once per refresh instead of three times, and the listing no longer waits for its cache to be written.
- Reserve the README's space while it loads and keep recently opened READMEs in memory, so opening a folder no longer makes the file list jump when the README appears.
- Fade the closed README preview out to transparent, so no ghost box or half-hidden line shows at its bottom edge.
- Keep the README's floating Show less button above the bottom navigation bar.
- Make the floating Show less button settle into place at the exact moment the README's own button scrolls into view, instead of one frame late.

## [2026.49.17] - 2026-12-05

### Changed

- Fade the divider under the page header in as the page scrolls when a folder shows a README, instead of showing it at rest.
- Float the README's Show less button at the bottom of the screen while a long README is expanded, and attach it to the README once its end is reached. Collapsing now scrolls back to the top.

### Fixed

- Fix a thin line of README text showing under the faded README preview.

## [2026.49.16] - 2026-12-05

### Added

- Add a Select all / Select none button to the Trash.

### Changed

- Remove the arrow from the app icon and shrink the cloud by 5%.
- Keep a fixed divider under the page header so it stays visible while scrolling, and hide it when a page has no items.
- Round the corners of the groups in Settings.
- Align the ARCHE wordmark, the page title and the README title on the same edge.

### Fixed

- Fix the README fade being cut off in the middle of a line.
- Fix the search panel opening tall and shrinking when the keyboard appeared; it now grows from the top, and "Type to search" is gone.
- Close the search with a single Back press instead of two.
- Fix the home screen staying stretched after returning to the app with the keyboard open.
- Fix the previously selected filter staying highlighted for a moment when switching filters.

## [2026.49.15] - 2026-12-05

### Added

- Show each Arche space in the Android file picker and Files app, like other storage providers. Browse, open, create, rename, move, copy, delete and drop files there; files that are not on the phone yet are downloaded when opened, and edits made by other apps are uploaded in the background with conflict copies instead of overwrites.
- Add a Settings option to hide Arche from the Files app. It is also hidden while the app lock is on.

### Changed

- Tint the file-type tiles in dark mode instead of using light pastels.
- Refresh the app icon (a cloud with an upload arrow, with a themed monochrome variant) and the light and dark colors: deep navy with neon cyan in dark mode, soft blue-white with a strong blue accent in light mode.

### Fixed

- Fix direct downloads and exports that left empty files on Android: the chosen document can no longer be reopened by path, so data is now streamed to it natively, and a failed download removes the empty file it created.

## [2026.49.14] - 2026-12-04

### Changed

- Sort numbered file and folder names naturally and list destination folders alphabetically.
- Open newly created folders directly in Files and in the destination picker.
- Use compact icon filters in Shares, Favorites and Tasks, and full-width lists in Shares and Tasks.
- Preload neighboring photos so they are ready to display when swiping.

## [2026.49.13] - 2026-12-04

### Changed

- Rename the Transfers tab to Tasks.

### Fixed

- Track each ZIP extraction as one task from download to publication, with overall progress and options to minimize or cancel.
- Keep minimized extractions running in the background and reopen their progress from Tasks.

## [2026.49.12] - 2026-12-04

### Added

- Add German, Spanish, Italian, Dutch and European Portuguese interface translations while keeping documentation in English.
- Add a seven-language static presentation website for GitHub Pages with local assets and a validated deployment workflow.
- Show Arche’s interface in the README and website using screenshots generated with fictional accounts and files.

### Fixed

- Choose the Android download destination before starting the network request and stream directly into it without a full internal copy.
- Show direct-download progress, completion and failure in Android notifications.
- Add separate Android notification channels for downloads, transfers and background synchronization, with a shortcut from Settings.
- Use a keyboard-safe dialog for new folders and allow folder creation inside the destination picker.
- Group extracted archives into one transfer and one notification with aggregate progress.
- Paginate transfers in batches of 50 and move completed-transfer cleanup into a floating action.

## [2026.49.11] - 2026-12-04

### Fixed

- Skip the destination-account step for Android shares when only one account is configured.
- Reduce collapsed README previews to 24 percent of the screen height and lower the Show more action slightly.
- Reduce launcher artwork by 4 percent and enlarge its leaf by 25 percent while preserving the original vector geometry.
- Remove folder breadcrumbs while preserving folder navigation and system back behavior.
- Toggle the reading interface with a tap on the document and remove fullscreen buttons from document readers.
- Simplify file menus with one download action, grouped sharing options and an advanced-actions submenu.
- Extract ZIP archives into a chosen destination with their folder structure, queued uploads and path-traversal protections.

## [2026.49.10] - 2026-12-04

### Fixed

- Reuse the existing Android task for every launch and share instead of stacking duplicate Arche instances.
- Keep incoming shares pending until account initialization finishes, and retry them when the app resumes so the destination assistant opens reliably.

## [2026.49.9] - 2026-12-04

### Fixed

- Open the account and destination pickers for Android shares, including ClipData-based files, with visible preparation progress.
- Restore GitHub publication with the existing Forgejo repository variable while continuing to prefer CI secrets.

## [2026.49.8] - 2026-12-04

### Fixed

- Apply public-link password changes in a fail-safe order and prevent partially exposed permission updates.
- Block external Markdown images by default and add an explicit setting to enable them.
- Hide application content from the iOS app switcher with a native privacy screen.
- Bound thumbnail memory with a 64 MiB LRU cache and serialize audio queue loading.
- Limit incoming Android shares to 50 files and 2 GiB in total, with cleanup after failed imports.
- Strengthen secondary-text contrast and increase compact controls to at least 44 dp touch targets.
- Place a borderless README preview above breadcrumbs, fade it at 30 percent of the screen height and expand it with a centered text action.
- Tighten the shared header and title spacing so every page starts higher with less empty space.
- Remove the redundant back button beside page titles while preserving system back navigation.
- Keep the search overlay content-sized and animate keyboard adjustments smoothly.
- Keep lists and thumbnails stable during folder and tab navigation, without blank frames or whole-page fades.
- Center the launcher artwork from its trimmed bounds and reduce its size by another ten percent.
- Remove action-sheet and account-list dividers, and round the account selector.

### Security

- Update Kotlin to 2.4.20 to address CVE-2026-53914 in the build toolchain.
- Pin CI actions and the Gradle distribution by immutable hashes and require the publication token from CI secrets.

### Changed

- Run formatting, static analysis and unit/widget tests on pushes to main and pull requests.
- Include the maintenance scripts in the public source export.

## [2026.49.7] - 2026-12-03

### Fixed

- Narrow the launcher folder slightly and reduce its overall size by another ten percent.
- Align file and space counts with the shared 16 px page gutter used by titles and search results.
- Restore 16 px side margins around the tile grid while keeping lists full width.
- Align the trailing toolbar icon with the avatar edge without shrinking its touch target.
- Distinguish used storage from a real quota when OpenCloud provides no total limit.

### Changed

- Move account management, space creation and storage details from the profile sheet into Settings.
- Manage and switch accounts directly within Settings instead of reopening the profile sheet.
- Simplify the search overlay, remove its header divider and clarify default-app choices with explanatory descriptions.
- Restore rounded corners on grid tiles while keeping full-width lists square.
- Add immersive full-screen reading with an exit control and use the full available width for image previews.

## [2026.49.6] - 2026-12-03

### Fixed

- Reduce launcher icon zoom and strengthen the green contrast while preserving the original logo.
- Keep the wordmark and tab titles stable during folder navigation, place Back beside the title, remove tool-group backgrounds and hide loading bars.

## [2026.49.5] - 2026-12-03

### Fixed

- Prevent the release APK asset check from stopping the archive listing before it finishes.

## [2026.49.4] - 2026-12-03

### Added

- Bundle the changelog in the application and display it in About above the OpenCloud link.
- Hide dotfiles by default, with an optional setting to show them across file views and search.
- Add the original folder-and-leaf branding to Android and iOS launcher icons, including Android adaptive icons.

### Changed

- Keep main-page titles and filters visible during scrolling and use full-width, square file panels.
- Place Search beside Add, reduce and align the profile avatar, and refine filter backgrounds.

## [2026.49.3] - 2026-12-03

### Changed

- Align the complete interface with the v17 mobile prototype, including navigation, file layouts, filters, search, account menus, bottom sheets and readers.
- Match the prototype's compact-width geometry, controls, animations, French date labels and file metadata while preserving OpenCloud functionality.

## [2026.49.2] - 2026-12-03

### Fixed

- Open the sign-in form immediately when no account is configured.
- Restore the Android return from browser-based OpenCloud sign-in and show clearer authorization errors.

## [2026.49.1] - 2026-12-02

### Added

- Android client for OpenCloud with account switching, files, spaces, shares and favorites.
- Integrated document and media readers, Markdown contents and a UTF-8 text editor.
- Persistent transfers, offline files and folders, and conflict handling for text edits.
- Public sharing links with configurable permissions, passwords and expiration.
- Signed Android releases built by Forgejo and published on GitHub.
