# Xgram feature parity roadmap

This roadmap tracks real application behavior, not placeholder buttons. Calls, bots, and two-step verification are intentionally deferred by the product owner.

## Already present in the current application (verified in source)
- [x] Email/password authentication flows and password reset
- [x] Direct chats, groups, channels, contacts and profile pages
- [x] Realtime messages, typing/recording indicators, online presence and read receipts
- [x] Text messages, replies, edits, soft deletion, pin/unpin and emoji reactions
- [x] File, image, video and audio attachments; voice-note recording
- [x] Group member management and owner/admin/member roles
- [x] Chat filters, unread counts, pin, mute and archive
- [x] Saved Messages destination and message multi-select/copy
- [x] Image viewer with pinch zoom and gallery navigation

## Remaining work
- [x] Forward one or multiple messages to another chat, including text and existing attachment references (sender attribution is included in forwarded text)
- [ ] Delete-for-me vs delete-for-everyone with per-user message visibility
- [x] Multi-message forwarding and bulk deletion of messages sent by the current user
- [ ] Full channel publishing, subscriber management, public/private discovery and view counts
- [ ] Group invite links, join requests, member removal and granular permission enforcement
- [ ] Global search across users, chats, messages, channels and files (cross-chat message search is now available from the sidebar; people/files discovery remains)
- [ ] Media/files browser pagination and filters (a per-chat shared media/files browser is now available; pagination and advanced filters remain)
- [ ] Reliable upload progress, cancellation, retry and resumable uploads
- [ ] Persistent notification preferences, per-chat mute schedules and service-worker push (background browser notifications are now shown for incoming messages when the app tab is hidden; muted chats are respected)
- [ ] Privacy controls for phone, profile photo, last seen and blocked users
- [ ] Active-session management and login history
- [ ] Message pagination/virtualization and performance testing on large chats
- [ ] PWA installability and offline shell verification
- [ ] Accessibility, keyboard navigation, localization and mobile regression testing

## Deferred by request
- [ ] Voice/video calling improvements and production WebRTC reliability
- [ ] Bots and bot API
- [ ] Two-step verification

## Release gates
- [ ] Verify every Supabase migration is applied to the connected project
- [ ] Review RLS policies and storage access for every new data path
- [ ] Run lint, type-check and production build in GitHub Actions
- [ ] Test with two real accounts on mobile and desktop
- [ ] Confirm existing users, messages, groups, channels and storage objects remain intact

Never put Supabase service-role keys or private credentials in the public repository.