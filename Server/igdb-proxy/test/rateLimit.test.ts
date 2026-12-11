import { describe, expect, it } from "vitest";
import { BindingRateLimiterImpl, InMemoryRateLimiterImpl } from "../src/rateLimit";
import { FakeClock } from "./helpers";

describe("InMemoryRateLimiterImpl", () => {
  it("allows up to the limit per window, then reports Retry-After until the window ends", async () => {
    const clock = new FakeClock(60_000 * 1000); // aligned to a window start
    const limiter = new InMemoryRateLimiterImpl(clock, 3, 60);
    for (let i = 0; i < 3; i++) {
      expect((await limiter.check("1.2.3.4")).allowed).toBe(true);
    }
    clock.advance(15_500);
    expect(await limiter.check("1.2.3.4")).toEqual({ allowed: false, retryAfterSeconds: 45 });
  });

  it("counts each key separately", async () => {
    const limiter = new InMemoryRateLimiterImpl(new FakeClock(0), 1, 60);
    expect((await limiter.check("a")).allowed).toBe(true);
    expect((await limiter.check("b")).allowed).toBe(true);
    expect((await limiter.check("a")).allowed).toBe(false);
  });

  it("resets in the next window", async () => {
    const clock = new FakeClock(0);
    const limiter = new InMemoryRateLimiterImpl(clock, 1, 60);
    await limiter.check("a");
    expect((await limiter.check("a")).allowed).toBe(false);
    clock.advance(60_000);
    expect((await limiter.check("a")).allowed).toBe(true);
  });

  it("bounds memory by evicting old windows", async () => {
    const clock = new FakeClock(0);
    const limiter = new InMemoryRateLimiterImpl(clock, 1, 60, 2);
    await limiter.check("a");
    await limiter.check("b");
    clock.advance(60_000);
    await limiter.check("c");
    expect((await limiter.check("d")).allowed).toBe(true);
  });
});

describe("BindingRateLimiterImpl", () => {
  it("delegates to the binding with the caller key", async () => {
    const keys: string[] = [];
    let success = true;
    const limiter = new BindingRateLimiterImpl({
      limit: async ({ key }) => {
        keys.push(key);
        return { success };
      },
    });
    expect(await limiter.check("1.2.3.4")).toEqual({ allowed: true, retryAfterSeconds: 0 });
    success = false;
    expect(await limiter.check("1.2.3.4")).toEqual({ allowed: false, retryAfterSeconds: 60 });
    expect(keys).toEqual(["1.2.3.4", "1.2.3.4"]);
  });
});
