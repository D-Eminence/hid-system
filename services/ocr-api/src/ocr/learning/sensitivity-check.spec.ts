import { monitorEventLoopDelay } from 'node:perf_hooks';
import { CHECK_SLICE_MS, correctedLabLines, labLines, MAX_CHECK_CHARACTERS, MAX_CHECK_TEXTS, pieces, readingParts, savedLabLines, sensitivityOf } from './sensitivity-check';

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

  const readAs = (test: string, value: string, unit?: string) =>
    readingParts({ ...page([]), items: [{ kind: 'lab_result', fields: { test, value, unit } }] });
  it.each([['Hb', 'AS'], ['Hb', 'SS'], ['Hep', 'B pos'], ['Retro', 'Positive'], ['Retro', 'N/R'],
    ['Viral', 'load 20'], ['Haemoglobin', 'AS'], ['Sero', '+ve'], ['PT', '+ve']])('reads a test and its result as one line, as read and as saved: %s, %s', async (test, value) => {
    // ("Retro" alone is on the list; the others only with their result.)
    expect(await sensitivityOf([[test], [value]])).toBe(test === 'Retro' ? 'sensitive' : 'clean');
    expect(await sensitivityOf(readAs(test, value))).toBe('sensitive');
    for (const saved of [{ testName: test, valueText: value }, { testName: test, value }]) {
      expect(await sensitivityOf([savedLabLines({ observations: [saved] })])).toBe('sensitive');
      expect(await sensitivityOf([savedLabLines({}, { observations: [saved] })])).toBe('sensitive');
    }
    expect(await sensitivityOf([savedLabLines(undefined, { items: [{ fields: { test, value } }] })])).toBe('sensitive');
  });
  it.each([['Hb', '11.2', 'g/dL'], ['PCV', '34', '%'], ['Urea', '4.5', 'mmol/L'], ['Widal', 'O 1/80', ''], ['HbA1c', '7', '%'], ['PT', '13', 'sec']] as const)(
    'and leaves an ordinary result alone: %s %s', async (test, value, unit) => {
      expect(await sensitivityOf(readAs(test, value, unit))).toBe('clean');
      expect(await sensitivityOf([savedLabLines({ observations: [{ testName: test, value, unit }] })])).toBe('clean');
    });
  it('takes only what a laboratory line is made of', () => {
    expect(labLines([{ fields: { test: 'Hb', value: 11.2, unit: 'g/dL' } }, { fields: null }, null, 'x'], 'none')).toEqual(['Hb 11.2 g/dL']);
    expect(savedLabLines(undefined, null, 'x', { items: 'x', observations: { testName: 'Hb' } })).toEqual([]);
  });

  it('reads a corrected test or result with the other half of its line, wherever that is written', () => {
    const line = (test?: string, value?: string) => ({ items: [{ id: 'it-1', kind: 'lab_result', fields: { test, value } }] });
    const fix = (field: string, newValue: unknown, itemId: unknown = 'it-1') => ({ itemId, field, newValue });
    expect(correctedLabLines([fix('result', 'AS')], line('Hb', 'A5'), {})).toContain('Hb AS');
    expect(correctedLabLines([fix('test', 'Hb')], line('Hh', 'AS'), undefined)).toContain('Hb AS');
    expect(correctedLabLines([fix('test', 'Hb'), fix('result', 'AS')], line('Hh', 'A5'), null)).toContain('Hb AS');
    expect(correctedLabLines([fix('result', 'AS')], line('Hh', 'A5'), { observations: [{ itemId: 'it-1', testName: 'Hb' }] }))
      .toContain('Hb AS');
    expect(correctedLabLines([fix('test', 'Hb')], line('Hh', 'A5'), { observations: [{ itemId: 'it-1', valueText: 'AS' }] }))
      .toContain('Hb AS');
    // The first correction of a field counts, as in 0174; another item's, or another field's, makes no line.
    expect(correctedLabLines([fix('result', '12'), fix('result', 'AS')], line('Hb', 'A5'), {})).not.toContain('Hb AS');
    expect(correctedLabLines([fix('strengthText', 'AS'), fix('result', 'AS', null), null], line('Hb', 'A5'), {})).toEqual([]);
    expect(correctedLabLines([fix('result', 'AS', 'it-2')], line('Hb', 'A5'), {})).not.toContain('Hb AS');
    for (const nothing of [undefined, null, 'x', [], {}]) expect(correctedLabLines(nothing, nothing, nothing)).toEqual([]);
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
