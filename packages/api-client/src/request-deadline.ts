/**
 * What a request's failure was, told from its caller's side of the deadline.
 *
 * fetchWithTimeout maps a timeout to HidRequestTimeoutError only where it can
 * see it. A body read after the headers can fail differently: in Chromium a
 * body that stalls and is cut off at the deadline fails its text(), json() or
 * blob() with `TypeError: Failed to fetch`, whatever the helper errored the
 * stream with (Rahman's re-check of #350, 7246725881). A body read that fails
 * once the deadline has passed is a timeout, one that fails after the caller's
 * own abort is cancelled, and anything else stays the failure it was.
 *
 * Start it just before fetchWithTimeout, with the same timeout and the same
 * caller signal: its timer is then set first and fires first. It works the
 * same with a helper that clears its timer at the headers and with one that
 * keeps it until the body is read.
 *
 * "Passed" is measured from the start, not caused by the helper: with a
 * helper that clears its timer at the headers nothing cuts a body read off,
 * so a slow read that fails for another reason after timeoutMs (a 120 s export
 * dropped at 150 s) is reported as the timeout, not the network failure. Both
 * are retryable; the wording is the only difference.
 */
export type HidRequestFailure = 'timeout' | 'cancelled' | 'failed';

export interface HidRequestDeadline {
  /** 'cancelled' when the caller aborted before the deadline, 'timeout' when the deadline has passed, else 'failed'. */
  classify(error: unknown): HidRequestFailure;
  /**
   * The error to throw for a failed read: `timeoutError()` for a timeout, the
   * caller's abort reason when cancelled, and `error` itself otherwise.
   */
  toError(error: unknown, timeoutError: () => unknown): unknown;
  /** Stops the timer and the listener on the caller's signal. */
  stop(): void;
}

function clock(): number {
  return typeof performance !== 'undefined' && typeof performance.now === 'function'
    ? performance.now()
    : Date.now();
}

function isHidRequestTimeoutError(error: unknown): boolean {
  return error instanceof Error && error.name === 'HidRequestTimeoutError';
}

export function startRequestDeadline(timeoutMs: number, signal?: AbortSignal | null): HidRequestDeadline {
  const startedAt = clock();
  let passed = false;
  let cancelled = signal?.aborted === true;
  const elapsed = () => passed || clock() - startedAt >= timeoutMs;
  // An abort after the deadline does not make a timed-out request a cancelled one.
  const onAbort = () => { if (!elapsed()) cancelled = true; };
  if (!cancelled) signal?.addEventListener('abort', onAbort, { once: true });
  const timer = globalThis.setTimeout(() => {
    passed = true;
    signal?.removeEventListener('abort', onAbort);
  }, timeoutMs);
  (timer as unknown as { unref?: () => void }).unref?.();

  const classify = (error: unknown): HidRequestFailure => {
    if (cancelled) return 'cancelled';
    if (isHidRequestTimeoutError(error) || elapsed()) return 'timeout';
    return 'failed';
  };
  return {
    classify,
    toError(error, timeoutError) {
      const failure = classify(error);
      if (failure === 'timeout') return timeoutError();
      if (failure === 'cancelled') return signal?.reason ?? error;
      return error;
    },
    stop() {
      globalThis.clearTimeout(timer);
      signal?.removeEventListener('abort', onAbort);
    },
  };
}
