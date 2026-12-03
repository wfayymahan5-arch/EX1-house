import { assert, assertStringIncludes } from "jsr:@std/assert@1";

const migration = await Deno.readTextFile(
  new URL("../../migrations/20261202213000_ex1_ai_worker_safe_v1.sql", import.meta.url),
);

Deno.test("migration has a correctly delimited idempotent DO block", () => {
  assertStringIncludes(migration, "do $$");
  assertStringIncludes(migration, "$$;");
  assert(migration.indexOf("do $$") < migration.indexOf("$$;"));
});

Deno.test("worker RPCs are restricted to service_role", () => {
  assertStringIncludes(migration, "current_setting('role', true)");
  assertStringIncludes(migration, "revoke all on function public.ex1_ai_worker_claim_task(text) from public, anon, authenticated");
  assertStringIncludes(migration, "grant execute on function public.ex1_ai_worker_claim_task(text) to service_role");
  assertStringIncludes(migration, "grant execute on function public.ex1_ai_worker_finish_task(uuid,text,text,text,text,text) to service_role");
});

Deno.test("claim uses bounded retries and concurrent-safe row locking", () => {
  assertStringIncludes(migration, "attempt_count < 3");
  assertStringIncludes(migration, "check (attempt_count between 0 and 3)");
  assertStringIncludes(migration, "worker_id is not null");
  assertStringIncludes(migration, "locked_at is null or locked_at < now() - interval '10 minutes'");
  assertStringIncludes(migration, "limit 1");
  assertStringIncludes(migration, "for update skip locked");
});

Deno.test("sensitive workflows are excluded at database level", () => {
  assertStringIncludes(migration, "assigned_agent_id in ('tester','security','daily','analytics')");
  assertStringIncludes(migration, "status = 'awaiting_approval'");
  assertStringIncludes(migration, "outside_safe_worker_scope");
  assertStringIncludes(migration, "wallet");
  assertStringIncludes(migration, "پاداش");
  assertStringIncludes(migration, "account|حساب کاربر");
});

Deno.test("finish requires matching active worker ownership", () => {
  assertStringIncludes(migration, "and status = 'running'");
  assertStringIncludes(migration, "and worker_id = p_worker_id");
  assertStringIncludes(migration, "p_status not in ('completed','failed','awaiting_approval')");
  assertStringIncludes(migration, "coalesce(length(trim(p_report)), 0) = 0");
});
