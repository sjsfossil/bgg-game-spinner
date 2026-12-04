-- v10.13 -- Burn-down: record the size of the unplayed pile on every sync
--
-- Pre-change snapshot (Supabase SQL Editor, 2026-12-04, before this change):
--   public.collection_snapshots does not exist yet (it is not in the
--   2026-12-03 full schema snapshot, which lists 12 tables). This migration
--   only adds the new table; no existing table and no existing data row is
--   touched. 879 owned base games, 645 unplayed (BGG num_plays = 0).
--   There is no history of the pile size over time: BGG num_plays is
--   overwritten on each sync, so the burn-down trend starts with the first
--   snapshot row recorded by the sync edge function.
--
-- Up: create public.collection_snapshots. One row is written by the
--   sync-bgg-collection edge function after each successful sync, holding
--   the owned / played / unplayed counts at that moment. Played means
--   num_plays > 0. The check constraint keeps the three counts consistent.
--   Row level security is enabled and household members can manage their
--   own household's rows, matching game_plays and the other app tables
--   (see 20261203225600_full_schema_snapshot_policies_functions.sql).
--
-- Down: drop the table (see the commented statement at the end of this
--   file). Dropping the table removes only the recorded snapshots; no other
--   table and no existing data row is affected.

-- Up
create table if not exists public.collection_snapshots (
  id uuid not null default gen_random_uuid(),
  household_id uuid not null,
  recorded_at timestamp with time zone not null default now(),
  owned_count integer not null,
  played_count integer not null,
  unplayed_count integer not null,
  constraint collection_snapshots_pkey primary key (id),
  constraint collection_snapshots_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint collection_snapshots_counts_check check (
    owned_count >= 0 and played_count >= 0 and unplayed_count >= 0
    and played_count + unplayed_count = owned_count
  )
);

alter table public.collection_snapshots enable row level security;

drop policy if exists "Members manage collection snapshots"
  on public.collection_snapshots;

create policy "Members manage collection snapshots"
  on public.collection_snapshots for all
  using (is_household_member(household_id))
  with check (is_household_member(household_id));

create index if not exists collection_snapshots_household_recorded_idx
  on public.collection_snapshots using btree (household_id, recorded_at);

-- Down (rollback): run only this statement to undo the up step.
-- drop table if exists public.collection_snapshots;
