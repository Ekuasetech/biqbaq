import type { Metadata } from "next";
import { getTranslations, setRequestLocale } from "next-intl/server";
import { PageTransition } from "@/components/layout/page-transition";
import { RewardsReviewScreen } from "@/components/rewards/rewards-review";

export async function generateMetadata({ params }: PageProps<"/[locale]/admin/rewards">): Promise<Metadata> {
  const { locale } = await params;
  const t = await getTranslations({ locale, namespace: "rewardsReview" });
  return { title: t("title"), robots: { index: false } };
}

// Super Admin's reward points review (PRD §13A, Q-79).
export default async function RewardsReviewPage({ params }: PageProps<"/[locale]/admin/rewards">) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations({ locale });
  return (
    <PageTransition>
      <div className="mx-auto max-w-4xl px-4 py-8 sm:px-6">
        <p className="text-sm text-muted-foreground">{t("admin.section")}</p>
        <h1 className="mb-5 font-heading text-3xl font-extrabold tracking-tight">{t("rewardsReview.title")}</h1>
        <RewardsReviewScreen />
      </div>
    </PageTransition>
  );
}
