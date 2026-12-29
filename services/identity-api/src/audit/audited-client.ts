import type { HidRequest } from '../common/request-context';

/**
 * Where the public card routes are registered (0186): what the person a
 * patient's card was sent to calls, without an account. Global prefix and
 * controller path, as Nest hands them to Express.
 */
const PUBLIC_CARD_ROUTES = '/api/v1/card-share';

/**
 * The network address and browser an api.* row of audit.events keeps. Such a
 * row is never changed or erased, so on the public card routes neither is
 * kept: both are null, for a success and for a failure. What the card links'
 * limits need of a network is a keyed hash in their own tables, which erase it.
 *
 * Decided by the template of the route that was matched (request.route.path),
 * which is ours, never by the address the caller typed: Express also accepts
 * other letter case and a trailing slash there. Every other route keeps both.
 */
export function auditedClient(request: HidRequest): { sourceIp?: string; userAgent?: string } {
  if (isPublicCardRoute(request.route?.path)) return {};
  return { sourceIp: request.ip, userAgent: request.header('user-agent') };
}

export function isPublicCardRoute(template: unknown): boolean {
  return typeof template === 'string'
    && (template === PUBLIC_CARD_ROUTES || template.startsWith(`${PUBLIC_CARD_ROUTES}/`));
}
