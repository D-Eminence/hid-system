import { Body, Controller, Get, Param, ParseUUIDPipe, Put, Query, Req, Res } from '@nestjs/common';
import type { Response } from 'express';
import { RequirePermissions } from '../common/decorators';
import { requireIdempotencyKey } from '../common/idempotency';
import { requireRequestContext, type HidRequest } from '../common/request-context';
import { SaveRegistrationSensitiveTestsDto } from './dto/registration-sensitive-tests.dto';
import { ifMatchVersion } from './outreach.controller';
import { sensitiveTestsFor } from './registration-sensitive-tests';
import { SensitiveTestsService } from './sensitive-tests.service';

/**
 * A registration's sensitive test results (0171): HIV, hepatitis B, C and A,
 * syphilis, pregnancy and genotype, one row per test, every test on at every
 * outreach group and hospital unless the owner switched it off there. Read and written only with
 * outreach.sensitive-test.read / .write (clinician, nurse, outreach organiser and outreach
 * volunteer).
 * The website keeps them online only and out of exports, slips and notes.
 * A client that can show 'declined' (0225) says so with declined=true in the query of both routes, on every request
 * (an address may be logged, so it never depends on what was recorded); any other is answered 'not_done' for it.
 */
@Controller('outreach/registration-cases')
export class SensitiveTestsController {
  constructor(private readonly sensitiveTests: SensitiveTestsService) {}

  /**
   * { sensitiveTests: null | { caseId, version, tests }, offers: { sensitiveTests, declined: true } } with ETag
   * "<version>" when any result is recorded; offers.sensitiveTests lists the tests on at the session facility,
   * offers.declined says that a result may be 'declined' (0225).
   */
  @Get(':caseId/sensitive-tests')
  @RequirePermissions('outreach.sensitive-test.read')
  async read(@Param('caseId', new ParseUUIDPipe()) caseId: string, @Req() request: HidRequest,
    @Res({ passthrough: true }) response: Response, @Query('declined') declined?: string) {
    const answer = await this.sensitiveTests.read(caseId, requireRequestContext(request));
    response.setHeader('Cache-Control', 'no-store');
    if (!answer.sensitiveTests) return answer;
    response.setHeader('ETag', `"${answer.sensitiveTests.version}"`);
    return { ...answer, sensitiveTests: sensitiveTestsFor(answer.sensitiveTests, declined === 'true') };
  }

  /**
   * Saves the tests listed (each its own row). Idempotency-Key required;
   * If-Match "<set version>" omitted for the first save (201), required after
   * it (200). Answers { sensitiveTests } with ETag "<set version>".
   */
  @Put(':caseId/sensitive-tests')
  @RequirePermissions('outreach.sensitive-test.write')
  async save(@Param('caseId', new ParseUUIDPipe()) caseId: string,
    @Body() input: SaveRegistrationSensitiveTestsDto, @Req() request: HidRequest,
    @Res({ passthrough: true }) response: Response, @Query('declined') declined?: string) {
    const idempotencyKey = requireIdempotencyKey(request.header('idempotency-key'));
    const expectedVersion = ifMatchVersion(request.header('if-match'));
    const result = await this.sensitiveTests.save(caseId, input, expectedVersion, idempotencyKey,
      requireRequestContext(request));
    response.status(result.status);
    response.setHeader('Cache-Control', 'no-store');
    response.setHeader('ETag', `"${result.sensitiveTests.version}"`);
    return { sensitiveTests: sensitiveTestsFor(result.sensitiveTests, declined === 'true') };
  }
}
