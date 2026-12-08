# Xgram feature parity roadmap

This roadmap tracks implemented application behavior, not placeholder buttons.

## Already present
- [x] Email/password authentication and password reset
- [x] Direct chats, groups, channels, contacts and profile pages
- [x] Realtime messages, typing/recording indicators, online presence and read receipts
- [x] Text messages, replies, edits, soft deletion, pin/unpin and emoji reactions
- [x] File, image, video and audio attachments; voice-note recording
- [x] Group member management and owner/admin/member roles
- [x] Chat filters, unread counts, pin, mute and archive
- [x] Saved Messages destination and message multi-select/copy
- [x] Image viewer with pinch zoom and gallery navigation
- [x] Message forwarding, multi-message forwarding and bulk deletion of own messages
- [x] Cross-chat message search (message content)
- [x] Per-chat shared media/files browser (currently based on loaded messages)
- [x] Browser notifications for incoming messages while the app tab is hidden
- [x] Poll creation and voting (public votes, single or multiple choice)
- [x] Liquid Glass appearance mode; refined glass material for message bubbles, menus and chat surfaces

## Next implementation phases
- [ ] Scheduled messages with reliable server-side delivery and cancellation
- [ ] Silent messages and per-chat notification controls
- [ ] Delete-for-me vs delete-for-everyone with per-user message visibility
- [ ] Channel publishing tools, subscriber management and post view counts
- [ ] Channel/group admin permission matrix and moderation controls
- [ ] Quiz polls with correct-answer mode and results
- [ ] Media browser pagination, type filters and date filters
- [ ] Upload progress, cancellation, retry and resumable uploads
- [ ] Privacy controls for phone, profile photo, last seen and blocked users
- [ ] Global search across users, chats, messages, channels and files
- [ ] Message pagination/virtualization and performance testing on large chats
- [ ] PWA installability, offline shell and push-notification verification
- [ ] Accessibility, keyboard navigation, localization and mobile regression testing

## Explicitly excluded for this phase
- [ ] Active-session management and login history
- [ ] Invite links and join requests
- [ ] Voice/video calling improvements
- [ ] Bots and bot API
- [ ] Two-step verification

## Release gates
- [ ] Verify every Supabase migration is applied to the connected project
- [ ] Review RLS policies and storage access for every new data path
- [ ] Run lint, type-check and production build in GitHub Actions
- [ ] Test with two real accounts on mobile and desktop
- [ ] Confirm existing users, messages, groups, channels and storage objects remain intact

Never put Supabase service-role keys or private credentials in the public repository.
