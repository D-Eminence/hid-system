import type { CorsOptions } from '@nestjs/common/interfaces/external/cors-options.interface';

/**
 * The CORS answer of ehr-api (main.ts), used where the page and the API are on
 * different origins (production's and staging's pages call their own host,
 * whose Worker passes /api/v1 on). Every header such a page sends must be
 * listed here or the browser's preflight refuses the request: X-Card-View
 * names a card-link view on GET card-share/records (0182).
 */
export function corsOptions(allowedOrigins: ReadonlySet<string>): CorsOptions {
  return {
    origin: (
      origin: string | undefined,
      callback: (error: Error | null, allow?: boolean) => void,
    ) => {
      if (!origin || allowedOrigins.has(origin)) callback(null, true);
      else callback(new Error('Origin is not permitted'), false);
    },
    credentials: true,
    methods: ['GET', 'POST', 'PATCH', 'OPTIONS'],
    allowedHeaders: [
      'authorization',
      'content-type',
      'idempotency-key',
      'if-match',
      'x-correlation-id',
      'x-csrf-token',
      'x-facility-id',
      'x-purpose-of-use',
      'x-card-view',
    ],
    exposedHeaders: ['etag', 'location', 'x-correlation-id', 'x-csrf-token'],
    maxAge: 600,
  };
}
