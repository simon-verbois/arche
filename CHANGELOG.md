# Changelog

## [Unreleased]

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
