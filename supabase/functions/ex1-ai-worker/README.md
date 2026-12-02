# EX1 Central AI Worker — Safe v1

Status: staged implementation on an isolated feature branch. Not deployed and not scheduled.

## Scope
- Processes only queued tasks assigned to `tester`, `security`, `daily`, or `analytics`.
- Uses Gemini to create a read-only Persian analysis report.
- Does not call tools, mutate application data, touch rooms, change Stars, pay rewards, ban users, publish, or deploy.
- Financial, tournament, account, permission, and other sensitive tasks are excluded from automatic execution and require human review.

## Required server secrets
- `EX1_AI_WORKER_TOKEN`: random high-entropy secret used by the scheduler to authenticate this endpoint.
- `GEMINI_API_KEY`: Gemini API key.
- `GEMINI_MODEL`: optional; defaults to `gemini-3.1-flash-lite`.
- Supabase-provided `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY`.

Never expose any of these values in browser code or logs.

## Database
Apply `supabase/migrations/20261202213000_ex1_ai_worker_safe_v1.sql` only after review. It adds claim metadata and two service-role-only RPCs. The claim RPC uses `FOR UPDATE SKIP LOCKED`, a 10-minute stale-lock recovery, and a 3-attempt ceiling.

## Activation deliberately omitted
No production deployment, Vault secret creation, Cron schedule, or live queue execution is performed by this branch. Those are separate release steps after code review and tests.
