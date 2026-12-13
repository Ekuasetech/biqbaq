import type { Metadata } from "next";
import { getTranslations, setRequestLocale } from "next-intl/server";
import { PageTransition } from "@/components/layout/page-transition";
import { PortfolioEditor } from "@/components/portfolio/portfolio-editor";

export async function generateMetadata({ params }: PageProps<"/[locale]/account/portfolio">): Promise<Metadata> {
  const { locale } = await params;
  const t = await getTranslations({ locale, namespace: "portfolio" });
  return { title: t("pageTitle"), robots: { index: false } };
}

// A member's portfolio and its public links (Q-87).
export default async function PortfolioPage({ params }: PageProps<"/[locale]/account/portfolio">) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations({ locale, namespace: "portfolio" });
  return (
    <PageTransition>
      <div className="grid gap-5 px-1 py-2">
        <div className="grid gap-1">
          <h1 className="font-heading text-3xl font-extrabold tracking-tight">{t("pageTitle")}</h1>
          <p className="text-muted-foreground">{t("intro")}</p>
        </div>
        <PortfolioEditor />
      </div>
    </PageTransition>
  );
}
