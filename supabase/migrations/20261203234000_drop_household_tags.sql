-- v10.12: Remove the household tags system entirely.
--
-- Dized tutorial availability is now detected automatically during the
-- BGG sync (Dized sitemap match, stored on games.dized_url) and
-- "Need to Learn" goes away with no replacement.
--
-- This is the only destructive change in v10.12 and it is limited to
-- the two tag tables (owner-approved). No other table, row, play,
-- pass, or queue entry is touched.
--
-- Rollback: recreate the tables from the Dec 3, 2026 schema snapshots
-- (20261203225500_full_schema_snapshot_tables.sql and
-- 20261203225600_full_schema_snapshot_policies_functions.sql), then
-- re-seed the standard tags from
-- 20261201180000_seed_household_tags.sql. Individual tag rows are
-- not recoverable after the drop.

drop table if exists public.game_tags cascade;
drop table if exists public.household_tags cascade;

-- Track when each game's Dized detection was last refreshed.
alter table public.games
  add column if not exists dized_checked_at timestamptz;
