import type { Event, StackFrame } from '@sentry/node';
import {
  captureServerError,
  flushErrorReporting,
  initErrorReporting,
  resetErrorReportingForTests,
  scrubEvent,
  stackAfterMessage,
} from '../src';

/*
 * No text that originates in an error's MESSAGE may reach Sentry, in any
 * field. Sentry's node stack-line parser is not anchored (it matches
 * "at <fn> (<file>:<line>:<col>)" anywhere in a line), so frames must come
 * only from the part of error.stack after the message, never from a
 * line-shape guess about the message. All data below is fictional.
 */

const FAKE_DSN = 'https://public@example.invalid/1';
const savedDsn = process.env.SENTRY_DSN;

type Item = [{ type: string }, Record<string, any>];

async function sendAndCollect(error: Error, route?: string): Promise<Record<string, any>> {
  process.env.SENTRY_DSN = FAKE_DSN;
  const envelopes: Array<[Record<string, unknown>, Item[]]> = [];
  initErrorReporting({
    service: 'ehr-api',
    transport: () => ({
      send: async (envelope: unknown) => {
        envelopes.push(envelope as [Record<string, unknown>, Item[]]);
        return {};
      },
      flush: async () => true,
    }),
  });
  captureServerError(error, route);
  await flushErrorReporting(500);
  expect(envelopes).toHaveLength(1);
  const events = envelopes.flatMap(([, items]) => items).filter(([header]) => header.type === 'event');
  expect(events).toHaveLength(1);
  return events[0]![1];
}

afterEach(async () => {
  await resetErrorReportingForTests();
  if (savedDsn === undefined) delete process.env.SENTRY_DSN;
  else process.env.SENTRY_DSN = savedDsn;
});

/** Fictional names and numbers used only inside error messages. */
const NAMES = ['okonkwo', 'adaeze', 'amaka', 'nwosu', 'chukwuemeka', 'ngozi', 'babatunde', 'oluwaseun', 'notes', 'records'];
const NUMBERS = ['08031234567', '12345678901', '2348031234567'];
/** Line/column numbers used only inside messages; no real frame has a column this large. */
const FORGED_POSITIONS: Array<[number, number]> = [[98031, 1234567], [1234567, 8901], [1, 1234567], [31, 1234567], [2, 1234568]];

function expectNoMessageText(event: Record<string, any>): void {
  const json = JSON.stringify(event).toLowerCase();
  for (const name of NAMES) expect(json).not.toContain(name);
  for (const number of NUMBERS) expect(json).not.toContain(number);
  for (const value of event.exception.values as Array<Record<string, any>>) {
    for (const frame of (value.stacktrace?.frames ?? []) as StackFrame[]) {
      for (const [lineno, colno] of FORGED_POSITIONS) {
        expect([frame.lineno, frame.colno]).not.toEqual([lineno, colno]);
      }
      expect(frame.lineno === 1234567 || frame.colno === 1234567 || frame.colno === 1234568).toBe(false);
      expect(['0803', '12345678901', '2026-12-09 08']).not.toContain(frame.filename);
    }
  }
}

function framesOf(event: Record<string, any>): StackFrame[] {
  return (event.exception.values[0].stacktrace?.frames ?? []) as StackFrame[];
}

function raiseWith(message: string, build: (message: string) => Error = (text) => new Error(text)): Error {
  try {
    throw build(message);
  } catch (error) {
    return error as Error;
  }
}

class DatabaseError extends Error {
  readonly severity = 'ERROR';
  constructor(message: string, readonly code: string, readonly detail?: string) {
    super(message);
    // node-postgres names its errors "error" (the protocol message type).
    this.name = 'error';
  }
}

const HOSTILE_MESSAGES: Array<[string, string]> = [
  ['a frame in the middle of a line',
    'Validation failed\n  nurse note: seen at Okonkwo (adaeze.js:98031:1234567)\n  ok'],
  ['an " at X:n:n" digits line (date and phone)',
    'Booking\nappointment for Adaeze at 2026-12-09 08:031:1234567'],
  ['a phone written as a location',
    'Callback\nreachable at 0803:1234567:8901 (08031234567)'],
  ['leading tabs',
    'Bad row\n\tat Chukwuemeka.Ngozi (chukwuemeka-ngozi.js:98031:1234567)'],
  ['leading spaces and trailing text',
    'Bad row\n      note at Babatunde (babatunde-oluwaseun.ts:98031:1234567) today'],
  ['a Windows path with CRLF line ends',
    'Upload failed\r\n  file saved at Amaka (C:\\Users\\amaka.nwosu\\notes.js:98031:1234567)\r\n  done'],
  ['a Windows path in a frame-shaped line',
    'Upload failed\n    at Amaka.Nwosu (C:\\Users\\amaka.nwosu\\records.js:98031:1234567)'],
  ['digits-only lines (phone and NIN)',
    'Lookup failed\n08031234567\n12345678901\nseen at 12345678901:1234567:8901'],
  ['a file:// URL frame', 'Import failed\n  read at Okonkwo (file:///home/adaeze/notes.js:98031:1234567)'],
  ['an async frame mid-line', 'Queue failed\n  job ran at async Okonkwo.Adaeze (adaeze.js:98031:1234567)'],
  ['a message whose first line is frame-shaped',
    'at Okonkwo (adaeze.js:98031:1234567)\nat Amaka (nwosu.js:2:1234568)'],
];

describe('message text never becomes a Sentry frame', () => {
  it.each(HOSTILE_MESSAGES)('%s', async (_label, message) => {
    const event = await sendAndCollect(raiseWith(message), '/api/v1/patients/:pid');
    expectNoMessageText(event);
    // The real frames are still sent.
    expect(framesOf(event)).toContainEqual(expect.objectContaining({ function: 'raiseWith', filename: 'test/message-frames.spec.ts' }));
  });

  it('a PostgreSQL 22P02 error echoing multi-line input, with a DETAIL line', async () => {
    const message = 'invalid input syntax for type uuid: "x\nseen by nurse at Okonkwo (adaeze.js:98031:1234567)\nreachable at tel:08031234567"';
    const event = await sendAndCollect(
      raiseWith(message, (text) => new DatabaseError(text, '22P02', 'Key (nin)=(12345678901) at Okonkwo (adaeze.js:1:1234567)')),
      '/api/v1/patients/:pid',
    );
    expectNoMessageText(event);
    expect(event.tags.sqlstate).toBe('22P02');
    expect(framesOf(event)).toContainEqual(expect.objectContaining({ function: 'raiseWith' }));
  });

  it('a PostgreSQL-style message with a DETAIL line in the message', async () => {
    const message = 'duplicate key value violates unique constraint "patients_nin_key"\n'
      + 'DETAIL:  Key (nin)=(12345678901) already exists, registered at Okonkwo (adaeze.js:98031:1234567).';
    const event = await sendAndCollect(raiseWith(message, (text) => new DatabaseError(text, '23505')));
    expectNoMessageText(event);
    expect(event.tags.sqlstate).toBe('23505');
  });

  it('sends no frames when the stack was overwritten (the message is not in it)', async () => {
    const error = new Error('Lookup failed');
    error.stack = '    at Adaeze.Okonkwo (okonkwo.js:98031:1234567)';
    const event = await sendAndCollect(error);
    expectNoMessageText(event);
    expect(framesOf(event)).toEqual([]);
  });

  it('sends no frames when the message changed after the stack was formatted', async () => {
    const error = raiseWith('Patient Adaeze\n  seen at Okonkwo (adaeze.js:98031:1234567)');
    void error.stack;
    error.message = 'Patient record failed';
    const event = await sendAndCollect(error);
    expectNoMessageText(event);
    expect(framesOf(event)).toEqual([]);
  });

  it('keeps no frame from a file outside the service code, even when the message was shortened', async () => {
    const error = raiseWith('Lookup failed\n    at Okonkwo.Adaeze (/srv/notes/okonkwo-adaeze.js:98031:1234567)');
    void error.stack;
    error.message = 'Lookup failed';
    const event = await sendAndCollect(error);
    expectNoMessageText(event);
    expect(framesOf(event)).toContainEqual(expect.objectContaining({ function: 'raiseWith' }));
  });
});

describe('only V8-shaped frame lines after the message are read', () => {
  // A forged line names a real path under the service's own code, so only the frame shape can refuse it.
  const forged = `    at Adaeze (${process.cwd()}/src/okonkwo.js:98031:1234567)`;

  it('a custom stack that keeps the header and adds a forged line before the real frames', async () => {
    const error = raiseWith('Lookup failed');
    error.stack = `Error: Lookup failed\nseen by Adaeze Okonkwo\n${forged}\n${error.stack!.split('\n').slice(1).join('\n')}`;
    const event = await sendAndCollect(error);
    expectNoMessageText(event);
  });

  it('a cause appended to the stack ("Caused by: ...") carries no frame', async () => {
    const cause = raiseWith(`Patient Adaeze Okonkwo\n${forged}`);
    const error = raiseWith('Lookup failed');
    error.stack += `\nCaused by: ${cause.stack}`;
    const event = await sendAndCollect(error);
    expectNoMessageText(event);
    expect(framesOf(event)).toContainEqual(expect.objectContaining({ function: 'raiseWith' }));
  });

  it('an empty message with a multi-line name carries no frame', async () => {
    const error = raiseWith('');
    error.name = `Error\n${forged}`;
    error.stack = `${error.name}\n${forged}\n    at raiseWith (${process.cwd()}/test/message-frames.spec.ts:1:1)`;
    const event = await sendAndCollect(error);
    expectNoMessageText(event);
  });

  it('stops at the first line that is not a frame', async () => {
    const error = raiseWith('Lookup failed');
    error.stack = `${error.stack}\nnote: retried\n${forged}`;
    const event = await sendAndCollect(error);
    expectNoMessageText(event);
    expect(framesOf(event)).toContainEqual(expect.objectContaining({ function: 'raiseWith' }));
  });
});

describe('stackAfterMessage', () => {
  it('returns only the text after the message', () => {
    const error = new Error('a\n  seen at Okonkwo (adaeze.js:1:2)');
    error.stack = 'Error: a\n  seen at Okonkwo (adaeze.js:1:2)\n    at real (/app/x.js:3:4)';
    expect(stackAfterMessage(error)).toBe('    at real (/app/x.js:3:4)');
  });

  it('finds the message after the name, not inside it', () => {
    const error = new Error('E');
    error.stack = 'Error: E\n    at real (/app/x.js:3:4)';
    expect(stackAfterMessage(error)).toBe('    at real (/app/x.js:3:4)');
  });

  it('handles an empty message, an empty name and CRLF', () => {
    const empty = new Error('');
    empty.stack = 'Error\n    at real (/app/x.js:3:4)';
    expect(stackAfterMessage(empty)).toBe('    at real (/app/x.js:3:4)');
    const nameless = new Error('a\r\nb');
    nameless.stack = 'a\r\nb\r\n    at real (/app/x.js:3:4)';
    expect(stackAfterMessage(nameless)).toBe('    at real (/app/x.js:3:4)');
  });

  it('is undefined when the message is not where the header puts it', () => {
    const overwritten = new Error('Lookup failed');
    overwritten.stack = '    at Adaeze.Okonkwo (okonkwo.js:1:2)';
    expect(stackAfterMessage(overwritten)).toBeUndefined();
    const elsewhere = new Error('x');
    elsewhere.stack = 'Error: y\n    at x (/app/x.js:3:4)';
    expect(stackAfterMessage(elsewhere)).toBeUndefined();
    const split = new Error('a');
    split.stack = 'Error: ab\n    at x (/app/x.js:3:4)';
    expect(stackAfterMessage(split)).toBeUndefined();
    expect(stackAfterMessage({ message: 'a', stack: 'Error: a' })).toBeUndefined();
    expect(stackAfterMessage('Error: a')).toBeUndefined();
  });

  it('never throws on hostile getters', () => {
    const error = new Error('a');
    Object.defineProperty(error, 'stack', { get() { throw new Error('no'); } });
    expect(stackAfterMessage(error)).toBeUndefined();
  });
});

describe('scrubEvent with the original exception', () => {
  function eventWithFrames(frames: StackFrame[]): Event {
    return { exception: { values: [{ type: 'Error', value: 'x', stacktrace: { frames } }] } };
  }

  it('builds frames from the original error, never from the event', () => {
    const error = raiseWith('Lookup failed\n  seen at Okonkwo (adaeze.js:98031:1234567)');
    const forged = eventWithFrames([{ filename: '/app/adaeze.js', function: 'Okonkwo', lineno: 98031, colno: 1234567 }]);
    const scrubbed = scrubEvent(forged, { originalException: error });
    expectNoMessageText(scrubbed as Record<string, any>);
    expect(scrubbed?.exception?.values?.[0]?.stacktrace?.frames)
      .toContainEqual(expect.objectContaining({ function: 'raiseWith', filename: 'test/message-frames.spec.ts' }));
  });

  it('sends no frames when the original exception is not an error', () => {
    const forged = eventWithFrames([{ filename: '/app/adaeze.js', function: 'Okonkwo', lineno: 98031, colno: 1234567 }]);
    const scrubbed = scrubEvent(forged, { originalException: { stack: 'x\n    at Okonkwo (/app/adaeze.js:1:1)' } });
    expect(scrubbed?.exception?.values?.[0]?.stacktrace).toBeUndefined();
    expect(JSON.stringify(scrubbed)).not.toContain('Okonkwo');
  });

  it('keeps no stack for an exception other than the thrown one', () => {
    const error = raiseWith('x');
    const event: Event = { exception: { values: [
      { type: 'Error', stacktrace: { frames: [{ filename: '/app/adaeze.js', function: 'Okonkwo', lineno: 1, colno: 1 }] } },
      { type: 'Error', stacktrace: { frames: [] } },
    ] } };
    const scrubbed = scrubEvent(event, { originalException: error });
    expect(scrubbed?.exception?.values?.[0]?.stacktrace).toBeUndefined();
    expect(JSON.stringify(scrubbed)).not.toContain('Okonkwo');
  });
});
