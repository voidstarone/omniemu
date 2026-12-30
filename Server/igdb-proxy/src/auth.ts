import { HttpError } from "./errors";

export const APP_KEY_HEADER = "X-OmniEmu-Key";

/**
 * Constant-time string comparison. Both inputs are hashed first so the
 * comparison length (and timing) does not depend on the provided key's length.
 */
export async function constantTimeEqual(a: string, b: string): Promise<boolean> {
  const encoder = new TextEncoder();
  const [hashA, hashB] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(a)),
    crypto.subtle.digest("SHA-256", encoder.encode(b)),
  ]);
  const viewA = new Uint8Array(hashA);
  const viewB = new Uint8Array(hashB);
  let diff = 0;
  for (let i = 0; i < viewA.length; i++) {
    diff |= viewA[i]! ^ viewB[i]!;
  }
  return diff === 0;
}

/** Checks `X-OmniEmu-Key` against the configured app key. */
export interface AppKeyVerifier {
  verify(request: Request): Promise<void>;
}

export class AppKeyVerifierImpl implements AppKeyVerifier {
  /** @param expectedKey The configured key. Empty/undefined disables the check (local dev only). */
  constructor(private readonly expectedKey: string | undefined) {}

  async verify(request: Request): Promise<void> {
    if (!this.expectedKey) return;
    const provided = request.headers.get(APP_KEY_HEADER);
    if (provided === null || !(await constantTimeEqual(provided, this.expectedKey))) {
      throw new HttpError(401, "missing or invalid app key");
    }
  }
}
