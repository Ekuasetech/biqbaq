"use client";

import { ArrowRight, Gift } from "lucide-react";
import { useFormatter, useTranslations } from "next-intl";
import { useEffect, useRef, useState } from "react";
import { Link } from "@/i18n/navigation";
import type { RewardsOffer } from "@/modules/rewards/server";

const COINS = [
  { left: "8%", size: 26, delay: 0, duration: 7 },
  { left: "22%", size: 18, delay: 2.2, duration: 8.5 },
  { left: "38%", size: 30, delay: 4.1, duration: 6.5 },
  { left: "57%", size: 20, delay: 1.1, duration: 9 },
  { left: "71%", size: 28, delay: 3.3, duration: 7.5 },
  { left: "86%", size: 16, delay: 5.2, duration: 8 },
];

/** A gold coin with Biqbaq's B, drawn here. */
function Coin({ size }: { size: number }) {
  return (
    <svg viewBox="0 0 40 40" width={size} height={size} aria-hidden>
      <circle cx="20" cy="20" r="19" fill="#f4b942" />
      <circle cx="20" cy="20" r="14.5" fill="none" stroke="#c98a12" strokeWidth="2" />
      <text x="20" y="26.5" textAnchor="middle" fontSize="17" fontWeight="800" fill="#8a5a00" fontFamily="system-ui, sans-serif">B</text>
    </svg>
  );
}

/** Counts up to the welcome points once the section is seen. Shows the final figure without motion. */
function CountUp({ to }: { to: number }) {
  const format = useFormatter();
  const ref = useRef<HTMLSpanElement>(null);
  const [value, setValue] = useState(to);

  useEffect(() => {
    const element = ref.current;
    if (!element || window.matchMedia("(prefers-reduced-motion: reduce)").matches || !("IntersectionObserver" in window)) return;
    let frame = 0;
    const reset = requestAnimationFrame(() => setValue(0));
    const observer = new IntersectionObserver(([entry]) => {
      if (!entry?.isIntersecting) return;
      observer.disconnect();
      const start = performance.now();
      const step = (now: number) => {
        const progress = Math.min((now - start) / 1600, 1);
        // Eases out, so the last points arrive slowly.
        setValue(Math.round(to * (1 - Math.pow(1 - progress, 3))));
        if (progress < 1) frame = requestAnimationFrame(step);
      };
      frame = requestAnimationFrame(step);
    }, { threshold: 0.4 });
    observer.observe(element);
    return () => {
      cancelAnimationFrame(reset);
      cancelAnimationFrame(frame);
      observer.disconnect();
    };
  }, [to]);

  return <span ref={ref} className="tabular-nums">{format.number(value)}</span>;
}

/** The wallet that coins drop into, on a loop. */
function Wallet() {
  return (
    <div className="rewards-wallet relative mx-auto h-44 w-52 sm:h-56 sm:w-64" aria-hidden>
      <div className="rewards-halo absolute inset-0 rounded-full" />
      {[0, 1, 2].map((index) => (
        <span key={index} className="rewards-drop absolute left-1/2 top-0 -ml-4" style={{ animationDelay: `${index * 0.9}s` }}>
          <Coin size={32} />
        </span>
      ))}
      <div className="absolute inset-x-4 bottom-4 h-28 rounded-3xl bg-gradient-to-br from-brand-red to-[#8f1216] shadow-2xl sm:h-32">
        <div className="absolute inset-x-0 top-0 h-9 rounded-t-3xl bg-black/15" />
        <div className="absolute top-12 right-0 h-10 w-16 rounded-l-2xl bg-[#a8171c] sm:top-14">
          <span className="absolute top-1/2 left-4 size-3 -translate-y-1/2 rounded-full bg-[#f4b942]" />
        </div>
        <Gift className="rewards-gift absolute bottom-4 left-5 size-8 text-white/90" />
      </div>
      <span className="rewards-sparkle absolute top-6 right-6 size-2 rounded-full bg-white" />
      <span className="rewards-sparkle absolute top-16 left-4 size-1.5 rounded-full bg-[#f4b942]" style={{ animationDelay: "1.2s" }} />
      <span className="rewards-sparkle absolute right-2 bottom-16 size-1.5 rounded-full bg-white" style={{ animationDelay: "2.1s" }} />
    </div>
  );
}

/**
 * "Sign up and get 3,000 welcome points" (owner's request, 2026-11-28, Q-77), shown under the
 * hero only while Super Admin has reward points switched on. Its words follow the PRD's rules
 * (§13A): verified sellers only, and the welcome points unlock after qualifying purchases.
 */
export function RewardsBanner({ offer }: { offer: RewardsOffer }) {
  const t = useTranslations("rewardsBanner");
  const format = useFormatter();
  const WELCOME_POINTS = offer.welcomePoints;
  const value = format.number(offer.welcomePoints / offer.pointsPerCad, { style: "currency", currency: "CAD", maximumFractionDigits: 0 });

  return (
    <section aria-labelledby="rewards-title" className="rewards-banner relative isolate mt-12 overflow-hidden rounded-3xl bg-brand-navy p-6 text-white shadow-xl sm:p-10">
      <div className="rewards-aurora absolute -inset-1/2 -z-10" aria-hidden />
      <div className="absolute inset-0 -z-10 overflow-hidden" aria-hidden>
        {COINS.map((coin) => (
          <span key={coin.left} className="rewards-coin absolute -bottom-10" style={{ left: coin.left, animationDelay: `${coin.delay}s`, animationDuration: `${coin.duration}s` }}>
            <Coin size={coin.size} />
          </span>
        ))}
      </div>

      <div className="grid items-center gap-8 lg:grid-cols-[1.3fr_1fr]">
        <div>
          <p className="rewards-rise inline-flex items-center gap-1.5 rounded-full bg-white/10 px-3 py-1 text-xs font-semibold tracking-wide backdrop-blur">
            <Gift className="size-3.5" aria-hidden />
            {t("eyebrow")}
          </p>
          <h2 id="rewards-title" className="rewards-rise mt-4 font-heading text-3xl font-extrabold tracking-tight sm:text-5xl" style={{ animationDelay: "120ms" }}>
            {t.rich("title", {
              points: () => (
                <span className="rewards-gold whitespace-nowrap">
                  <span className="sr-only">{format.number(WELCOME_POINTS)}</span>
                  <span aria-hidden><CountUp to={WELCOME_POINTS} /></span>
                </span>
              ),
            })}
          </h2>
          <p className="rewards-pop mt-4 inline-flex rounded-full bg-[#f4b942] px-4 py-1.5 text-sm font-extrabold text-[#3d2a00] shadow-lg" style={{ animationDelay: "500ms" }}>
            {t("worth", { value })}
          </p>
          <p className="rewards-rise mt-4 max-w-xl text-base text-white/80" style={{ animationDelay: "650ms" }}>{t("body")}</p>


          <div className="mt-6 flex flex-wrap gap-3">
            <Link href="/register" className="rewards-cta relative inline-flex h-12 items-center gap-2 overflow-hidden rounded-xl bg-brand-red px-6 text-sm font-bold text-brand-red-foreground shadow-lg transition-transform hover:-translate-y-0.5">
              {t("cta")}
              <ArrowRight className="size-4" aria-hidden />
            </Link>
            <Link href="/products" className="inline-flex h-12 items-center rounded-xl border border-white/30 px-6 text-sm font-bold transition-colors hover:bg-white/10">
              {t("browse")}
            </Link>
          </div>
          <p className="mt-4 text-sm font-semibold text-white/80">{t("conditions", { count: offer.maxBuyers, number: format.number(offer.maxBuyers) })}</p>
        </div>
        <Wallet />
      </div>
    </section>
  );
}
