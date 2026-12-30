# Mamer IGDB proxy

A Cloudflare Worker that looks up game facts on [IGDB](https://api-docs.igdb.com/) for the Mamer
macOS app.

IGDB needs a Twitch application's Client ID and Client Secret, exchanged for an app access
token. A desktop app shipped to other people must not embed that secret, and users should not
have to register their own Twitch app. The secret lives in this Worker; the app talks only to
the Worker.

This folder is independent of the Xcode project and is not part of `project.yml`.

It is served at `https://omniemu.voidstar.one/api/igdb/`, so the app calls
`https://omniemu.voidstar.one/api/igdb/v1/games/search`. Every path in this document is relative to
that base path (the `BASE_PATH` var in `wrangler.toml`; leave it empty to serve from the root).

## API

### `POST /v1/games/search`

Headers:

| Header | Value |
| --- | --- |
| `Content-Type` | `application/json` |
| `X-OmniEmu-Key` | the app key (compared in constant time against the `MAMER_APP_KEY` secret) |

If `MAMER_APP_KEY` is unset or empty, no key is required. **Use that only for local
development.** Always set it on a deployed Worker.

Body:

```json
{"title": "time crisis ii", "platformID": 8}
```

- `title`: string, 1–200 characters after trimming. `"` and `\` are stripped and control
  characters become spaces before the query is built.
- `platformID`: an integer from this allowlist only:
  `52, 7, 8, 9, 19, 18, 33, 22, 24, 4, 29, 64, 35, 78, 32, 86, 150, 59, 66, 60, 61, 119, 120, 13, 21, 5`.

The Worker builds the IGDB query itself and never accepts raw Apicalypse from clients. It sends
this body to `https://api.igdb.com/v4/games`:

```
search "<title>"; fields name,first_release_date,summary,genres.name,involved_companies.publisher,involved_companies.company.name,multiplayer_modes.offlinemax,multiplayer_modes.offlinecoopmax; where platforms = (<platformID>); limit 10;
```

with headers `Client-ID`, `Authorization: Bearer <token>` and `Accept: application/json`.

**200**: the IGDB JSON array, passed through unchanged. An empty array `[]` is a valid result.
The response carries `X-Cache: HIT` or `X-Cache: MISS`, for information only.

### `GET /v1/health`

**200** `{"ok": true}`

### Errors

Every error is JSON: `{"error": "<message>"}`.

| Status | When |
| --- | --- |
| 400 | Wrong `Content-Type`, body over 4 KiB, malformed JSON, or an invalid `title`/`platformID` |
| 401 | `X-OmniEmu-Key` is missing or wrong |
| 404 | Unknown path |
| 405 | Wrong method for a known path (the response includes an `Allow` header) |
| 429 | Per-IP rate limit exceeded (the response includes a `Retry-After` header, in seconds) |
| 500 | Server misconfigured (Twitch secrets missing) or an unexpected internal error |
| 502 | Twitch or IGDB failed, was unreachable, or returned something unexpected |

On a search request the checks run in this order: route, then rate limit, then app key, then
body validation, then cache, then IGDB. Because the rate limit runs first, rejected requests
also count against a caller's limit.

## How it works

| Module | Responsibility |
| --- | --- |
| `src/router.ts` | Routing, request pipeline, and mapping errors to JSON responses |
| `src/auth.ts` | `X-OmniEmu-Key` check (SHA-256 both values, then a constant-time XOR compare) |
| `src/validation.ts` | Content-Type and size checks, JSON parsing, title/platform validation, sanitising |
| `src/token.ts` | Twitch client-credentials token: in-isolate memory, then KV `TOKENS`, then Twitch. Refreshes within 5 minutes of expiry. Concurrent refreshes share one request. |
| `src/igdb.ts` | Builds the query and calls IGDB. On a 401 it drops the token, gets a new one and retries once. |
| `src/throttle.ts` | Spaces outgoing IGDB requests at least 250 ms apart in each isolate (IGDB allows 4 requests per second) |
| `src/rateLimit.ts` | Per-client-IP limit (`CF-Connecting-IP`) |
| `src/cache.ts` | Cache API storage of successful responses, keyed by normalised title + platform, kept for 30 days |
| `src/index.ts` | Wires everything to `env`. Holds per-isolate state at module scope. |

Every module takes its `fetch`, clock, KV or cache as a dependency, so the tests run in plain
Node with test doubles.

### Rate limiting trade-offs

- **Callers:** the primary limiter is the
  [Workers Rate Limiting binding](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/)
  (`RATE_LIMITER` in `wrangler.toml`). It allows 60 requests per 60 s for each client IP. Its
  counters are kept per Cloudflare location, are eventually consistent, and are shared by every
  isolate in that location. A client that spreads requests across locations, or arrives in a
  burst, can slightly exceed the limit. The binding does not report when its window resets, so
  `Retry-After` is always the full 60 s. If the binding is absent (for example in some local
  setups), the Worker falls back to an in-memory fixed-window counter. Each isolate counts
  separately with that fallback, so the effective limit is 60 × the number of isolates. It slows
  abuse down but does not guarantee a limit. A KV-based counter was rejected because KV is
  eventually consistent and limits writes to 1 per second per key, which makes it poor for
  counting.
- **IGDB:** the 250 ms spacing applies per isolate. Several busy isolates could together go over
  IGDB's 4 requests per second for the whole app. The 30-day cache and the per-IP limit keep real
  traffic far below that. If IGDB returns 429, the client gets a 502 and can retry later.
  Coordinating globally (for example with a Durable Object) would be the next step if this ever
  becomes a problem.

### Caching

Successful responses, including empty arrays, are stored with the Cache API under a synthetic
GET URL with `Cache-Control: public, max-age=2592000` (30 days). The key uses the lower-cased,
whitespace-collapsed title plus the `platformID`. Errors are never cached. The Cache API is
local to each data center. Cloudflare documents that Cache API operations have no effect on
`*.workers.dev`, so attach a custom domain or route to get caching in production.

## Register the Twitch app

1. Sign in at <https://dev.twitch.tv/console> (the account needs two-factor authentication).
2. **Register Your Application**: give it a name (for example "Mamer IGDB proxy"), set the OAuth
   Redirect URL to `http://localhost` (it is not used), choose the category "Application
   Integration", and set the client type to **Confidential**.
3. Open the app, copy the **Client ID**, and click **New Secret** to get the **Client Secret**.
   Store both in a password manager. Never commit them.

The Worker uses the
[client-credentials flow](https://api-docs.igdb.com/#account-creation):
`POST https://id.twitch.tv/oauth2/token?client_id=…&client_secret=…&grant_type=client_credentials`.

## Local development

```sh
cd Server/igdb-proxy
npm install
cp .dev.vars.example .dev.vars   # then fill in real values; .dev.vars is git-ignored
npm run dev                      # wrangler dev on http://localhost:8787
```

```sh
curl -s localhost:8787/v1/health
curl -s localhost:8787/v1/games/search \
  -H 'Content-Type: application/json' -H 'X-OmniEmu-Key: local-dev-key' \
  -d '{"title":"time crisis ii","platformID":8}'
```

Leave `MAMER_APP_KEY` empty in `.dev.vars` to skip the key check locally.

Checks:

```sh
npm test            # vitest
npm run typecheck   # tsc --noEmit
```

## Deploy

```sh
cd Server/igdb-proxy
npx wrangler login

# 1. Create the KV namespace and paste the printed id into wrangler.toml
#    (replace REPLACE_WITH_KV_NAMESPACE_ID).
npx wrangler kv namespace create TOKENS

# 2. Set the secrets (each command prompts for the value).
npx wrangler secret put TWITCH_CLIENT_ID
npx wrangler secret put TWITCH_CLIENT_SECRET
npx wrangler secret put MAMER_APP_KEY    # the MamerServiceKey value in Sources/Mamer/Info.plist

# 3. Deploy.
npx wrangler deploy
```

`omniemu.voidstar.one` is a custom domain of the Worker, so Cloudflare makes its DNS record and
certificate. Check it with `curl https://omniemu.voidstar.one/api/igdb/v1/health`.

OmniEmu 0.2 and 0.2.1 have `omniemu.ratbum.com` built in. Keep its route in `wrangler.toml` and its
proxied (orange-cloud) DNS record for as long as people use them.

`namespace_id` under `[[ratelimits]]` is any integer that is unique to this limiter within your
Cloudflare account. Change it if `1001` is already in use.

## Security notes

- **The app key is a speed bump, not a secret.** It ships inside the Mamer app bundle, so anyone
  can extract it. It stops casual scraping and lets you rotate it (`wrangler secret put
  MAMER_APP_KEY` plus an app update) if it is abused. It does not prove that a request came from
  Mamer.
- **Rate limiting is the real guard.** The per-IP limit, the IGDB request spacing and the
  30-day cache stop the Worker from being used to burn through the Twitch app's IGDB quota.
- The Twitch Client Secret exists only in Worker secrets. It is never logged or returned. Error
  responses contain only generic messages.
- Clients cannot send Apicalypse. The query is built on the server from a validated title (with
  `"` and `\` stripped) and an allowlisted integer platform ID.
- The Twitch access token is stored in KV (`TOKENS`) so new isolates can reuse it. Anyone with
  access to that namespace in your Cloudflare account can read the token, which stays valid
  until it expires.
