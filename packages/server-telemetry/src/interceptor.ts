import { captureServerError, isDeliberateUnavailable, markReported } from './reporting';
import { CODE_PATTERN } from './tags';

/*
 * NestJS interceptor, structurally typed so this package needs neither
 * @nestjs/common nor rxjs at runtime. It is assignable to Nest's
 * `NestInterceptor` (checked in the package tests against the real types).
 */

interface HttpRequestLike {
  baseUrl?: unknown;
  route?: { path?: unknown } | null;
  correlationId?: unknown;
}

export interface ExecutionContextLike {
  getType(): string;
  switchToHttp(): { getRequest(): unknown };
}

interface SubscriberLike {
  next(value: unknown): void;
  error(error: unknown): void;
  complete(): void;
}

interface SubscriptionLike {
  unsubscribe(): void;
}

export interface ObservableLike {
  subscribe(observer: Partial<SubscriberLike>): SubscriptionLike;
}

/** True for client errors (HttpException-like with status < 500) that must not be reported. */
export function isClientError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const getStatus = (error as { getStatus?: unknown }).getStatus;
  if (typeof getStatus !== 'function') return false;
  try {
    const status = getStatus.call(error) as unknown;
    return typeof status === 'number' && status < 500;
  } catch {
    return false;
  }
}

/** Express route pattern (e.g. `/api/v1/patients/:pid`), never the concrete URL. */
export function routeTemplateOf(context: ExecutionContextLike): string | undefined {
  try {
    if (context.getType() !== 'http') return undefined;
    return routeTemplateOfRequest(context.switchToHttp().getRequest());
  } catch {
    return undefined;
  }
}

/** The matched route pattern of an Express request, never its URL; for exception filters. */
export function routeTemplateOfRequest(request: unknown): string | undefined {
  try {
    const candidate = request as HttpRequestLike | undefined;
    const path = candidate?.route?.path;
    if (typeof path !== 'string' || path.length === 0) return undefined;
    const baseUrl = typeof candidate?.baseUrl === 'string' ? candidate.baseUrl : '';
    // baseUrl is the matched mount path of a router; Nest mounts at the root.
    return `${baseUrl}${path}`;
  } catch {
    return undefined;
  }
}

/**
 * The status and fixed problem code of an HttpException-like error (500 and
 * none otherwise). The code is the exception's own (a DomainProblem's) or, for
 * a plain HttpException built with a body (`new ServiceUnavailableException({
 * code: 'EMERGENCY_CONTACT_DELIVERY_DISABLED', ... })`), its response body's;
 * never a driver's `code`, which is only on errors without getStatus.
 */
export function problemOf(error: unknown): { status: number; code?: string } {
  let status = 500;
  let code: string | undefined;
  try {
    if (error && typeof error === 'object') {
      const getStatus = (error as { getStatus?: unknown }).getStatus;
      if (typeof getStatus === 'function') {
        const value = getStatus.call(error) as unknown;
        if (typeof value === 'number') status = value;
        const own = (error as { code?: unknown }).code;
        if (typeof own === 'string' && CODE_PATTERN.test(own)) code = own;
        else code = responseCodeOf(error);
      }
    }
  } catch {
    // Keep 500 and no code.
  }
  return code === undefined ? { status } : { status, code };
}

function responseCodeOf(error: object): string | undefined {
  try {
    const getResponse = (error as { getResponse?: unknown }).getResponse;
    if (typeof getResponse !== 'function') return undefined;
    const body = getResponse.call(error) as unknown;
    const code = body && typeof body === 'object' ? (body as { code?: unknown }).code : undefined;
    return typeof code === 'string' && CODE_PATTERN.test(code) ? code : undefined;
  } catch {
    return undefined;
  }
}

function requestOf(context: ExecutionContextLike): HttpRequestLike | undefined {
  try {
    return context.getType() === 'http' ? context.switchToHttp().getRequest() as HttpRequestLike : undefined;
  } catch {
    return undefined;
  }
}

/**
 * Reports unexpected handler errors (non-HTTP exceptions and 5xx, except a
 * deliberate "switched off" 503) with the route template, status, problem
 * code and UUID-shaped correlation id, marks the error and the request as
 * reported so the service's ProblemDetailsFilter does not send it again, then
 * rethrows the identical error so existing exception filters produce exactly
 * the same response.
 */
export class ErrorReportingInterceptor {
  intercept<T extends ObservableLike>(context: ExecutionContextLike, next: { handle(): T }): T {
    const upstream = next.handle();
    // Build the result with the caller's own Observable class (the service's
    // rxjs), so this package carries no rxjs copy of its own.
    const ObservableCtor = (upstream as unknown as {
      constructor: new (subscribe: (subscriber: SubscriberLike) => () => void) => T
    }).constructor;
    return new ObservableCtor((subscriber) => {
      const subscription = upstream.subscribe({
        next: (value) => subscriber.next(value),
        error: (error) => {
          const problem = problemOf(error);
          if (!isClientError(error) && !isDeliberateUnavailable(problem.status, problem.code)) {
            const request = requestOf(context);
            const correlationId = typeof request?.correlationId === 'string' ? request.correlationId : undefined;
            captureServerError(error, routeTemplateOf(context), { ...problem, correlationId });
            markReported(request);
          }
          subscriber.error(error);
        },
        complete: () => subscriber.complete(),
      });
      return () => subscription.unsubscribe();
    });
  }
}
