"use client";

import { useTranslations } from "next-intl";
import { useState, type FormEvent } from "react";
import { cardClass, headingClass, Notice, primaryButton } from "@/components/account/account-dashboard";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { cn } from "@/lib/utils";
import { canadianPhone, isCode, PHONE_CHANNELS, type PhoneChannel } from "@/modules/phone/rules";

const secondaryButton =
  "inline-flex h-10 items-center justify-center rounded-lg border border-border px-4 text-sm font-semibold hover:bg-muted disabled:opacity-60";

async function post(path: string, body: unknown): Promise<{ ok: boolean; code?: string; testMode?: boolean }> {
  const response = await fetch(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) }).catch(() => null);
  if (response?.ok) {
    const json = await response.json().catch(() => null);
    return { ok: true, testMode: json?.data?.testMode === true };
  }
  const json = await response?.json().catch(() => null);
  return { ok: false, code: json?.error?.code ?? "GENERIC" };
}

const ERROR_KEYS: Record<string, string> = {
  PHONE_INVALID: "invalid",
  PHONE_IN_USE: "inUse",
  RATE_LIMITED: "tooMany",
  CODE_NOT_SENT: "notSent",
  CODE_INVALID: "codeInvalid",
  CODE_WRONG: "codeWrong",
  PHONE_NOT_CONFIGURED: "notReady",
};

/**
 * Verifying a Canadian phone once, before claiming or spending points (Q-84). Twilio sends the
 * code by WhatsApp or SMS and checks it; Biqbaq keeps only the last 4 digits.
 */
export function PhoneCheck({ onVerified }: { onVerified: () => void }) {
  const t = useTranslations("rewards.phone");
  const [phone, setPhone] = useState("");
  const [channel, setChannel] = useState<PhoneChannel>("whatsapp");
  const [sentTo, setSentTo] = useState<string | null>(null);
  const [code, setCode] = useState("");
  const [working, setWorking] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const [testMode, setTestMode] = useState(false);

  async function send(event?: FormEvent) {
    event?.preventDefault();
    const e164 = canadianPhone(phone);
    if (!e164) return setFailure("invalid");
    setWorking(true);
    setFailure(null);
    const result = await post("/api/v1/phone/start", { phone: e164, channel });
    setWorking(false);
    if (!result.ok) return setFailure(ERROR_KEYS[result.code ?? ""] ?? "generic");
    setSentTo(e164);
    setTestMode(Boolean(result.testMode));
    setCode("");
  }

  async function check(event: FormEvent) {
    event.preventDefault();
    if (!sentTo) return;
    if (!isCode(code)) return setFailure("codeInvalid");
    setWorking(true);
    setFailure(null);
    const result = await post("/api/v1/phone/check", { phone: sentTo, code });
    setWorking(false);
    if (!result.ok) return setFailure(ERROR_KEYS[result.code ?? ""] ?? "generic");
    onVerified();
  }

  return (
    <section className={cardClass} aria-labelledby="phone-title">
      <h2 id="phone-title" className={headingClass}>{t("title")}</h2>
      <p className="mt-1 text-sm text-muted-foreground">{t("intro")}</p>
      {!sentTo ? (
        <form onSubmit={send} noValidate className="mt-4 grid gap-4">
          <div className="grid max-w-xs gap-1.5">
            <Label htmlFor="phone-number">{t("number")}</Label>
            <Input id="phone-number" type="tel" inputMode="tel" autoComplete="tel" placeholder="416-555-0100" value={phone} onChange={(event) => setPhone(event.target.value)} className="h-11 text-base md:text-sm" />
            <p className="text-xs text-muted-foreground">{t("numberHint")}</p>
          </div>
          <fieldset className="grid gap-2">
            <legend className="mb-1 text-sm font-medium">{t("channel")}</legend>
            {PHONE_CHANNELS.map((name) => (
              <label key={name} className="flex items-center gap-2 text-sm">
                <input type="radio" name="phone-channel" value={name} checked={channel === name} onChange={() => setChannel(name)} className="size-4 accent-primary" />
                {t(`channels.${name}`)}
              </label>
            ))}
          </fieldset>
          {failure && <Notice kind="error">{t(`errors.${failure}`)}</Notice>}
          <button type="submit" disabled={working} className={cn(primaryButton, "w-fit")}>{working ? t("sending") : t("send")}</button>
        </form>
      ) : (
        <form onSubmit={check} noValidate className="mt-4 grid gap-4">
          {testMode ? (
            <Notice kind="info">{t("testMode")}</Notice>
          ) : (
            <Notice kind="info">{t(channel === "whatsapp" ? "sentWhatsapp" : "sentSms", { last4: sentTo.slice(-4) })}</Notice>
          )}
          <div className="grid max-w-xs gap-1.5">
            <Label htmlFor="phone-code">{t("code")}</Label>
            <Input id="phone-code" inputMode="numeric" autoComplete="one-time-code" maxLength={10} value={code} onChange={(event) => setCode(event.target.value)} className="h-11 text-base tracking-widest md:text-sm" />
          </div>
          {failure && <Notice kind="error">{t(`errors.${failure}`)}</Notice>}
          <div className="flex flex-wrap gap-2">
            <button type="submit" disabled={working} className={primaryButton}>{working ? t("checking") : t("verify")}</button>
            <button type="button" disabled={working} onClick={() => void send()} className={secondaryButton}>{t("resend")}</button>
            <button type="button" disabled={working} onClick={() => { setSentTo(null); setFailure(null); }} className={secondaryButton}>{t("changeNumber")}</button>
          </div>
        </form>
      )}
    </section>
  );
}
