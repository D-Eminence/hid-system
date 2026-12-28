import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { listedDrug, listedLabTest, MORE_LOOKALIKES, respelledDrug, respelledLabTest, SALT_WORDS } from './listed-names';
import { DRUG_ENTRIES, matchDrugName, UNLISTED_LOOKALIKES } from './lists/drug-list';
import { LAB_ENTRIES, matchLabTestName, UNLISTED_LAB_LOOKALIKES } from './lists/lab-list';

describe('exact look-ups on the reading lists', () => {
  it('holds drug-list.ts\'s own salt and form words', () => {
    const source = readFileSync(resolve(__dirname, 'lists/drug-list.ts'), 'utf8');
    const literal = source.slice(source.indexOf('const SALT_WORDS'), source.indexOf(']);', source.indexOf('const SALT_WORDS')));
    expect([...SALT_WORDS]).toEqual([...literal.matchAll(/'([^']+)'/g)].map((match) => match[1]));
  });
  it('finds a medicine exactly where matchDrugName does, and the same one', () => {
    for (const { key } of DRUG_ENTRIES) {
      for (const name of [key, `Tab ${key.toUpperCase()} sulphate`]) {
        const match = matchDrugName(name);
        expect([name, listedDrug(name)]).toEqual([name,
          match?.exact ? { generic: match.generic, brand: match.brand } : null]);
      }
    }
    for (const name of ['Amoxicilin', '[drug?]', '', '500', 'Fictional Patient Ngozi', 'Amoxicillin (sign)']) {
      expect([name, listedDrug(name)]).toEqual([name, null]);
    }
  });
  it('finds a laboratory test exactly where matchLabTestName does, and the same one', () => {
    for (const { key } of LAB_ENTRIES) {
      for (const name of [key, key.replace(/ /g, ''), ` ${key.toUpperCase()} `]) {
        const match = matchLabTestName(name);
        expect([name, listedLabTest(name)]).toEqual([name, match?.exact ? match.title : null]);
      }
    }
    for (const name of ['FCB', '[?]', '', '12']) expect([name, listedLabTest(name)]).toEqual([name, null]);
  });
  /** The nth name with one slip in it: a letter dropped, doubled, changed, swapped with the next or added at the end. */
  const slip = (name: string, n: number): string => {
    const at = n % name.length;
    const [before, letter, after] = [name.slice(0, at), name.charAt(at), name.slice(at + 1)];
    return [before + after, before + letter + letter + after, `${before}x${after}`, before + after.charAt(0) + letter + after.slice(1),
      `${name}e`, `Tab ${before}${after}`, `${before}${after} 5`][n % 7] as string;
  };
  it('respells a medicine exactly where matchDrugName does, into the same one', () => {
    let respelled = 0;
    [...DRUG_ENTRIES.map(({ key }) => key), ...UNLISTED_LOOKALIKES].map(slip).forEach((name) => {
      const match = matchDrugName(name);
      const found = respelledDrug(name);
      expect([name, found]).toEqual([name, match && !match.exact ? { generic: match.generic, brand: match.brand } : null]);
      if (found) respelled += 1;
    });
    expect(respelled).toBeGreaterThan(200);
    for (const name of ['Amoxicilin (sign)', '[drug?]', '', '500', 'x'.repeat(500)]) expect([name, respelledDrug(name)]).toEqual([name, null]);
  });
  it('but not where another real medicine the lists do not have is as near', () => {
    for (const name of MORE_LOOKALIKES) expect([name, matchDrugName(name), listedDrug(name), respelledDrug(name)]).toEqual([name, null, null, null]);
    expect(['Cefipime', 'Cefexime', 'Cefepim'].map(respelledDrug)).toEqual([null, null, null]);
    expect(['Cefixim', 'Cefixme', 'Tab Cefixine 200mg'].map((name) => respelledDrug(name)?.generic ?? null)).toEqual(['cefixime', 'cefixime', null]);
  });
  it('and a laboratory test exactly where matchLabTestName does', () => {
    [...LAB_ENTRIES.map(({ key }) => key), ...UNLISTED_LAB_LOOKALIKES].map(slip).forEach((name) => {
      const match = matchLabTestName(name);
      expect([name, respelledLabTest(name)]).toEqual([name, match && !match.exact ? match.title : null]);
    });
    expect(respelledLabTest('Urinalisis')).toBe('urinalysis');
    for (const name of ['Urinalisis [?]', '', '12', 'x'.repeat(500)]) expect([name, respelledLabTest(name)]).toEqual([name, null]);
  });
});
