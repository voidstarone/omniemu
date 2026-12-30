import { HttpError } from "./errors";

/** IGDB platform IDs the Mamer app may query. Anything else is rejected. */
export const ALLOWED_PLATFORM_IDS: ReadonlySet<number> = new Set([
  52, 7, 8, 9, 19, 18, 33, 22, 24, 4, 29, 64, 35, 78, 32, 86, 150, 59, 66, 60, 61, 119, 120, 13, 21, 5,
]);

export const MAX_TITLE_LENGTH = 200;
export const MAX_BODY_BYTES = 4096;

export interface SearchRequest {
  /** Trimmed title with `"`, `\` and control characters removed; safe to embed in Apicalypse. */
  title: string;
  platformID: number;
}

/**
 * Removes characters that could break out of an Apicalypse string literal.
 * `"` and `\` are stripped; control characters become spaces.
 */
export function sanitizeTitle(raw: string): string {
  // eslint-disable-next-line no-control-regex
  return raw.replace(/["\\]/g, "").replace(/[\u0000-\u001f\u007f]/g, " ").trim();
}

/** Validates a parsed JSON body against the search contract. Throws 400 HttpError on failure. */
export function validateSearchBody(body: unknown): SearchRequest {
  if (typeof body !== "object" || body === null || Array.isArray(body)) {
    throw new HttpError(400, "body must be a JSON object");
  }
  const { title, platformID } = body as Record<string, unknown>;

  if (typeof title !== "string") {
    throw new HttpError(400, "title must be a string");
  }
  const trimmed = title.trim();
  if (trimmed.length < 1 || trimmed.length > MAX_TITLE_LENGTH) {
    throw new HttpError(400, `title must be 1-${MAX_TITLE_LENGTH} characters`);
  }
  const sanitized = sanitizeTitle(trimmed);
  if (sanitized.length === 0) {
    throw new HttpError(400, "title is empty after removing disallowed characters");
  }

  if (typeof platformID !== "number" || !Number.isInteger(platformID)) {
    throw new HttpError(400, "platformID must be an integer");
  }
  if (!ALLOWED_PLATFORM_IDS.has(platformID)) {
    throw new HttpError(400, "platformID is not supported");
  }

  return { title: sanitized, platformID };
}

/** Reads and validates a search request body (Content-Type, size, JSON, fields). */
export async function parseSearchRequest(request: Request): Promise<SearchRequest> {
  const contentType = request.headers.get("Content-Type") ?? "";
  if (!contentType.toLowerCase().startsWith("application/json")) {
    throw new HttpError(400, "Content-Type must be application/json");
  }
  const declaredLength = Number(request.headers.get("Content-Length") ?? "0");
  if (declaredLength > MAX_BODY_BYTES) {
    throw new HttpError(400, "body too large");
  }
  const text = await request.text();
  if (new TextEncoder().encode(text).byteLength > MAX_BODY_BYTES) {
    throw new HttpError(400, "body too large");
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    throw new HttpError(400, "body is not valid JSON");
  }
  return validateSearchBody(parsed);
}
