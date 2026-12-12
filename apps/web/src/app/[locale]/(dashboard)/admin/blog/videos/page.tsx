import type { Metadata } from "next";
import { getTranslations, setRequestLocale } from "next-intl/server";
import { BlogVideosScreen } from "@/components/admin/blog-videos";
import { PageTransition } from "@/components/layout/page-transition";

type Props = PageProps<"/[locale]/admin/blog/videos">;

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale } = await params;
  const t = await getTranslations({ locale, namespace: "blogVideosPage" });
  return { title: t("title"), robots: { index: false } };
}

// A writer's own post videos, to share or download for 14 days (Q-86). The database decides who
// sees which video; this page only shows what it is given.
export default async function BlogVideosPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations({ locale });
  return (
    <PageTransition>
      <div className="mx-auto max-w-4xl px-4 py-8 sm:px-6">
        <p className="text-sm text-muted-foreground">{t("admin.section")}</p>
        <h1 className="mb-2 font-heading text-3xl font-extrabold tracking-tight">{t("blogVideosPage.title")}</h1>
        <p className="mb-6 text-muted-foreground">{t("blogVideosPage.intro")}</p>
        <BlogVideosScreen />
      </div>
    </PageTransition>
  );
}
