import 'reflect-metadata';
import { ErrorReportingInterceptor, initErrorReporting } from '@hid/server-telemetry';
import { Logger } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import type { NestExpressApplication } from '@nestjs/platform-express';
import cookieParser from 'cookie-parser';
import helmet from 'helmet';
import { json, type Express } from 'express';
import { AppModule } from './app.module';
import { answerBrokenBody, originDenied, refuseTooDeep } from './common/broken-requests';
import { DomainProblem, ProblemDetailsFilter } from './common/problem';
import { preventResponseCaching } from './common/response-security.middleware';
import { sayWhyNotStarted } from './common/start-refusal';
import { RequestFieldsPipe } from './common/validation';
import { getEnvironment } from './config/environment';
import { PROFILE_PHOTO_BODY_LIMIT_BYTES } from './patient-profile/profile-photo';

async function bootstrap(): Promise<void> {
  initErrorReporting({ service: 'identity-api' });
  const environment = getEnvironment();
  const app = await NestFactory.create<NestExpressApplication>(AppModule, { bufferLogs: true, bodyParser: false });
  app.useLogger(new Logger('HidIdentityApi'));
  const expressApplication = app.getHttpAdapter().getInstance() as Express;
  expressApplication.set('trust proxy', environment.TRUST_PROXY_CIDRS
    ? environment.TRUST_PROXY_CIDRS.split(',').map((cidr) => cidr.trim()) : false);
  app.setGlobalPrefix('api/v1');
  app.use(preventResponseCaching);
  app.use(cookieParser());
  // PUT identity/me/photo (0094) carries a photo of at most 300 KB as base64:
  // its own parser, registered first, admits that one body; the general
  // parser then sees the body already read and keeps 256 KB for every other route.
  app.use('/api/v1/identity/me/photo', json({ limit: PROFILE_PHOTO_BODY_LIMIT_BYTES, strict: true,
    type: ['application/json', 'application/*+json'] }));
  app.useBodyParser('json', { limit: 256 * 1024, strict: true, type: ['application/json', 'application/*+json'] });
  app.use(helmet({
    contentSecurityPolicy: false,
    crossOriginResourcePolicy: { policy: 'same-site' },
    hsts: environment.NODE_ENV === 'production'
      ? { maxAge: 31_536_000, includeSubDomains: true, preload: true } : false,
  }));
  const allowedOrigins = new Set(environment.CORS_ORIGINS.split(',').map((origin) => origin.trim()));
  app.enableCors({
    origin: (origin: string | undefined, callback: (error: Error | null, allow?: boolean) => void) => {
      if (!origin || allowedOrigins.has(origin)) callback(null, true);
      else callback(originDenied(origin));
    },
    credentials: true,
    methods: ['GET', 'POST', 'OPTIONS'],
    allowedHeaders: ['authorization', 'content-type', 'idempotency-key', 'if-match', 'x-correlation-id', 'x-csrf-token', 'x-facility-id', 'x-purpose-of-use', 'x-hid-internal-caller', 'x-hid-service-authorization', 'x-hid-service-token', 'x-hid-scanner-authorization'],
    exposedHeaders: ['etag', 'location', 'x-correlation-id', 'x-csrf-token'],
    maxAge: 600,
  });
  app.use(answerBrokenBody, refuseTooDeep);
  app.useGlobalPipes(new RequestFieldsPipe({
    whitelist: true,
    forbidNonWhitelisted: true,
    forbidUnknownValues: true,
    transform: true,
    transformOptions: { enableImplicitConversion: false },
    stopAtFirstError: false,
    exceptionFactory: (errors) => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
      errors.map((error) => ({ field: error.property, messages: Object.values(error.constraints ?? {}) }))),
  }));
  app.useGlobalFilters(new ProblemDetailsFilter());
  app.useGlobalInterceptors(new ErrorReportingInterceptor());
  app.enableShutdownHooks();
  await app.listen(environment.PORT, '0.0.0.0');
  Logger.log(`Listening at ${await app.getUrl()}`, 'Bootstrap');
}

void bootstrap().catch(sayWhyNotStarted);
