import type { Clock } from "./clock";

/** IGDB allows 4 requests/second per app. */
export const IGDB_MIN_INTERVAL_MS = 250;

/** Serialises callers so that each `acquire` resolves at least `intervalMs` after the previous one. */
export interface RequestSpacer {
  acquire(): Promise<void>;
}

export class RequestSpacerImpl implements RequestSpacer {
  private nextSlot = 0;

  constructor(
    private readonly clock: Clock,
    private readonly intervalMs: number = IGDB_MIN_INTERVAL_MS,
  ) {}

  async acquire(): Promise<void> {
    const now = this.clock.now();
    const slot = Math.max(now, this.nextSlot);
    this.nextSlot = slot + this.intervalMs;
    const wait = slot - now;
    if (wait > 0) {
      await this.clock.sleep(wait);
    }
  }
}
