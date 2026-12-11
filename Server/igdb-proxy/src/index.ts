import { AppKeyVerifierImpl } from "./auth";
import { CacheApiSearchCacheImpl } from "./cache";
import { systemClock } from "./clock";
import type { Env } from "./env";
import { IgdbClientImpl } from "./igdb";
import { BindingRateLimiterImpl, InMemoryRateLimiterImpl, type RateLimiter } from "./rateLimit";
import { Router } from "./router";
import { RequestSpacerImpl } from "./throttle";
import { TwitchTokenProviderImpl } from "./token";

/**
 * Long-lived, per-isolate state. Kept at module scope so the token, the IGDB
 * request spacing and the fallback rate-limit counters survive across requests
 * handled by the same isolate. Rebuilt if the env object changes (new deploy/secrets).
 */
interface IsolateState {
  env: Env;
  tokens: TwitchTokenProviderImpl;
  spacer: RequestSpacerImpl;
  rateLimiter: RateLimiter;
}

let isolate: IsolateState | undefined;

function isolateState(env: Env): IsolateState {
  if (isolate?.env !== env) {
    isolate = {
      env,
      tokens: new TwitchTokenProviderImpl(
        { clientID: env.TWITCH_CLIENT_ID ?? "", clientSecret: env.TWITCH_CLIENT_SECRET ?? "" },
        env.TOKENS,
        (input, init) => fetch(input, init),
        systemClock,
      ),
      spacer: new RequestSpacerImpl(systemClock),
      rateLimiter: env.RATE_LIMITER
        ? new BindingRateLimiterImpl(env.RATE_LIMITER)
        : new InMemoryRateLimiterImpl(systemClock),
    };
  }
  return isolate;
}

export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const state = isolateState(env);
    const router = new Router({
      auth: new AppKeyVerifierImpl(env.MAMER_APP_KEY),
      rateLimiter: state.rateLimiter,
      cache: new CacheApiSearchCacheImpl(caches.default),
      searcher: new IgdbClientImpl(
        env.TWITCH_CLIENT_ID ?? "",
        state.tokens,
        state.spacer,
        (input, init) => fetch(input, init),
      ),
      waitUntil: (promise) => ctx.waitUntil(promise),
      logError: (error) => console.error("igdb-proxy: unexpected error", error),
      basePath: env.BASE_PATH,
    });
    return router.handle(request);
  },
} satisfies ExportedHandler<Env>;
