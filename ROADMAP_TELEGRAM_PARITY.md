# Xgram — full Telegram parity inventory

This is the complete requested capability inventory. Nothing in the request is intentionally dropped.
A checkbox means the capability has been implemented and verified in the application, not merely designed.
- [x] Implemented in the current application code.
- [~] Partially implemented, or code is present but still requires Supabase migration/service configuration and real-account verification.
- [ ] Not implemented yet.

## 1. Account and profile
- [~] Email/password sign-up, sign-in and password reset (phone-number sign-in is not implemented).
- [ ] Sign-up and login with phone number; SMS verification codes.
- [ ] QR-code sign-in; passkeys.
- [ ] Multiple accounts in one client.
- [~] Display name, username, profile photo, bio, verified mark and online/last-seen status.
- [ ] First name/last name split, profile video, personal link, birthday, emoji status and profile music.
- [ ] Device/session list, change phone number and account deletion.
- [~] Block/unblock controls and abuse/spam reports are connected to new database tables; direct-chat/message/call/storage RLS enforcement and an administrator report-review queue are in code. Apply the block/report migration and deploy the legacy admin server route to use the review queue.
- [~] Privacy controls for last seen, profile photo, bio and phone number; database migration and privacy-aware public profile view are in the repository. Apply the migration before using these controls.

## 2. Private chat and messaging
- [x] Send and receive text messages in realtime.
- [x] Edit messages; reply; forward one or multiple messages; pin/unpin; emoji reactions.
- [x] Copy messages; select multiple messages; bulk-delete messages sent by the current user.
- [~] Delete for everyone uses the existing soft-delete path. A separate per-user Delete for me action, history filtering and RLS migration are now in code; apply `20261208110000_message_hidden_for.sql` and verify on two accounts before marking it complete.
- [x] Composer and renderer support bold, italic, underline, monospace and spoiler formatting.
- [~] HTTP/HTTPS URLs are auto-linked safely in the message renderer; rich link-preview cards are not implemented.
- [ ] Mentions with user suggestions/notifications and hashtags with searchable navigation.
- [~] Scheduled messages, server-side delivery and cancellation are implemented in code with a pg_cron migration; apply and test the migration on Supabase.
- [x] Silent-message marker and suppression of this app's hidden-tab browser notification. This does not suppress operating-system push notifications.
- [ ] View-once messages, disappearing-message timers and auto-delete policies.
- [ ] Translate messages; transcribe voice messages; shared checklists; location and live-location sharing.
- [~] Polls with single/multiple choice and quiz mode with a protected answer key/result RPC. Apply the secure-quiz migration.
- [x] Saved Messages destination.

## 3. Files and media
- [x] Attach images, video, audio and general files (current upload limit: 25 MB).
- [x] Upload percentage from actual browser progress, cancellation, automatic retry and manual retry are implemented in the current client.
- [x] Shared-media browser with All, Photos, Videos, Audio and Files filters.
- [ ] Multi-photo albums, original/uncompressed image mode, quality selection and media compression controls.
- [ ] Internal video/music player with playback speed, subtitles and picture-in-picture.
- [ ] Download manager, automatic media saving, cache/storage manager and resumable transfer.

## 4. Contacts
- [x] Search contacts by display name and username; show profile avatar and verification state.
- [~] Online indicator, subject to the user's last-seen privacy preference.
- [ ] Contact sync with device address book, add/remove favorites, categories and custom groups.
- [ ] Direct-start links, invite contacts and blocked-user management.

## 5. Groups
- [x] Create group; add members; owner/admin/member roles; member list.
- [~] Group name, description, public username, public/private status and member permissions for messages, media, files and links. These controls are backed by the chats table and RLS.
- [ ] Dedicated invite links, expiry/usage limits, join requests and admin approval.
- [ ] Transfer ownership; per-action admin permission matrix; member restrictions, bans and timed mutes.
- [ ] Slow Mode, welcome messages, group rules, bulk moderation, anti-spam and banned-word filters.
- [ ] Admin activity log, group analytics, hidden member list, member tags, Topics/Forum and topic-specific notifications/locking.
- [ ] Group stories.

## 6. Channels
- [x] Create channel and use group/channel member management.
- [~] Public username and admin-only posting policies use existing chat settings.
- [ ] Subscriber-specific tools, channel post editor, scheduled channel publishing, silent posts, signatures and view counters.
- [ ] Linked discussion groups, comments, direct messages to channels, suggested posts and approval/rejection queue.
- [ ] Channel analytics, growth/engagement charts, search across public posts.
- [ ] Monetization, ads, paid content, giveaways, gifts, Boost and channel stories.

## 7. Stories
- [ ] Photo/video story publishing, internal camera and gallery picker.
- [ ] Text, drawing, stickers, emoji, music, links, location, hashtags, polls and questions.
- [ ] Expiry duration and audience controls: public, contacts, close friends and exclusions.
- [ ] Viewer list, replies, reactions, reposting, archiving, albums, profile highlights and Stealth Mode.

## 8. Voice and video calls
- [~] Existing direct audio-call foundations are present; full call experience is not verified.
- [ ] Private video calls, group calls, call links, participant management and scheduling.
- [ ] Camera/microphone/speaker controls, camera switching and noise reduction.
- [ ] Screen sharing with device audio, participant list, raise hand, live reactions and speaker moderation.
- [ ] Consent-aware call recording, group voice chat, channel livestream and RTMP/OBS support.

## 9. Bots and Bot API
- [ ] Bot creation and management, tokens, commands, inline keyboard and interactive buttons.
- [ ] Auto-replies, media/file delivery, group moderation, anti-spam and poll bots.
- [ ] Store/AI/payment bots, inline bots, webhooks and public Bot API.
- [ ] Bot permissions, bot-to-bot communication, automation jobs and developer documentation.

## 10. Mini Apps
- [ ] Embedded apps, full-screen mode, bot connection and direct Mini App links.
- [ ] In-app games, shops, online payments and monthly subscriptions.
- [ ] Xgram-account authentication, developer SDK, rewards/referrals, affiliate and Mini App notifications.

## 11. Security and privacy
- [~] Supabase authentication, RLS and privacy-aware public profile view are present in code. Apply the privacy migration.
- [ ] Transport/security review and end-to-end encryption (E2EE); Secret Chats.
- [ ] App lock, PIN, biometrics, two-step verification, recovery email and passkeys.
- [ ] New-login alerts and active-session management.
- [ ] Auto-delete, forwarding restrictions and privacy controls for phone, profile, online status, calls and group invites.
- [~] Block list, report workflow and direct-chat enforcement are in code; admin review is available through the legacy server-side admin route. Apply migrations before activation.
- [ ] Anti-impersonation controls and connected-app permissions.

## 12. Search
- [~] Search message text across loaded chats.
- [x] Search within a conversation's currently loaded messages.
- [ ] Search users, groups, channels, bots and global public content.
- [ ] Search images/video, files, links, GIFs and stickers.
- [ ] Search filters by date, sender, media type and archived chats.
- [ ] Indexed server-side search with pagination and relevance ranking.

## 13. Conversation management
- [x] Chat pin, mute, archive, unread counts and existing sidebar filters.
- [ ] User-defined folders; personal/work categories; custom sorting.
- [ ] Per-chat notification schedules, custom sounds and per-chat backgrounds.
- [ ] Unread-only view and richer notification controls.

## 14. Stickers and editing tools
- [~] Basic emoji picker.
- [ ] Sticker creation, sticker packs, animated stickers, custom emoji and sticker/GIF search.
- [ ] Image editor, video editor, crop/rotate, filters, text overlay and drawing.
- [ ] Background removal where supported.

## 15. Premium
- [ ] Subscription lifecycle, Premium badge and entitlement enforcement.
- [ ] Higher upload limits, faster downloads and higher usage limits.
- [ ] Voice/video transcription, custom emoji/stickers, extra reactions and chat translation.
- [ ] Advanced story settings, anonymous story viewing, app icons and expanded profile features.
- [ ] Ad removal, group/channel Boost and Premium gifts.

## 16. Stars and digital economy
- [ ] Stars wallet, purchase/receive/send and transaction history.
- [ ] Stars payments for bots and Mini Apps; paid content, paid reactions and paid messages.
- [ ] Channel monetization, gifts, gift upgrades/trading, advertising and affiliate rewards.

## 17. Settings and appearance
- [x] Light, dark and system theme; Liquid Glass/blur styling.
- [~] English, Persian and Arabic language options and RTL support; localization needs a full pass.
- [~] Privacy controls for last seen, profile photo, bio and phone are in code and require the Supabase migration.
- [ ] User-created themes, accent/background editor, font size, bubble shape and animation controls.
- [ ] Notification matrix, automatic downloads, cache manager, proxy settings (SOCKS5/MTProto), network usage and call quality.

## 18. Multi-device
- [~] Web client with messages stored in Supabase and synchronized through realtime.
- [ ] Native Android, iOS, Windows, macOS and Linux apps.
- [ ] Contact/media/download synchronization and smartwatch support.
- [ ] Session management and per-device controls.

## 19. AI
- [ ] AI assistant; conversation/channel-post summaries; smart translation.
- [ ] Text correction, rewriting and suggested replies.
- [ ] Speech-to-text, text-to-speech and AI spam detection.
- [ ] AI group moderation, custom assistants and semantic search.

## 20. Administration and developer platform
- [~] Existing admin console, role-aware server functions, audit/security foundation and admin tooling; a user-report review queue and reports route have been added to the legacy admin surface.
- [ ] Full moderation queue for reports/messages, bot management, subscriptions, payments and advertising.
- [ ] Server-wide analytics, logs, access control, API rate limits and anti-bot/anti-spam.
- [ ] Automated backups, tested restoration, infrastructure monitoring and operational alerts.
- [ ] Public developer API, webhooks, SDK and complete API documentation.

## Current implementation notes and release gates
- [x] Real upload progress, cancellation and retry are wired to Supabase Storage in the client.
- [~] Scheduled-message queue, secure quiz answer keys and profile privacy migrations are committed under `supabase/migrations/`; they are not applied by the GitHub Pages deployment workflow.
- [ ] Apply all pending SQL migrations to the connected Supabase project and verify pg_cron is available for scheduled delivery.
- [ ] Run lint, type-check and production build; fix all failures.
- [ ] Test with at least two real accounts on mobile and desktop, including privacy, quiz votes, scheduled delivery and cancellation.
- [ ] Verify RLS, Storage policies and no disclosure of private profile or quiz-answer data.
- [ ] Confirm existing users, messages, groups, channels and stored files remain intact.

Never put Supabase service-role keys or private credentials in the public repository.


## Delivery sequence — do not drop requested capabilities

This sequence organizes delivery; it does not remove any item from the inventory above or the full request.

1. **Foundation and safety gates:** apply and verify existing Supabase migrations, review RLS and Storage access, add regression tests, verify two-account behavior, and ensure backup/restore procedures before expanding privileged features.
2. **Core account and messaging completion:** phone/SMS sign-in (after an SMS provider is configured), account/session management, delete-for-me semantics, mentions, link previews, disappearing/view-once messages, location sharing, translation/transcription integrations, media albums and robust downloads.
3. **Groups and channels:** invite links and join requests, granular admin permissions, timed restrictions, moderation, Topics/Forum, channel discussion/comments, analytics and story publishing.
4. **Stories and communication:** story creation/viewer/privacy/archives, direct video calls, group calls, screen sharing and voice chats. Existing browser audio calling is not a completed video/group-call system.
5. **Developer platform:** bot identities/tokens, permission-scoped Bot API, webhooks, Mini App sandbox/SDK and developer documentation. Never expose bot tokens or privileged keys to the browser.
6. **Premium and digital economy:** entitlement service, verified payment provider, Stars ledger, refunds/disputes, paid media and channel monetization. Do not simulate balances or payments.
7. **AI and cross-platform:** provider-backed AI features with rate limits/privacy controls, semantic search, native clients and device/session synchronization.
8. **Operations and quality:** admin review queues, observability, rate limits, anti-abuse, scheduled backups, restore drills, accessibility, localization and mobile/desktop regression coverage.

### External service gates (must be configured before production claims)

- Phone/SMS verification requires a Supabase-supported phone auth configuration and a real SMS provider/template.
- Reliable WebRTC across restrictive networks requires deployed TURN infrastructure and secured credentials; browser STUN-only connectivity is not sufficient for a production guarantee.
- Push notifications require a real push delivery path and user permission; hidden-tab browser notifications are not operating-system push.
- Transcription, translation and AI features require a selected provider, server-side secret storage, privacy/retention policy and usage limits.
- Payments, Premium, Stars, paid content and creator payouts require a supported payment/ledger provider, webhook signature verification and reconciliation.
- Scheduled delivery requires the committed database migration to be applied and the database scheduler/cron extension to be configured and monitored.
- E2EE and Secret Chats require a reviewed cryptographic protocol, key lifecycle, multi-device design and independent security review; ordinary TLS/Supabase transport is not E2EE.

### Release rule

A feature is not marked complete because its screen or button exists. It is complete only after: database changes are applied; server-side authorization is verified; success, failure and retry paths are tested; the feature is exercised by at least two accounts; and mobile/desktop builds pass. If an external service is not configured, keep the feature explicitly marked partial or blocked.
