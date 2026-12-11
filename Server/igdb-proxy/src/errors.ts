/** An error that maps directly to an HTTP status and a JSON `{"error": ...}` body. */
export class HttpError extends Error {
  constructor(
    readonly status: number,
    message: string,
    readonly headers: Record<string, string> = {},
  ) {
    super(message);
    this.name = "HttpError";
  }
}

/** Twitch or IGDB failed; surfaced to clients as 502. */
export class UpstreamError extends HttpError {
  constructor(message: string) {
    super(502, message);
    this.name = "UpstreamError";
  }
}

export function jsonResponse(body: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", ...headers },
  });
}

export function errorResponse(error: HttpError): Response {
  return jsonResponse({ error: error.message }, error.status, error.headers);
}
