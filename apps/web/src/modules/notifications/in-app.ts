import type { SupabaseClient } from "@supabase/supabase-js";

// The bell (Q-38). Each notification's type is the email template that announced the same
// event, so both say the same thing and lead to the same place.

export interface AppNotification {
  id: string;
  type: string;
  data: { role?: string; shop?: string; product?: string; reason?: string };
  read_at: string | null;
  created_at: string;
}

export interface NotificationPreference {
  category: EmailCategory;
  email_enabled: boolean;
}

/** The emails people may turn off (Q-39). Decisions about their account always email. */
export const EMAIL_CATEGORIES = ["messages", "staff"] as const;
export type EmailCategory = (typeof EMAIL_CATEGORIES)[number];

/** Where each notification leads. Matches its email's link (checked by a test). */
export const NOTIFICATION_PATHS: Record<string, string> = {
  welcome: "/account",
  application_received: "/admin/role-applications",
  application_approved: "/account",
  application_rejected: "/account",
  verification_verified: "/account/shop",
  verification_rejected: "/account/shop",
  verification_suspended: "/account/shop",
  verification_restored: "/account/shop",
  verification_revoked: "/account/shop",
  product_suspended: "/account/shop",
  product_restored: "/account/shop",
  product_published_for_you: "/account/shop/products",
  vehicle_published_for_you: "/account/shop/cargo-cars",
  shop_suspended: "/account/shop",
  shop_restored: "/account/shop",
  publishing_suspended: "/account/shop",
  publishing_restored: "/account/shop",
  role_assigned: "/account",
  role_suspended: "/account",
  role_restored: "/account",
  role_revoked: "/account",
  staff_invitation: "/account",
  staff_approved: "/account",
  staff_suspended: "/account",
  staff_restored: "/account",
  staff_removed: "/account",
  shop_review_received: "/account/shop/reviews",
  bulk_email_enabled: "/account/shop",
  bulk_email_disabled: "/account/shop",
  bulk_email_paused: "/account/shop",
  bulk_email_paused_admin: "/admin/email-lists",
  payments_enabled: "/account/shop/settings",
  payments_disabled: "/account/shop/settings",
  order_paid: "/account/orders",
  order_received: "/account/shop/orders",
  order_refunded: "/account/orders",
  order_fulfilled: "/account/orders",
  order_disputed: "/account/shop/orders",
  reward_claim_received: "/account/shop/points",
  reward_claim_confirmed: "/account/rewards",
  reward_claim_declined: "/account/rewards",
  reward_claim_rejected: "/account/rewards",
  reward_spend_requested: "/account/shop/points",
  reward_spend_confirmed: "/account/rewards",
  reward_spend_declined: "/account/rewards",
  reward_uses_settled: "/account/shop/points",
  marketer_bonus_given: "/account/rewards",
  blog_video_ready: "/admin/blog/videos",
  blog_ai_attention: "/admin/blog/ai-writer",
};

export const notificationPath = (type: string) => NOTIFICATION_PATHS[type] ?? "/account";

export const NOTIFICATIONS_PAGE_SIZE = 20;

export const listNotifications = (supabase: SupabaseClient, before?: string) =>
  supabase.rpc("my_notifications", { p_before: before ?? null, p_limit: NOTIFICATIONS_PAGE_SIZE });
export const unreadNotificationCount = (supabase: SupabaseClient) => supabase.rpc("unread_notification_count");
export const markNotificationsRead = (supabase: SupabaseClient, ids?: string[]) =>
  supabase.rpc("mark_notifications_read", { p_ids: ids ?? null });
export const listPreferences = (supabase: SupabaseClient) => supabase.rpc("my_notification_preferences");
export const setPreference = (supabase: SupabaseClient, category: EmailCategory, enabled: boolean) =>
  supabase.rpc("set_notification_preference", { p_category: category, p_email_enabled: enabled });

/** Window event sent after reading, so the header's count updates at once. */
export const NOTIFICATIONS_CHANGED = "biqbaq:notifications-changed";
