import type { Metadata } from "next";
import { getTranslations, setRequestLocale } from "next-intl/server";
import { PublicLinksScreen } from "@/components/admin/public-links";
import { PageTransition } from "@/components/layout/page-transition";

type Props = PageProps<"/[locale]/admin/public-links">;

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale } = await params;
  const t = await getTranslations({ locale, namespace: "publicLinks" });
  return { title: t("title"), robots: { index: false } };
}

// Super Admin's list of developer links (Q-88). The database refuses anyone else.
export default async function PublicLinksPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations({ locale });
  return (
    <PageTransition>
      <div className="mx-auto max-w-4xl px-4 py-8 sm:px-6">
        <p className="text-sm text-muted-foreground">{t("admin.section")}</p>
        <h1 className="mb-2 font-heading text-3xl font-extrabold tracking-tight">{t("publicLinks.title")}</h1>
        <p className="mb-6 text-muted-foreground">{t("publicLinks.intro")}</p>
        <PublicLinksScreen />
      </div>
    </PageTransition>
  );
}
