// Phone check for reward points (Q-84): shared by the browser and the server.

export const PHONE_CHANNELS = ["whatsapp", "sms"] as const;
export type PhoneChannel = (typeof PHONE_CHANNELS)[number];

/**
 * A Canadian (North American) number in E.164 form, "+1" and 10 digits, or null. Accepts the
 * usual ways people type it: (416) 555-0100, 416-555-0100, +1 416 555 0100, 14165550100.
 */
export function canadianPhone(input: string): string | null {
  const digits = input.replace(/[\s().\-+]/g, "");
  if (!/^\d+$/.test(digits)) return null;
  const ten = digits.length === 11 && digits.startsWith("1") ? digits.slice(1) : digits;
  // Area code and exchange cannot start with 0 or 1 (North American numbering).
  if (!/^[2-9]\d{2}[2-9]\d{6}$/.test(ten)) return null;
  return `+1${ten}`;
}

/** The last 4 digits, the only part Biqbaq keeps and shows. */
export const lastFour = (e164: string) => e164.slice(-4);

/** A Twilio Verify code: 4 to 10 digits. */
export const isCode = (code: string) => /^\d{4,10}$/.test(code.trim());
