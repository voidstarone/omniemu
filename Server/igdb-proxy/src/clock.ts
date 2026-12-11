/** Time source, injectable so token expiry, throttling and rate windows are testable. */
export interface Clock {
  /** Milliseconds since the Unix epoch. */
  now(): number;
  /** Resolves after `ms` milliseconds. */
  sleep(ms: number): Promise<void>;
}

export const systemClock: Clock = {
  now: () => Date.now(),
  sleep: (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
};

/** The `fetch` signature used by every outbound client. */
export type Fetcher = (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
