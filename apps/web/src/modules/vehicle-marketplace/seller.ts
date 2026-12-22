import type { SupabaseClient } from "@supabase/supabase-js";
import { z } from "zod";

export const MAX_RESTRICTIONS = 10;

// Every detail is optional: buyers can always message the dealer (owner, 2026-12-22). Left
// empty, a field is saved as nothing; filled in, it must still make sense.
const blankToNull = (value: unknown) => (value === undefined || (typeof value === "string" && value.trim() === "") ? null : value);
const optionalText = (max: number) => z.preprocess(blankToNull, z.string().trim().max(max, "tooLong").nullable());
const optionalWhole = (error: string, min: number, max: number) =>
  z.preprocess(blankToNull, z.coerce.number({ error }).int(error).min(min, error).max(max, error).nullable());

// Error values are keys into the shopVehicles.errors messages. The database applies the same rules.
export const vehicleSchema = z.object({
  make: optionalText(40),
  model: optionalText(60),
  year: optionalWhole("yearInvalid", 1980, new Date().getFullYear() + 1),
  origin: optionalText(80),
  destination: optionalText(80),
  departure: z.preprocess(blankToNull, z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "departureInvalid").nullable()),
  availableKg: optionalWhole("kgInvalid", 0, 100000),
  restrictions: z.array(z.string().trim().min(1).max(120, "tooLong")).max(MAX_RESTRICTIONS, "tooManyRestrictions"),
  cargoStatus: z.enum(["accepting_cargo", "full"]),
});
export type VehicleForm = z.infer<typeof vehicleSchema>;

/** One restriction per line. Blank lines are dropped. */
export const parseRestrictions = (text: string) => text.split(/\r?\n/).map((line) => line.trim()).filter(Boolean);

export interface MyVehicle {
  /** How many cars the seller has in all, for pages. */
  total: number;
  id: string;
  slug: string;
  make: string | null;
  model: string | null;
  year: number | null;
  origin_city: string | null;
  destination_city: string | null;
  departure_date: string | null;
  available_kg: number | null;
  restrictions: string[];
  cargo_status: "accepting_cargo" | "full";
  status: "draft" | "published" | "unpublished" | "archived" | "suspended";
  views: number;
  photos: { id: string; secure_url: string; is_primary: boolean; display_order: number; entity_id: string }[];
  is_public: boolean;
}

// Every function here is also checked by the database, whatever this code or the page does.

export const MY_VEHICLES_PAGE_SIZE = 20;
/** One shop's cars, for its owner or an Admin or Co-admin working on behalf of the seller. */
export const listShopVehicles = (supabase: SupabaseClient, sellerId: string, page = 1) =>
  supabase.rpc("shop_vehicle_listings", { p_seller: sellerId, p_limit: MY_VEHICLES_PAGE_SIZE, p_offset: (Math.max(page, 1) - 1) * MY_VEHICLES_PAGE_SIZE });
/** A new car goes into the named shop; an edit stays in the car's own shop. */
export const saveVehicle = (supabase: SupabaseClient, id: string | null, form: VehicleForm, sellerId: string) =>
  supabase.rpc("save_vehicle_listing", {
    p_id: id,
    p_seller: sellerId,
    p_make: form.make,
    p_model: form.model,
    p_year: form.year,
    p_origin: form.origin,
    p_destination: form.destination,
    p_departure: form.departure,
    p_available_kg: form.availableKg,
    p_restrictions: form.restrictions,
    p_cargo_status: form.cargoStatus,
  });
export const publishVehicle = (supabase: SupabaseClient, id: string) => supabase.rpc("publish_vehicle_listing", { p_id: id });
export const unpublishVehicle = (supabase: SupabaseClient, id: string) => supabase.rpc("unpublish_vehicle_listing", { p_id: id });
export const deleteVehicle = (supabase: SupabaseClient, id: string) => supabase.rpc("delete_vehicle_listing", { p_id: id });
export const makeMainVehiclePhoto = (supabase: SupabaseClient, id: string) => supabase.rpc("make_vehicle_image_primary", { p_asset_id: id });

/** Maps a refusal to a message, without showing the database's wording. */
export function vehicleErrorKey(error: { code?: string; message?: string }): string {
  const known: Record<string, string> = {
    VERIFICATION_REQUIRED: "verificationRequired",
    DEPARTURE_IN_PAST: "departureInvalid",
    DETAILS_INVALID: "invalid",
    LISTING_INCOMPLETE: "needsPhoto",
    SELLER_PUBLISHING_SUSPENDED: "publishingSuspended",
    LISTING_NOT_PUBLISHABLE: "changed",
    LISTING_NOT_PUBLISHED: "changed",
    LISTING_NOT_EDITABLE: "notEditable",
    LISTING_SUSPENDED: "notEditable",
    LAST_PHOTO: "lastPhoto",
    ON_BEHALF_DISABLED: "onBehalfOff",
  };
  if (error.message && known[error.message]) return known[error.message];
  return error.code === "42501" ? "notAllowed" : "generic";
}
