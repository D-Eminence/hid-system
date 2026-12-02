import { type ArgumentsHost, Catch, HttpException, HttpStatus, IntrinsicException, Logger } from '@nestjs/common';
import { type AbstractHttpAdapter, BaseExceptionFilter } from '@nestjs/core';
import { problemOf, reportServerProblem, routeTemplateOfRequest, safeErrorSummary } from '@hid/server-telemetry';

/**
 * Reports a 5xx answer to error reporting (status, route template and the
 * fixed code an HttpException's body carries, if any) and then answers exactly as
 * Nest's default filter does, so callers see the same response. Covers what
 * the ErrorReportingInterceptor never sees (guards, middleware, body
 * parsing); a failure the interceptor already reported is not sent again. A
 * deliberate "switched off" 503 is never sent.
 *
 * An unknown error is logged by its type, code and SQLSTATE only: Nest's
 * default filter logs its message and stack, which can carry a recipient's
 * phone number or email from a provider's error.
 */
@Catch()
export class ServerErrorReportingFilter extends BaseExceptionFilter {
  private static readonly log = new Logger('ExceptionsHandler');

  override catch(exception: unknown, host: ArgumentsHost): void {
    if (host.getType() === 'http') {
      const request = host.switchToHttp().getRequest<unknown>();
      // The code lets a deliberate 503 (EMERGENCY_CONTACT_DELIVERY_DISABLED) go unreported.
      reportServerProblem(exception, { status: statusOf(exception), code: problemOf(exception).code,
        route: routeTemplateOfRequest(request) }, request);
    }
    super.catch(exception, host);
  }

  override handleUnknownError(exception: unknown, host: ArgumentsHost,
    applicationRef: AbstractHttpAdapter | import('@nestjs/common').HttpServer): void {
    const httpError = this.isHttpError(exception);
    const body = httpError
      ? { statusCode: exception.statusCode, message: exception.message }
      : { statusCode: HttpStatus.INTERNAL_SERVER_ERROR, message: 'Internal server error' };
    const response = host.getArgByIndex(1);
    if (!applicationRef.isHeadersSent(response)) applicationRef.reply(response, body, body.statusCode);
    else applicationRef.end(response);
    if (!(exception instanceof IntrinsicException)) {
      ServerErrorReportingFilter.log.error(`Request failed (${safeErrorSummary(exception)})`);
    }
  }
}

function statusOf(exception: unknown): number {
  if (exception instanceof HttpException) return exception.getStatus();
  const statusCode = (exception as { statusCode?: unknown } | null)?.statusCode;
  return typeof statusCode === 'number' && statusCode >= 400 && statusCode < 600 ? statusCode : 500;
}
