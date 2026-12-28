import type { CorsOptions } from '@nestjs/common/interfaces/external/cors-options.interface';

/**
 * The CORS answer of identity-api (main.ts), used where the page and the API
 * are on different origins (production's and staging's pages call their own
 * host, whose Worker passes /api/v1 on). Every header such a page sends must
 * be listed here or the browser's preflight refuses the request: X-Card-View
 * names a card-link view on GET card-share/view and POST card-share/end-view
 * (0182).
 */
export function corsOptions(allowedOrigins: ReadonlySet<string>): CorsOptions {
  return {
    origin: (origin: string | undefined, callback: (error: Error | null, allow?: boolean) => void) => {
      if (!origin || allowedOrigins.has(origin)) callback(null, true);
      else callback(new Error('Origin is not permitted'), false);
    },
    credentials: true,
    methods: ['GET', 'POST', 'OPTIONS'],
    allowedHeaders: ['authorization', 'content-type', 'idempotency-key', 'if-match', 'x-correlation-id', 'x-csrf-token',
      'x-facility-id', 'x-purpose-of-use', 'x-hid-internal-caller', 'x-hid-service-authorization', 'x-hid-service-token',
      'x-hid-scanner-authorization', 'x-card-view'],
    exposedHeaders: ['etag', 'location', 'x-correlation-id', 'x-csrf-token'],
    maxAge: 600,
  };
}
