-- v10.10: add winner_name to game_plays for the one-tap log winner picker.
-- up: add nullable text column. down (rollback): alter table public.game_plays drop column if exists winner_name;
alter table public.game_plays
  add column if not exists winner_name text null;
