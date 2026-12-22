import { captureServerError, isProgrammingError, reportServerProblemLine } from '@hid/server-telemetry';

/** The chat route's template, the only route sent with a crash event. */
export const SUPPORT_CHAT_ROUTE = '/api/v1/support/chat';
/** The code of every failed support message (server.mjs answers it as a 503). */
export const SUPPORT_BOT_UNAVAILABLE = 'SUPPORT_BOT_UNAVAILABLE';

/**
 * How support-api records a message it answered 503 SUPPORT_BOT_UNAVAILABLE,
 * under the backend contract of @hid/server-telemetry (Sentry receives
 * crashes only):
 * - every such answer is the fixed CloudWatch line
 *   {"event":"hid.server_problem","status":503,"code":"SUPPORT_BOT_UNAVAILABLE"},
 *   which the server-problem alarm counts; it carries no message, session or
 *   text of the user's;
 * - a provider failure (Lex failing or timing out, the Health ID check
 *   failing or not configured, an invalid provider answer) is that line only;
 * - only a code defect (isProgrammingError: TypeError, ReferenceError,
 *   RangeError, SyntaxError) is also sent to crash reporting, scrubbed, with
 *   the route template. The provider calls turn their own network failures
 *   into plain errors (health-id-check.mjs, main.mjs), so a "fetch failed"
 *   TypeError is not taken for a defect.
 * Never throws.
 */
export function supportFailureReporter({
  capture = captureServerError,
  isCrash = isProgrammingError,
  serverProblemLine = reportServerProblemLine,
} = {}) {
  return (error) => {
    try { serverProblemLine(503, SUPPORT_BOT_UNAVAILABLE); } catch { /* reporting never changes the answer */ }
    try { if (isCrash(error)) capture(error, SUPPORT_CHAT_ROUTE); } catch { /* reporting never changes the answer */ }
  };
}
