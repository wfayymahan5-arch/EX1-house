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

## Free-tier privacy and limits

The default Gemini model is `gemini-3.1-flash-lite`. Google's current pricing page lists standard text input/output as free of charge on the Free tier, but access and rate limits are limited. Google also states that Free-tier content may be used to improve its products. The worker redacts common emails, phone numbers, UUIDs, JWTs, API keys, and password-like assignments before sending task text, but redaction is not perfect. Do not put personal, confidential, or production secrets into AI task descriptions while using the Free tier.

## Scheduler

The companion workflow `.github/workflows/ex1-ai-worker-scheduler.yml` runs every five minutes (offset from the hour), invokes at most three one-task requests per run, and also supports manual dispatch. This gives a theoretical ceiling of 36 task claims per hour before schedule delays or Gemini rate limits. GitHub scheduled workflows run only from the default branch and can be delayed during high load; this branch will not start the schedule until it is merged to the default branch.

This repository is public, so standard GitHub-hosted runners are free. The scheduler does not require a paid Supabase branch, `pg_net`, or Vault secrets.

Before enabling it, add these repository Actions secrets:
- `EX1_AI_WORKER_URL`: `https://wkyzhqygmppdppvfqtgf.supabase.co/functions/v1/ex1-ai-worker`
- `EX1_AI_WORKER_TOKEN`: same high-entropy token configured in the Edge Function.

Also add `EX1_AI_WORKER_TOKEN` and `GEMINI_API_KEY` to the Supabase Edge Function secrets. Never paste either secret into chat or commit them to Git. The Edge Function must be deployed with JWT verification disabled because it uses its own worker-token authentication header; do not make the URL unauthenticated without that in-function token check.

## Activation deliberately omitted
No production deployment, Vault secret creation, Cron schedule, or live queue execution is performed by this branch. Those are separate release steps after code review and tests.
