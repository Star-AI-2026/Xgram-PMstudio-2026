# Xgram feature parity roadmap

This roadmap tracks a staged expansion of Xgram. It is not a claim that Telegram's proprietary internals or every feature can be reproduced exactly.

## In progress
- [x] Image viewer: pinch-to-zoom on touch screens, no one-finger image dragging, previous/next navigation across image attachments in the current chat, zoom controls and image counter.
- [ ] Verify image viewer on real mobile devices and run the production build.

## Messaging
- [ ] Reply, edit, delete, forward, pin, reactions and message selection improvements
- [ ] Scheduled and silent messages
- [ ] Polls, quizzes, link previews and richer media captions
- [ ] Drafts, saved messages and chat folders
- [ ] Search filters, shared-media tabs and message jump-to-date

## Groups and channels
- [ ] Group topics and threaded discussions
- [ ] Granular member roles and permissions
- [ ] Invite links, join requests and approval flows
- [ ] Channel scheduling, post analytics and discussion links
- [ ] Moderation tools and audit history

## Media and client experience
- [ ] Full-screen photo/video viewer and media gallery
- [ ] Sticker packs, animated emoji and GIF search
- [ ] File transfer progress, retry and resumable uploads
- [ ] Offline queue, local drafts and reliable cache invalidation
- [ ] Accessibility, keyboard navigation and responsive layout

## Later (explicitly deferred)
- [ ] Voice/video calls
- [ ] Bots and bot platform
- [ ] Two-step verification

## Platform and security
- [ ] Push notifications and multi-device session management
- [ ] Privacy controls and active-session management
- [ ] Rate limiting, abuse controls and security review
- [ ] Database migration review, RLS policy tests and backup strategy
- [ ] End-to-end test suite and performance monitoring

## Delivery rules
- Preserve existing user data and Supabase project configuration.
- Never put service-role keys in browser code or public repository files.
- Keep server-dependent features on a trusted backend/edge runtime; GitHub Pages only hosts the static client.
- Ship changes through a feature branch and pull request, then verify GitHub Actions before merging.