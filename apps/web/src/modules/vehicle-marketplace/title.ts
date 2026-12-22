/** The parts of a cargo car that make up its name. Every one may be missing (owner, 2026-12-22). */
export interface VehicleNameParts {
  year?: number | null;
  make?: string | null;
  model?: string | null;
  origin?: string | null;
  destination?: string | null;
}

/**
 * A car's name: whatever of year, make and model the dealer gave; with none, "Cargo car"
 * (translated by the caller) and the route if known. The database names cars the same way
 * for emails, messages and moderation.
 */
export function vehicleTitle(parts: VehicleNameParts, cargoCar: string) {
  const name = [parts.year ? String(parts.year) : "", parts.make?.trim() ?? "", parts.model?.trim() ?? ""].filter(Boolean).join(" ");
  if (name) return name;
  const route = vehicleRoute(parts);
  return route ? `${cargoCar}: ${route}` : cargoCar;
}

/** "Toronto → Lagos", or just the city that is known, or "" with neither. */
export const vehicleRoute = (parts: Pick<VehicleNameParts, "origin" | "destination">) =>
  [parts.origin?.trim() ?? "", parts.destination?.trim() ?? ""].filter(Boolean).join(" → ");
