"use client";

import { useFormatter, useTranslations } from "next-intl";
import { useEffect, useState } from "react";
import { cardClass, headingClass } from "@/components/account/account-dashboard";
import { useNotificationText } from "@/components/notifications/notification-centre";
import { Link } from "@/i18n/navigation";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { cn } from "@/lib/utils";
import {
  markNotificationsRead,
  notificationPath,
  NOTIFICATIONS_CHANGED,
  listNotifications,
  type AppNotification,
} from "@/modules/notifications/in-app";

const SHOWN = 5;

/**
 * The latest notifications from the bell, under Apply for a role (owner's request, 2026-11-28,
 * Q-75), so people see what happened to their applications right where they applied.
 */
export function RecentNotificationsCard() {
  const t = useTranslations("notifications");
  const tAccount = useTranslations("account");
  const format = useFormatter();
  const text = useNotificationText();
  const [items, setItems] = useState<AppNotification[] | null>(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    const supabase = getSupabaseBrowserClient();
    let current = true;
    const load = () =>
      void listNotifications(supabase).then(({ data, error }) => {
        if (!current) return;
        setFailed(Boolean(error));
        if (!error) setItems(((data ?? []) as AppNotification[]).slice(0, SHOWN));
      });
    load();
    window.addEventListener(NOTIFICATIONS_CHANGED, load);
    return () => {
      current = false;
      window.removeEventListener(NOTIFICATIONS_CHANGED, load);
    };
  }, []);

  function opened(item: AppNotification) {
    if (item.read_at) return;
    void markNotificationsRead(getSupabaseBrowserClient(), [item.id]).then(() => window.dispatchEvent(new Event(NOTIFICATIONS_CHANGED)));
  }

  return (
    <section className={cardClass} aria-labelledby="recent-notifications">
      <h2 id="recent-notifications" className={headingClass}>{tAccount("notificationsTitle")}</h2>
      {failed && <p className="mt-3 text-sm text-destructive">{t("errors.loadFailed")}</p>}
      {items === null && !failed && <p className="mt-3 text-sm text-muted-foreground">{t("loading")}</p>}
      {items?.length === 0 && <p className="mt-3 text-sm text-muted-foreground">{t("empty")}</p>}
      {items && items.length > 0 && (
        <ul aria-label={tAccount("notificationsTitle")} className="mt-3 grid gap-1">
          {items.map((item) => (
            <li key={item.id}>
              <Link
                href={notificationPath(item.type)}
                prefetch={false}
                onClick={() => opened(item)}
                className={cn("grid gap-0.5 rounded-xl px-3 py-2.5 text-sm hover:bg-muted", !item.read_at && "bg-muted/60")}
              >
                <span className={cn("break-words", item.read_at ? "font-medium" : "font-bold")}>
                  {!item.read_at && <span className="sr-only">{t("unreadLabel")} </span>}
                  {text(item)}
                </span>
                {/* Reasons were typed by people, and are shown as plain text. */}
                {item.data.reason && <span className="break-words text-muted-foreground">{t("reason", { reason: item.data.reason })}</span>}
                <time dateTime={item.created_at} className="text-xs text-muted-foreground">
                  {format.dateTime(new Date(item.created_at), { dateStyle: "medium", timeStyle: "short" })}
                </time>
              </Link>
            </li>
          ))}
        </ul>
      )}
      <Link href="/account/notifications" prefetch={false} className="mt-3 inline-block text-sm font-semibold underline underline-offset-4">
        {tAccount("allNotifications")}
      </Link>
    </section>
  );
}
