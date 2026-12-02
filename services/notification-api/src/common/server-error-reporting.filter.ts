import { type ArgumentsHost, Catch, HttpException } from '@nestjs/common';
import { BaseExceptionFilter } from '@nestjs/core';
import { reportServerProblem, routeTemplateOfRequest } from '@hid/server-telemetry';

/**
 * Reports a 5xx answer to error reporting (status, route template and, for a
 * Nest HttpException, nothing else: notification-api's problems carry no
 * code) and then answers exactly as Nest's default filter does, so callers see
 * the same response. Covers what the ErrorReportingInterceptor never sees
 * (guards, middleware, body parsing); a failure the interceptor already
 * reported is not sent again. A deliberate "switched off" 503 is never sent.
 */
@Catch()
export class ServerErrorReportingFilter extends BaseExceptionFilter {
  override catch(exception: unknown, host: ArgumentsHost): void {
    if (host.getType() === 'http') {
      const request = host.switchToHttp().getRequest<unknown>();
      const status = exception instanceof HttpException ? exception.getStatus() : 500;
      reportServerProblem(exception, { status, route: routeTemplateOfRequest(request) }, request);
    }
    super.catch(exception, host);
  }
}
