const SENSITIVE_PATTERN =
  /(stars?|ستاره|کیف.?پول|wallet|پاداش|جایزه|پرداخت|واریز|برداشت|کسر موجودی|ثبت.?نام|مسابقه|روم|نتیجه|\bban\b|مسدود|حذف کاربر|انتشار|deploy|دیپلوی|تغییر رمز|تغییر دسترسی|account.?change|تغییر حساب)/i;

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
