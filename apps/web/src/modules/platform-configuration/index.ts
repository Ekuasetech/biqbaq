import type { SupabaseClient } from "@supabase/supabase-js";

export type SettingKind = "toggle" | "number" | "megabytes" | "formats";

export interface SettingDefinition {
  key: string;
  /** Used for its labels in the settings.items messages, as message keys cannot contain dots. */
  id: string;
  kind: SettingKind;
  min?: number;
  max?: number;
  /** Shown only while this toggle is on, such as the reward points figures (Q-78). */
  shownWhen?: string;
}

export const FORMATS = ["jpg", "png", "webp"] as const;
const MEGABYTE = 1024 * 1024;

// Only settings that do something today. Others wait for the feature they control, so
// nothing here looks like a working switch when it is not. The database has its own limits
// and the final say, and these must match them.
export const SETTING_GROUPS: { id: string; settings: SettingDefinition[] }[] = [
  {
    id: "publishing",
    settings: [
      { key: "publishing.global_enabled", id: "publishingGlobal", kind: "toggle" },
      { key: "publishing.verified_enabled", id: "publishingVerified", kind: "toggle" },
      { key: "publishing.unverified_enabled", id: "publishingUnverified", kind: "toggle" },
      // PRD §6.3: Admins and Co-admins publishing for sellers (roadmap item 8).
      { key: "publishing.on_behalf_enabled", id: "publishingOnBehalf", kind: "toggle" },
      { key: "publishing.unverified_allowance", id: "unverifiedAllowance", kind: "number", min: 0, max: 1000 },
    ],
  },
  {
    id: "features",
    settings: [
      { key: "reviews.enabled", id: "reviewsEnabled", kind: "toggle" },
      { key: "favourites.enabled", id: "favouritesEnabled", kind: "toggle" },
      { key: "reviews.max_per_hour", id: "reviewsPerHour", kind: "number", min: 1, max: 100 },
      { key: "comments.enabled", id: "commentsEnabled", kind: "toggle" },
      { key: "comments.max_per_hour", id: "commentsPerHour", kind: "number", min: 1, max: 100 },
      // Q-74: Blog Writers publishing their own posts without review.
      { key: "blog.writers_publish_enabled", id: "writersPublish", kind: "toggle" },
    ],
  },
  {
    id: "email",
    settings: [{ key: "email.notifications_enabled", id: "emailNotifications", kind: "toggle" }],
  },
  {
    id: "contact",
    settings: [
      { key: "contact.max_per_ip_hour", id: "contactPerIp", kind: "number", min: 1, max: 1000 },
      { key: "contact.max_per_email_hour", id: "contactPerEmail", kind: "number", min: 1, max: 1000 },
      { key: "contact.max_per_seller_hour", id: "contactPerSeller", kind: "number", min: 1, max: 100000 },
    ],
  },
  {
    id: "messages",
    settings: [
      { key: "messages.max_per_hour", id: "messagesPerHour", kind: "number", min: 5, max: 1000 },
      { key: "messages.max_new_conversations_per_hour", id: "conversationsPerHour", kind: "number", min: 1, max: 100 },
    ],
  },
  {
    id: "bulkEmail",
    settings: [
      { key: "bulk_email.max_recipients_per_day", id: "bulkRecipients", kind: "number", min: 1, max: 100000 },
      { key: "bulk_email.max_campaigns_per_day", id: "bulkCampaigns", kind: "number", min: 1, max: 20 },
      { key: "bulk_email.max_new_addresses_per_day", id: "bulkNewAddresses", kind: "number", min: 1, max: 10000 },
      { key: "bulk_email.max_single_per_day", id: "bulkSingles", kind: "number", min: 1, max: 1000 },
      { key: "bulk_email.max_complaints_30d", id: "bulkComplaints", kind: "number", min: 1, max: 100 },
      { key: "bulk_email.max_unsubscribe_percent", id: "bulkUnsubscribes", kind: "number", min: 1, max: 50 },
      { key: "bulk_email.max_bounce_percent", id: "bulkBounces", kind: "number", min: 1, max: 20 },
      { key: "invoices.max_per_day", id: "invoicesPerDay", kind: "number", min: 1, max: 1000 },
    ],
  },
  {
    id: "payments",
    settings: [
      { key: "payments.enabled", id: "paymentsEnabled", kind: "toggle" },
      { key: "payments.max_quantity", id: "paymentsMaxQuantity", kind: "number", min: 1, max: 1000 },
      { key: "payments.max_checkouts_per_hour", id: "paymentsCheckouts", kind: "number", min: 1, max: 1000 },
    ],
  },
  {
    // Buyer reward points (PRD §13A, Q-78): the figures appear once the programme is on.
    id: "rewards",
    settings: [
      { key: "rewards.enabled", id: "rewardsEnabled", kind: "toggle" },
      { key: "rewards.welcome_points", id: "rewardsWelcome", kind: "number", min: 0, max: 100000, shownWhen: "rewards.enabled" },
      { key: "rewards.max_points", id: "rewardsMax", kind: "number", min: 0, max: 1000000, shownWhen: "rewards.enabled" },
      { key: "rewards.max_buyers", id: "rewardsBuyers", kind: "number", min: 0, max: 1000000, shownWhen: "rewards.enabled" },
      { key: "rewards.points_per_cad", id: "rewardsPerCad", kind: "number", min: 1, max: 10000, shownWhen: "rewards.enabled" },
      { key: "rewards.min_sale_cad", id: "rewardsMinSale", kind: "number", min: 1, max: 100000, shownWhen: "rewards.enabled" },
      { key: "rewards.points_per_sale", id: "rewardsPerSale", kind: "number", min: 1, max: 100000, shownWhen: "rewards.enabled" },
      { key: "rewards.repeat_enabled", id: "rewardsRepeat", kind: "toggle", shownWhen: "rewards.enabled" },
      // Q-84: a verified phone before claiming or spending. Needs Twilio's keys on the server.
      { key: "rewards.phone_required", id: "rewardsPhone", kind: "toggle", shownWhen: "rewards.enabled" },
      { key: "phone.max_codes_per_hour", id: "phoneCodes", kind: "number", min: 1, max: 20, shownWhen: "rewards.enabled" },
    ],
  },
  {
    // Blog posts as YouTube Shorts (Q-85), with the channel connection shown under the switch.
    id: "blogVideos",
    settings: [{ key: "blog.videos_enabled", id: "blogVideos", kind: "toggle" }],
  },
  {
    // Portfolios for every member (Q-87): a developer link and a simple page, off until launch.
    id: "portfolio",
    settings: [{ key: "portfolio.enabled", id: "portfolioEnabled", kind: "toggle" }],
  },
  {
    // Marketer referral bonus (Q-82): points for referred shops that become verified.
    id: "marketerBonus",
    settings: [
      { key: "rewards.marketer_bonus_enabled", id: "marketerBonusEnabled", kind: "toggle" },
      { key: "rewards.marketer_bonus_points", id: "marketerBonusPoints", kind: "number", min: 1, max: 100000, shownWhen: "rewards.marketer_bonus_enabled" },
      { key: "rewards.marketer_bonus_monthly_cap", id: "marketerBonusCap", kind: "number", min: 0, max: 1000, shownWhen: "rewards.marketer_bonus_enabled" },
    ],
  },
  {
    id: "ads",
    settings: [{ key: "ads.max_per_section", id: "adsPerSection", kind: "number", min: 1, max: 6 }],
  },
  {
    id: "api",
    settings: [{ key: "api.max_requests_per_hour", id: "apiRequests", kind: "number", min: 10, max: 100000 }],
  },
  {
    id: "staff",
    settings: [{ key: "staff.max_invitations_per_hour", id: "staffInvitations", kind: "number", min: 1, max: 100 }],
  },
  {
    id: "media",
    settings: [
      { key: "media.max_image_bytes", id: "maxImageSize", kind: "megabytes", min: 0.1, max: 10 },
      { key: "media.max_dimension", id: "maxDimension", kind: "number", min: 500, max: 10000 },
      { key: "media.max_images", id: "maxImages", kind: "number", min: 1, max: 20 },
      { key: "media.allowed_formats", id: "allowedFormats", kind: "formats" },
    ],
  },
];

export const findSetting = (key: string) => SETTING_GROUPS.flatMap((group) => group.settings).find((setting) => setting.key === key);

/** Turns what was typed or ticked into the stored value. Null means it is not acceptable. */
export function parseSettingInput(setting: SettingDefinition, input: string | string[] | boolean): unknown {
  if (setting.kind === "toggle") return typeof input === "boolean" ? input : null;
  if (setting.kind === "formats") {
    if (!Array.isArray(input) || input.length === 0) return null;
    return FORMATS.filter((format) => input.includes(format));
  }
  if (typeof input !== "string" || !/^\d+(\.\d+)?$/.test(input.trim())) return null;
  const number = Number(input);
  if (number < (setting.min ?? 0) || number > (setting.max ?? Infinity)) return null;
  if (setting.kind === "megabytes") return Math.round(number * MEGABYTE);
  return Number.isInteger(number) ? number : null;
}

/** The stored value in the form its input uses. */
export function settingInputValue(setting: SettingDefinition, value: unknown): string {
  if (setting.kind === "megabytes" && typeof value === "number") return String(Math.round((value / MEGABYTE) * 100) / 100);
  return String(value);
}

export const listSettings = (supabase: SupabaseClient) => supabase.from("platform_settings").select("key, value, updated_at");

export const updateSetting = (supabase: SupabaseClient, key: string, value: unknown, reason: string) =>
  supabase.rpc("update_platform_setting", { p_key: key, p_value: value, p_reason: reason });

export interface SettingChange {
  id: string;
  key: string;
  old_value: unknown;
  new_value: unknown;
  actor_name: string | null;
  actor_email: string | null;
  reason: string | null;
  created_at: string;
}

export const listSettingHistory = (supabase: SupabaseClient) => supabase.rpc("admin_setting_history", { p_limit: 20 });

/** Maps a refusal to a message, without showing the database's wording. */
export function settingErrorKey(error: { code?: string; message?: string }): string {
  if (error.message === "REASON_REQUIRED") return "reasonRequired";
  if (error.message === "REASON_TOO_LONG") return "reasonTooLong";
  if (error.message === "SETTING_OUT_OF_RANGE" || error.message === "SETTING_WRONG_TYPE") return "invalidValue";
  return error.code === "42501" ? "notAllowed" : "generic";
}
