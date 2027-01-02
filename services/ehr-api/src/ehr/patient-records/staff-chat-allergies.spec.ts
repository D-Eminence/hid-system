import { removeDashes } from './chat-format';
import { GIVEN_BEFORE, LIST_EMPTY, NOT_LOOKED, NO_ROOM, ONLY_WORDS, STAFF_ANSWER_LIMIT, allergiesCut, allergyLine, allergySources, beforeTheLine, withLine } from './staff-chat-allergies';

const HERE = 'facility-a', PATIENT = '11111111-1111-4111-8111-111111111111', OTHER = '22222222-2222-4222-8222-222222222222';
type Row = { substance: string; severity?: string; reaction?: string | null; row_version?: string; patient_id?: string };
const sources = (rows: Row[], text: string | null = null, more: { total?: number; old?: boolean; saved?: string; patient?: string } = {}) => allergySources(more.patient ?? PATIENT, HERE, {
  recorded: rows.map((row, n) => ({ id: `55555555-5555-4555-8555-${String(n).padStart(12, '0')}`, patient_id: PATIENT, reaction: null, severity: 'severe', facility_id: HERE,
    created_at: new Date('2026-11-03T23:30:00Z'), row_version: '1', total: more.total ?? rows.length, ...row })) as never,
  reported: { text, updatedAt: text === null ? null : new Date(more.saved ?? '2026-10-05T09:00:00Z'), fromOldHealthId: more.old ?? false } });
const line = (rows: Row[], text: string | null = null, more: Parameters<typeof sources>[2] = {}, answer = 'Recorded [1].') => allergyLine(answer, sources(rows, text, more));

describe('the line under a staff answer from the record: the chart\'s allergies, written by the server', () => {
  it('names each with how severe it is, in the order of the list', () => {
    expect(line([{ substance: 'Penicillin' }, { substance: 'SP', severity: 'unknown' }, { substance: 'Dust', severity: 'mild' }]))
      .toBe('Allergies in the chart: Penicillin (severe), SP (severity not known), Dust (mild).');
  });
  it('doesn\'t look at what the answer says: not named, denied, hidden in another word, or named', () => {
    const list = sources([{ substance: 'Penicillin' }, { substance: 'Sulfa' }, { substance: 'SP' }]);
    for (const answer of ['**Amlodipine 10 mg once daily.** [3]', 'Severe penicillin allergy. [1] She takes ferrous sulphate. She was seen at the hospital. [4]',
      'No, penicillin is safe for her. [1]', 'She isn\u2019t allergic to penicillin. [1]', 'Aucune allergie \u00e0 la p\u00e9nicilline. [1]', 'Penicillin, sulfa and SP, all severe. [1]'])
      expect(allergyLine(answer, list)).toBe('Allergies in the chart: Penicillin (severe), Sulfa (severe), SP (severe).');
  });
  it('quotes the patient\'s own words beside them, also when they say there is none, and an old Health ID\'s as such', () => {
    expect(line([{ substance: 'Penicillin' }], 'No known allergies')).toBe('Allergies in the chart: Penicillin (severe). The patient wrote: "No known allergies". Ask the patient.');
    expect(line([], 'Penicillin, my throat closed')).toBe('The allergy list in the chart is empty. The patient wrote: "Penicillin, my throat closed". Ask the patient.');
    expect(line([], 'Septrin', { old: true })).toBe('The allergy list in the chart is empty. The patient\'s old Health ID says: "Septrin". Ask the patient.');
    expect(line([])).toBe(LIST_EMPTY);
  });
  it('says how many it doesn\'t name: of a list that was cut, and where the line would be too long', () => {
    expect(line([{ substance: 'Penicillin' }], null, { total: 201 })).toBe('Allergies in the chart: Penicillin (severe), and 200 more: see the whole list there.');
    const many = line(Array.from({ length: 30 }, (_, n) => ({ substance: `Allergen number ${n}`, severity: n ? 'mild' : 'severe' })));
    expect(many.length).toBeLessThanOrEqual(600);
    const named = many.match(/Allergen number \d+ \(/g)!.length;
    expect(named).toBeGreaterThan(10); expect(many).toContain('Allergen number 0 (severe)'); expect(many.endsWith(`, and ${30 - named} more: see the whole list there.`)).toBe(true);
  });
  it('quotes the beginning of long words, and says where the rest is', () => {
    expect(line([], 'w'.repeat(900))).toBe(`The allergy list in the chart is empty. The patient wrote: "${'w'.repeat(200)}..." (the rest is in the chart). Ask the patient.`);
  });
  it('fits under the longest answer: with fewer names, then without the quotation, and at last it says only that there are some', () => {
    const rows = [{ substance: 'Penicillin' }, { substance: 'Co-trimoxazole' }];
    const under = (room: number, text: string | null = null) => line(rows, text, {}, 'x'.repeat(4000 - 2 - room));
    expect(under(90)).toBe('Allergies in the chart: Penicillin (severe), Co-trimoxazole (severe).');
    expect(under(150, 'w'.repeat(200))).toBe('Allergies in the chart: Penicillin (severe), Co-trimoxazole (severe). The patient wrote about allergies as well: see the chart.');
    for (const text of [null, 'None', 'w'.repeat(4000)]) for (const list of [rows, [], [{ substance: 's'.repeat(200) }]]) {
      const answer = 'x'.repeat(STAFF_ANSWER_LIMIT), last = line(list, text, {}, answer);
      expect(answer.length + 2 + last.length).toBeLessThanOrEqual(4000); expect(last).not.toBe('');
    }
    expect(line([{ substance: 's'.repeat(200) }], null, {}, 'x'.repeat(STAFF_ANSWER_LIMIT))).toBe(NO_ROOM);
  });
  it('takes what would make a reference, bold type or another row out of a name and a quotation', () => {
    expect(line([{ substance: 'Penicillin [2] **x** \u202e`y`' }], 'See "card" [1]:\n\n- sulfa\u200b')).toBe(
      'Allergies in the chart: "Penicillin (2) x y" (severe). The patient wrote: "See \'card\' (1): / - sulfa". Ask the patient.');
  });
  it('keeps two answers of the patient apart, and the dash rule of the whole answer finds nothing to change in it', () => {
    for (const [text, quoted] of [['Groundnut: no\nPenicillin: yes', 'Groundnut: no / Penicillin: yes'], ['Groundnut: no \r\n\u2028 Penicillin: yes\n', 'Groundnut: no / Penicillin: yes'],
      ['Penicillin \u2013 no, sulfa \u2014 yes', 'Penicillin - no, sulfa - yes'], ['Drugs: \u2014 | Food: groundnut', 'Drugs: - | Food: groundnut']]) {
      const whole = line([{ substance: 'Penicillin \u2013 rash' }], text);
      expect(whole).toBe(`Allergies in the chart: Penicillin - rash (severe). The patient wrote: "${quoted}". Ask the patient.`); expect(removeDashes(whole)).toBe(whole);
    }
  });
  it('puts a name in quotation marks where its own signs could pass for the line\'s, and says so when one can\'t be read', () => {
    expect(line([{ substance: 'Penicillin. No other allergies' }, { substance: 'Dust (mild), cats' }, { substance: 'Co-trimoxazole' }]))
      .toBe('Allergies in the chart: "Penicillin. No other allergies" (severe), "Dust (mild), cats" (severe), Co-trimoxazole (severe).');
    expect(line([{ substance: '\u200b' }, { substance: '**' }, { substance: 'Dust' }], ' \u200b\n** '))
      .toBe('Allergies in the chart: an entry without a readable name (severe), an entry without a readable name (severe), Dust (severe). The patient wrote about allergies as well: see the chart.');
    expect(line([], '**')).toBe(ONLY_WORDS);
  });
  it('never says that the chart holds allergies when only the patient wrote something', () => {
    for (const text of ['No known allergies', 'w'.repeat(200), 'w'.repeat(900)]) for (let length = 3600; length <= STAFF_ANSWER_LIMIT; length += 1) {
      const last = line([], text, {}, 'x'.repeat(length));
      expect(last === ONLY_WORDS || last.startsWith('The allergy list in the chart is empty. The patient wrote: "')).toBe(true); expect(length + 2 + last.length).toBeLessThanOrEqual(4000);
    }
  });
  it('says that it looked at none when the reader may not see them', () => { expect(allergyLine('Recorded [1].', [])).toBe(NOT_LOOKED); });
});

describe('the server\'s lines in what the model writes and reads', () => {
  const own = 'Allergies in the chart: Penicillin (severe).';
  it('a copy the model wrote goes, in any dress, also of another of the fixed lines', () => {
    for (const copy of [own, `**${own}**`, `- ${own} [1]`, `* Allergies in the chart:  penicillin (severe) [1][2]`, NOT_LOOKED, `**${GIVEN_BEFORE}**`, NO_ROOM, LIST_EMPTY, ONLY_WORDS, `_${NOT_LOOKED}_ [3]`]) {
      expect(withLine(`**BP 120/80.** [3]\n\n${copy}`, [own])).toBe(`**BP 120/80.** [3]\n\n${own}`);
      expect(withLine(`**BP 120/80.** [3]\n${copy}\n\nRecorded in May. [3]`, [own])).toBe(`**BP 120/80.** [3]\n\nRecorded in May. [3]\n\n${own}`);
      expect(withLine(copy, [own])).toBe(own);
    }
    expect(withLine(`${own}\n\n[1]`, [own])).toBe(own);
  });
  it('a sentence of its own stays whole', () => {
    for (const body of ['Allergies in the chart: Penicillin (severe). Her throat closed after one dose in 2019. [1]', 'A note of 1 October says: Allergies in the chart: Penicillin (severe).\nNot confirmed by testing. [2]',
      'Allergies in the chart: Penicillin (severe), Dust (mild). [1]']) expect(withLine(body, [own])).toBe(`${body}\n\n${own}`);
    expect(withLine('Nothing to add.', [])).toBe('Nothing to add.');
  });
  it('an earlier answer goes to the model without them, and is never empty', () => {
    for (const last of [own, `${own} The patient wrote: "None. Really". Ask the patient.`, 'The allergy list in the chart is empty. The patient wrote: "Dust". Ask the patient.', LIST_EMPTY, ONLY_WORDS, NO_ROOM, NOT_LOOKED, GIVEN_BEFORE])
      expect(beforeTheLine(`**BP 120/80.** [3]\n\nRecorded in May.\n\n${last}`)).toBe('**BP 120/80.** [3]\n\nRecorded in May.');
    for (const whole of [own, NOT_LOOKED, 'Good morning.', `[1]\n\n${NOT_LOOKED}`]) expect(beforeTheLine(whole)).toBe(whole);
  });
});

describe('the chart\'s allergies as sources of a saved answer', () => {
  const versions = (...args: Parameters<typeof sources>) => sources(...args).map((source) => `${source.version} ${source.hash}`);
  it('every answer is bound to the list, and the list is another one once an entry or the patient\'s words change', () => {
    const list = (...args: Parameters<typeof sources>) => versions(...args)[0];
    const before = list([{ substance: 'Dust' }]);
    expect(list([{ substance: 'Dust' }])).toBe(before);
    for (const other of [list([{ substance: 'Dust' }, { substance: 'Latex' }]), list([{ substance: 'Dust', row_version: '2' }]), list([]), list([{ substance: 'Dust' }], null, { total: 2 }),
      list([{ substance: 'Dust' }], 'Penicillin, my throat closed')]) expect(other).not.toBe(before);
    expect(list([{ substance: 'Dust' }], 'Penicillin')).not.toBe(list([{ substance: 'Dust' }], 'Groundnut'));
  });
  it('saving another field of the patient\'s profile changes nothing, and gives the words no date of that day', () => {
    expect(versions([], 'Septrin', { saved: '2026-12-31T09:00:00Z' })).toEqual(versions([], 'Septrin'));
    expect(sources([], 'Septrin')[1]).toMatchObject({ recordedAt: null, effectiveAt: null });
    expect(sources([], 'Septrin', { old: true })[1]).toMatchObject({ recordedAt: '2026-10-05T09:00:00.000Z' });
  });
  it('an empty list says so in its own title', () => {
    expect(sources([])[0]).toMatchObject({ title: 'Allergy list in the chart (empty)', provenance: 'Nothing is in the list' });
    expect(sources([{ substance: 'Dust' }])[0]).toMatchObject({ title: 'Allergies recorded in the chart', provenance: 'Recorded by health workers' });
  });
  it('the words have an id of their own, another one for each patient', () => {
    const ids = [sources([], 'Dust')[1]!.id, sources([], 'Dust', { patient: OTHER })[1]!.id];
    expect(new Set([...ids, PATIENT, OTHER]).size).toBe(4); expect(sources([], 'Groundnut')[1]!.id).toBe(ids[0]);
  });
  it('knows when the model got only a part', () => {
    expect(sources([{ substance: 'Dust' }], 'w'.repeat(4000)).map(allergiesCut)).toEqual([false, false]);
    expect(sources([{ substance: 'Dust' }], 'w'.repeat(4001), { total: 2 }).map(allergiesCut)).toEqual([true, true]);
  });
});
