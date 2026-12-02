import { assertEquals } from "jsr:@std/assert@1";
import { constantTimeEqual, isSafeAgent, isSensitive } from "./policy.ts";

Deno.test("allows only the four read-only specialist agents", () => {
  for (const id of ["tester", "security", "daily", "analytics"]) {
    assertEquals(isSafeAgent(id), true, id);
  }
  for (const id of ["manager", "room", "image", "wallet", "economy", "unknown"]) {
    assertEquals(isSafeAgent(id), false, id);
  }
});

Deno.test("blocks financial, tournament, account, and moderation tasks", () => {
  for (const value of [
    "تحلیل Stars کاربران",
    "بررسی کیف پول",
    "محاسبه پاداش مسابقه",
    "ثبت نام در روم",
    "نتیجه مسابقه",
    "wallet audit",
    "deploy release",
    "ban user",
    "account change request",
    "تغییر حساب کاربر",
  ]) {
    assertEquals(isSensitive(value), true, value);
  }
});

Deno.test("allows ordinary read-only diagnostic tasks", () => {
  for (const value of [
    "گزارش خطاهای رابط کاربری",
    "تحلیل روند مصرف حافظه",
    "بررسی تست‌های واحد",
    "review security headers",
  ]) {
    assertEquals(isSensitive(value), false, value);
  }
});

Deno.test("worker token comparison accepts only exact matches", () => {
  assertEquals(constantTimeEqual("correct-worker-token", "correct-worker-token"), true);
  assertEquals(constantTimeEqual("correct-worker-token", "incorrect-worker-token"), false);
  assertEquals(constantTimeEqual("short", "longer-token"), false);
});
