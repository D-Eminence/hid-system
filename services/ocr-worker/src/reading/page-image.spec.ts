import { base64Length, HIGH_RESOLUTION_TIER, IMAGE_MAX_BASE64_LENGTH, imageTierOf, imageTokens, jpegDimensions,
  jpegOrientation, pageImageFor, pngDimensions, pngOrientation, resizedSize, STANDARD_TIER } from './page-image';
import { FIXTURE_PNG_OVERHEAD, fixtureExifBody, fixtureExifPng, fixtureExifSegment, fixtureJpeg, fixturePng, pngChunk,
  pngFromChunks, pngIhdr } from './test-fixtures';

describe('page picture for the image re-read', () => {
  it('reads the size from a PNG IHDR and a JPEG frame header, and nothing from other bytes', () => {
    expect(pngDimensions(fixturePng(1240, 1754))).toEqual({ width: 1240, height: 1754 });
    expect(jpegDimensions(fixtureJpeg(2480, 3508))).toEqual({ width: 2480, height: 3508 });
    expect(pngDimensions(fixtureJpeg(10, 10))).toBeNull();
    expect(jpegDimensions(fixturePng(10, 10))).toBeNull();
    expect(pngDimensions(new Uint8Array([0x89, 0x50, 0x4e, 0x47]))).toBeNull();
    expect(jpegDimensions(new Uint8Array([0xff, 0xd8, 0xff, 0xda, 0, 2]))).toBeNull();
    // A segment length that runs off the end never reads past the bytes.
    expect(jpegDimensions(new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0xff, 0xff]))).toBeNull();
  });

  it('reads a PNG size only from a PNG whose chunks walk cleanly, so the picture sent has one header', () => {
    const idat = pngChunk('IDAT', [1, 2, 3]);
    const iend = pngChunk('IEND');
    expect(pngDimensions(pngFromChunks(pngIhdr(100, 80), idat, iend))).toEqual({ width: 100, height: 80 });
    // A second IHDR (pngjs would take it as the size), anywhere: no size, so the picture is not sent.
    const twoHeaders = pngFromChunks(pngIhdr(100, 100), pngIhdr(4_000, 3_000, 8, 6), idat, iend);
    expect(pngDimensions(twoHeaders)).toBeNull();
    expect(pageImageFor({ mediaType: 'image/png', bytes: twoHeaders }, 1, 1))
      .toEqual({ kind: 'skip', reason: 'image_size_unknown' });
    expect(pngDimensions(pngFromChunks(pngIhdr(100, 100), idat, pngIhdr(4_000, 3_000), iend))).toBeNull();
    // IHDR not first, not 13 bytes, a bad CRC, a chunk cut short, no IEND, bytes after IEND, a non-letter type.
    expect(pngDimensions(pngFromChunks(pngChunk('tEXt', [0x61, 0, 0x62]), pngIhdr(100, 100), idat, iend))).toBeNull();
    expect(pngDimensions(pngFromChunks(pngChunk('IHDR', new Uint8Array(14)), idat, iend))).toBeNull();
    const badCrc = Buffer.from(pngIhdr(100, 100));
    badCrc[badCrc.length - 1]! ^= 1;
    expect(pngDimensions(pngFromChunks(badCrc, idat, iend))).toBeNull();
    const whole = pngFromChunks(pngIhdr(100, 100), idat, iend);
    expect(pngDimensions(whole.subarray(0, whole.length - 13))).toBeNull();
    expect(pngDimensions(pngFromChunks(pngIhdr(100, 100), idat))).toBeNull();
    expect(pngDimensions(pngFromChunks(pngIhdr(100, 100), idat, iend, Buffer.from([0])))).toBeNull();
    expect(pngDimensions(pngFromChunks(pngIhdr(100, 100), pngChunk('ID1T', [1]), iend))).toBeNull();
    // A length past the end of the bytes, and a zero size.
    const longIdat = Buffer.from(idat);
    longIdat.writeUInt32BE(0xffffffff, 0);
    expect(pngDimensions(pngFromChunks(pngIhdr(100, 100), longIdat, iend))).toBeNull();
    expect(pngDimensions(pngFromChunks(pngIhdr(0, 100), idat, iend))).toBeNull();
  });

  it('reads the EXIF orientation of a JPEG in both byte orders, and none where there is no EXIF', () => {
    for (const order of ['II', 'MM'] as const) {
      expect(jpegOrientation(fixtureJpeg(1240, 1754, 100, fixtureExifSegment(6, order)))).toBe(6);
      expect(jpegOrientation(fixtureJpeg(1240, 1754, 100, fixtureExifSegment(1, order)))).toBe(1);
    }
    expect(jpegOrientation(fixtureJpeg(1240, 1754))).toBeNull();
    // The frame size is still read past the EXIF segment.
    expect(jpegDimensions(fixtureJpeg(1240, 1754, 100, fixtureExifSegment(6)))).toEqual({ width: 1240, height: 1754 });
    // An EXIF segment cut short, or an orientation out of range, is unreadable, never read past the bytes.
    const cut = fixtureExifSegment(6).slice(0, 14);
    expect(jpegOrientation(new Uint8Array([0xff, 0xd8, ...cut]))).toBe('unreadable');
    expect(jpegOrientation(fixtureJpeg(10, 10, 10, fixtureExifSegment(9)))).toBe('unreadable');
    expect(jpegOrientation(fixturePng(10, 10))).toBeNull();
  });

  it('sends a JPEG only when it is upright: EXIF orientation 1 or none', () => {
    const jpeg = (exif: number[]) => ({ mediaType: 'image/jpeg', bytes: fixtureJpeg(1240, 1754, 100, exif) });
    expect(pageImageFor(jpeg(fixtureExifSegment(6)), 1, 1)).toEqual({ kind: 'skip',
      reason: 'image_orientation_unsupported' });
    expect(pageImageFor(jpeg(fixtureExifSegment(3, 'II')), 1, 1)).toEqual({ kind: 'skip',
      reason: 'image_orientation_unsupported' });
    expect(pageImageFor(jpeg(fixtureExifSegment(9)), 1, 1)).toEqual({ kind: 'skip',
      reason: 'image_orientation_unsupported' });
    expect(pageImageFor(jpeg(fixtureExifSegment(1)), 1, 1)).toMatchObject({ kind: 'image', width: 1240, height: 1754 });
    expect(pageImageFor(jpeg([]), 1, 1)).toMatchObject({ kind: 'image' });
  });

  it('reads the EXIF orientation of a PNG from its eXIf chunk in both byte orders, and none where there is none', () => {
    for (const order of ['II', 'MM'] as const) {
      for (let orientation = 1; orientation <= 8; orientation += 1) {
        expect(pngOrientation(fixtureExifPng(1240, 1754, fixtureExifBody(orientation, order)))).toBe(orientation);
      }
    }
    expect(pngOrientation(fixturePng(1240, 1754))).toBeNull();
    expect(pngOrientation(fixtureJpeg(10, 10, 10, fixtureExifSegment(6)))).toBeNull();
    // An eXIf chunk after the picture data counts too, and one without an Orientation says nothing.
    expect(pngOrientation(pngFromChunks(pngIhdr(10, 10), pngChunk('IDAT', [1]), pngChunk('eXIf', fixtureExifBody(8)),
      pngChunk('IEND')))).toBe(8);
    const otherTag = fixtureExifBody(6);
    otherTag[11] = 0x10;
    expect(pngOrientation(fixtureExifPng(10, 10, otherTag))).toBeNull();
    // Only the first directory is read, and the chunk may hold more after it.
    expect(pngOrientation(fixtureExifPng(10, 10, [...fixtureExifBody(6), ...new Array<number>(50).fill(0xff)]))).toBe(6);
  });

  it('takes a PNG eXIf chunk that is not well formed as unreadable, never as upright', () => {
    const body = fixtureExifBody(6);
    const changed = (at: number, ...values: number[]) => { const copy = [...body]; copy.splice(at, values.length, ...values);
      return copy; };
    const twoOrientations = [...body.slice(0, 8), 0, 2, ...body.slice(10, 22), ...body.slice(10, 22), 0, 0, 0, 0];
    for (const [name, exif] of Object.entries({ empty: [], jpegHeader: [0x45, 0x78, 0x69, 0x66, 0, 0, ...body],
      byteOrder: changed(0, 0x4d, 0x49), notTiff: changed(2, 0, 43), directoryInHeader: changed(4, 0, 0, 0, 4),
      directoryPastEnd: changed(4, 0xff, 0xff, 0xff, 0xff), entriesPastEnd: changed(8, 0xff, 0xff),
      secondEntryPastEnd: changed(8, 0, 2), wrongType: changed(12, 0, 4), wrongCount: changed(14, 0, 0, 0, 2),
      zero: fixtureExifBody(0), nine: fixtureExifBody(9), twoOrientations })) {
      expect([name, pngOrientation(fixtureExifPng(10, 10, exif))]).toEqual([name, 'unreadable']);
    }
    // Two eXIf chunks, even alike.
    expect(pngOrientation(fixtureExifPng(10, 10, fixtureExifBody(1), fixtureExifBody(1)))).toBe('unreadable');
    // Cut anywhere before the end of the directory's one entry (22 bytes in).
    for (let length = 0; length < 22; length += 1) {
      expect(pngOrientation(fixtureExifPng(10, 10, body.slice(0, length)))).toBe('unreadable');
    }
  });

  it('answers for any bytes in a PNG eXIf chunk, and never throws', () => {
    let seed = 20_261_227;
    const next = (below: number) => { seed = (Math.imul(seed, 1_103_515_245) + 12_345) >>> 0; return (seed >>> 8) % below; };
    for (let round = 0; round < 5_000; round += 1) {
      const exif = [...fixtureExifBody(1 + next(8), next(2) ? 'II' : 'MM')].slice(0, 1 + next(26));
      for (let change = next(5); change > 0; change -= 1) exif[next(exif.length)] = next(256);
      const bytes = fixtureExifPng(10, 10, exif);
      const answer = pngOrientation(bytes);
      expect(answer === null || answer === 'unreadable' || (answer >= 1 && answer <= 8)).toBe(true);
      expect(pngOrientation(bytes.subarray(0, next(bytes.length)))).toBeNull();
    }
  });

  it('sends a PNG only when it is upright: EXIF orientation 1 or none', () => {
    const decide = (...exif: number[][]) => pageImageFor({ mediaType: 'image/png',
      bytes: fixtureExifPng(1240, 1754, ...exif) }, 1, 1);
    const turned = { kind: 'skip', reason: 'image_orientation_unsupported' };
    expect([decide(fixtureExifBody(6)), decide(fixtureExifBody(3, 'II')), decide(fixtureExifBody(9)), decide([])])
      .toEqual([turned, turned, turned, turned]);
    expect(decide(fixtureExifBody(1))).toMatchObject({ kind: 'image', width: 1240, height: 1754 });
    expect(decide()).toMatchObject({ kind: 'image' });
  });

  it('allows only a one-page PNG or JPEG by its detected type, within the Claude API image limits', () => {
    const png = { mediaType: 'image/png', bytes: fixturePng(1240, 1754) };
    expect(pageImageFor(png, 1, 1)).toMatchObject({ kind: 'image', mediaType: 'image/png', width: 1240, height: 1754 });
    expect(pageImageFor({ mediaType: 'image/jpeg', bytes: fixtureJpeg(1240, 1754) }, 1, 1))
      .toMatchObject({ kind: 'image', mediaType: 'image/jpeg' });
    expect(pageImageFor(undefined, 1, 1)).toEqual({ kind: 'skip', reason: 'image_not_given' });
    expect(pageImageFor({ mediaType: 'application/pdf', bytes: png.bytes }, 1, 1))
      .toEqual({ kind: 'skip', reason: 'image_not_available_pdf' });
    expect(pageImageFor({ mediaType: 'image/tiff', bytes: png.bytes }, 1, 1))
      .toEqual({ kind: 'skip', reason: 'image_not_available_tiff' });
    expect(pageImageFor({ mediaType: 'image/gif', bytes: png.bytes }, 1, 1))
      .toEqual({ kind: 'skip', reason: 'image_not_available_type' });
    expect(pageImageFor(png, 2, 2)).toEqual({ kind: 'skip', reason: 'not_single_page' });
    expect(pageImageFor(png, 1, 2)).toEqual({ kind: 'skip', reason: 'not_single_page' });
    expect(pageImageFor({ mediaType: 'image/png', bytes: fixturePng(8001, 1000) }, 1, 1))
      .toEqual({ kind: 'skip', reason: 'image_too_large' });
    expect(pageImageFor({ mediaType: 'image/jpeg', bytes: fixtureJpeg(1000, 8001) }, 1, 1))
      .toEqual({ kind: 'skip', reason: 'image_too_large' });
    expect(pageImageFor({ mediaType: 'image/png', bytes: fixturePng(8000, 8000) }, 1, 1)).toMatchObject({ kind: 'image' });
    // A declared PNG whose bytes are not one: its size is unknown, so it is not sent.
    expect(pageImageFor({ mediaType: 'image/png', bytes: fixtureJpeg(100, 100) }, 1, 1))
      .toEqual({ kind: 'skip', reason: 'image_size_unknown' });
  });

  it('holds the base64 size to 10 MB without encoding the picture', () => {
    expect(base64Length(3)).toBe(4);
    expect(base64Length(4)).toBe(8);
    const limitBytes = IMAGE_MAX_BASE64_LENGTH / 4 * 3;
    expect(base64Length(limitBytes)).toBe(IMAGE_MAX_BASE64_LENGTH);
    expect(pageImageFor({ mediaType: 'image/png', bytes: fixturePng(1000, 1000, limitBytes - FIXTURE_PNG_OVERHEAD) }, 1, 1))
      .toMatchObject({ kind: 'image' });
    expect(pageImageFor({ mediaType: 'image/png', bytes: fixturePng(1000, 1000, limitBytes - FIXTURE_PNG_OVERHEAD + 1) }, 1, 1))
      .toEqual({ kind: 'skip', reason: 'image_too_large' });
  });

  it('computes the size the API reads a picture at, as the vision coordinates guide does, by model tier', () => {
    // The guide's own examples (standard tier): an A4 scan at 130 dpi, and a 1920 x 1080 screenshot.
    expect(resizedSize(1075, 1520, STANDARD_TIER)).toEqual({ width: 924, height: 1307 });
    expect(resizedSize(1920, 1080, STANDARD_TIER)).toEqual({ width: 1456, height: 819 });
    // The high-resolution tier reads the same scan as it is.
    expect(resizedSize(1075, 1520, HIGH_RESOLUTION_TIER)).toEqual({ width: 1075, height: 1520 });
    const a4 = resizedSize(2480, 3508, HIGH_RESOLUTION_TIER);
    expect(imageTokens(a4.width, a4.height)).toBeLessThanOrEqual(4_784);
    expect(Math.abs(a4.width / a4.height - 2480 / 3508)).toBeLessThan(0.002);
    expect(imageTierOf('claude-opus-5-5')).toBe(HIGH_RESOLUTION_TIER);
    expect(imageTierOf('claude-sonnet-5-5')).toBe(HIGH_RESOLUTION_TIER);
    expect(imageTierOf('claude-opus-4-7')).toBe(HIGH_RESOLUTION_TIER);
    expect(imageTierOf('claude-sonnet-4-5')).toBe(STANDARD_TIER);
  });

  it('knows a tier only for listed model ids, never by guessing from the id', () => {
    for (const model of ['claude-opus-5-5', 'claude-opus-5', 'claude-opus-4-8', 'claude-opus-4-7', 'claude-sonnet-5-5',
      'claude-sonnet-5', 'claude-fable-5-1', 'claude-fable-5', 'claude-mythos-5', 'claude-mythos-5-1']) {
      expect(imageTierOf(model)).toBe(HIGH_RESOLUTION_TIER);
    }
    for (const model of ['claude-opus-4-6', 'claude-opus-4-5', 'claude-sonnet-4-6', 'claude-sonnet-4-5', 'claude-haiku-4-5']) {
      expect(imageTierOf(model)).toBe(STANDARD_TIER);
    }
    // Unlisted ids, including ones a version pattern would have placed: no tier.
    for (const model of ['claude-haiku-5-5', 'claude-opus-6', 'claude-sonnet-5-6', 'claude-opus-5-5-20260401',
      'claude-opus-4-20250514', 'claude-3-5-sonnet-20241022', 'claude-custom']) {
      expect(imageTierOf(model)).toBeNull();
    }
  });
});
