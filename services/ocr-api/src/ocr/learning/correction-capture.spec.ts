import { Logger } from '@nestjs/common';
import { resetEnvironmentForTests } from '../../config/environment';
import { OcrCorrectionCapture } from './correction-capture';

// Fictional facility ids and permission reference only.
const required = {
  NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost:5432/hid',
  DATABASE_SSL: 'false', CORS_ORIGINS: 'http://localhost:3000',
  IDENTITY_SERVICE_IDENTITY_MODE: 'local-secret',
  IDENTITY_OCR_INTERNAL_SERVICE_TOKEN: 'i'.repeat(32),
  EHR_SERVICE_IDENTITY_MODE: 'local-secret', EHR_INTERNAL_SERVICE_TOKEN: 'e'.repeat(32),
  LAB_SERVICE_IDENTITY_MODE: 'local-secret', LAB_INTERNAL_SERVICE_TOKEN: 'l'.repeat(32),
  PHARMACY_SERVICE_IDENTITY_MODE: 'local-secret', PHARMACY_INTERNAL_SERVICE_TOKEN: 'p'.repeat(32),
};
const A = '10000000-0000-4000-8000-00000000000a';
const B = '10000000-0000-4000-8000-00000000000b';
const keys = ['OCR_CORRECTION_CAPTURE', 'OCR_CORRECTION_CAPTURE_FACILITY_IDS', 'OCR_CORRECTION_CAPTURE_APPROVAL_REF'];

describe('OcrCorrectionCapture', () => {
  let log: jest.SpyInstance;
  beforeEach(() => {
    Object.assign(process.env, required);
    for (const key of keys) delete process.env[key];
    resetEnvironmentForTests();
    log = jest.spyOn(Logger.prototype, 'log').mockImplementation(() => undefined);
  });
  afterEach(() => {
    for (const key of keys) delete process.env[key];
    resetEnvironmentForTests();
    log.mockRestore();
  });

  it('allows nothing by default, and says so once at start-up', () => {
    const capture = new OcrCorrectionCapture();
    expect(capture.mode).toBe('off');
    expect([A, B, undefined, null].map((id) => capture.allows(id))).toEqual([false, false, false, false]);
    expect(log.mock.calls).toEqual([[JSON.stringify({ event: 'ocr.correction_capture.configured', mode: 'off' })]]);
  });

  it('allows the listed test facilities only', () => {
    process.env.OCR_CORRECTION_CAPTURE = 'test_facilities';
    process.env.OCR_CORRECTION_CAPTURE_FACILITY_IDS = `${A.toUpperCase()}`;
    const capture = new OcrCorrectionCapture();
    expect([capture.allows(A), capture.allows(B), capture.allows(undefined)]).toEqual([true, false, false]);
    expect(log.mock.calls).toEqual([[JSON.stringify({ event: 'ocr.correction_capture.configured',
      mode: 'test_facilities', facilities: 1 })]]);
  });

  it('allows every facility when on, and logs the permission reference once', () => {
    process.env.OCR_CORRECTION_CAPTURE = 'on';
    process.env.OCR_CORRECTION_CAPTURE_APPROVAL_REF = 'Fictional permission reference';
    const capture = new OcrCorrectionCapture();
    expect([capture.allows(A), capture.allows(B)]).toEqual([true, true]);
    expect(log).toHaveBeenCalledTimes(1);
    expect(log.mock.calls[0]![0]).toBe(JSON.stringify({ event: 'ocr.correction_capture.configured', mode: 'on',
      approvalRef: 'Fictional permission reference' }));
  });

  it('refuses to start on without the reference, and for test facilities without a facility', () => {
    process.env.OCR_CORRECTION_CAPTURE = 'on';
    expect(() => new OcrCorrectionCapture()).toThrow(/OCR_CORRECTION_CAPTURE_APPROVAL_REF/);
    expect(() => new OcrCorrectionCapture({ mode: 'on' })).toThrow(/written permission/);
    expect(() => new OcrCorrectionCapture({ mode: 'test_facilities' })).toThrow(/facility/);
    expect(() => new OcrCorrectionCapture({ mode: 'on', approvalRef: 'Fictional permission reference',
      facilityIds: [A] })).toThrow(/no list of facilities/);
  });

  it('the hand-built switch for tests is off and logs nothing', () => {
    expect(OcrCorrectionCapture.off().allows(A)).toBe(false);
    expect(log).not.toHaveBeenCalled();
  });
});
