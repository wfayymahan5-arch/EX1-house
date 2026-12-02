const SENSITIVE_PATTERN =
  /(stars?|ستاره|کیف.?پول|wallet|پاداش|جایزه|prize|reward|payment|credit|debit|پرداخت|واریز|برداشت|کسر موجودی|ثبت.?نام|registration|signup|مسابقه|tournament|\broom\b|روم|نتیجه|\bresult\b|\bban\b|moderation|مسدود|حذف کاربر|انتشار|deploy|دیپلوی|تغییر رمز|تغییر دسترسی|account|حساب کاربر)/i;

const SAFE_AGENT_IDS = new Set(["tester", "security", "daily", "analytics"]);

export function isSensitive(text: string): boolean {
  return SENSITIVE_PATTERN.test(text);
}

export function isSafeAgent(agentId: string): boolean {
  return SAFE_AGENT_IDS.has(agentId);
}

export function constantTimeEqual(left: string, right: string): boolean {
  const a = new TextEncoder().encode(left);
  const b = new TextEncoder().encode(right);
  if (a.length !== b.length) return false;

  let difference = 0;
  for (let i = 0; i < a.length; i++) difference |= a[i] ^ b[i];
  return difference === 0;
}

// Best-effort privacy filter; do not treat it as a guarantee that arbitrary task text is safe to share.
const REDACTION_PATTERNS: Array<[RegExp, string]> = [
  [/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, "[email redacted]"],
  [/(?<!\d)(?:\+?98|0098|0)?9\d{9}(?!\d)/g, "[phone redacted]"],
  [/\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b/gi, "[id redacted]"],
  [/\bBearer\s+[A-Za-z0-9._~+\/-]+=*/gi, "Bearer [token redacted]"],
  [/\b(?:AIza[0-9A-Za-z_-]{20,}|gh[pousr]_[A-Za-z0-9_]{20,}|sb_secret_[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9_-]{20,})\b/g, "[secret redacted]"],
  [/\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/g, "[JWT redacted]"],
  [/\b(?:api[_-]?key|password|passwd|secret|access[_-]?token|refresh[_-]?token)\s*[:=]\s*[^\s,;]+/gi, "[credential redacted]"],
];

export function redactSensitiveText(text: string): string {
  return REDACTION_PATTERNS.reduce(
    (value, [pattern, replacement]) => value.replace(pattern, replacement),
    text,
  );
}
