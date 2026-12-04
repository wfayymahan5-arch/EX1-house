# EX1 LEGEND — Native parity implementation

## Goal
The Native Player and Native Admin applications must provide the same user-visible capabilities, data rules, permissions, and backend outcomes as the current production WebView application. Visual parity is a separate acceptance criterion: the Native screens should reproduce the current EX1 design system (RTL Persian layout, colors, spacing, typography, cards, room states, navigation, loading/error/empty states).

This is a port, not a second backend. Supabase remains the source of truth. Vercel continues to serve the WebView product and static assets. Native code must use the same authenticated Supabase APIs, RPCs, and Edge Functions; it must never ship a service-role/secret key.

## Baseline audited on 2026-12-04
- Web Player: `app.html` on `main` (2,519 lines; 102 named JS functions).
- Web Admin: `admin.html` on `main` (1,781 lines; 53 named JS functions).
- Android foundation: `integration/android-foundation`, now used as the base for this implementation branch.
- Current Android launcher is still `MainActivity` with WebView.
- Current Compose implementation is launched separately by `NativePreviewActivity`; it is a preview and not the normal launcher.
- Native API client currently contains about 69 functions. Native preview UI currently contains about 24 screen/helper functions. This is not yet feature parity.
- Supabase project is ACTIVE_HEALTHY. Existing production Edge Functions include `manage-team`, `update-profile`, `send-social-message`, `ai-support`, `ai-support-v2`, `analyze-room-results`, `ai-agent-orchestrator`, `ex1-ai-worker`, moderation, account deletion, and admin notification functions. Existing tables include profiles, rooms, teams, room registrations, wallet-related backend objects, stories, social, support, notifications, and moderation.
- No Supabase schema or Edge Function change is required merely to port the client. Backend changes must be justified by a documented missing contract and separately verified.

## Player parity matrix

| Capability | Current Native evidence | Required parity work |
|---|---|---|
| Guest home and room discovery | GuestNativeHome + rooms() | Match web room cards, category filters, sort/status, refresh, empty/error states |
| Sign-in, sign-up, password recovery, session | LoginPanel + Auth API + encrypted Android Keystore session vault | Match all web auth validation, recovery return links, expiry/refresh, sign-out and banned-account flows |
| Room detail | RoomDetailDialog + room detail APIs | Match all detail tabs, capacity, registration cutoff, start/end states, rules, room access, results and evidence |
| Registration | registerForRoom/registerSolo and slots/status APIs | Match exact web registration fields and final-registration-only entry Stars deduction; never implement client-side balance mutation |
| Team management | TeamPreviewPanel + team APIs | Match create/edit/invites/accept/reject/cancel/leave/remove/delete and captain permissions |
| Wallet | WalletPreviewPanel + wallet() | Match balance/history display and error states; all balance mutations remain server-side through the authorized Wallet Agent flows |
| Stories | No matching story UI/API currently identified in Native preview | Owner-authored stories must appear in the same home story rail, support image/video and server-defined expiry; regular users cannot create stories |
| Profile and settings | ProfilePreviewPanel/SettingsPreviewPanel + profile APIs | Match profile fields, avatar/cover uploads and moderation, theme/font preferences, security settings, account deletion and referral data |
| Social / Explore | ExplorePreviewPanel, PublicProfileDialog, social APIs | Match follow requests, approve/reject, block/unblock, mutual contacts, conversations, messaging, reports and profile visibility |
| Ranking / match history | RankingPreviewPanel + ranking APIs | Match filters, hidden owner/God account behavior, points, player stats and match history |
| Notifications | NotificationsPreviewPanel + notification APIs | Match badge, read/unread, delete and refresh; later add Firebase push delivery without replacing in-app notifications |
| Support | SupportPreviewPanel + support APIs | Match FAQ, conversation lifecycle, AI/human handoff, attachments and retry/error behavior |
| Live updates / app updates | No full native equivalent confirmed | Match room and notification refresh semantics, network recovery and update/version notices |

## Admin parity matrix

| Capability | Current Native evidence | Required parity work |
|---|---|---|
| Admin authentication and RBAC | AdminPreviewPanel + server permission APIs | Match owner identity and permission-gated sections; never trust local role flags |
| Overview / metrics | AdminMetricCard and admin snapshot | Match live metrics and loading/empty/error behavior |
| Room management | Snapshot only; full CRUD parity not confirmed | Match room create/edit/archive, category management, media upload/crop, registration rules and all current room settings |
| Registration review | Snapshot only | Match registration queues, approval/rejection reasons, team/solo data and audit outcomes |
| Results and evidence | No complete native review flow confirmed | Match image upload, AI analysis, candidate matching, owner review and result publication |
| Wallet / Stars operations | Read snapshot only | Match read-only audit and permitted owner actions; preserve all server-side mutation restrictions |
| Support queue | No complete native queue confirmed | Match conversations, replies, assignments and status changes |
| AI Center / missions | No complete native UI confirmed | Match agent task submission, queue/history, owner approvals, mission controls, findings and read-only reports |
| Stories administration | No complete native UI confirmed | Match owner-only story creation, media upload and manually selected expiry |
| Notifications | No complete native UI confirmed | Match recipient targeting, preview and send via existing secured Edge Functions |
| User management / moderation | No complete native UI confirmed | Match search, permissions, profile moderation, reports, bans and owner-only decisions |
| Theme / settings | No complete native UI confirmed | Match theme settings and refresh behavior |

## Architecture and implementation rules
1. Keep the two editions separate: Player and Admin. The app ID remains `com.ex1legend.app.player` and `com.ex1legend.app.admin`.
2. Make Native Compose the launcher only after its edition's parity gates pass. Keep the WebView edition available as a reference/fallback until then.
3. Use a layered Android architecture: Compose UI -> ViewModels/StateFlow -> repositories/use cases -> Supabase/Auth/Storage/Edge Function data sources. Avoid embedding network/business logic in composables.
4. Keep Persian RTL and the shared EX1 design tokens as first-class requirements.
5. Use the existing Supabase publishable key and the signed-in user's access token. Never add service-role keys, provider secrets, or private Firebase credentials to the app or repository.
6. Treat Supabase policies/RPCs/Edge Functions as the authority for access control and business rules. Do not reimplement authorization by trusting local state.
7. Stars are virtual EX1 points only. Only the server-authorized Wallet Agent flow may mutate balances: final room registration deduction, or verified prize credit. Room/Rewards agents and Native clients must not directly change balances.
8. Owner-only story creation and owner-only administrative decisions must be enforced server-side, not merely hidden in UI.
9. Keep production WebView pages and current Supabase functions unchanged unless a concrete backend gap is proven. Vercel is not a place to duplicate client-side business logic.
10. No production deployment or public APK release is part of the parity implementation until all checks pass and the owner explicitly approves release.

## Acceptance gates
- Player and Admin screens each have a route-by-route parity checklist against the current WebView pages.
- Every screen has matching loading, success, empty, offline and error states.
- Every write action is tested against the same Supabase RPC/Edge Function contract as WebView.
- Permission-negative tests prove that a player cannot call admin actions and a non-owner cannot create stories or perform owner-only decisions.
- Unit tests cover room registration deadlines, team/solo registration, Stars invariants, role permissions, and data parsing.
- CI builds Player and Admin Native debug APKs; no release APK is published before explicit approval.
- Device smoke tests on a real Android phone cover sign-in, room browsing/detail, registration, profile, wallet read, social, notifications, support, and admin workflows.
