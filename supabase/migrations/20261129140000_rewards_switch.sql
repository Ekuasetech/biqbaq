-- The on/off switch for buyer reward points (PRD §13A, Q-76), added early for the front
-- page's rewards section (owner's request, 2026-11-28, Q-77). The owner chose to show the full
-- offer now, before the points programme is built, after being told that new sign-ups would
-- not receive points until it is. So the switch starts on. It is public, as the front page
-- reads it, and joins the Settings page together with the programme it controls.

insert into public.platform_settings (key, value, description, is_public) values
  ('rewards.enabled', 'true', 'Buyer reward points on or off (PRD §13A). Also shows the front page rewards section', true)
on conflict (key) do nothing;
