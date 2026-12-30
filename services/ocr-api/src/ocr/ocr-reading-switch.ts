import { Injectable } from '@nestjs/common';
import { getEnvironment } from '../config/environment';

// Whether the OCR worker reads paper records with Claude, as this API can know it: OCR_AI_MODE set to the
// same value as the worker's (off by default). It decides only extraction reuse at job creation; the worker
// alone decides whether a page is actually read by AI (its OCR_AI_FACILITY_IDS off-switch is not mirrored,
// so a facility switched off there gets a fresh Textract run instead of a reuse, never a stale reuse).
//
// Also the worker's dose checks as this API can know them (OCR_DOSE_CHECKS and OCR_DOSE_LIMITS_VERSION, set to the
// worker's values): null when off, otherwise the mode and the limits table's version. Job creation reuses only a
// reading made under the same dose checks (provenance.reading.doseChecks), so turning the checks on, or a new table
// version, never returns a reading made without them or with another table.
@Injectable()
export class OcrReadingSwitch {
  readonly aiReadingOn: boolean = getEnvironment().OCR_AI_MODE === 'claude';
  readonly doseChecks: { mode: 'fictional_test' | 'on'; limitsVersion: string } | null = doseChecksOf(getEnvironment());
}

function doseChecksOf(environment: ReturnType<typeof getEnvironment>): OcrReadingSwitch['doseChecks'] {
  if (environment.OCR_DOSE_CHECKS === 'off' || !environment.OCR_DOSE_LIMITS_VERSION) return null;
  return { mode: environment.OCR_DOSE_CHECKS, limitsVersion: environment.OCR_DOSE_LIMITS_VERSION };
}
