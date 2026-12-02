const SENSITIVE_PATTERN =
  /(stars?|ستاره|کیف.?پول|wallet|پاداش|جایزه|پرداخت|واریز|برداشت|کسر موجودی|ثبت.?نام|مسابقه|روم|نتیجه|\bban\b|مسدود|حذف کاربر|انتشار|deploy|دیپلوی|تغییر رمز|تغییر دسترسی|account.?change|تغییر حساب)/i;

const SAFE_AGENT_IDS = new Set(["tester", "security", "daily", "analytics"]);

export function isSensitive(text: string): boolean {
  return SENSITIVE_PATTERN.test(text);
}

export function isSafeAgent(agentId: string): boolean {
  return SAFE_AGENT_IDS.has(agentId);
}
