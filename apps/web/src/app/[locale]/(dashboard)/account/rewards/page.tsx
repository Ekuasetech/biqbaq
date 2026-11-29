import type { Metadata } from "next";
import { getTranslations, setRequestLocale } from "next-intl/server";
import { PageTransition } from "@/components/layout/page-transition";
import { BuyerRewards } from "@/components/rewards/buyer-rewards";

export async function generateMetadata({ params }: PageProps<"/[locale]/account/rewards">): Promise<Metadata> {
  const { locale } = await params;
  const t = await getTranslations({ locale, namespace: "rewards" });
  return { title: t("pageTitle"), robots: { index: false } };
}

// A buyer's reward points and their claims (PRD §13A, Q-79).
export default async function RewardsPage({ params }: PageProps<"/[locale]/account/rewards">) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations({ locale, namespace: "rewards" });
  return (
    <PageTransition>
      <div className="grid gap-5 px-1 py-2">
        <h1 className="font-heading text-3xl font-extrabold tracking-tight">{t("pageTitle")}</h1>
        <BuyerRewards />
      </div>
    </PageTransition>
  );
}
