import {
  ArgumentsHost,
  Catch,
  ExceptionFilter,
  HttpException,
  HttpStatus,
  Logger,
} from '@nestjs/common';
import { reportServerProblem, reportServerProblemLine, routeTemplateOfRequest } from '@hid/server-telemetry';
import type { Response } from 'express';
import type { HidRequest } from './request-context';

export interface ProblemDetails {
  type: string;
  title: string;
  status: number;
  detail: string;
  instance: string;
  correlationId: string;
  code: string;
  errors?: readonly { field: string; messages: readonly string[] }[];
}

/** Problem members an extension can never replace. */
const STANDARD_MEMBERS = new Set(['type', 'title', 'status', 'detail', 'instance', 'correlationId', 'code', 'errors']);

/** An extension member's value: a string, number, boolean or null, or a list of strings (e.g. ID-8b's `open`). */
export type ProblemExtensionValue = string | number | boolean | null | readonly string[];

export class DomainProblem extends HttpException {
  /**
   * Extension members sent with the problem (RFC 9457), as Lab's and
   * Pharmacy's: e.g. `required` on support's review refusal (D17).
   * Strings, numbers, booleans, null and lists of strings; never a standard
   * member.
   */
  public readonly extensions?: Readonly<Record<string, ProblemExtensionValue>>;

  constructor(
    status: number,
    public readonly code: string,
    detail: string,
    public readonly errors?: ProblemDetails['errors'],
    options?: { extensions?: Readonly<Record<string, ProblemExtensionValue>> },
  ) {
    super(detail, status);
    if (options?.extensions) this.extensions = options.extensions;
  }
}

/** A domain problem's extension members, never one that would replace a standard member. */
function extensionMembers(problem: DomainProblem | undefined): Record<string, unknown> {
  if (!problem?.extensions) return {};
  return Object.fromEntries(Object.entries(problem.extensions).filter(([name, value]) => !STANDARD_MEMBERS.has(name)
    && (value === null || ['string', 'number', 'boolean'].includes(typeof value)
      || (Array.isArray(value) && value.every((item) => typeof item === 'string'))))
    .map(([name, value]) => [name, Array.isArray(value) ? [...value] : value]));
}

/**
 * The status and problem code an exception is answered with, exactly as
 * ProblemDetailsFilter answers it. The audit interceptor writes both into a
 * failure row's details, so server errors can be counted from the database.
 */
export function answeredProblem(exception: unknown): { status: number; code: string } {
  const status = exception instanceof HttpException
    ? exception.getStatus()
    : bodyParserStatus(exception) ?? HttpStatus.INTERNAL_SERVER_ERROR;
  const code = exception instanceof DomainProblem ? exception.code : defaultCode(status);
  return { status, code };
}

function defaultCode(status: number): string {
  const byStatus: Record<number, string> = {
    400: 'BAD_REQUEST',
    401: 'AUTHENTICATION_REQUIRED',
    403: 'ACCESS_DENIED',
    404: 'NOT_FOUND',
    409: 'CONFLICT',
    412: 'VERSION_CONFLICT',
    413: 'PAYLOAD_TOO_LARGE',
    415: 'UNSUPPORTED_MEDIA_TYPE',
    429: 'RATE_LIMITED',
    503: 'DEPENDENCY_UNAVAILABLE',
  };
  return byStatus[status] ?? 'INTERNAL_ERROR';
}

function bodyParserStatus(exception: unknown): number | undefined {
  if (typeof exception !== 'object' || exception === null || !('type' in exception)) return undefined;
  const type = (exception as { type?: unknown }).type;
  if (type === 'entity.too.large') return HttpStatus.PAYLOAD_TOO_LARGE;
  if (type === 'entity.parse.failed') return HttpStatus.BAD_REQUEST;
  if (type === 'encoding.unsupported' || type === 'charset.unsupported') {
    return HttpStatus.UNSUPPORTED_MEDIA_TYPE;
  }
  return undefined;
}

@Catch()
export class ProblemDetailsFilter implements ExceptionFilter {
  private readonly logger = new Logger(ProblemDetailsFilter.name);

  catch(exception: unknown, host: ArgumentsHost): void {
    const context = host.switchToHttp();
    const request = context.getRequest<HidRequest>();
    const response = context.getResponse<Response>();
    const { status, code } = answeredProblem(exception);
    const domainProblem = exception instanceof DomainProblem ? exception : undefined;
    const detail = status >= 500
      ? 'The service could not complete the request.'
      : this.safeMessage(exception);
    // An unexpected exception (not an HttpException or DomainProblem) answered as a 5xx goes to crash reporting,
    // once: route template, code and SQLSTATE only (@hid/server-telemetry). Covers guards and middleware too.
    reportServerProblem(exception, { status, code, route: routeTemplateOfRequest(request) }, request);
    // Every answered 5xx, coded or not, is one fixed line {"event":"hid.server_problem","status":...,"code":...}
    // that a CloudWatch metric filter counts (never a deliberate switched-off 503).
    reportServerProblemLine(status, code);

    if (status >= 500) {
      this.logger.error({
        message: 'Request failed before a safe response could be produced',
        exceptionType: exception instanceof Error ? exception.constructor.name : 'UnknownException',
        correlationId: request.correlationId,
        status,
        code,
        method: request.method,
        route: request.route?.path ?? 'unresolved',
      });
    }

    const problem: ProblemDetails = {
      type: `https://healthidentitydirectory.com/problems/${code.toLowerCase().replaceAll('_', '-')}`,
      title: this.title(status),
      status,
      detail,
      instance: `urn:hid:request:${request.correlationId ?? 'unavailable'}`,
      correlationId: request.correlationId ?? 'unavailable',
      code,
      ...(domainProblem?.errors ? { errors: domainProblem.errors } : {}),
      ...extensionMembers(domainProblem),
    };

    response.status(status).type('application/problem+json').json(problem);
  }

  private safeMessage(exception: unknown): string {
    if (exception instanceof HttpException) {
      const response = exception.getResponse();
      if (typeof response === 'string') return response;
      if (typeof response === 'object' && response !== null && 'message' in response) {
        const message = response.message;
        if (typeof message === 'string') return message;
      }
    }
    return 'The request could not be completed.';
  }

  private title(status: number): string {
    return HttpStatus[status] ?? 'Request failed';
  }
}
