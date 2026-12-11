import { describe, expect, it } from "vitest";
import { RequestSpacerImpl } from "../src/throttle";
import { FakeClock } from "./helpers";

describe("RequestSpacerImpl", () => {
  it("lets the first request through immediately", async () => {
    const clock = new FakeClock();
    await new RequestSpacerImpl(clock).acquire();
    expect(clock.sleeps).toEqual([]);
  });

  it("spaces back-to-back requests at least 250 ms apart", async () => {
    const clock = new FakeClock(0);
    const spacer = new RequestSpacerImpl(clock);
    // Four concurrent callers all arrive at t=0.
    await Promise.all([spacer.acquire(), spacer.acquire(), spacer.acquire(), spacer.acquire()]);
    expect(clock.sleeps).toEqual([250, 500, 750]);
  });

  it("does not wait when requests are already far enough apart", async () => {
    const clock = new FakeClock(0);
    const spacer = new RequestSpacerImpl(clock);
    await spacer.acquire();
    clock.advance(300);
    await spacer.acquire();
    expect(clock.sleeps).toEqual([]);
  });

  it("waits only the remainder of the interval", async () => {
    const clock = new FakeClock(0);
    const spacer = new RequestSpacerImpl(clock);
    await spacer.acquire();
    clock.advance(100);
    await spacer.acquire();
    expect(clock.sleeps).toEqual([150]);
  });
});
