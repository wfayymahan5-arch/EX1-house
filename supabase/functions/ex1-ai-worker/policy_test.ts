import { assertEquals } from "jsr:@std/assert@1";
import { constantTimeEqual, isSafeAgent, isSensitive, redactSensitiveText } from "./policy.ts";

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
    "tournament room results",
    "registration reward payment",
    "user moderation request",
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

Deno.test("redacts common personal identifiers and credential formats", () => {
  const input = [
    "contact: player@example.com",
    "phone: 09123456789",
    "user: 123e4567-e89b-12d3-a456-426614174000",
    "Authorization: Bearer abc.def-123",
    "jwt: eyJhbGciOiJub25l.eyJzdWIiOiIxMjM0NTY3ODkwIn0.signaturepart123456",
    "api_key=AIzaSySecondExampleSecretKey123456789",
    "loose key: AIzaSyExampleSecretKey123456789",
    "password=hunter2",
  ].join(" | ");
  const redacted = redactSensitiveText(input);
  for (const raw of ["player@example.com", "09123456789", "123e4567-e89b-12d3-a456-426614174000", "abc.def-123", "eyJhbGciOiJub25l.eyJzdWIiOiIxMjM0NTY3ODkwIn0.signaturepart123456", "AIzaSySecondExampleSecretKey123456789", "AIzaSyExampleSecretKey123456789", "hunter2"]) {
    assertEquals(redacted.includes(raw), false, raw);
  }
  for (const marker of ["[email redacted]", "[phone redacted]", "[id redacted]", "[token redacted]", "[JWT redacted]", "[secret redacted]", "[credential redacted]"]) {
    assertEquals(redacted.includes(marker), true, marker);
  }
});
