"use client";

import { DashboardSearch } from "@/components/dashboard/dashboard-search";
import {
  ArrowLeft,
  Bell,
  BookOpen,
  Car,
  ChevronDown,
  Clapperboard,
  ClipboardCheck,
  CreditCard,
  FileClock,
  FileText,
  Gavel,
  Gift,
  GraduationCap,
  Images,
  Info,
  LayoutDashboard,
  Link2,
  LogOut,
  Mail,
  MailOpen,
  Megaphone,
  Menu,
  MessageCircle,
  MessagesSquare,
  Package,
  Quote,
  Settings,
  Share2,
  ShieldCheck,
  ShoppingBag,
  Sparkles,
  Star,
  Store,
  type LucideIcon,
  Users,
  X,
} from "lucide-react";
import { useTranslations } from "next-intl";
import { createContext, useCallback, useContext, useEffect, useState, type ReactNode } from "react";
import { AccountMenu } from "@/components/layout/account-menu";
import { LocaleSwitcher } from "@/components/layout/locale-switcher";
import { BrandMark } from "@/components/layout/site-header";
import { Wordmark } from "@/components/layout/wordmark";
import { ThemeToggle } from "@/components/layout/theme-toggle";
import { Link, usePathname, useRouter } from "@/i18n/navigation";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { useSessionUser } from "@/lib/supabase/use-session-user";
import { cn } from "@/lib/utils";
import { UNREAD_CHANGED } from "@/modules/messaging";
import { NOTIFICATIONS_CHANGED } from "@/modules/notifications/in-app";

/** What my_dashboard() returns: the signed-in person's own figures and what they may open. */
export interface DashboardData {
  name: string | null;
  roles: string[];
  access: {
    super_admin: boolean;
    moderation: boolean;
    blog: boolean;
    /** Reward points (PRD §13A, Q-79): whether the programme is on, and whether this person has points. */
    rewards_enabled?: boolean;
    /** Portfolios (Q-87): whether members can make one. */
    portfolio_enabled?: boolean;
    rewards_member?: boolean;
    /** A marketer, while the referral bonus is on (Q-82). */
    marketer_bonus?: boolean;
    /** "writer" for a Blog Writer, who has only their own drafts (Q-72). */
    blog_role?: "manager" | "writer" | null;
    /** Which applications this person decides: all (Super Admin) or Blog Writer ones (a blog Co-admin). */
    applications?: "all" | "blog_writer" | null;
    /** Blog Writer applications waiting for a blog Co-admin. */
    pending_blog_applications?: number | null;
    ads: boolean;
    /** Can work on sellers' products as an Admin or Co-admin (roadmap item 8). */
    on_behalf: boolean;
    shop: boolean;
    staff_shops: number;
    /** The shops this person works for as staff, by name. */
    staff_shop_list?: { id: string; name: string }[];
    referrals: boolean;
  };
  counts: { unread_conversations: number; unread_notifications: number; favourites: number };
  shop?: {
    id: string;
    name: string;
    slug: string;
    products_live: number;
    product_views: number;
    cargo_live: number;
    customer_emails: boolean;
    clients: number;
    invoices_month: number;
    invoiced_month_minor: number;
    /** Buyers' points claims waiting for the shop. */
    points_claims?: number;
    /** Only grocery shops take points claims (2026-11-28). */
    grocery?: boolean;
  };
  admin?: {
    pending_applications: number;
    pending_verifications: number;
    accounts: number;
    new_accounts_today: number;
    active_shops: number;
    flagged_reward_claims?: number;
  };
}

interface DashboardState {
  user: ReturnType<typeof useSessionUser>;
  data: DashboardData | null;
  reload: () => Promise<void>;
}

const DashboardContext = createContext<DashboardState>({ user: undefined, data: null, reload: async () => {} });

/** The dashboard's shared data, for the Overview page and anything else inside the shell. */
export const useDashboard = () => useContext(DashboardContext);

interface NavItem {
  href: string;
  label: string;
  icon: LucideIcon;
  badge?: number;
  /** A plain number beside the label, such as how many shops; unlike a badge, nothing new. */
  count?: number;
  /** Shown indented, under the item before it. */
  sub?: boolean;
}

interface NavGroup {
  key: "people" | "content" | "communication" | "records";
  items: NavItem[];
}

/**
 * The sidebar shows only what this person can use. It only decides what is shown: each
 * screen and the database check access again for themselves.
 */
function useNavigation(data: DashboardData | null, pathname: string) {
  const t = useTranslations("dashboard.nav");
  const tShop = useTranslations("shop.sections");
  const main: NavItem[] = [
    { href: "/account", label: t("overview"), icon: LayoutDashboard },
    { href: "/account/messages", label: t("messages"), icon: MessageCircle, badge: data?.counts.unread_conversations },
    { href: "/account/notifications", label: t("notifications"), icon: Bell, badge: data?.counts.unread_notifications },
    { href: "/account/orders", label: t("orders"), icon: ShoppingBag },
  ];
  // A buyer with reward points has their own page (Q-79).
  if (data?.access.rewards_member) main.push({ href: "/account/rewards", label: t("rewards"), icon: Gift });
  // My shop is always the person's own shop (owner's request, 2026-11-18).
  if (data?.access.shop) main.push({ href: "/account/shop", label: t("shop"), icon: Store });
  // In their own shop, an owner sees its pages beneath it (Q-56). Staff get tabs on the page.
  if (data?.access.shop && (pathname === "/account/shop" || pathname.startsWith("/account/shop/"))) {
    for (const [section, icon] of [
      ["products", Package],
      ["orders", ShoppingBag],
      ...(data.access.rewards_enabled && data.shop?.grocery ? ([["points", Gift]] as const) : []),
      ["reviews", Star],
      ["cargo-cars", Car],
      ["clients", Mail],
      ["invoices", FileText],
      ["staff", Users],
      ["settings", Settings],
    ] as const) {
      main.push({ href: `/account/shop/${section}`, label: tShop(`${section}.title`), icon, sub: true, badge: section === "points" ? data.shop?.points_claims : undefined });
    }
  }
  // The shops a Co-seller works for: how many, and each by name, one click away (2026-11-18).
  const workShops = data?.access.staff_shop_list ?? [];
  if (workShops.length > 0) {
    main.push({ href: "/account#my-staff", label: t("workShops"), icon: Users, count: workShops.length });
    for (const shop of workShops) main.push({ href: `/account/shop?seller=${shop.id}`, label: shop.name, icon: Store, sub: true });
  }
  if (data?.access.referrals) main.push({ href: "/account/referrals", label: t("referrals"), icon: Share2 });
  // Any member can make a portfolio while Super Admin has it switched on (Q-87).
  if (data?.access.portfolio_enabled) main.push({ href: "/account/portfolio", label: t("portfolio"), icon: GraduationCap });

  // Administration, in small groups (owner's choice, 2026-11-08).
  const a = data?.access;
  const people: NavItem[] = [];
  const content: NavItem[] = [];
  const communication: NavItem[] = [];
  const records: NavItem[] = [];
  if (a?.super_admin) {
    people.push(
      { href: "/admin/role-applications", label: t("applications"), icon: ClipboardCheck, badge: data?.admin?.pending_applications },
      { href: "/admin/verification", label: t("verification"), icon: ShieldCheck, badge: data?.admin?.pending_verifications },
      { href: "/admin/people", label: t("people"), icon: Users },
      // Every shop's and Blog Writer's developer link (Q-88).
      { href: "/admin/public-links", label: t("publicLinks"), icon: Link2 },
      // Hiding or restoring members' portfolios (Q-87).
      { href: "/admin/portfolios", label: t("portfolios"), icon: GraduationCap },
    );
  } else if (a?.applications === "blog_writer") {
    people.push({ href: "/admin/role-applications", label: t("applications"), icon: ClipboardCheck, badge: a.pending_blog_applications ?? undefined });
  }
  if (a?.super_admin) {
    communication.push(
      { href: "/admin/email-lists", label: t("customerEmails"), icon: Mail },
      { href: "/admin/email-templates", label: t("emailTemplates"), icon: MailOpen },
      { href: "/admin/messages", label: t("conversations"), icon: MessagesSquare },
      { href: "/admin/referrals", label: t("adminReferrals"), icon: Share2 },
    );
    records.push(
      { href: "/admin/payments", label: t("payments"), icon: CreditCard },
      { href: "/admin/audit-log", label: t("auditLog"), icon: FileClock },
    );
  }
  if (a?.moderation) content.push({ href: "/admin/moderation", label: t("moderation"), icon: Gavel });
  if (a?.blog) content.push({ href: "/admin/blog", label: t("blog"), icon: BookOpen });
  // Writers share their posts' videos from here (Q-86).
  if (a?.blog) content.push({ href: "/admin/blog/videos", label: t("blogVideos"), icon: Clapperboard });
  // The AI blog writer's topics, schedule and history (Q-92): Super Admin only.
  if (a?.super_admin) content.push({ href: "/admin/blog/ai-writer", label: t("blogAiWriter"), icon: Sparkles });
  if (a?.ads) content.push({ href: "/admin/ads", label: t("ads"), icon: Megaphone });
  if (a?.on_behalf) content.push({ href: "/admin/shops", label: t("shops"), icon: Store });
  // The front page's own photos (owner's request, 2026-11-08): Super Admin only.
  if (a?.super_admin) content.push({ href: "/admin/site-images", label: t("siteImages"), icon: Images });
  if (a?.super_admin) content.push({ href: "/admin/testimonials", label: t("testimonials"), icon: Quote });
  if (a?.super_admin) content.push({ href: "/admin/about", label: t("about"), icon: Info });
  // Reward points claims flagged for review (Q-79).
  // Reward points: flagged purchases and paying shops (Q-79, Q-81). Kept while off, as shops may still be owed.
  if (a?.super_admin) content.push({ href: "/admin/rewards", label: t("rewardsReview"), icon: Gift, badge: data?.admin?.flagged_reward_claims });
  const groups: NavGroup[] = (
    [
      { key: "people", items: people },
      { key: "content", items: content },
      { key: "communication", items: communication },
      { key: "records", items: records },
    ] as NavGroup[]
  ).filter((group) => group.items.length > 0);

  const settings: NavItem | null = a?.super_admin ? { href: "/admin/settings", label: t("settings"), icon: Settings } : null;
  return { main, groups, settings };
}

const isCurrent = (href: string, pathname: string) =>
  // Overview and My shop are only current on their own page; the others also on the pages beneath them.
  href === "/account" || href === "/account/shop" ? pathname === href : pathname === href || pathname.startsWith(`${href}/`);

const itemClass = (current: boolean) =>
  cn(
    "flex items-center gap-3 rounded-xl px-3 py-2 text-sm font-medium text-muted-foreground transition-colors hover:bg-muted hover:text-foreground",
    current && "bg-primary/10 font-semibold text-primary hover:bg-primary/10 hover:text-primary dark:bg-primary/15",
  );

function NavLinks({ items, pathname, onNavigate }: { items: NavItem[]; pathname: string; onNavigate: () => void }) {
  const t = useTranslations("dashboard");
  const newLabel = (count: number) => t("newCount", { count });
  return (
    <ul className="grid gap-0.5">
      {items.map((item) => {
        const current = isCurrent(item.href, pathname);
        const Icon = item.icon;
        return (
          <li key={item.href}>
            <Link
              href={item.href}
              prefetch={false}
              onClick={onNavigate}
              aria-current={current ? "page" : undefined}
              className={cn(itemClass(current), item.sub && "ml-5 border-l border-border pl-3 rounded-l-none")}
            >
              <Icon className={cn("shrink-0", item.sub ? "size-4" : "size-5")} aria-hidden />
              <span className="min-w-0 flex-1 truncate">{item.label}</span>
              {item.count ? (
                <>
                  <span aria-hidden className="rounded-full bg-muted px-2 py-0.5 text-xs font-semibold text-muted-foreground">{item.count}</span>
                  <span className="sr-only">{t("shopCount", { count: item.count })}</span>
                </>
              ) : null}
              {item.badge ? (
                <>
                  <span aria-hidden className="rounded-full bg-brand-red px-2 py-0.5 text-xs font-bold text-brand-red-foreground">
                    {item.badge > 99 ? "99+" : item.badge}
                  </span>
                  <span className="sr-only">{newLabel(item.badge)}</span>
                </>
              ) : null}
            </Link>
          </li>
        );
      })}
    </ul>
  );
}

const GROUP_STATE = "biqbaq.sidebar.groups";

/**
 * Which admin groups this person opened or closed, remembered in their own browser only.
 * Untouched groups start closed, except the one holding the current page (or the first),
 * so the sidebar fits on a laptop screen (owner's chosen layout, 2026-11-08).
 */
function useGroupState() {
  const [state, setState] = useState<Record<string, boolean>>({});
  useEffect(() => {
    const timer = setTimeout(() => {
      try {
        const saved = JSON.parse(window.localStorage.getItem(GROUP_STATE) ?? "{}");
        if (saved && typeof saved === "object" && !Array.isArray(saved)) {
          setState(Object.fromEntries(Object.entries(saved).filter(([, open]) => typeof open === "boolean")) as Record<string, boolean>);
        }
      } catch {
        // Storage can be unavailable, as in private windows: the defaults apply.
      }
    }, 0);
    return () => clearTimeout(timer);
  }, []);
  const set = (key: string, open: boolean) =>
    setState((current) => {
      const next = { ...current, [key]: open };
      try {
        window.localStorage.setItem(GROUP_STATE, JSON.stringify(next));
      } catch {
        // Not remembered, but still works.
      }
      return next;
    });
  return { state, set };
}

function GroupSection({
  group,
  pathname,
  saved,
  openByDefault,
  onToggle,
  onNavigate,
}: {
  group: NavGroup;
  pathname: string;
  saved: boolean | undefined;
  openByDefault: boolean;
  onToggle: (open: boolean) => void;
  onNavigate: () => void;
}) {
  const t = useTranslations("dashboard");
  // The group holding the current page always stays open.
  const holdsCurrent = group.items.some((item) => isCurrent(item.href, pathname));
  const open = holdsCurrent || (saved ?? openByDefault);
  const waiting = group.items.reduce((sum, item) => sum + (item.badge ?? 0), 0);
  const id = `nav-group-${group.key}`;
  return (
    <div className="grid gap-1">
      <button
        type="button"
        aria-expanded={open}
        aria-controls={id}
        disabled={holdsCurrent}
        onClick={() => onToggle(!open)}
        className="flex items-center gap-2 rounded-lg px-3 py-1.5 text-xs font-semibold tracking-wide text-muted-foreground uppercase hover:text-foreground disabled:cursor-default disabled:hover:text-muted-foreground"
      >
        <ChevronDown className={cn("size-4 transition-transform", !open && "-rotate-90")} aria-hidden />
        <span className="flex-1 text-left">{t(`groups.${group.key}`)}</span>
        {!open && waiting > 0 && (
          <span className="rounded-full bg-brand-red px-1.5 py-0.5 text-[10px] font-bold text-brand-red-foreground normal-case">{waiting > 99 ? "99+" : waiting}</span>
        )}
      </button>
      <div id={id} hidden={!open}>
        <NavLinks items={group.items} pathname={pathname} onNavigate={onNavigate} />
      </div>
    </div>
  );
}

function Sidebar({ data, onNavigate }: { data: DashboardData | null; onNavigate: () => void }) {
  const t = useTranslations("dashboard");
  const pathname = usePathname();
  const router = useRouter();
  const { main, groups, settings } = useNavigation(data, pathname);
  const { state, set } = useGroupState();
  const anyCurrent = groups.some((group) => group.items.some((item) => isCurrent(item.href, pathname)));
  return (
    <div className="flex h-full flex-col gap-5 rounded-3xl bg-card p-4 shadow-sm">
      <Link href="/" onClick={onNavigate} className="flex items-center gap-2 px-2 font-heading text-xl font-extrabold tracking-tight">
        <BrandMark size={34} />
        <Wordmark />
      </Link>
      <nav aria-label={t("navLabel")} className="-mx-1 grid min-h-0 flex-1 content-start gap-5 overflow-y-auto px-1">
        <NavLinks items={main} pathname={pathname} onNavigate={onNavigate} />
        {groups.length > 0 && (
          <div className="grid gap-3">
            <p className="sr-only">{t("adminHeading")}</p>
            <div aria-hidden className="mx-3 border-t border-border" />
            {groups.map((group, index) => (
              <GroupSection
                key={group.key}
                group={group}
                pathname={pathname}
                saved={state[group.key]}
                openByDefault={!anyCurrent && index === 0}
                onToggle={(open) => set(group.key, open)}
                onNavigate={onNavigate}
              />
            ))}
          </div>
        )}
      </nav>
      {/* Settings and logging out at the bottom, as in the owner's sample. */}
      <div className="grid gap-1 border-t border-border pt-3">
        {settings && <NavLinks items={[settings]} pathname={pathname} onNavigate={onNavigate} />}
        <Link href="/" onClick={onNavigate} className={itemClass(false)}>
          <ArrowLeft className="size-5" aria-hidden />
          {t("backToSite")}
        </Link>
        {data && (
          <button
            type="button"
            onClick={async () => {
              await getSupabaseBrowserClient().auth.signOut();
              onNavigate();
              router.push("/");
              router.refresh();
            }}
            className={cn(itemClass(false), "w-full")}
          >
            <LogOut className="size-5" aria-hidden />
            {t("logOut")}
          </button>
        )}
      </div>
    </div>
  );
}

/** The sidebar and top bar around every account, shop and admin page. */
export function DashboardShell({ children }: { children: ReactNode }) {
  const t = useTranslations("dashboard");
  const user = useSessionUser();
  const [data, setData] = useState<DashboardData | null>(null);
  const [menuOpen, setMenuOpen] = useState(false);
  const pathname = usePathname();

  const reload = useCallback(async () => {
    const { data: result, error } = await getSupabaseBrowserClient().rpc("my_dashboard");
    if (!error) setData(result as DashboardData);
  }, []);

  const userId = user?.id;
  useEffect(() => {
    if (!userId) return;
    // Waits a moment, as Supabase cannot make requests during its own auth callback.
    const timer = setTimeout(() => void reload(), 0);
    // The badges follow reading and new messages.
    const refresh = () => void reload();
    window.addEventListener(UNREAD_CHANGED, refresh);
    window.addEventListener(NOTIFICATIONS_CHANGED, refresh);
    window.addEventListener("focus", refresh);
    return () => {
      clearTimeout(timer);
      window.removeEventListener(UNREAD_CHANGED, refresh);
      window.removeEventListener(NOTIFICATIONS_CHANGED, refresh);
      window.removeEventListener("focus", refresh);
    };
  }, [userId, reload]);

  // Closes the phone menu when the page changes, or Escape is pressed.
  useEffect(() => {
    const timer = setTimeout(() => setMenuOpen(false), 0);
    return () => clearTimeout(timer);
  }, [pathname]);
  useEffect(() => {
    if (!menuOpen) return;
    const onKey = (event: KeyboardEvent) => event.key === "Escape" && setMenuOpen(false);
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [menuOpen]);

  const shown = user ? data : null;
  const firstName = (shown?.name ?? "").trim().split(/\s+/)[0];

  return (
    <DashboardContext.Provider value={{ user, data: shown, reload }}>
      <div className="mx-auto flex w-full max-w-[1600px] flex-1 gap-4 p-3 sm:p-4">
        <aside className="sticky top-4 hidden h-[calc(100vh-5rem)] w-64 shrink-0 lg:block">
          <Sidebar data={shown} onNavigate={() => undefined} />
        </aside>

        {menuOpen && (
          <div className="fixed inset-0 z-50 lg:hidden">
            <button type="button" aria-label={t("closeMenu")} onClick={() => setMenuOpen(false)} className="absolute inset-0 bg-black/40" />
            <div id="dashboard-menu" className="absolute inset-y-0 left-0 w-72 max-w-[85vw] p-3">
              <Sidebar data={shown} onNavigate={() => setMenuOpen(false)} />
              <button
                type="button"
                aria-label={t("closeMenu")}
                onClick={() => setMenuOpen(false)}
                className="absolute top-6 right-6 flex size-9 items-center justify-center rounded-lg hover:bg-muted"
              >
                <X className="size-5" aria-hidden />
              </button>
            </div>
          </div>
        )}

        <div className="flex min-w-0 flex-1 flex-col gap-4">
          <header className="sticky top-3 z-40 flex flex-wrap items-center gap-2 rounded-3xl bg-card/95 px-3 py-2.5 shadow-sm backdrop-blur sm:px-5">
            <button
              type="button"
              aria-label={t("openMenu")}
              aria-expanded={menuOpen}
              aria-controls="dashboard-menu"
              onClick={() => setMenuOpen(true)}
              className="flex size-10 items-center justify-center rounded-lg hover:bg-muted lg:hidden"
            >
              <Menu className="size-5" aria-hidden />
            </button>
            <p className="min-w-0 flex-1 truncate font-heading text-base font-bold sm:text-lg lg:flex-none">
              {firstName ? t("welcome", { name: firstName }) : t("welcomeAnonymous")} <span aria-hidden>👋</span>
            </p>
            {user && <DashboardSearch className="order-last w-full md:order-none md:mx-auto md:w-auto md:max-w-md md:flex-1" />}
            <div className="flex items-center gap-1">
              <AccountMenu />
              <LocaleSwitcher />
              <ThemeToggle />
            </div>
          </header>
          <main id="main" className="min-w-0 flex-1">
            {children}
          </main>
        </div>
      </div>
    </DashboardContext.Provider>
  );
}
