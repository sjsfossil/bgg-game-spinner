-- v10.14 -- Sync-run log: record one row per sync run
--
-- Pre-change snapshot (Supabase SQL Editor, 2026-12-05, before this change):
-- public.sync_runs does not exist yet. This migration only adds the new
-- table; no existing table and no existing data row is touched.
--
-- Up: create public.sync_runs. One row is written by the
-- sync-bgg-collection edge function for every sync run (success and
-- failure), holding the household, trigger (manual / scheduled), status,
-- HTTP status, counts, and error message if any. finished_at is stamped
-- by the edge function when the run ends; started_at is captured when
-- the run starts. household_id is null for runs that fail before the
-- household is known (for example a bad scheduled-call secret).
-- Row level security is enabled and household members can read their
-- own household's rows.
--
-- Down: drop the table (see the commented statement at the end of this
-- file). Dropping the table removes only the recorded sync runs; no other
-- table and no existing data row is affected.
--
-- The daily automatic sync (v10.14 item 1) is driven by pg_cron + pg_net.
-- These extensions are enabled here so a fresh database has them; the
-- daily job itself is created separately in the Supabase dashboard (its
-- command carries the sync secret, which must never be stored in the repo).
--
-- Up
create extension if not exists pg_cron with schema extensions;
create extension if not exists pg_net with schema extensions;

create table if not exists public.sync_runs (
  id uuid not null default gen_random_uuid(),
  household_id uuid,
  trigger text not null default 'manual',
  status text not null,
  http_status integer,
  owned_count integer,
  dized_matched_count integer,
  detail_synced_count integer,
  new_games_count integer,
  error_message text,
  started_at timestamp with time zone not null default now(),
  finished_at timestamp with time zone,
  constraint sync_runs_pkey primary key (id),
  constraint sync_runs_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint sync_runs_trigger_check check (trigger in ('manual', 'scheduled')),
  constraint sync_runs_status_check check (status in ('success', 'failure'))
);

alter table public.sync_runs enable row level security;

drop policy if exists "Members can read sync runs"
  on public.sync_runs;

create policy "Members can read sync runs"
  on public.sync_runs for select
  using (is_household_member(household_id));

create index if not exists sync_runs_household_started_idx
  on public.sync_runs using btree (household_id, started_at desc);

-- Down (rollback): run only this statement to undo the up step.
-- drop table if exists public.sync_runs;
