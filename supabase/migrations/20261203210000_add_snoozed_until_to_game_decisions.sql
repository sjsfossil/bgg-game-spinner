-- v10.11: pass-with-snooze — record when a pass snoozes a game until.
-- up: add a nullable snoozed_until timestamp to game_decisions.
--   A pass with snoozed_until NULL is a plain pass (no exclusion);
--   a pass with snoozed_until in the future excludes the game from spins.
--   Applied live 2026-12-03; existing rows keep snoozed_until NULL.
-- down (rollback): drop the column.
-- alter table public.game_decisions drop column if exists snoozed_until;

alter table public.game_decisions
  add column if not exists snoozed_until timestamptz null;
