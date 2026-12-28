import { HidRequestTimeoutError, OutreachApiProblem } from '@hid/api-client'

/**
 * Whether a failed outbox sync is tried again on the next sync
 * (sync_failed_retryable) or is final. A problem answer says so itself; a
 * network failure, an abort and a timeout, at the headers or while the body is
 * read, are retried. createRegistrationCase sends the command's idempotency key,
 * so a retry after a timeout cannot create a second case.
 */
export function retryable(error: unknown): boolean {
  return error instanceof OutreachApiProblem ? error.retryable
    : error instanceof TypeError || error instanceof HidRequestTimeoutError
      || (error instanceof DOMException && error.name === 'AbortError')
}
