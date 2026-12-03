-- Full schema snapshot: tables (part 1 of 2).
--
-- Captured read-only from the live Supabase project yivnzvgexutjacljqijr
-- (bgg-game-spinner / The Howling Meeple Companion) on 2026-12-03, from
-- pg_catalog / information_schema metadata only. No data, policies,
-- tables or triggers were changed on the live database to produce this
-- file, and it was not run against the live database.
--
-- This file restates, in one place, the complete live schema as it stood
-- on 2026-12-03: 12 tables, 115 columns (games: 36), 55 constraints,
-- 44 indexes. RLS policies, helper functions and the event trigger are
-- in the companion file 20261203225600_full_schema_snapshot_policies_functions.sql.
--
-- The earlier migrations in this folder remain the incremental history
-- (including the seed data in 20261201180000_seed_household_tags.sql,
-- which is data, not schema, and is intentionally not repeated here).
-- Together, the two snapshot files reproduce the live schema on an empty
-- database (in timestamp order). Every statement is idempotent
-- (IF NOT EXISTS / IF EXISTS), so the files are also safe to apply on
-- top of a database that already has the earlier migrations.
--
-- Not captured here (deliberately, they are Supabase platform objects,
-- not app schema): the realtime/storage triggers, the other six
-- platform event triggers (issue_graphql_placeholder,
-- issue_pg_cron_access, issue_pg_graphql_access, issue_pg_net_access,
-- pgrst_ddl_watch, pgrst_drop_watch), and the platform extensions
-- (pg_stat_statements, supabase_vault, uuid-ossp). There are no views
-- and no ordinary (row-level) triggers on any public table in the live
-- database. The two identity columns (games.id, game_decisions.id)
-- use the sequences games_id_seq and game_decisions_id_seq, which are
-- created automatically by the GENERATED ... AS IDENTITY clauses below.

create extension if not exists "pgcrypto";

-- ---------------------------------------------------------------------------
-- households (4 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.households (
  id uuid not null default gen_random_uuid(),
  name text not null,
  created_by uuid,
  created_at timestamp with time zone not null default now(),
  constraint households_pkey primary key (id),
  constraint households_created_by_fkey foreign key (created_by)
    references auth.users (id) on delete set null
);

-- ---------------------------------------------------------------------------
-- household_members (4 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.household_members (
  household_id uuid not null,
  user_id uuid not null,
  role text not null default 'member'::text,
  created_at timestamp with time zone not null default now(),
  constraint household_members_pkey primary key (household_id, user_id),
  constraint household_members_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint household_members_user_id_fkey foreign key (user_id)
    references auth.users (id) on delete cascade,
  constraint household_members_role_check
    check ((role = any (array['owner'::text, 'member'::text])))
);

-- ---------------------------------------------------------------------------
-- household_settings (9 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.household_settings (
  household_id uuid not null,
  bgg_username text,
  game_scope text not null default 'unplayed'::text,
  player_count integer,
  available_minutes integer,
  exclude_expansions boolean not null default true,
  updated_at timestamp with time zone not null default now(),
  selection_mode text not null default 'recommended'::text,
  dized_only boolean not null default false,
  constraint household_settings_pkey primary key (household_id),
  constraint household_settings_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint household_settings_game_scope_check
    check ((game_scope = any (array['unplayed'::text, 'all'::text]))),
  constraint household_settings_selection_mode_check
    check ((selection_mode = any (array['random'::text, 'recommended'::text, 'highest'::text, 'overdue'::text])))
);

-- ---------------------------------------------------------------------------
-- household_tags (5 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.household_tags (
  id uuid not null default gen_random_uuid(),
  household_id uuid not null,
  name text not null,
  created_by uuid,
  created_at timestamp with time zone not null default now(),
  constraint household_tags_pkey primary key (id),
  constraint household_tags_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint household_tags_created_by_fkey foreign key (created_by)
    references auth.users (id) on delete set null,
  constraint household_tags_household_id_name_key unique (household_id, name)
);

-- ---------------------------------------------------------------------------
-- user_settings (7 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.user_settings (
  user_id uuid not null,
  bgg_username text,
  game_scope text not null default 'unplayed'::text,
  player_count integer,
  available_minutes integer,
  exclude_expansions boolean not null default true,
  updated_at timestamp with time zone not null default now(),
  constraint user_settings_pkey primary key (user_id),
  constraint user_settings_user_id_fkey foreign key (user_id)
    references auth.users (id) on delete cascade,
  constraint user_settings_game_scope_check
    check ((game_scope = any (array['unplayed'::text, 'all'::text])))
);

-- ---------------------------------------------------------------------------
-- player_profiles (9 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.player_profiles (
  id uuid not null default gen_random_uuid(),
  household_id uuid not null,
  linked_user_id uuid,
  display_name text not null,
  avatar_color text not null default '#8b5cf6'::text,
  active boolean not null default true,
  created_by uuid,
  created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now(),
  constraint player_profiles_pkey primary key (id),
  constraint player_profiles_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint player_profiles_linked_user_id_fkey foreign key (linked_user_id)
    references auth.users (id) on delete set null,
  constraint player_profiles_created_by_fkey foreign key (created_by)
    references auth.users (id) on delete set null,
  constraint player_profiles_display_name_check
    check (((char_length(trim(both from display_name)) >= 1)
      and (char_length(trim(both from display_name)) <= 60))),
  constraint player_profiles_unique_household_id_display_name
    unique (household_id, display_name),
  constraint player_profiles_unique_household_id_linked_user_id
    unique (household_id, linked_user_id),
  constraint player_profiles_unique_id_household_id unique (id, household_id)
);

-- ---------------------------------------------------------------------------
-- games (36 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.games (
  id bigint not null generated by default as identity,
  user_id uuid not null,
  bgg_id bigint not null,
  name text not null,
  year_published integer,
  owned boolean not null default true,
  num_plays integer not null default 0,
  item_type text,
  min_players integer,
  max_players integer,
  min_play_time integer,
  max_play_time integer,
  average_rating numeric,
  weight numeric,
  comment text,
  private_comment text,
  image_url text,
  thumbnail_url text,
  dized_url text,
  has_dized_tutorial boolean,
  last_bgg_sync timestamp with time zone,
  created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now(),
  household_id uuid not null,
  description text,
  min_age integer,
  mechanics jsonb not null default '[]'::jsonb,
  categories jsonb not null default '[]'::jsonb,
  designers jsonb not null default '[]'::jsonb,
  artists jsonb not null default '[]'::jsonb,
  publishers jsonb not null default '[]'::jsonb,
  families jsonb not null default '[]'::jsonb,
  bgg_rank integer,
  rating_count integer,
  detail_synced_at timestamp with time zone,
  expansions jsonb,
  constraint games_pkey primary key (id),
  constraint games_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint games_user_id_fkey foreign key (user_id)
    references auth.users (id) on delete cascade
);

-- ---------------------------------------------------------------------------
-- game_tags (5 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.game_tags (
  household_id uuid not null,
  game_id bigint not null,
  tag_id uuid not null,
  created_by uuid,
  created_at timestamp with time zone not null default now(),
  constraint game_tags_pkey primary key (game_id, tag_id),
  constraint game_tags_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint game_tags_game_id_fkey foreign key (game_id)
    references public.games (id) on delete cascade,
  constraint game_tags_tag_id_fkey foreign key (tag_id)
    references public.household_tags (id) on delete cascade,
  constraint game_tags_created_by_fkey foreign key (created_by)
    references auth.users (id) on delete set null
);

-- ---------------------------------------------------------------------------
-- game_plays (10 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.game_plays (
  id uuid not null default gen_random_uuid(),
  household_id uuid not null,
  game_id bigint not null,
  logged_by uuid,
  player_count integer,
  duration_minutes integer,
  rating integer,
  notes text,
  played_at timestamp with time zone not null default now(),
  winner_name text,
  constraint game_plays_pkey primary key (id),
  constraint game_plays_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint game_plays_game_id_fkey foreign key (game_id)
    references public.games (id) on delete cascade,
  constraint game_plays_logged_by_fkey foreign key (logged_by)
    references auth.users (id) on delete set null,
  constraint game_plays_rating_check check (((rating >= 1) and (rating <= 5))),
  constraint game_plays_id_household_id_key unique (id, household_id)
);

-- ---------------------------------------------------------------------------
-- game_play_participants (10 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.game_play_participants (
  id uuid not null default gen_random_uuid(),
  household_id uuid not null,
  play_id uuid not null,
  player_id uuid not null,
  score numeric,
  placement integer,
  is_winner boolean not null default false,
  team_name text,
  notes text,
  created_at timestamp with time zone not null default now(),
  constraint game_play_participants_pkey primary key (id),
  constraint game_play_participants_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint game_play_participants_play_id_household_id_fkey
    foreign key (play_id, household_id)
    references public.game_plays (id, household_id) on delete cascade,
  constraint game_play_participants_player_id_household_id_fkey
    foreign key (player_id, household_id)
    references public.player_profiles (id, household_id) on delete restrict,
  constraint game_play_participants_placement_check
    check (((placement is null) or (placement > 0))),
  constraint game_play_participants_play_id_player_id_key unique (play_id, player_id)
);

-- ---------------------------------------------------------------------------
-- game_decisions (10 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.game_decisions (
  id bigint not null generated by default as identity,
  user_id uuid not null,
  game_id bigint not null,
  decision text not null,
  player_count integer,
  available_minutes integer,
  session_id uuid,
  created_at timestamp with time zone not null default now(),
  household_id uuid not null,
  snoozed_until timestamp with time zone,
  constraint game_decisions_pkey primary key (id),
  constraint game_decisions_game_id_fkey foreign key (game_id)
    references public.games (id) on delete cascade,
  constraint game_decisions_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint game_decisions_user_id_fkey foreign key (user_id)
    references auth.users (id) on delete cascade,
  constraint game_decisions_decision_check
    check ((decision = any (array['play'::text, 'pass'::text])))
);

-- ---------------------------------------------------------------------------
-- game_night_queue (6 columns)
-- ---------------------------------------------------------------------------
create table if not exists public.game_night_queue (
  id uuid not null default gen_random_uuid(),
  household_id uuid not null,
  game_id bigint not null,
  added_by uuid,
  position integer not null default 1,
  created_at timestamp with time zone not null default now(),
  constraint game_night_queue_pkey primary key (id),
  constraint game_night_queue_household_id_fkey foreign key (household_id)
    references public.households (id) on delete cascade,
  constraint game_night_queue_game_id_fkey foreign key (game_id)
    references public.games (id) on delete cascade,
  constraint game_night_queue_added_by_fkey foreign key (added_by)
    references auth.users (id) on delete set null,
  constraint game_night_queue_household_id_game_id_key unique (household_id, game_id)
);

-- ---------------------------------------------------------------------------
-- Indexes (25: 24 plain indexes plus the one unique index that is not a
-- constraint, games_household_bgg_id_uidx; the other 19 indexes in the
-- live database are the primary-key and unique-constraint indexes
-- created by the table definitions above, for 44 indexes in total).
-- ---------------------------------------------------------------------------
create index if not exists game_decisions_game_id_idx
  on public.game_decisions using btree (game_id);
create index if not exists game_decisions_household_id_idx
  on public.game_decisions using btree (household_id);
create index if not exists game_decisions_user_id_idx
  on public.game_decisions using btree (user_id);
create index if not exists game_night_queue_added_by_idx
  on public.game_night_queue using btree (added_by);
create index if not exists game_night_queue_game_id_idx
  on public.game_night_queue using btree (game_id);
create index if not exists game_play_participants_household_idx
  on public.game_play_participants using btree (household_id);
create index if not exists game_play_participants_play_household_idx
  on public.game_play_participants using btree (play_id, household_id);
create index if not exists game_play_participants_player_household_idx
  on public.game_play_participants using btree (player_id, household_id);
create index if not exists game_play_participants_player_idx
  on public.game_play_participants using btree (player_id);
create index if not exists game_plays_game_id_idx
  on public.game_plays using btree (game_id);
create index if not exists game_plays_household_played_at_idx
  on public.game_plays using btree (household_id, played_at desc);
create index if not exists game_plays_logged_by_idx
  on public.game_plays using btree (logged_by);
create index if not exists game_tags_created_by_idx
  on public.game_tags using btree (created_by);
create index if not exists game_tags_household_id_idx
  on public.game_tags using btree (household_id);
create index if not exists game_tags_tag_id_idx
  on public.game_tags using btree (tag_id);
create unique index if not exists games_household_bgg_id_uidx
  on public.games using btree (household_id, bgg_id);
create index if not exists games_household_detail_sync_idx
  on public.games using btree (household_id, detail_synced_at);
create index if not exists games_household_id_idx
  on public.games using btree (household_id);
create index if not exists games_user_id_idx
  on public.games using btree (user_id);
create index if not exists household_members_user_id_idx
  on public.household_members using btree (user_id);
create index if not exists household_tags_created_by_idx
  on public.household_tags using btree (created_by);
create index if not exists households_created_by_idx
  on public.households using btree (created_by);
create index if not exists player_profiles_created_by_idx
  on public.player_profiles using btree (created_by);
create index if not exists player_profiles_household_active_idx
  on public.player_profiles using btree (household_id, active, display_name);
create index if not exists player_profiles_linked_user_idx
  on public.player_profiles using btree (linked_user_id);
