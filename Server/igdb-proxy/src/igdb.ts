import type { Fetcher } from "./clock";
import { UpstreamError } from "./errors";
import type { RequestSpacer } from "./throttle";
import type { TokenProvider } from "./token";
import type { SearchRequest } from "./validation";

export const IGDB_GAMES_URL = "https://api.igdb.com/v4/games";

const FIELDS = [
  "name",
  "first_release_date",
  "summary",
  "genres.name",
  "involved_companies.publisher",
  "involved_companies.company.name",
  "multiplayer_modes.offlinemax",
  "multiplayer_modes.offlinecoopmax",
].join(",");

/**
 * Builds the Apicalypse query. `title` must already be sanitised
 * (see `sanitizeTitle`); quotes and backslashes are stripped again defensively.
 */
export function buildSearchQuery({ title, platformID }: SearchRequest): string {
  const safeTitle = title.replace(/["\\]/g, "");
  if (!Number.isInteger(platformID)) {
    throw new TypeError("platformID must be an integer");
  }
  return `search "${safeTitle}"; fields ${FIELDS}; where platforms = (${platformID}); limit 10;`;
}

/** Searches IGDB and returns the raw JSON array text, unchanged. */
export interface GameSearcher {
  search(request: SearchRequest): Promise<string>;
}

export class IgdbClientImpl implements GameSearcher {
  constructor(
    private readonly clientID: string,
    private readonly tokens: TokenProvider,
    private readonly spacer: RequestSpacer,
    private readonly fetcher: Fetcher,
  ) {}

  async search(request: SearchRequest): Promise<string> {
    const query = buildSearchQuery(request);
    let token = await this.tokens.getToken();
    let response = await this.post(query, token);

    if (response.status === 401) {
      await this.tokens.invalidate(token);
      token = await this.tokens.getToken();
      response = await this.post(query, token);
    }

    if (!response.ok) {
      throw new UpstreamError(`IGDB request failed (${response.status})`);
    }
    const text = await response.text();
    let parsed: unknown;
    try {
      parsed = JSON.parse(text);
    } catch {
      throw new UpstreamError("IGDB returned invalid JSON");
    }
    if (!Array.isArray(parsed)) {
      throw new UpstreamError("IGDB returned an unexpected response");
    }
    return text;
  }

  private async post(query: string, token: string): Promise<Response> {
    await this.spacer.acquire();
    try {
      return await this.fetcher(IGDB_GAMES_URL, {
        method: "POST",
        headers: {
          "Client-ID": this.clientID,
          Authorization: `Bearer ${token}`,
          Accept: "application/json",
        },
        body: query,
      });
    } catch {
      throw new UpstreamError("could not reach IGDB");
    }
  }
}
