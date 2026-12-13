import { createClient } from "npm:@supabase/supabase-js@2";
import { XMLParser } from "npm:fast-xml-parser@4.5.0";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

const parser = new XMLParser({
  ignoreAttributes: false,
  attributeNamePrefix: "@_",
  textNodeName: "#text",
  trimValues: true,
  parseTagValue: false,
});
function arr<T>(value: T | T[] | undefined): T[] { return value === undefined ? [] : Array.isArray(value) ? value : [value]; }
  
const n = (value: unknown): number | null => {
  if (value === undefined || value === null || value === "" || value === "N/A") return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : null;
};

const text = (value: any): string | null => {
  if (value === undefined || value === null) return null;
  if (typeof value === "string" || typeof value === "number") return String(value);
  if (typeof value === "object" && value["#text"] !== undefined) return String(value["#text"]);
  return null;
};

const valueAttr = (value: any): string | null =>
  value?.["@_value"] !== undefined ? String(value["@_value"]) : text(value);

const namesFor = (links: any[], type: string): string[] =>
  links.filter((link) => link?.["@_type"] === type)
    .map((link) => String(link?.["@_value"] ?? "").trim())
    .filter(Boolean);

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms)); /* v10.12: Dized tutorial detection. Dized publishes no public API, so each sync reads Dized's public game sitemap once and matches owned games by normalized name to the Dized slug (the last path segment of https://app.dized.com/game/<opaque-id>/<slug>). games.dized_url is the detected field; games with no Dized tutorial keep dized_url NULL. If the sitemap cannot be fetched, the sync still completes and Dized data just goes stale: dized_url and dized_checked_at are left out of the upsert payload, so existing values are preserved. Known Dized slug typos are covered by DIZED_SLUG_OVERRIDES below (e.g. "assassins-creedr-brotherhood-of-venice"); "boop" matches its slug directly (Dized also lists a separate "boooop" entry). */
// v10.14: constant-time string comparison, so the scheduled-call secret is not leaked by timing.
function secretsEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
// v10.14: BGG fetch retry + timeout. Transient failures (429 / 5xx / network
// retried up to 3 attempts with exponential backoff; 401/403/404 are never retried.
// Each attempt has its own 30s timeout; the 202 poll loop keeps its own bound.
const BGG_FETCH_TIMEOUT_MS = 30000;
const BGG_RETRY_ATTEMPTS = 3;
const BGG_RETRY_BASE_DELAY_MS = 1000;

async function fetchWithTimeout(url: string, init: RequestInit, timeoutMs: number): Promise<Response> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    return await fetch(url, { ...init, signal: controller.signal });
  } finally {
    clearTimeout(timer);
  }
}

async function fetchBggWithRetry(url: string, init: RequestInit): Promise<Response> {
  let lastResponse: Response | null = null;
  let lastError: unknown = null;
  for (let attempt = 1; attempt <= BGG_RETRY_ATTEMPTS; attempt++) {
    try {
      const response = await fetchWithTimeout(url, init, BGG_FETCH_TIMEOUT_MS);
      if (response.status === 429 || response.status >= 500) {
        lastResponse = response;
        if (attempt < BGG_RETRY_ATTEMPTS) {
          let delayMs = BGG_RETRY_BASE_DELAY_MS * 2 ** (attempt - 1);
          if (response.status === 429) {
            const retryAfter = Number(response.headers.get("Retry-After"));
            if (Number.isFinite(retryAfter) && retryAfter > 0) delayMs = Math.min(30000, retryAfter * 1000);
          }
          await sleep(delayMs);
          continue;
        }
        return response;
      }
      return response;
    } catch (error) {
      lastError = error;
      if (attempt < BGG_RETRY_ATTEMPTS) {
        await sleep(BGG_RETRY_BASE_DELAY_MS * 2 ** (attempt - 1));
        continue;
      }
      throw error;
    }
  }
  if (lastResponse) return lastResponse;
  throw lastError;
}

const DIZED_SITEMAP_URL = "https://app.dized.com/sitemap-games.xml", DIZED_SITEMAP_TIMEOUT_MS = 15000;
const DIZED_SLUG_OVERRIDES: Record<string, string> = { "assassins-creed-brotherhood-of-venice": "assassins-creedr-brotherhood-of-venice" };
function normalizeDizedName(name: string): string { return (name ?? "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/&/g, " and ").replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, ""); }
type DizedSitemap = { ok: boolean; entries: number; bySlug: Map<string, string> };
async function fetchDizedSitemap(): Promise<DizedSitemap> { const empty: DizedSitemap = { ok: false, entries: 0, bySlug: new Map() }; try { const controller = new AbortController(); const timer = setTimeout(() => controller.abort(), DIZED_SITEMAP_TIMEOUT_MS); const response = await fetch(DIZED_SITEMAP_URL, { signal: controller.signal }); clearTimeout(timer); if (!response.ok) { console.error("[dized] sitemap fetch failed", response.status); return empty; } const xml = await response.text(); const bySlug = new Map<string, string>(); const locPattern = /<loc>([^<]+)<\/loc>/g; let match: RegExpExecArray | null; while ((match = locPattern.exec(xml)) !== null) { const url = match[1].trim(); const slug = url.split("/").filter(Boolean).pop(); if (slug && url.includes("/game/")) bySlug.set(slug, url); } console.log(`[dized] sitemap loaded: ${bySlug.size} game URLs`); return { ok: true, entries: bySlug.size, bySlug }; } catch (e) { console.error("[dized] sitemap fetch failed", e); return empty; } }
function dizedUrlForName(name: string, sitemap: DizedSitemap): string | null { const normalized = normalizeDizedName(name); const slug = DIZED_SLUG_OVERRIDES[normalized] ?? normalized; return sitemap.bySlug.get(slug) ?? null; }

// Stage A (v10.6): same link filtering as namesFor, but keeps the BGG id so
// an expansion link can be matched against the owned-expansion set built
// from the collection response. Returns only expansions Seth owns.
const expansionsFor = (
  links: any[],
  ownedIds: Set<number>,
): { bgg_id: number; name: string }[] =>
  links
    .filter((link) => link?.["@_type"] === "boardgameexpansion")
    .map((link) => ({
      bgg_id: n(link?.["@_id"]),
      name: String(link?.["@_value"] ?? "").trim(),
    }))
    .filter(
      (e): e is { bgg_id: number; name: string } =>
        e.bgg_id !== null && ownedIds.has(e.bgg_id) && e.name.length > 0,
    );

async function bggFetch(url: string, token: string): Promise<Response> {
  return await fetchBggWithRetry(url, {
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: "application/xml,text/xml",
      "User-Agent": "TheHowlingMeeple-Companion/1.0",
    },
  });
}

Deno.serve(async (request: Request) => { const runStartedAt = new Date().toISOString(); let runTrigger = "manual"; let runHouseholdId: string | null = null;
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Only POST is supported." }, 405);

  try {
    // v10.14: scheduled-call path. A scheduler has no user JWT, so a shared secret
    // (X-Sync-Secret, stored as a Supabase function secret) authenticates it. On this
    // path the household and username are PINNED server-side from function secrets and
    // are never taken from the caller. The user-JWT path in the guarded block below is unchanged.
    let body: any = {};
    try { body = await request.json(); } catch { body = {}; }
    // v10.14: run context is declared before try so the catch can log it.
    // (runTrigger becomes "scheduled" on the scheduled-call path.)
    // (runHouseholdId is set once the household is known.)
    let username: string;
    let householdId: string;
    let syncUserId: string;
    const syncSecret = request.headers.get("x-sync-secret");
    if (syncSecret !== null) {
      runTrigger = "scheduled";
      const expectedSecret = Deno.env.get("SYNC_SECRET") || "";
      if (!expectedSecret || !secretsEqual(syncSecret, expectedSecret)) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 401, error_message: "Unauthorized", started_at: runStartedAt }), json({ error: "Unauthorized" }, 401));
      householdId = Deno.env.get("SYNC_HOUSEHOLD_ID") || "";
      username = Deno.env.get("SYNC_BGG_USERNAME") || "";
      syncUserId = Deno.env.get("SYNC_USER_ID") || "";
      if (!householdId || !username || !syncUserId) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 500, error_message: "Scheduled sync is not configured", started_at: runStartedAt }), json({ error: "Scheduled sync is not configured" }, 500));
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const bggToken = Deno.env.get("BGG_API_TOKEN") ?? "";
    if (!bggToken) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 500, error_message: "BGG_API_TOKEN is not configured.", started_at: runStartedAt }), json({ error: "BGG_API_TOKEN is not configured." }, 500));

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    if (syncSecret === null) {
      const authorization = request.headers.get("Authorization");
      if (!authorization?.startsWith("Bearer ")) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 401, error_message: "Sign-in is required.", started_at: runStartedAt }), json({ error: "Sign-in is required." }, 401));
      const userToken = authorization.slice(7);

      const { data: userData, error: userError } = await admin.auth.getUser(userToken);
      if (userError || !userData.user) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 401, error_message: "Your Supabase session could not be verified.", started_at: runStartedAt }), json({ error: "Your Supabase session could not be verified." }, 401));

      username = String(body?.username ?? "").trim();
      householdId = String(body?.householdId ?? "").trim();

      if (!username || !householdId) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 400, error_message: "username and householdId are required.", started_at: runStartedAt }), json({ error: "username and householdId are required." }, 400));

      const { data: membership } = await admin.from("household_members")
        .select("household_id")
        .eq("household_id", householdId)
        .eq("user_id", userData.user.id)
        .maybeSingle();
      if (!membership) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 403, error_message: "You are not a member of this household.", started_at: runStartedAt }), json({ error: "You are not a member of this household." }, 403));
      syncUserId = userData.user.id;
    }
    const detailLimit = Math.min(150, Math.max(0, Number(body?.detailLimit ?? 150)));
    runHouseholdId = householdId;

    const collectionUrl =
      `https://boardgamegeek.com/xmlapi2/collection?username=${encodeURIComponent(username)}` +
      `&own=1&stats=1`;

    let collectionResponse: Response | null = null;
    for (let attempt = 0; attempt < 8; attempt++) {
      collectionResponse = await bggFetch(collectionUrl, bggToken);
      if (collectionResponse.status !== 202) break;
      await sleep(5000);
    }

    if (!collectionResponse) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 502, error_message: "BGG returned no response.", started_at: runStartedAt }), json({ error: "BGG returned no response." }, 502));
    if (collectionResponse.status === 202) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 503, error_message: "BGG is still preparing the collection. Wait one minute and try again.", started_at: runStartedAt }), json({ error: "BGG is still preparing the collection. Wait one minute and try again." }, 503));
    if (!collectionResponse.ok) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 502, error_message: `BGG collection request returned HTTP ${collectionResponse.status}.`, started_at: runStartedAt }), json({ error: `BGG collection request returned HTTP ${collectionResponse.status}.` }, 502));

    const collectionXml = await collectionResponse.text();
    const collectionParsed = parser.parse(collectionXml);
    const collectionItems = arr(collectionParsed?.items?.item);
    // Stage A (v10.6): owned expansions are display-only. They are never
    // upserted as games rows and never enter enrichment; only their BGG ids
    // are kept, in memory, so a base game's expansion links can be matched
    // against the expansions Seth actually owns.
    // Stage A (v10.6): BGG's collection response reports subtype "boardgame"
    // for every item (including expansions), so the item subtype cannot split
    // expansions from base games. Fetch the owned expansions separately with
    // BGG's subtype filter and use their BGG ids as the owned-expansion set.
    // Expansions are still never upserted as rows. If this fetch fails, the
    // sync continues with the subtype check only (best effort).
    let expansionItems: any[] = [];
    try {
      const expansionUrl = "https://boardgamegeek.com/xmlapi2/collection?username=" + encodeURIComponent(username) + "&own=1&subtype=boardgameexpansion";
      let expansionResponse: Response | null = null;
      for (let attempt = 0; attempt < 8; attempt++) {
        expansionResponse = await bggFetch(expansionUrl, bggToken);
        if (expansionResponse.status !== 202) break;
        await sleep(5000);
      }
      if (expansionResponse?.ok) {
        expansionItems = arr(parser.parse(await expansionResponse.text())?.items?.item);
      } else {
        console.error("BGG expansion collection fetch failed", expansionResponse?.status);
      }
    } catch (e) {
      console.error("BGG expansion collection fetch failed", e);
    }
    const ownedExpansionIds = new Set<number>();
    for (const item of expansionItems) {
      const expansionId = n(item?.["@_objectid"]);
      if (expansionId !== null) ownedExpansionIds.add(expansionId);
    }
    const baseGameItems = collectionItems.filter((item: any) => {
      const itemId = n(item?.["@_objectid"]);
      if (item?.["@_subtype"] === "boardgameexpansion" || (itemId !== null && ownedExpansionIds.has(itemId))) {
        const expansionId = n(item?.["@_objectid"]);
        if (expansionId !== null) ownedExpansionIds.add(expansionId);
        return false;
      }
      return true;
    });
    if (!collectionItems.length) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 404, error_message: text(collectionParsed?.message) || "No owned base games were returned.", started_at: runStartedAt }), json({ error: text(collectionParsed?.message) || "No owned base games were returned." }, 404));

    // PostgREST returns at most 1,000 rows per request by default, but the
    // games table holds more than 1,000 rows, so fetch all pages: otherwise
    // the rows past the first page look "new" on every sync.
    const existingRows: any[] = [];
    for (let page = 0; ; page++) {
      const { data: pageRows, error: existingError } = await admin.from("games")
        .select("id,bgg_id,image_url,thumbnail_url,detail_synced_at")
        .eq("household_id", householdId)
        .range(page * 1000, page * 1000 + 999);
      if (existingError) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 500, error_message: existingError.message, started_at: runStartedAt }), json({ error: existingError.message }, 500));
      existingRows.push(...(pageRows ?? []));
      if ((pageRows ?? []).length < 1000) break;
    }
    const existing = new Map(existingRows.map((row: any) => [Number(row.bgg_id), row]));

    const now = new Date().toISOString();
    /* v10.12: Dized sitemap fetched once per sync; on failure dized.ok is false and the upsert below leaves dized_url untouched. */ const dized = await fetchDizedSitemap();
    let dizedMatched = 0;
    let dizedUnmatched = 0;

    // BGG can occasionally return the same object more than once in a collection
    // response. PostgreSQL cannot update the same conflict target twice inside one
    // INSERT ... ON CONFLICT statement, so deduplicate by BGG ID before batching.
    const mappedRows = baseGameItems.map((item: any) => {
      const stats = item?.stats ?? {};
      const rating = stats?.rating ?? {};
      const bggId = n(item?.["@_objectid"]);
      return {
        household_id: householdId,
        user_id: syncUserId,
        bgg_id: bggId,
        name: text(item?.name) ?? "Unknown game",
        year_published: n(item?.yearpublished),
        owned: true,
        num_plays: n(item?.numplays) ?? 0,
        item_type: item?.["@_subtype"] ?? "boardgame",
        min_players: n(stats?.["@_minplayers"]),
        max_players: n(stats?.["@_maxplayers"]),
        min_play_time: n(stats?.["@_minplaytime"]),
        max_play_time: n(stats?.["@_maxplaytime"]) ?? n(stats?.["@_playingtime"]),
        average_rating: n(rating?.average?.["@_value"]),
        // v10.16: no weight here. BGG collection XML rating has no averageweight
        // element (only usersrated/average/bayesaverage/stddev/median/ranks), so
        // this was always null and the upsert wiped detail-enriched weights on
        // every sync. Omitting the key preserves the enriched value.
        comment: text(item?.comment),
        image_url: text(item?.image),
        thumbnail_url: text(item?.thumbnail),
        last_bgg_sync: now,
        updated_at: now, /* v10.12: only include Dized fields while the sitemap loaded; when it did not, omitting the keys keeps existing dized_url values (upsert only touches columns present in the payload). */ ...(dized.ok ? { dized_url: dizedUrlForName(text(item?.name) ?? "", dized), dized_checked_at: now } : {}),
      };
    }).filter((row: any) => row.bgg_id && row.name);

    const rowMap = new Map<number, any>();
    for (const row of mappedRows) {
      rowMap.set(Number(row.bgg_id), row);
    }
    const baseRows = Array.from(rowMap.values());
    const duplicatesRemoved = mappedRows.length - baseRows.length; if (dized.ok) { for (const row of baseRows) { if (row.dized_url) dizedMatched += 1; else dizedUnmatched += 1; } console.log(`[dized] matched ${dizedMatched} of ${baseRows.length} owned games (${dizedUnmatched} without a Dized tutorial)`); } else { console.log("[dized] sitemap unavailable; dized_url left unchanged"); }

    if (duplicatesRemoved > 0) {
      console.log(`Removed ${duplicatesRemoved} duplicate BGG collection row(s) before upsert.`);
    }

    const newGames = baseRows.filter((row: any) => !existing.has(row.bgg_id)).length;
    const artworkAdded = baseRows.filter((row: any) =>
      row.image_url && !existing.get(row.bgg_id)?.image_url
    ).length;

    const { error: markError } = await admin.from("games")
      .update({ owned: false, updated_at: now })
      .eq("household_id", householdId);
    if (markError) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 500, error_message: markError.message, started_at: runStartedAt }), json({ error: markError.message }, 500));

    for (let i = 0; i < baseRows.length; i += 100) {
      const { error } = await admin.from("games")
        .upsert(baseRows.slice(i, i + 100), { onConflict: "household_id,bgg_id" });
      if (error) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 500, error_message: error.message, started_at: runStartedAt }), json({ error: error.message }, 500));
    }
    await admin.from("household_settings").upsert({
      household_id: householdId,
      bgg_username: username, updated_at: now,
    }, { onConflict: "household_id" });


    // Choose new or stale/missing-detail games for controlled enrichment.
    // v10.16: enrich games missing weight first (backfill), then oldest detail.
    const { data: missingWeight, error: candidateError } = await admin.from("games")
      .select("id,bgg_id,detail_synced_at")
      .eq("household_id", householdId)
      .eq("owned", true)
      .is("weight", null)
      .order("detail_synced_at", { ascending: true, nullsFirst: true })
      .limit(detailLimit);
    if (candidateError) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 500, error_message: candidateError.message, started_at: runStartedAt }), json({ error: candidateError.message }, 500));
    let candidates = missingWeight ?? [];
    if (candidates.length < detailLimit) {
      let staleQuery = admin.from("games")
        .select("id,bgg_id,detail_synced_at")
        .eq("household_id", householdId)
        .eq("owned", true)
        .order("detail_synced_at", { ascending: true, nullsFirst: true })
        .limit(detailLimit - candidates.length);
      if (candidates.length) staleQuery = staleQuery.not("id", "in", `(${candidates.map((r: any) => r.id).join(",")})`);
      const { data: stale, error: staleError } = await staleQuery;
      if (staleError) return (await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 500, error_message: staleError.message, started_at: runStartedAt }), json({ error: staleError.message }, 500));
      candidates = [...candidates, ...(stale ?? [])];
    }
    let detailsProcessed = 0;

    for (let i = 0; i < (candidates ?? []).length; i += 20) {
      const batch = (candidates ?? []).slice(i, i + 20);
      const ids = batch.map((row: any) => row.bgg_id).join(",");
    let detailResponse: Response | null = null;
    try {
      detailResponse = await bggFetch(
        `https://boardgamegeek.com/xmlapi2/thing?id=${ids}&stats=1`,
      bggToken,
      );
    } catch (err) {
      console.error("BGG detail batch failed", err, ids);
    }
      if (!detailResponse || !detailResponse.ok) {
        console.error("BGG detail batch failed", detailResponse?.status, ids);
        continue;
      }
      const detailParsed = parser.parse(await detailResponse.text());
      const detailItems = arr(detailParsed?.items?.item);
      for (const item of detailItems as any[]) {
        const bggId = n(item?.["@_id"]);
        if (!bggId) continue;
        const links = arr(item?.link);
        const names = arr(item?.name);
        const primaryName =
          names.find((name: any) => name?.["@_type"] === "primary")?.["@_value"] ??
          names[0]?.["@_value"];
        const ratings = item?.statistics?.ratings ?? {};
        const ranks = arr(ratings?.ranks?.rank);
        const boardGameRank = ranks.find((rank: any) => rank?.["@_name"] === "boardgame");
        const rankValue = boardGameRank?.["@_value"] === "Not Ranked" ? null : n(boardGameRank?.["@_value"]);

        // Stage A (v10.6): owned-expansion note. Fail soft: if the expansion
        // mapping fails for this game, store an empty list and let the rest
        // of the enrichment (and the sync) complete.
        let expansions: { bgg_id: number; name: string }[] = [];
        try {
          expansions = expansionsFor(links, ownedExpansionIds);
        } catch {
          expansions = [];
        }
      const update = {
          name: primaryName ? String(primaryName) : undefined,
          description: text(item?.description),
          year_published: n(item?.yearpublished?.["@_value"]),
          min_players: n(item?.minplayers?.["@_value"]),
          max_players: n(item?.maxplayers?.["@_value"]),
          min_play_time: n(item?.minplaytime?.["@_value"]),
          max_play_time: n(item?.maxplaytime?.["@_value"]) ?? n(item?.playingtime?.["@_value"]),
          min_age: n(item?.minage?.["@_value"]),
          image_url: text(item?.image),
          thumbnail_url: text(item?.thumbnail),
          average_rating: n(ratings?.average?.["@_value"]),
          ...(n(ratings?.averageweight?.["@_value"]) ? { weight: n(ratings?.averageweight?.["@_value"]) } : {}),
          rating_count: n(ratings?.usersrated?.["@_value"]),
          bgg_rank: rankValue,
          expansions,
        mechanics: namesFor(links, "boardgamemechanic"),
        categories: namesFor(links, "boardgamecategory"),
        designers: namesFor(links, "boardgamedesigner"),
        artists: namesFor(links, "boardgameartist"),
        publishers: namesFor(links, "boardgamepublisher"),
        families: namesFor(links, "boardgamefamily"),
        detail_synced_at: now, updated_at: now,
      };

      const { error } = await admin.from("games")
        .update(update)
        .eq("household_id", householdId)
        .eq("bgg_id", bggId);
      if (!error) detailsProcessed++;
    }
    await sleep(750);
  }

    const { count: detailsRemaining } = await admin.from("games")
      .select("id", { count: "exact", head: true })
      .eq("household_id", householdId)
      .eq("owned", true)
      .is("detail_synced_at", null);

    // v10.13: record a burn-down snapshot of the pile after a successful
    // sync. played means num_plays > 0. Fail soft: a snapshot failure must
    // never fail the sync, so it is caught and only logged.
    const ownedCount = baseRows.length;
    const playedCount = baseRows.filter((row: any) => (row.num_plays ?? 0) > 0).length;
    const unplayedCount = ownedCount - playedCount;
    let snapshotRecorded = false;
    try {
      const { error: snapshotError } = await admin.from("collection_snapshots").insert({
        household_id: householdId,
        owned_count: ownedCount,
        played_count: playedCount,
        unplayed_count: unplayedCount,
      });
      if (snapshotError) console.error("[burn-down] snapshot insert failed", snapshotError);
      else snapshotRecorded = true;
    } catch (e) {
      console.error("[burn-down] snapshot insert failed", e);
    }
    if (snapshotRecorded) console.log(`[burn-down] snapshot recorded: ${ownedCount} owned, ${playedCount} played, ${unplayedCount} unplayed`);

await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "success", http_status: 200, owned_count: baseRows.length, dized_matched_count: dizedMatched, detail_synced_count: detailsProcessed, new_games_count: newGames, started_at: runStartedAt }); return json({
      username,
      total: baseRows.length,
      newGames,
      updatedGames: baseRows.length - newGames,
      artworkAdded,
      detailsProcessed,
      detailsRemaining: detailsRemaining ?? 0,
      duplicatesRemoved, dized: { ok: dized.ok, sitemapEntries: dized.entries, matched: dizedMatched, unmatched: dizedUnmatched },
      snapshot: { recorded: snapshotRecorded, owned: ownedCount, played: playedCount, unplayed: unplayedCount },
    });
  } catch (error) {
    console.error(error);
    await logSyncRun({ household_id: runHouseholdId, trigger: runTrigger, status: "failure", http_status: 500, error_message: error instanceof Error ? error.message : "Unexpected synchronization error.", started_at: runStartedAt }); return json({ error: error instanceof Error ? error.message : "Unexpected synchronization error." }, 500);
  }
});
// v10.14: record one row per sync run in sync_runs. Logging never fails a sync:
// the helper builds its own service-role client from env vars and swallows its
// own errors. finished_at is stamped here so every row has an end time.
async function logSyncRun(run: {
  household_id: string | null;
  trigger: string;
  status: "success" | "failure";
  http_status: number;
  owned_count?: number | null;
  dized_matched_count?: number | null;
  detail_synced_count?: number | null;
  new_games_count?: number | null;
  error_message?: string | null;
  started_at: string;
}): Promise<void> {
  try {
    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!url || !serviceKey) return;
    const client = createClient(url, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    await client.from("sync_runs").insert({
      household_id: run.household_id,
      trigger: run.trigger,
      status: run.status,
      http_status: run.http_status,
      owned_count: run.owned_count ?? null,
      dized_matched_count: run.dized_matched_count ?? null,
      detail_synced_count: run.detail_synced_count ?? null,
      new_games_count: run.new_games_count ?? null,
      error_message: run.error_message ?? null,
      started_at: run.started_at,
      finished_at: new Date().toISOString(),
    });
  } catch {
    // Logging must never fail a sync.
  }
}
