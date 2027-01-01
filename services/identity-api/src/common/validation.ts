import { type ArgumentMetadata, Injectable, type PipeTransform, ValidationPipe } from '@nestjs/common';
import { ValidateIf, type ValidationOptions } from 'class-validator';
import { DomainProblem } from './problem';

/**
 * Marks a property as optional only when it is absent/undefined. Explicit null
 * remains subject to the following validators and is therefore rejected.
 */
export function IsOptionalButNotNull(options?: ValidationOptions): PropertyDecorator {
  return ValidateIf((_object: object, value: unknown) => value !== undefined, options);
}

/** The global validation pipe (main.ts). The check of an e-mail address throws on half of an emoji: that is no address. */
export class RequestFieldsPipe extends ValidationPipe {
  override async transform(value: unknown, metadata: ArgumentMetadata): Promise<unknown> {
    try {
      return await super.transform(value, metadata);
    } catch (error) {
      if (error instanceof URIError) {
        throw new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.');
      }
      throw error;
    }
  }
}

/**
 * For a GET route that takes no query string (`@Query(NoQueryParametersPipe) _query?: unknown`): any query parameter is
 * refused with 400 VALIDATION_FAILED, as the global validation pipe refuses a field a query DTO does not declare
 * (forbidNonWhitelisted). An empty DTO cannot do this: with forbidUnknownValues the global pipe refuses a class without
 * validation metadata even when the query string is empty. Names the fields as the global pipe does, never their values.
 */
@Injectable()
export class NoQueryParametersPipe implements PipeTransform {
  transform(value: unknown): Record<string, never> {
    const fields = typeof value === 'object' && value !== null ? Object.keys(value) : [];
    if (fields.length > 0) {
      throw new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
        fields.slice(0, 20).map((field) => ({ field, messages: [`property ${field} should not exist`] })));
    }
    return {};
  }
}
