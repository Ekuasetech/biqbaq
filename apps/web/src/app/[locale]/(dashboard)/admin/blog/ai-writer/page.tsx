import type { Metadata } from "next";
import { getTranslations, setRequestLocale } from "next-intl/server";
import { BlogAiAdmin } from "@/components/admin/blog-ai-admin";
import { PageTransition } from "@/components/layout/page-transition";

type Props = PageProps<"/[locale]/admin/blog/ai-writer">;

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale } = await params;
  const t = await getTranslations({ locale, namespace: "blogAiAdmin" });
  return { title: t("title"), robots: { index: false } };
}

// Super Admin's AI blog writer (Q-92). The database decides who may see and change it.
export default async function BlogAiWriterPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations({ locale });
  return (
    <PageTransition>
      <div className="grid gap-5 px-1 py-2">
        <div>
          <p className="text-sm text-muted-foreground">{t("admin.section")}</p>
          <h1 className="font-heading text-3xl font-extrabold tracking-tight">{t("blogAiAdmin.title")}</h1>
          <p className="mt-2 max-w-2xl text-muted-foreground">{t("blogAiAdmin.intro")}</p>
        </div>
        <BlogAiAdmin />
      </div>
    </PageTransition>
  );
}
