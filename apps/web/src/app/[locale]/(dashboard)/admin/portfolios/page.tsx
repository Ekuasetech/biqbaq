import type { Metadata } from "next";
import { getTranslations, setRequestLocale } from "next-intl/server";
import { PortfoliosAdmin } from "@/components/admin/portfolios-admin";
import { PageTransition } from "@/components/layout/page-transition";

type Props = PageProps<"/[locale]/admin/portfolios">;

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale } = await params;
  const t = await getTranslations({ locale, namespace: "portfoliosAdmin" });
  return { title: t("title"), robots: { index: false } };
}

// Super Admin hides or restores members' portfolios (Q-87). The database refuses anyone else.
export default async function PortfoliosAdminPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations({ locale });
  return (
    <PageTransition>
      <div className="mx-auto max-w-4xl px-4 py-8 sm:px-6">
        <p className="text-sm text-muted-foreground">{t("admin.section")}</p>
        <h1 className="mb-2 font-heading text-3xl font-extrabold tracking-tight">{t("portfoliosAdmin.title")}</h1>
        <p className="mb-6 text-muted-foreground">{t("portfoliosAdmin.intro")}</p>
        <PortfoliosAdmin />
      </div>
    </PageTransition>
  );
}
