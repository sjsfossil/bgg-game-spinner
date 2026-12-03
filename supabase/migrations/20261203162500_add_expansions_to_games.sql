-- Stage A (v10.6) -- Expansion awareness: owned-expansion note (display only)
--
-- Pre-change snapshot (Supabase SQL Editor, 2026-12-03, before this change):
--   public.games: 35 columns, no "expansions" column.
--   Rows: 1,008 total; 879 owned (all item_type = 'boardgame', owned = true);
--   129 rows with item_type = 'expansion', all owned = false.
--   Panda Royale (bgg_id 398996) exists as an owned boardgame row.
--   No data rows were modified by this migration.
--
-- Up: add a nullable JSON column "expansions" to public.games (jsonb, the
--   same JSON type used for mechanics, categories, designers, artists,
--   publishers and families). Each entry is an owned-expansion object:
--   {"bgg_id": <BGG id>, "name": "<expansion name>"}.
--   The column is display-only: expansions never enter the spinner, the
--   owned/base counts, the Howl Score, or Collection Health.
--   NULL means "not yet computed by a sync"; an empty array means the sync
--   ran and found no owned expansions for that game.
--
-- Down: drop the column (see the commented statement at the end of this
--   file). Dropping the column removes only the stored expansion notes;
--   no other table and no existing data row is affected.

-- Up
alter table public.games
  add column if not exists expansions jsonb null;

-- Down (rollback): run only this statement to undo the up step.
-- alter table public.games drop column if exists expansions;
