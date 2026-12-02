import type { Logger } from '@nestjs/common';
import { reportAbnormality, sqlStateOf } from '@hid/server-telemetry';

/**
 * How long shutdown waits for work still in flight. The Notification API call
 * times out at 5 s (notification-otp.client.ts); the rest is the database
 * write that records its outcome.
 */
export const AFTER_RESPONSE_SHUTDOWN_GRACE_MS = 6_000;

/**
 * Work a public request starts and does not wait for. A verification-code
 * delivery exists only for a real account or application, so a response that
 * waited for it would tell, by its timing alone, whether one exists
 * (CODEX.md §27). `run` calls the work before it returns, so the delivery
 * request is made during the request that caused it; only its result arrives
 * later. A process that stops before the work finishes loses it, as a failed
 * delivery does, and the user asks for a new code after the cooldown.
 *
 * A failed task is reported to error reporting under its owner's fixed
 * `code` (OTP_SEND_FAILED, NIN_CHECK_FAILED, ...) with the SQLSTATE of a
 * database error and the request's UUID-shaped correlation id only
 * (@hid/server-telemetry), never the error itself. Most work does not throw
 * when it fails (NotificationOtpClient answers an outcome, a NIN check
 * records QoreID's failure), so the owner also reports such an outcome
 * itself, under the same code: `reportDelivery` and `reportFailure`.
 *
 * Nest calls every `beforeApplicationShutdown` hook before any
 * `onApplicationShutdown` hook, so an owner that waits here from
 * `beforeApplicationShutdown` lets the work finish before `DatabaseService`
 * ends the pool.
 */
export class AfterResponseTasks {
  private readonly pending = new Set<Promise<void>>();

  /**
   * `failure` is a fixed sentence: errors are never logged, they can carry a code, a recipient or SQL.
   * `code` is the fixed abnormality code a failed task is reported under (@hid/server-telemetry's CODE_PATTERN).
   */
  constructor(private readonly logger: Logger, private readonly failure: string, private readonly code: string) {}

  run(correlationId: string, work: () => Promise<void>): void {
    let started: Promise<void>;
    try {
      started = work();
    } catch (error) {
      started = Promise.reject(error);
    }
    const task: Promise<void> = started
      .catch((error: unknown) => {
        this.logger.warn(`${this.failure} (correlation ${correlationId})`);
        reportAbnormality(this.code, { sqlstate: sqlStateOf(error), correlationId });
      })
      .finally(() => { this.pending.delete(task); });
    this.pending.add(task);
  }

  /**
   * Reports, under this owner's code, work that finished without throwing but
   * did not do its job (a QoreID check that got no answer). Only the HTTP
   * status number and the correlation id are sent; the caller logs its own
   * fixed line.
   */
  reportFailure(correlationId: string, status?: number): void {
    reportAbnormality(this.code, { correlationId, ...(status !== undefined ? { status } : {}) });
  }

  /**
   * Reports a Notification delivery that was not accepted (refused, failed at
   * the provider, timed out, no workload token), with the HTTP status of
   * Notification's answer when there was one (`http_503` -> 503). Nothing
   * for an accepted one.
   */
  reportDelivery(correlationId: string, delivery: { outcome: string; safeCode?: string }): void {
    if (delivery.outcome === 'accepted') return;
    const status = /^http_([1-5][0-9]{2})$/.exec(delivery.safeCode ?? '')?.[1];
    this.reportFailure(correlationId, status ? Number(status) : undefined);
  }

  /**
   * Resolves once no work is pending, including work started while it waits,
   * or when `timeoutMs` has passed.
   */
  async settle(timeoutMs = Number.POSITIVE_INFINITY): Promise<void> {
    const deadline = Date.now() + timeoutMs;
    while (this.pending.size > 0) {
      const remaining = deadline - Date.now();
      if (remaining <= 0) return;
      const all = Promise.allSettled([...this.pending]);
      if (!Number.isFinite(remaining)) {
        await all;
        continue;
      }
      let timer: NodeJS.Timeout | undefined;
      const expired = new Promise<void>((resolve) => {
        timer = setTimeout(resolve, remaining);
        timer.unref();
      });
      await Promise.race([all, expired]);
      clearTimeout(timer);
    }
  }
}
