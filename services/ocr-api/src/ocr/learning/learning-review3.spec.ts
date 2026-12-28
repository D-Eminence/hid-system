/**
 * The third review of saved corrections and learning rules (2026-12-28, of 8941e58f): each case below was a defect of
 * that version. Fictional ids; real medicine and test names from the reading lists.
 */
import { FORM_WORDS } from '../quality/normalise';
import { displayedSuggestions, itemReviews, itemSuggestions, LAB_UNITS, linkedFieldPairs, listValue, observationsFor,
  pageTexts, readDigest, readForm, readRoute, respelledFields, suggestionKeys, type LearningField } from './learning';
import { DRUG_ENTRIES, matchDrugName, UNLISTED_LOOKALIKES } from './lists/drug-list';
import { LAB_ENTRIES, matchLabTestName, UNLISTED_LAB_LOOKALIKES } from './lists/lab-list';
import { textIsSensitive } from './sensitive-classes';
import { readingParts, sensitivityOf } from './sensitivity-check';

const id = (n: number) => `it-${n.toString(16).padStart(16, '0')}`;
const medicine = (n: number, fields: Record<string, unknown>) => ({ id: id(n), kind: 'medicine', page: 1,
  asWritten: 'x', plain: 'x', fields });
const lab = (n: number, fields: Record<string, unknown>) => ({ id: id(n), kind: 'lab_result', page: 1, asWritten: 'x',
  plain: 'x', fields });
const payload = (...items: unknown[]) => ({ contract: 'hid-paper-reading-v2', items });
const misread = (...fields: string[]) => itemReviews(fields.map((field) => ({ itemId: id(1), field, changeReason: 'misread' })));
const questioned = (item: unknown) => suggestionKeys(payload(item)).length > 0;
/** Whether what an item's name or test was read as has a key at all: only then does a correction of it teach. */
const hasKey = (item: { kind: string }) => linkedFieldPairs(item.kind === 'medicine' ? 'PHARMACY' : 'LAB',
  { medications: [{ itemId: id(1) }], observations: [{ itemId: id(1) }] }, payload(item)).some((pair) => pair.key !== null);

describe('a mark of the reader is no value (B1)', () => {
  const marked = ['Paracetamol? (or Piracetam?)', 'Zentoprilax (or Zentoprilol?)', 'Zentoprilax (crossed out: Zeta)',
    'Zentoprilax (Crossed-out Zeta)', 'Zentoprilax (struck through: Zeta)', 'Zentoprilax (? on paper)', 'Am...', 'Am..',
    'Amoxi-', 'Amoxi-?', '[illegible]', 'Zentoprilax [smudged]'];
  it.each(marked)('"%s" as a name or a test has no key, teaches nothing and is never questioned', (value) => {
    expect(questioned(medicine(1, { name: value }))).toBe(false);
    expect(questioned(lab(1, { test: value }))).toBe(false);
    expect([hasKey(medicine(1, { name: value })), hasKey(lab(1, { test: value }))]).toEqual([false, false]);
    const pairs = linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(1), medicationText: 'Amoxicillin' }] },
      payload(medicine(1, { name: value })));
    expect(observationsFor(pairs, misread('medicationText'))).toEqual([]);
  });
  it.each(['5mg (or 50mg?)', '5mg (crossed out: 50mg)', '5mg (? on paper)', '5..'])('nor has a strength read "%s"', (value) => {
    const pairs = linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(1), medicationText: 'Zentoprilax',
      strengthText: '500mg' }] }, payload(medicine(1, { name: 'Zentoprilax', strength: value })));
    expect(observationsFor(pairs, misread('strengthText'))).toEqual([]);
  });
  it('a name in brackets or with a hyphen inside is still a name', () => {
    expect(hasKey(medicine(1, { name: 'Zentoprilax (Zeta)' }))).toBe(true);
    expect(hasKey(medicine(1, { name: 'Zento-prilax' }))).toBe(true);
  });
});

describe('what the lists have is never questioned (B2, S1)', () => {
  it('no medicine of the list, as it is or as the reader displays it', () => {
    const displayed = DRUG_ENTRIES.flatMap(({ key }) => [key, matchDrugName(key)!.display]);
    expect(displayed).toContain('Flagyl? (metronidazole)');
    expect(displayed.filter((name) => questioned(medicine(1, { name })))).toEqual([]);
  });
  it('nor a listed brand the reader is sure of, which it writes without the "?"', () => {
    const brands = DRUG_ENTRIES.map(({ key }) => matchDrugName(key)!.display).filter((name) => name.includes('? ('))
      .map((name) => name.replace('? (', ' ('));
    expect(new Set(brands).size).toBeGreaterThan(80);
    expect(brands).toContain('Flagyl (metronidazole)');
    expect(brands.filter((name) => questioned(medicine(1, { name })))).toEqual([]);
    expect(listValue('name', 'Flagyl (metronidazole)')).toBe('Flagyl');
    expect(listValue('test', 'FBC (full blood count)')).toBe('Full blood count');
    // What stands in brackets must be that medicine's own generic, or that same test.
    expect(listValue('name', 'Flagyl (amoxicillin)')).toBeNull();
    expect(listValue('test', 'FBC (creatinine)')).toBeNull();
    // Any other brackets are read as they were.
    expect(listValue('name', 'Paracetamol (tablet)')).toBe('Paracetamol');
  });
  it('nor any laboratory test', () => {
    const displayed = LAB_ENTRIES.flatMap(({ key }) => [key, matchLabTestName(key)!.display]);
    expect(displayed.filter((test) => questioned(lab(1, { test })))).toEqual([]);
    expect(questioned(lab(1, { test: 'Creatinne? (creatinine)' }))).toBe(false);
  });
  it('nor a real medicine or test the lists keep as a look-alike', () => {
    expect(UNLISTED_LOOKALIKES.flatMap((name) => [name, `${name}?`, `Tab ${name.toUpperCase()}`])
      .filter((name) => questioned(medicine(1, { name })))).toEqual([]);
    expect(UNLISTED_LAB_LOOKALIKES.filter((test) => questioned(lab(1, { test })))).toEqual([]);
  });
  it('nor a listed medicine written with its form, route or amount', () => {
    expect(['Supp Paracetamol', 'Amlodipine 5mg', 'Amlodipine 5 mg', 'IV Ceftriaxone 1g', 'Gel Diclofenac', 'Mist Metronidazole']
      .filter((name) => questioned(medicine(1, { name })))).toEqual([]);
    expect(questioned(medicine(1, { name: 'Tab Amoxicilin 500mg' }))).toBe(true);
  });
  it('a display form stands for the entry it names, so saving it plainly is no correction', () => {
    expect(listValue('name', 'Flagyl? (metronidazole)')).toBe('Flagyl');
    expect(listValue('test', 'FBC? (full blood count)')).toBe('Full blood count');
    expect(listValue('name', 'Flagyl? (amoxicillin)')).toBeNull();
    const reading = payload(lab(1, { test: 'FBC? (full blood count)' }));
    expect(respelledFields([{ itemId: id(1), field: 'test' }],
      { observations: [{ itemId: id(1), testName: 'Full blood count' }] }, reading)).toHaveLength(1);
  });
  it('no unit is ever questioned or suggested: another unit is another amount', () => {
    for (const unit of [...LAB_UNITS, 'x10^9/L', 'x10^12/L', '/uL', '/hpf', 'mmol/mol', 'nmol/l', 'gdl', 'ug/dl']) {
      expect([unit, suggestionKeys(payload(lab(1, { test: 'FBC', unit })))]).toEqual([unit, []]);
    }
    const rule = { field: 'unit' as const, readDigest: readDigest('unit', 'gdl'), contextDigest: readDigest('test', 'urea'),
      ruleId: 'r', scope: 'facility' as const, value: 'g/dl' };
    expect(itemSuggestions([{ ...rule, itemId: id(1), spelling: rule.value }], [rule]).size).toBe(0);
  });
  it('and every unit the counting knows can be stored', () => {
    expect([...LAB_UNITS].filter((unit) => listValue('unit', unit) !== unit)).toEqual([]);
  });
});

describe('no dose through a name (S1, S2)', () => {
  const shows = (field: LearningField, value: string) => {
    const rule = { field, readDigest: readDigest(field, 'zeta'), contextDigest: null, ruleId: 'r', scope: 'platform' as const, value };
    return itemSuggestions([{ ...rule, itemId: id(1), spelling: value }], [rule]).size === 1;
  };
  it('shows a value only when it is exactly the list\'s own', () => {
    expect(['Amlodipine 10mg twice daily', 'Amlodipine 10mg', '500mg', 'bd', 'amoxicillin', 'Tab Amoxicillin', 'Fictionalol']
      .filter((value) => shows('name', value))).toEqual([]);
    expect(shows('name', 'Amoxicillin')).toBe(true);
    expect(shows('test', 'Full blood count')).toBe(true);
    expect(shows('test', 'Hba1c')).toBe(true);
    expect(shows('test', 'Urea 4.5')).toBe(false);
  });
  it('a name holding a number is never suggested, and still never questioned', () => {
    expect(listValue('name', 'Dextran 70')).toBeNull();
    expect(shows('name', 'Dextran 70')).toBe(false);
    expect(questioned(medicine(1, { name: 'Dextran 70' }))).toBe(false);
  });
});

describe('what the client says it showed decides nothing (S3)', () => {
  const reading = payload(medicine(1, { name: 'Amoxicilin' }));
  it('the correction is sent whatever was shown: the database knows the rule\'s own value', () => {
    const pairs = linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(1), medicationText: 'Amoxicillin' }] }, reading);
    expect(observationsFor(pairs, misread('medicationText')).map((sent) => sent.suggestValue)).toEqual(['Amoxicillin']);
  });
  it('a claimed value cannot make a showing disappear', () => {
    expect(displayedSuggestions([{ itemId: id(1), ruleId: 'r', field: 'name', value: 'Truvada' }], reading).size).toBe(1);
  });
});

describe('a real misreading is not another writing (S4)', () => {
  const respelled = (item: unknown, accepted: unknown, field: string) =>
    respelledFields([{ itemId: id(1), field, changeReason: 'misread' }], accepted, payload(item)).length === 1;
  const result = (value: string, valueText: string) => respelled(lab(1, { test: 'Zeta', value }),
    { observations: [{ itemId: id(1), valueText }] }, 'result');
  const name = (read: string, medicationText: string) => respelled(medicine(1, { name: read }),
    { medications: [{ itemId: id(1), medicationText }] }, 'medicationText');
  it('a minus sign lost or gained is another result', () => {
    for (const [read, saved] of [['-2.5', '2.5'], ['2.5', '-2.5'], ['O-', 'O'], ['O', 'O -'], ['O+', 'O-'], ['(-2.5)', '2.5']]) {
      expect([read, saved, result(read!, saved!)]).toEqual([read, saved, false]);
    }
    for (const [read, saved] of [['-2.5', '-2.50'], ['O-', 'o -'], ['- 2.5', '2.50'], ['2.5', '2.50']]) {
      expect([read, saved, result(read!, saved!)]).toEqual([read, saved, true]);
    }
  });
  it('another form, route or salt is another medicine to give; the same one in other words is not', () => {
    for (const [read, saved] of [['Inj Diclofenac', 'Tab Diclofenac'], ['IV Ceftriaxone', 'IM Ceftriaxone'],
      ['Diclofenac sodium', 'Diclofenac potassium'], ['Clotrimazole cream', 'Clotrimazole pessary']]) {
      expect([read, saved, name(read!, saved!)]).toEqual([read, saved, false]);
    }
    for (const [read, saved] of [['Tab Diclofenac', 'Diclofenac'], ['Tab. Diclofenac', 'Diclofenac tablets'],
      ['Salbutamol sulphate', 'Salbutamol sulfate'], ['Metformin HCl', 'Metformin hydrochloride'], ['Flagyl? (metronidazole)', 'Flagyl']]) {
      expect([read, saved, name(read!, saved!)]).toEqual([read, saved, true]);
    }
  });
});

describe('small ones of the same review', () => {
  it('every form word normName drops from a name is a form or a route here', () => {
    for (const word of FORM_WORDS) {
      expect([word, `${readForm({ name: `${word} Zeta` })}${readRoute({ name: `${word} Zeta` })}`]).not.toEqual([word, '']);
    }
    expect([readForm({ form: 'gel' }), readForm({ form: 'lotions' })]).toEqual(['gel', 'lotion']);
  });
  it('a corrected value whose unit stands inside it is no word about the unit', () => {
    const pairs = linkedFieldPairs('LAB', { observations: [{ itemId: id(1), testName: 'Urea', valueText: '4.5 mmol/L' }] },
      payload(lab(1, { test: 'Urea', value: '45', unit: 'mmol/l' })));
    expect(observationsFor(pairs, misread('result'))).toEqual([]);
  });
});

describe('a thousand corrections of one field cost one look (O2)', () => {
  it('and a long note is never compared as one value', () => {
    const long = 'Fictional words of an ordinary note. '.repeat(11_000);
    const reading = payload({ ...medicine(1, { name: 'Zeta' }), plain: long });
    const started = performance.now();
    expect(respelledFields(Array.from({ length: 1_000 }, () => ({ itemId: id(1), field: 'reading' })),
      { items: [{ itemId: id(1), reading: `${long}x` }] }, reading)).toEqual([]);
    expect(performance.now() - started).toBeLessThan(500);
    expect(respelledFields([{ itemId: id(1), field: 'reading' }, { itemId: id(1), field: 'reading' }],
      { items: [{ itemId: id(1), reading: 'zeta 5 MG' }] }, payload({ ...medicine(1, {}), plain: 'Zeta 5mg' }))).toHaveLength(1);
  });
});

describe('sensitive words where nobody looked (P2)', () => {
  it('finds one in the name of a field', async () => {
    for (const held of [{ hiv_status: 'x' }, { 'HIV status': 'x' }, { hivStatus: 1 }, { a: [{ FamilyPlanning: null }] }]) {
      expect([held, await sensitivityOf([held])]).toEqual([held, 'sensitive']);
    }
  });
  it('and in a phrase that runs over two lines of a page', async () => {
    const reading = { ...payload(), pages: [{ page: 1, lines: [{ text: 'Attends family' }, { text: 'planning unit' }] }] };
    expect(await sensitivityOf(readingParts(reading))).toBe('sensitive');
    expect(pageTexts({ pages: [{ lines: [{ text: 'Para 3' }, { text: 'tabs' }] }] })).toContain('Para 3');
  });
  it('no field name of our own is one', async () => {
    const own = { itemId: 1, medicationText: 1, strengthText: 1, doseText: 1, frequencyText: 1, historicalContext: 1,
      testName: 1, valueText: 1, unit: 1, reportedAtAsWritten: 1, asWritten: 1, plain: 1, checkReasons: 1, readBy: 1,
      confidence: 1, lineIds: 1, encounterId: 1, noteType: 1, title: 1, content: 1, corrections: 1, changeReason: 1,
      oldValue: 1, newValue: 1, originalValue: 1, correctedValue: 1, dateAsWritten: 1, name: 1, strength: 1, form: 1, route: 1,
      frequency: 1, duration: 1, status: 1, test: 1, value: 1, referenceRange: 1, kind: 1, page: 1, box: 1, left: 1, top: 1 };
    expect(await sensitivityOf([own])).toBe('clean');
  });
});

describe('the sensitive list (P1)', () => {
  it.each(['HlV', 'H1V +ve', 'H.l.V', 'AlDS', 'exposed infant', 'DBS for PCR', 'C-section', 'PT +ve', '12/40', 'attempted hanging',
    'wants to die', 'cut wrist', 'self inflicted', 'drank kerosene', 'rat poison', 'Tarin fuka', 'sputum smear +ve', 'Juna biyu', 'Oyun',
    'Hears voices', 'referred to Aro', 'Forced sex', 'Slapped by husband', 'Injecting drug user', 'crystal meth', 'Chancroid',
    'partner to be treated', 'Oxytocin 10 IU', 'MSM', 'FSW', 'sex worker', 'PITC', 'HEI', 'EMCS', 'ELCS', 'lochia',
    'amenorrhoea', 'missed period', 'sperm count', 'LGV', 'candidiasis', 'organophosphate', 'OP poisoning', 'rehab centre', 'NAI',
    'PT positive today', 'PT + today', 'Hanged at home', 'Slit wrists at work', 'HEI 12 weeks old', 'Admitted at Aro ward 3', 'Injects drugs into arm'])(
    'finds "%s"', (text) => { expect(textIsSensitive(`Plan: ${text}, review`)).toBe(true); });
  it.each(['BP 90/40', 'Co-trimoxazole 800/160', '1/4 tab', 'PT 12 seconds', 'PT/INR', 'pt seen', 'Aromatic', 'cut on finger',
    'hanger', 'candid', 'folic acid taken', '80/400mg', 'took folic acid', 'rehabilitation', 'exposed skin',
    'rehab', 'Aro Health Center', 'Candidate for surgery', 'BP 112/40', 'VA 20/40', 'PT +ve for mp', 'Kicked by a cow', 'Hei 1.65m',
    'PT + INR', 'N/S hanged at 5pm', 'Cut wrist while cooking', '5 Lantoro Road, Aro, Abeokuta', 'Getting high BP readings'])(
    'leaves "%s" alone', (text) => { expect(textIsSensitive(`Plan: ${text}, review`)).toBe(false); });
});
