import { Download, ExternalLink, Mail, MapPin, Phone } from "lucide-react";
import type { Metadata } from "next";
import { getTranslations, setRequestLocale } from "next-intl/server";
import { notFound } from "next/navigation";
import type { ReactNode } from "react";
import { PageTransition } from "@/components/layout/page-transition";
import { routing } from "@/i18n/routing";
import { getPortfolio, listPortfolioSlugs } from "@/modules/portfolio";
import { portfolioSlugSchema } from "@/modules/portfolio/contract";

type Props = PageProps<"/[locale]/portfolio/[slug]">;

// Opts out of instant-navigation validation, like the single product page.
export const instant = false;

const siteUrl = () => process.env.NEXT_PUBLIC_SITE_URL ?? "http://localhost:3000";

async function load(slug: string) {
  return portfolioSlugSchema.safeParse(slug).success ? getPortfolio(slug, siteUrl()) : null;
}

export async function generateStaticParams() {
  const slugs = await listPortfolioSlugs();
  // The framework refuses to build a route with no pages, as before anyone publishes.
  const paths = slugs.length > 0 ? slugs : ["__none__"];
  return routing.locales.flatMap((locale) => paths.map((slug) => ({ locale, slug })));
}

// Kept out of search engines: a member shares their own link (Q-87).
export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { slug } = await params;
  const portfolio = await load(slug).catch(() => null);
  return { title: portfolio ? portfolio.name : undefined, description: portfolio?.headline, robots: { index: false, follow: false } };
}

function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="border-t border-border pt-6">
      <h2 className="mb-3 font-heading text-xl font-extrabold tracking-tight">{title}</h2>
      {children}
    </section>
  );
}

const span = (start: string, end: string) => [start, end].filter(Boolean).join(" – ");

// A member's published portfolio: plain, everything shown as text (Q-87).
export default async function PortfolioPage({ params }: Props) {
  const { locale, slug } = await params;
  setRequestLocale(locale);
  const portfolio = await load(slug);
  if (!portfolio) notFound();
  const t = await getTranslations({ locale, namespace: "portfolioPage" });
  const place = [portfolio.location.city, portfolio.location.province].filter(Boolean).join(", ");
  const study = [portfolio.program, portfolio.school].filter(Boolean).join(", ");

  return (
    <PageTransition>
      <article className="mx-auto grid max-w-3xl gap-6 px-4 py-8 sm:px-6">
        <header className="grid gap-2">
          <h1 className="font-heading text-3xl font-extrabold tracking-tight sm:text-4xl">{portfolio.name}</h1>
          {portfolio.headline ? <p className="text-lg text-muted-foreground">{portfolio.headline}</p> : null}
          {study ? <p>{study}</p> : null}
          <ul className="flex flex-wrap gap-x-5 gap-y-1 text-sm">
            {place ? (
              <li className="inline-flex items-center gap-1.5">
                <MapPin className="size-4 text-muted-foreground" aria-hidden />
                {place}
              </li>
            ) : null}
            {portfolio.contact.email ? (
              <li className="inline-flex items-center gap-1.5">
                <Mail className="size-4 text-muted-foreground" aria-hidden />
                <a href={`mailto:${portfolio.contact.email}`} className="underline-offset-2 hover:underline">
                  {portfolio.contact.email}
                </a>
              </li>
            ) : null}
            {portfolio.contact.phone ? (
              <li className="inline-flex items-center gap-1.5">
                <Phone className="size-4 text-muted-foreground" aria-hidden />
                {portfolio.contact.phone}
              </li>
            ) : null}
          </ul>
          {portfolio.resume ? (
            <a
              href={`/api/v1/portfolios/${encodeURIComponent(portfolio.slug)}/resume`}
              rel="nofollow"
              className="inline-flex items-center gap-1.5 justify-self-start rounded-lg bg-primary px-3 py-1.5 text-sm font-semibold text-primary-foreground hover:bg-brand-red hover:text-brand-red-foreground"
            >
              <Download className="size-4" aria-hidden />
              {t("downloadResume")}
            </a>
          ) : null}
          {portfolio.links.length > 0 ? (
            <ul className="flex flex-wrap gap-2 pt-1">
              {portfolio.links.map((link) => (
                <li key={link.url}>
                  <a
                    href={link.url}
                    rel="noopener noreferrer nofollow"
                    target="_blank"
                    className="inline-flex items-center gap-1.5 rounded-lg border border-border px-3 py-1.5 text-sm font-semibold hover:bg-muted"
                  >
                    {link.label || new URL(link.url).hostname}
                    <ExternalLink className="size-3.5" aria-hidden />
                  </a>
                </li>
              ))}
            </ul>
          ) : null}
        </header>

        {portfolio.about ? (
          <Section title={t("about")}>
            <p className="whitespace-pre-line">{portfolio.about}</p>
          </Section>
        ) : null}

        {portfolio.education.length > 0 ? (
          <Section title={t("education")}>
            <ul className="grid gap-4">
              {portfolio.education.map((item, index) => (
                <li key={index}>
                  <p className="font-semibold">{item.school}</p>
                  {item.program ? <p>{item.program}</p> : null}
                  {span(item.start, item.end) ? <p className="text-sm text-muted-foreground">{span(item.start, item.end)}</p> : null}
                  {item.details ? <p className="mt-1 whitespace-pre-line text-sm">{item.details}</p> : null}
                </li>
              ))}
            </ul>
          </Section>
        ) : null}

        {portfolio.experience.length > 0 ? (
          <Section title={t("experience")}>
            <ul className="grid gap-4">
              {portfolio.experience.map((item, index) => (
                <li key={index}>
                  <p className="font-semibold">{item.title}</p>
                  {item.organisation ? <p>{item.organisation}</p> : null}
                  {span(item.start, item.end) ? <p className="text-sm text-muted-foreground">{span(item.start, item.end)}</p> : null}
                  {item.details ? <p className="mt-1 whitespace-pre-line text-sm">{item.details}</p> : null}
                </li>
              ))}
            </ul>
          </Section>
        ) : null}

        {portfolio.projects.length > 0 ? (
          <Section title={t("projects")}>
            <ul className="grid gap-4">
              {portfolio.projects.map((item, index) => (
                <li key={index}>
                  {item.url ? (
                    <a href={item.url} rel="noopener noreferrer nofollow" target="_blank" className="inline-flex items-center gap-1.5 font-semibold underline-offset-2 hover:underline">
                      {item.name}
                      <ExternalLink className="size-3.5" aria-hidden />
                    </a>
                  ) : (
                    <p className="font-semibold">{item.name}</p>
                  )}
                  {item.details ? <p className="mt-1 whitespace-pre-line text-sm">{item.details}</p> : null}
                </li>
              ))}
            </ul>
          </Section>
        ) : null}

        {portfolio.certificates.length > 0 ? (
          <Section title={t("certificates")}>
            <ul className="grid gap-3">
              {portfolio.certificates.map((item, index) => (
                <li key={index}>
                  {item.url ? (
                    <a href={item.url} rel="noopener noreferrer nofollow" target="_blank" className="font-semibold underline-offset-2 hover:underline">
                      {item.name}
                    </a>
                  ) : (
                    <span className="font-semibold">{item.name}</span>
                  )}
                  {[item.issuer, item.year].filter(Boolean).length > 0 ? (
                    <span className="text-muted-foreground"> · {[item.issuer, item.year].filter(Boolean).join(", ")}</span>
                  ) : null}
                </li>
              ))}
            </ul>
          </Section>
        ) : null}

        {portfolio.skills.length > 0 ? (
          <Section title={t("skills")}>
            <ul className="flex flex-wrap gap-2">
              {portfolio.skills.map((skill) => (
                <li key={skill} className="rounded-full bg-muted px-3 py-1 text-sm font-medium">
                  {skill}
                </li>
              ))}
            </ul>
          </Section>
        ) : null}

        <p className="border-t border-border pt-4 text-xs text-muted-foreground">{t("footer")}</p>
      </article>
    </PageTransition>
  );
}
