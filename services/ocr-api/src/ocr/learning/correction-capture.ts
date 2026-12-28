import { Logger } from '@nestjs/common';
import { getEnvironment } from '../../config/environment';

export type CorrectionCaptureMode = 'off' | 'test_facilities' | 'on';

export interface CorrectionCaptureSettings {
  mode: CorrectionCaptureMode;
  facilityIds?: readonly string[];
  approvalRef?: string;
}

/**
 * Whether a reviewer's corrections are saved at a facility (OCR_CORRECTION_CAPTURE; owner decision of 2026-12-26):
 * 0172's correction observations, 0173's showings and 0174's reading corrections are all recorded only where this
 * allows it. 'off' (the default) allows nothing; 'test_facilities' allows the listed facilities only (test and demo
 * facilities holding fictional records), and OcrLearningService then also records nothing unless the database confirms
 * the facility is a sealed demo or QA facility (0174 ocr.correction_capture_test_facility); 'on' allows every
 * facility, and the configuration refuses it without the reference of the owner's written permission, or with a list
 * of facilities beside it (someone who lists facilities means those only). Suggestions are looked up and shown only
 * where this allows recording too: where refusals are not recorded, a wrong rule could never be switched off.
 * Provided once by OcrModule (a factory), so the configuration is read and logged once at start-up.
 */
export class OcrCorrectionCapture {
  readonly mode: CorrectionCaptureMode;
  private readonly facilityIds: ReadonlySet<string>;

  constructor(settings?: CorrectionCaptureSettings) {
    const resolved = settings ?? OcrCorrectionCapture.fromEnvironment();
    this.mode = resolved.mode;
    this.facilityIds = new Set((resolved.facilityIds ?? []).map((id) => id.toLowerCase()));
    if (this.mode === 'on' && !resolved.approvalRef?.trim()) {
      throw new Error('OCR correction capture on needs the reference of the owner\'s written permission');
    }
    if (this.mode === 'test_facilities' && this.facilityIds.size === 0) {
      throw new Error('OCR correction capture for test facilities needs at least one facility id');
    }
    if (this.mode === 'on' && this.facilityIds.size > 0) {
      throw new Error('OCR correction capture on is for every facility and takes no list of facilities');
    }
    if (!settings) {
      // Once at start-up: the mode, how many facilities, and (when on) the permission's reference. No secrets.
      new Logger(OcrCorrectionCapture.name).log(JSON.stringify({ event: 'ocr.correction_capture.configured',
        mode: this.mode, facilities: this.mode === 'test_facilities' ? this.facilityIds.size : undefined,
        approvalRef: this.mode === 'on' ? resolved.approvalRef : undefined }));
    }
  }

  /** Nothing is recorded anywhere (the default, and what tests that build services by hand get). */
  static off(): OcrCorrectionCapture {
    return new OcrCorrectionCapture({ mode: 'off' });
  }

  /** Whether corrections reviewed at this facility may be recorded. */
  allows(facilityId: string | null | undefined): boolean {
    if (this.mode === 'on') return true;
    if (this.mode === 'test_facilities') return typeof facilityId === 'string' && this.facilityIds.has(facilityId.toLowerCase());
    return false;
  }

  private static fromEnvironment(): CorrectionCaptureSettings {
    const environment = getEnvironment();
    return { mode: environment.OCR_CORRECTION_CAPTURE,
      facilityIds: (environment.OCR_CORRECTION_CAPTURE_FACILITY_IDS ?? '').split(',').map((id) => id.trim())
        .filter(Boolean),
      approvalRef: environment.OCR_CORRECTION_CAPTURE_APPROVAL_REF };
  }
}
