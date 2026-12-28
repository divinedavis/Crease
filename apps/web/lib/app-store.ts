/**
 * The App Store link, the moment there is one and not before.
 *
 * Asked of Apple rather than set by hand: approval publishes the app by
 * itself, at any hour, and a link set early would send every iPhone that
 * scans a printed code to a store page that does not exist. The lookup
 * answers with no results until the app is on sale. CREASE_APP_STORE_URL
 * still wins when set.
 */
export const APP_ID = '6797080792';
const LOOKUP = `https://itunes.apple.com/lookup?id=${APP_ID}&country=us`;
const LISTING = `https://apps.apple.com/us/app/id${APP_ID}`;
const FRESH_MS = 10 * 60_000;

/** Apple's answer to a link: the listing when the app is on sale, else null. */
export function listingFrom(body: unknown): string | null {
  const results = (body as { results?: Array<{ trackId?: number }> } | null)?.results;
  return results?.some((r) => String(r.trackId) === APP_ID) ? LISTING : null;
}

let known: { url: string | null; at: number } = { url: null, at: 0 };

export async function appStoreUrl(
  fetcher: typeof fetch = fetch,
  now: number = Date.now(),
): Promise<string | null> {
  const fixed = process.env.CREASE_APP_STORE_URL;
  if (fixed) return fixed;
  if (known.at && now - known.at < FRESH_MS) return known.url;
  try {
    const res = await fetcher(LOOKUP, { cache: 'no-store', signal: AbortSignal.timeout(2500) });
    if (!res.ok) throw new Error(`lookup answered ${res.status}`);
    known = { url: listingFrom(await res.json()), at: now };
  } catch {
    // Apple did not answer. Keep what we last knew, and wait before asking
    // again, so a slow lookup never holds up every visitor.
    known = { url: known.url, at: now };
  }
  return known.url;
}
