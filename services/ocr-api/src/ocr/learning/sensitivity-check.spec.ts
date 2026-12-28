import { monitorEventLoopDelay } from 'node:perf_hooks';
import { CHECK_SLICE_MS, labLines, MAX_CHECK_CHARACTERS, MAX_CHECK_TEXTS, pieces, readingParts, sensitivityOf } from './sensitivity-check';

const page = (texts: string[]) => ({ contract: 'hid-paper-reading-v2', items: [],
  pages: [{ page: 1, lines: texts.map((text, n) => ({ id: `p1-l${n + 1}`, text })) }] });

describe('the sensitivity check of a whole review (S5)', () => {
  it('cuts a long text at a space, each piece overlapping the last, and loses nothing', () => {
    expect([...pieces('short text')]).toEqual(['short text']);
    const long = Array.from({ length: 1500 }, (_, n) => `word${n}`).join(' ');
    const cut = [...pieces(long)];
    expect(cut.length).toBeGreaterThan(1);
    for (let n = 0; n < 1499; n += 1) expect(cut.some((piece) => piece.includes(`word${n} word${n + 1}`))).toBe(true);
    expect([...pieces('x'.repeat(10_000))].every((piece) => piece.length <= 2_000)).toBe(true);
  });

  it('finds a term wherever it stands in a long text, across a cut too', async () => {
    const filler = 'fictional words of an ordinary note ';
    for (const at of [0, 1_780, 1_990, 2_000, 2_010, 3_600, 20_000, 39_000]) {
      const text = `${filler.repeat(1_200).slice(0, at)} viral load ${filler.repeat(200)}`;
      expect([at, await sensitivityOf([text])]).toEqual([at, 'sensitive']);
    }
    expect(await sensitivityOf([filler.repeat(1_200)])).toBe('clean');
  });

  it('looks in every nested value and on every page line, and at nothing that is no text', async () => {
    expect(await sensitivityOf([{ a: [{ b: { c: ['Tenofovir'] } }] }])).toBe('sensitive');
    expect(await sensitivityOf(readingParts(page(['1. Tab Lamivudin 150mg bd'])))).toBe('sensitive');
    expect(await sensitivityOf([undefined, null, 7, true, {}, []])).toBe('clean');
  });

  it('reads the lines of a page together too: a phrase may run over the end of a line', async () => {
    expect(await sensitivityOf(readingParts(page(['Pt came for family', 'planning, also fever'])))).toBe('sensitive');
    expect(await sensitivityOf(readingParts(page(['Hb', '11.2', 'g/dL', 'PCV', '34', '%'])))).toBe('clean');
  });

  it('reads a test and its result as one line, as read and as saved', async () => {
    const read = (test: string, value: string) => readingParts({ ...page([]), items: [{ kind: 'lab_result', fields: { test, value } }] });
    for (const [test, value] of [['Retro', 'Positive'], ['Retro', 'N/R'], ['Hb', 'AS'], ['Viral', 'load 20']] as const) {
      expect([test, value, await sensitivityOf(read(test, value))]).toEqual([test, value, 'sensitive']);
      expect([test, value, await sensitivityOf([labLines([], [{ testName: test, valueText: value }])])]).toEqual([test, value, 'sensitive']);
    }
    expect(await sensitivityOf(read('Hb', '11.2 g/dL'))).toBe('clean');
    expect(labLines(undefined, 'none')).toEqual([]);
  });

  it('past its limits it says so, never clean: the review then records nothing', async () => {
    expect(await sensitivityOf([['Amoxicillin '.repeat(Math.ceil(MAX_CHECK_CHARACTERS / 12) + 1)]])).toBe('too_large');
    expect(await sensitivityOf([Array(MAX_CHECK_TEXTS + 1).fill('a')])).toBe('too_large');
  });

  it('does not overflow on a deeply nested body', async () => {
    let deep: unknown = 'Tenofovir';
    for (let n = 0; n < 50_000; n += 1) deep = [deep];
    expect(await sensitivityOf([deep])).toBe('sensitive');
  });

  // Before: 3 s for a 100-item reading and 23 s for a 512 KB body, in one block. The bound is generous for a busy CI
  // machine; the measured worst is about 10 ms.
  it.each([
    ['100 items and 1,000 lines', page(Array.from({ length: 1000 }, (_, n) =>
      `Tab Fictionalol${n} ${n}mg twice daily after food for ${n} days`))],
    ['a 512 KB body of long unknown words', Array.from({ length: 8_000 }, (_, n) =>
      `zentoprilaxum${n.toString(36)}abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrst`)],
    ['one 500 KB word', ['zq'.repeat(250_000)]],
  ])('lets other requests run while it checks %s', async (_name, value) => {
    await sensitivityOf(['warm up']);
    const delay = monitorEventLoopDelay({ resolution: 1 });
    delay.enable();
    let turns = 0;
    let done = false;
    const other = (async () => { while (!done) { turns += 1; await new Promise((resolve) => { setImmediate(resolve); }); } })();
    const started = performance.now();
    expect(await sensitivityOf([value])).toBe('clean');
    const took = performance.now() - started;
    done = true;
    await other;
    delay.disable();
    expect(delay.max / 1e6).toBeLessThan(250);
    if (took > 100) expect(turns).toBeGreaterThan(took / CHECK_SLICE_MS / 10);
  });
});
