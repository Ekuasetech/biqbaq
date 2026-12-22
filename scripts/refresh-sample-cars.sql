-- Keeps the sample cargo cars' departure dates in the future on the local copy, so they stay
-- listed (a car leaves the site once its date has passed). The days after today match
-- supabase/seed.sql. Only the sample cars (ids 10000000-…) are touched. Run by
-- scripts/test-e2e-local.sh before it builds the site.
update public.vehicle_listings v set departure_date = (now() at time zone 'America/Toronto')::date + o.days
from (values
  ('10000000-0000-4000-8000-000000000001'::uuid, 30),
  ('10000000-0000-4000-8000-000000000002'::uuid, 37),
  ('10000000-0000-4000-8000-000000000003'::uuid, 45),
  ('10000000-0000-4000-8000-000000000004'::uuid, 64),
  ('10000000-0000-4000-8000-000000000005'::uuid, 68),
  ('10000000-0000-4000-8000-000000000006'::uuid, 71),
  ('10000000-0000-4000-8000-000000000007'::uuid, 76),
  ('10000000-0000-4000-8000-000000000008'::uuid, 80),
  ('10000000-0000-4000-8000-000000000009'::uuid, 89),
  ('10000000-0000-4000-8000-000000000010'::uuid, 93),
  ('10000000-0000-4000-8000-000000000011'::uuid, 101),
  ('10000000-0000-4000-8000-000000000012'::uuid, 107)
) o (id, days)
where v.id = o.id;
