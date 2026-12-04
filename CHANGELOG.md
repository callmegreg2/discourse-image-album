# Changelog

All notable changes to the **Discourse Image Album** plugin will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.15-alpha] - 2026-12-04

### Security
- **Upload & Post Authorization (`AccessControl`)**: Verified `Guardian` visibility for `upload_id`, `post_id`, `source_post_id`, and `source_topic_id` across `ItemsController` (`create`, `save_from_post`, `check`) and `ZipExporter`, blocking enumeration or ZIP exfiltration of private message, restricted category, non-image, and unposted uploads.
- **URL Validation & Markdown Injection Defense**: Enforced HTTP/HTTPS scheme checks, private/loopback IP blocking (`IPAddr`), max URL length (2048 chars), and URL/alt-text sanitization in `markdown_syntax`.
- **CSRF-Protected Download Token Flow**: Added `POST /albums/:id/prepare-download` issuing short-lived single-use cache tokens required by `GET /albums/:id/download` (eliminating cross-site `GET` ZIP DoS and supporting subfolder `Discourse.base_path` installs).
- **Rate Limiting & Staff Audit Logging**: Added rate limiters on album creation/deletion, item addition, status checks, and bulk operations; logged quota override changes via `StaffActionLogger`.

### Quota & Rule Enforcement
- **Enforced Missing Settings & Limits**: Enforced `image_album_allow_sub_albums` on both backend and UI, `image_album_allow_external_hotlinks` in `ItemsController#create`, and `image_album_max_bulk_selection` in `ItemsController#destroy_multiple`.
- **Race-Condition & Subtree Depth Fixes**: Added user row locking (`with_lock`) during album/item writes, counted incoming file sizes against `max_disk_mb`, fixed admin cross-owner `user_id` mismatches, validated descendant subtree height when reparenting albums, honored `"Always Deny"` download overrides for staff, and blocked suspended/silenced users.

### Performance & Discourse Compatibility
- **Fixed `ActiveStorage::Filename` Crash**: Replaced missing Rails ActiveStorage constant in `AlbumsController#download` with Discourse's `FileHelper.sanitize_filename`.
- **ZIP Exporter FD & Memory Hardening**: Closed `Discourse.store.download` file handles cleanly in `ensure` blocks, enforced single-file size limits prior to reading, verified downloaded image magic bytes via `FastImage`, and bounded filenames.
- **Eliminated Remaining N+1 & GET Resize Overhead**: Precomputed album tree depths in memory in `AlbumsController#index`, made thumbnail resolution strictly read-only during `GET /items`, added a PostgreSQL functional `md5(image_url)` index migration, and sped up large album deletion.
- **Modern Discourse Frontend Alignment**: Replaced unimported truth-helper globals (`eq`, `gt`, `not`, `or`) with Glimmer getters and `@ember/modifier` `on`, fixed pagination start/end counters, protected `.d-image-grid` and `.onebox` DOM structures in `decorateCookedElement`, and removed dead Magnific Popup CSS.

## [0.1.13-alpha] - 2026-11-07

### Fixed
- **Album Listing 500 Error**: Resolved Internal Server Error during `GET /image-album/albums` caused by an unsupported `instance_options` call in `ImageAlbumSerializer`. Simplified sub-album count resolution to use native ActiveRecord `collection.size`, maintaining N+1 query elimination safely across Discourse versions.

## [0.1.12-alpha] - 2026-11-07

### Security
- **ZIP Export Denial-of-Service Hardening**: Added maximum export limits (500 images, 500 MB uncompressed limit) and rate limiting (5 exports per hour per user with staff bypass) to prevent server resource exhaustion.
- **SSRF Safe Fetching**: Replaced unverified direct HTTP download in ZIP export with Discourse's `FileHelper.download` and `FinalDestination` address validation, rejecting private and loopback IP ranges.
- **Admin Parameter Filtering**: Applied strong parameter permits (`max_images`, `max_disk_mb`, `can_download_zip`) to the administrative quota overrides endpoint.

### Performance
- **Eliminated N+1 Serialization Queries**: Preloaded sub-albums and utilized single-query grouped counts for `sub_albums_count` calculations across album listings.
- **URL Cooking & Thumbnail Memoization**: Memoized `url`, `thumb_url`, and optimized image lookups per record lifecycle to avoid redundant regex operations and duplicate thumbnail queries.
- **Batched Bulk Operations**: Optimized bulk image move operations to execute via a single `update_all` query rather than individual updates.

### Integrity & Discourse Separation
- **Strict User Isolation in Moves**: Prevented moving photos across albums owned by different accounts, enforcing strict quota boundaries.
- **Orphan Cleanup on User Deletion**: Registered a `user_destroyed` event listener to cleanly remove albums, items, and quota overrides when a Discourse account is deleted.
- **Expanded Test Coverage**: Added specs verifying IDOR prevention, download export caps, N+1 query prevention, and cross-user move protections.

## [0.1.11-alpha] - 2026-11-07

### Added
- **Save Own Posted Images**: Enabled the "Add to album" star button on user's own forum post images, allowing members to organize their own photos into their albums after posting.
- **Existing Album Status Notice**: The save-to-album dialog now identifies if the selected image is already saved in your albums and displays an informative notice ("This image is already in album X."), as well as in feedback alerts when saving duplicates.

## [0.1.10-alpha] - 2026-11-02

### Added
- **Album Rename Action**: Added a rename button (`pencil` icon) to the active album breadcrumbs toolbar, allowing users to rename any album inline with instant validation, keyboard shortcuts (Enter to save, Escape to cancel), and backend synchronization.

### Changed
- **Album Selection Background Styling**: Replaced the dull gray sidebar and drawer background with clean white theme surfaces (`var(--secondary)`), and styled selected albums with prominent theme accent highlighting (`var(--tertiary)`) for clear visual contrast on both desktop and mobile.

## [0.1.9-alpha] - 2026-11-02

### Fixed
- **Mobile Modal Layout & Viewport Centering**: Scoped desktop modal width constraints strictly to desktop viewports (`@media (min-width: 768px)`), fixing an issue where the mobile modal could become constrained and offset to the left. Mobile viewports now cleanly expand to 100vw edge-to-edge.

### Changed
- **Mobile Thumbnail Size Maximization**: Increased the size of mobile thumbnails while maintaining the 4-column layout by minimizing outer border spacing and card padding right to the screen edge.

## [0.1.8-alpha] - 2026-11-02

### Changed
- **Desktop Gallery Grid (5+ Columns Guaranteed)**: Enforced a minimum of 5 columns on desktop gallery views, widening modal container space (`max-width: 1100px`) and streamlining sidebar dimensions to guarantee crisp, well-proportioned thumbnails across all desktop display resolutions.
- **Desktop Quick Eye Removed**: Removed the floating eye icon on desktop photo cards in favor of a clean card aesthetic and the press-and-hold preview gesture.
- **Mobile Quick Eye Retained**: Maintained the quick eye button exclusively on mobile touch viewports for fast one-tap inspection alongside the 4-column edge-to-edge layout.

## [0.1.7-alpha] - 2026-11-02

### Added
- **Hold-to-Preview Enlarged Overlay**: Long-press on mobile touch or press-and-hold on desktop over any photo in the album to display an enlarged high-resolution preview dialog. Inspect fine details, view dimensions, toggle selection, or insert directly into post without leaving preview.
- **Quick Preview Action**: Added an eye icon button on each photo card for an instant single-click preview alternative.

### Changed
- **Gallery Grid Sizing & Density**:
  - Desktop thumbnail grid resized to dynamic columns (`minmax(130px, 1fr)`) with 10px spacing for clarity.
  - Mobile layout updated to 4 columns edge-to-edge with 3px spacing, matching native gallery applications and making photos significantly clearer.

## [0.1.6-alpha] - 2026-11-02

### Added
- **Always-Visible Star Button on Forum Images**: Replaced hover-dependent floating bookmark with an always-visible circular star button (`d-icon-star`) directly on topic images, eliminating the need to long-press or dismiss context menus on mobile devices.
- **Dense High-Capacity Gallery Grid**:
  - Desktop layout increased to **6 columns per row**.
  - Mobile layout increased to **5 columns per row** with optimized touch targets and compact indicators.
  - Mobile album sidebar automatically adapts into a horizontal scrolling drawer to maximize screen real estate for photos.

### Changed
- **Own-Image Exclusion**: The "Add to album" star button now automatically excludes images in the current user's own posts, appearing exclusively on other members' photos.

## [0.1.5-alpha] - 2026-11-02

### Fixed
- **S3 & Cloudflare R2 URL Cooking (400 Bad Request Fix)**: Resolved 400 Bad Request errors on Cloudflare R2 / S3 storage endpoints by routing URLs through `UrlHelper.cook_url`, `Discourse.store.cdn_url`, and applying configured S3 CDN domains (`s3_cdn_url`).
- **Private S3/R2 Delivery Fallback**: Added fallback to Discourse's internal `upload.short_path` when accessing private Cloudflare R2 buckets without a CDN, ensuring images are safely delivered via Discourse's upload controller.
- **Client Thumbnail Preservation**: `SaveToAlbumModal` now sends the currently visible post thumbnail URL on save, ensuring instant fallback preview availability.
- **Image Error Auto-Recovery**: Photo grid images automatically attempt to fallback to the full image URL if a thumbnail fails to load.

### Added
- **Discourse Optimized Image Thumbnails**: Photo album grid now leverages Discourse's native optimized image derivatives (`upload.optimized_images`) instead of loading heavy raw originals, dramatically speeding up album viewing and saving bandwidth.

## [0.1.4-alpha] - 2026-11-02

### Fixed
- **Photo Grid Glimmer Render Fix**: Fixed `TypeError: Method Set.prototype.has called on incompatible receiver undefined` by binding selection check to component action `isItemSelected` instead of detached template helper execution.
- **Composer Markdown Insertion Fallback**: Added fallback to `composer.model` reply attribute to ensure images are always inserted into posts even if the toolbar event context is lost.

### Added
- **Double-Click Quick Insert**: Users can now double-click any photo card in composer mode to immediately insert it into their topic.

## [0.1.3-alpha] - 2026-11-02

### Fixed
- **Bootstrap / Migration Fix**: Resolved `bundle exec rake db:migrate` failure during container rebuild caused by duplicate engine mounting and invalid application-level route drawing.
- **Engine Route Loading**: Guaranteed proper initialization of `DiscourseImageAlbum::Engine.routes` within Discourse's standard `after_initialize` lifecycle.

## [0.1.2-alpha] - 2026-11-02

### Fixed
- **Rails Engine & Routing Resolution (404 Fix)**: Fixed 404 errors on `/image-album/quota`, `/image-album/albums`, and API endpoints by declaring the Rails engine at plugin load time and adding direct application-level route scoping.
- **Modal Button I18n Labels**: Resolved `[en.Save]`, `[en.Cancel]`, `[en.Create]`, and missing translation keys by binding explicit namespaced localization keys on all modal actions and placeholders.

### Changed
- **Composer Button Positioning**: Moved the "Photo album" button to the right side of the Emoji button in both toolbar configuration and DOM rendering.
- **Button Hover Title**: Shortened hover tooltip text to "Photo album" (localized per user language).

## [0.1.1-alpha] - 2026-11-02

### Fixed
- **Bootbox Dependency Resolution**: Removed legacy `bootbox` module dependency that caused plugin asset bundle evaluation failure on modern Discourse instances.

### Changed
- **Composer Button Placement**: Positioned the "Saved Photos" toolbar button directly next to the emoji button on the main toolbar row, with permanent visibility rules to prevent collapsing into the options popup menu.

### Added
- **Admin User Details UI Connector**: Added a native `admin-user-details` panel on user admin profiles (`/admin/users/:id/:username`) allowing forum administrators to configure custom per-user image limits, disk space quotas, and ZIP download permissions.

## [0.1.0-alpha] - 2026-11-02

### Added
- **Composer Integration**: Dedicated toolbar button to open saved photo albums and insert one or multiple photos directly into topics.
- **Max Post Image Enforcement**: Automatically validates against Discourse's `max_images_per_post` setting when inserting images.
- **1-Click Photo Saving ("Add to album")**: Non-intrusive floating bookmark button on forum post images and lightbox viewer, preserving native click-to-expand lightbox behavior.
- **Sub-Albums & Hierarchy**: Support for nested sub-albums with depth validation and circular reference protection.
- **High-Capacity Scalability**: Optimized database schema with indexing and pagination designed to handle 5,000+ photos per album effortlessly.
- **Bulk Operations**: Multi-selection for bulk insertion into posts, moving between albums, and bulk deletion with counter cache synchronization.
- **Whole Album ZIP Download**: Export and download entire albums as compressed ZIP archives (streaming / tempfile).
- **Privacy Controls**: Albums are private to individual users while accessible to administrators for moderation; posted album photos render publicly in topics.
- **Plentiful Admin Settings**:
  - Global and Trust Level tiered image quotas (TL0 through TL4).
  - Disk storage limit (MB) quota calculation.
  - Sub-album depth and album count limits.
  - Whole album download toggle.
  - Per-user admin override table (`image_album_user_overrides`).
  - External hotlink allowance setting.
- **Discourse Isolation & Upgrade Safety**:
  - Built within namespaced Rails Engine `DiscourseImageAlbum::Engine`.
  - Modern Glimmer `.gjs` DModal dialogs compatible with Discourse 2.8+ through 4.x.
  - Uppercase/lowercase stylesheet routing fallback protection.
- **Full Test Suite**: Model and controller request specs for albums, items, hierarchy, and bulk operations.
