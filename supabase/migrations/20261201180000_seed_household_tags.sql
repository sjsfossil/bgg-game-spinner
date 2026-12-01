-- Seed the household tags the app depends on ("Dized Tutorial" and "Need to Learn").
-- These are the tags the v9.2 setup SQL originally created; that SQL was never
-- committed to the repo, so this migration makes the database state reproducible.
-- Idempotent: does nothing if the tags already exist.
insert into public.household_tags (id, household_id, name, created_by, created_at)
values
  ('8f3d4904-cf3b-44f9-bb05-836292478097', '99d75782-3c19-4581-9498-17655ccdca44', 'Dized Tutorial', null, '2026-08-11 19:03:43.811952+00'),
  ('fb1ff838-bacc-4a9d-a262-082a3efc851c', '99d75782-3c19-4581-9498-17655ccdca44', 'Need to Learn', null, '2026-08-11 19:03:43.811952+00')
on conflict (household_id, name) do nothing;
