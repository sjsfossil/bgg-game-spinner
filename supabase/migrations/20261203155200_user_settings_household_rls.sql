-- v10.5 — household RLS for user_settings
--
-- user_settings had Row Level Security enabled but no policies, so its
-- rows were unreadable through the API. Add household-membership-based
-- policies mirroring household_settings (and games): only the row's
-- owner, or a member of a household the owner belongs to, may read,
-- insert, or update a row. user_settings is keyed by user_id rather
-- than household_id, so the household check is expressed through
-- household_members and the existing public.is_household_member()
-- helper instead of a household_id column on the row.
--
-- Pre-change snapshot (2026-12-03, Supabase SQL editor, before applying):
--   * pg_policies on public.user_settings: 0 rows (no policies)
--   * columns: user_id uuid NOT NULL, bgg_username text,
--     game_scope text NOT NULL DEFAULT 'unplayed',
--     player_count integer, available_minutes integer,
--     exclude_expansions boolean NOT NULL DEFAULT true,
--     updated_at timestamptz NOT NULL DEFAULT now()
--   * row count: 2; Row Level Security enabled: true
--   * household_members: 2 rows in 1 household; both user_settings
--     rows belong to household members.
--
-- Up (this file): create the three policies below.
-- Down (rollback): run the three DROP POLICY statements at the end of
--   this file. Row Level Security stays enabled with no policies, which
--   restores the pre-v10.5 state. No data rows are changed by either step.

-- RLS is already enabled on this table; keep the statement so the
-- migration is self-contained if it is ever replayed.
alter table public.user_settings enable row level security;

create policy "Household members can view user settings"
  on public.user_settings
  for select
  to authenticated
  using (
    user_id = auth.uid()
    or exists (
      select 1
      from public.household_members hm
      where hm.user_id = user_settings.user_id
        and public.is_household_member(hm.household_id)
    )
  );

create policy "Household members can insert user settings"
  on public.user_settings
  for insert
  to authenticated
  with check (
    user_id = auth.uid()
    or exists (
      select 1
      from public.household_members hm
      where hm.user_id = user_settings.user_id
        and public.is_household_member(hm.household_id)
    )
  );

create policy "Household members can update user settings"
  on public.user_settings
  for update
  to authenticated
  using (
    user_id = auth.uid()
    or exists (
      select 1
      from public.household_members hm
      where hm.user_id = user_settings.user_id
        and public.is_household_member(hm.household_id)
    )
  )
  with check (
    user_id = auth.uid()
    or exists (
      select 1
      from public.household_members hm
      where hm.user_id = user_settings.user_id
        and public.is_household_member(hm.household_id)
    )
  );

-- Down (rollback for v10.5) — run these statements to revert; they are
-- commented out so applying this migration only runs the up step above.
-- drop policy if exists "Household members can update user settings" on public.user_settings;
-- drop policy if exists "Household members can insert user settings" on public.user_settings;
-- drop policy if exists "Household members can view user settings" on public.user_settings;
