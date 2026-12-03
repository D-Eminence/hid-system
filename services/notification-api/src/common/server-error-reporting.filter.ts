import { type ArgumentsHost, Catch, HttpException, HttpStatus, IntrinsicException, Logger } from '@nestjs/common';
import { type AbstractHttpAdapter, BaseExceptionFilter } from '@nestjs/core';
import { problemOf, reportServerProblem, reportServerProblemLine, routeTemplateOfRequest, safeErrorSummary,
} from '@hid/server-telemetry';

/**
 * Reports an unexpected exception (not an HttpException) answered as a 5xx
 * to crash reporting (route template, and SQLSTATE of a database error, only)
 * and then answers exactly as Nest's default filter does, so callers see the
 * same response. Covers what the ErrorReportingInterceptor never sees
 * (guards, middleware); a failure the interceptor already reported is not
 * sent again. An HttpException, a coded or deliberate 503 included, is never
 * sent.
 *
 * Every answered 5xx, a coded HttpException included, is also written as the
 * fixed line {"event":"hid.server_problem","status":...,"code":...}, which a
 * CloudWatch metric filter counts (never a deliberate switched-off 503). Nest's
 * default filter logs no HttpException at all, so without it a coded 503 such
 * as NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE would be recorded nowhere.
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
      const status = statusOf(exception);
      const { code } = problemOf(exception);
      // The code lets a deliberate 503 (EMERGENCY_CONTACT_DELIVERY_DISABLED) go unreported.
      reportServerProblem(exception, { status, code, route: routeTemplateOfRequest(request) }, request);
      reportServerProblemLine(status, code);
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
