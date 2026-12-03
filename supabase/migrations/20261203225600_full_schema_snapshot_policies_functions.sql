-- Full schema snapshot: RLS policies, functions and event trigger (part 2 of 2).
--
-- Captured read-only from the live Supabase project yivnzvgexutjacljqijr
-- (bgg-game-spinner / The Howling Meeple Companion) on 2026-12-03, from
-- pg_catalog metadata only. No data, policies, tables or triggers were
-- changed on the live database to produce this file, and it was not run
-- against the live database.
--
-- Companion to 20261203225500_full_schema_snapshot_tables.sql, which
-- creates the 12 tables, 55 constraints and 25 standalone indexes.
-- This file adds, as they stand live:
--   * 2 helper functions: public.is_household_member(uuid),
--     public.rls_auto_enable() (with their execute grants, as recorded
--     in 20260903183000_foundation_preferences_and_security.sql and
--     verified live);
--   * row level security enabled on all 12 tables (forced RLS is off
--     on every table);
--   * all 22 RLS policies (game_decisions 4, game_night_queue 1,
--     game_play_participants 1, game_plays 1, game_tags 1, games 4,
--     household_members 1, household_settings 3, household_tags 1,
--     households 1, player_profiles 1, user_settings 3), all
--     PERMISSIVE and all for the authenticated role only, including
--     the 3 user_settings policies from v10.5
--     (20261203155200_user_settings_household_rls.sql);
--   * the event trigger ensure_rls (ddl_command_end, tags
--     CREATE TABLE / CREATE TABLE AS / SELECT INTO) that runs
--     rls_auto_enable() so new tables get RLS automatically.
--
-- Policy expressions below are written as pg_get_expr() deparses them
-- live. In particular, the game_play_participants and player_profiles
-- policies use a scalar-subquery form, (select is_household_member(...)),
-- and the user_settings policies use the auth.uid() / household_members
-- EXISTS form from the v10.5 migration.
--
-- Not captured here (deliberately, they are Supabase platform objects,
-- not app schema): the six other platform event triggers
-- (issue_graphql_placeholder, issue_pg_cron_access,
-- issue_pg_graphql_access, issue_pg_net_access, pgrst_ddl_watch,
-- pgrst_drop_watch) and the realtime/storage row triggers. There are
-- no views and no ordinary (row-level) triggers on any public table.

-- ---------------------------------------------------------------------------
-- Helper functions
-- ---------------------------------------------------------------------------
create or replace function public.is_household_member(requested_household_id uuid)
 returns boolean
 language sql
 stable security definer
 set search_path to 'public'
as $function$
  select exists (
    select 1
    from public.household_members hm
    where hm.household_id = requested_household_id
    and hm.user_id = auth.uid()
  );
$function$;

create or replace function public.rls_auto_enable()
 returns event_trigger
 language plpgsql
 security definer
 set search_path to 'pg_catalog'
as $function$
declare
  cmd record;
begin
  for cmd in
    select *
    from pg_event_trigger_ddl_commands()
    where command_tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      and object_type in ('table', 'partitioned table')
  loop
    if cmd.schema_name is not null and cmd.schema_name in ('public') and cmd.schema_name not in ('pg_catalog', 'information_schema') and cmd.schema_name not like 'pg_toast%' and cmd.schema_name not like 'pg_temp%' then
      begin
        execute format('alter table if exists %s enable row level security', cmd.object_identity);
        raise log 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      exception
        when others then
          raise log 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      end;
    else
      raise log 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
    end if;
  end loop;
end;
$function$;

-- The membership helper is required by household RLS, but anonymous
-- callers must not be able to invoke this security definer function
-- as an RPC. The event-trigger function is internal database
-- infrastructure.
revoke execute on function public.is_household_member(uuid) from public, anon;
grant execute on function public.is_household_member(uuid) to authenticated, service_role;
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
grant execute on function public.rls_auto_enable() to postgres, service_role;

-- ---------------------------------------------------------------------------
-- Row level security (enabled on all 12 tables; force RLS is off)
-- ---------------------------------------------------------------------------
alter table public.game_decisions enable row level security;
alter table public.game_night_queue enable row level security;
alter table public.game_play_participants enable row level security;
alter table public.game_plays enable row level security;
alter table public.game_tags enable row level security;
alter table public.games enable row level security;
alter table public.household_members enable row level security;
alter table public.household_settings enable row level security;
alter table public.household_tags enable row level security;
alter table public.households enable row level security;
alter table public.player_profiles enable row level security;
alter table public.user_settings enable row level security;

-- ---------------------------------------------------------------------------
-- RLS policies (22). Each policy is dropped first so this file is
-- idempotent on a database that already has the earlier migrations.
-- ---------------------------------------------------------------------------

-- game_decisions (4)
drop policy if exists "Household members can delete game decisions" on public.game_decisions;
create policy "Household members can delete game decisions" on public.game_decisions
  for delete to authenticated
  using (is_household_member(household_id));
drop policy if exists "Household members can insert game decisions" on public.game_decisions;
create policy "Household members can insert game decisions" on public.game_decisions
  for insert to authenticated
  with check (is_household_member(household_id));
drop policy if exists "Household members can update game decisions" on public.game_decisions;
create policy "Household members can update game decisions" on public.game_decisions
  for update to authenticated
  using (is_household_member(household_id))
  with check (is_household_member(household_id));
drop policy if exists "Household members can view game decisions" on public.game_decisions;
create policy "Household members can view game decisions" on public.game_decisions
  for select to authenticated
  using (is_household_member(household_id));

-- game_night_queue (1)
drop policy if exists "Members manage queue" on public.game_night_queue;
create policy "Members manage queue" on public.game_night_queue
  for all to authenticated
  using (is_household_member(household_id))
  with check (is_household_member(household_id));

-- game_play_participants (1)
drop policy if exists "Household members manage play participants" on public.game_play_participants;
create policy "Household members manage play participants" on public.game_play_participants
  for all to authenticated
  using ((select is_household_member(game_play_participants.household_id) as is_household_member))
  with check ((select is_household_member(game_play_participants.household_id) as is_household_member));

-- game_plays (1)
drop policy if exists "Members manage game plays" on public.game_plays;
create policy "Members manage game plays" on public.game_plays
  for all to authenticated
  using (is_household_member(household_id))
  with check (is_household_member(household_id));

-- game_tags (1)
drop policy if exists "Members manage game tags" on public.game_tags;
create policy "Members manage game tags" on public.game_tags
  for all to authenticated
  using (is_household_member(household_id))
  with check (is_household_member(household_id));

-- games (4)
drop policy if exists "Household members can delete games" on public.games;
create policy "Household members can delete games" on public.games
  for delete to authenticated
  using (is_household_member(household_id));
drop policy if exists "Household members can insert games" on public.games;
create policy "Household members can insert games" on public.games
  for insert to authenticated
  with check (is_household_member(household_id));
drop policy if exists "Household members can update games" on public.games;
create policy "Household members can update games" on public.games
  for update to authenticated
  using (is_household_member(household_id))
  with check (is_household_member(household_id));
drop policy if exists "Household members can view games" on public.games;
create policy "Household members can view games" on public.games
  for select to authenticated
  using (is_household_member(household_id));

-- household_members (1)
drop policy if exists "Household members can view memberships" on public.household_members;
create policy "Household members can view memberships" on public.household_members
  for select to authenticated
  using (is_household_member(household_id));

-- household_settings (3)
drop policy if exists "Household members can insert household settings" on public.household_settings;
create policy "Household members can insert household settings" on public.household_settings
  for insert to authenticated
  with check (is_household_member(household_id));
drop policy if exists "Household members can update household settings" on public.household_settings;
create policy "Household members can update household settings" on public.household_settings
  for update to authenticated
  using (is_household_member(household_id))
  with check (is_household_member(household_id));
drop policy if exists "Household members can view household settings" on public.household_settings;
create policy "Household members can view household settings" on public.household_settings
  for select to authenticated
  using (is_household_member(household_id));

-- household_tags (1)
drop policy if exists "Members manage household tags" on public.household_tags;
create policy "Members manage household tags" on public.household_tags
  for all to authenticated
  using (is_household_member(household_id))
  with check (is_household_member(household_id));

-- households (1)
drop policy if exists "Household members can view household" on public.households;
create policy "Household members can view household" on public.households
  for select to authenticated
  using (is_household_member(id));

-- player_profiles (1)
drop policy if exists "Household members manage player profiles" on public.player_profiles;
create policy "Household members manage player profiles" on public.player_profiles
  for all to authenticated
  using ((select is_household_member(player_profiles.household_id) as is_household_member))
  with check ((select is_household_member(player_profiles.household_id) as is_household_member));

-- user_settings (3; v10.5, 20261203155200_user_settings_household_rls.sql)
drop policy if exists "Household members can view user settings" on public.user_settings;
create policy "Household members can view user settings" on public.user_settings
  for select to authenticated
  using ((user_id = auth.uid()) or (exists (select 1 from household_members hm where ((hm.user_id = user_settings.user_id) and is_household_member(hm.household_id)))));
drop policy if exists "Household members can insert user settings" on public.user_settings;
create policy "Household members can insert user settings" on public.user_settings
  for insert to authenticated
  with check ((user_id = auth.uid()) or (exists (select 1 from household_members hm where ((hm.user_id = user_settings.user_id) and is_household_member(hm.household_id)))));
drop policy if exists "Household members can update user settings" on public.user_settings;
create policy "Household members can update user settings" on public.user_settings
  for update to authenticated
  using ((user_id = auth.uid()) or (exists (select 1 from household_members hm where ((hm.user_id = user_settings.user_id) and is_household_member(hm.household_id)))))
  with check ((user_id = auth.uid()) or (exists (select 1 from household_members hm where ((hm.user_id = user_settings.user_id) and is_household_member(hm.household_id)))));

-- ---------------------------------------------------------------------------
-- Event trigger: enable RLS on newly created tables in public.
-- ---------------------------------------------------------------------------
drop event trigger if exists ensure_rls;
create event trigger ensure_rls
  on ddl_command_end
  when tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
  execute function public.rls_auto_enable();
