import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { listedDrug, listedLabTest, SALT_WORDS } from './listed-names';
import { DRUG_ENTRIES, matchDrugName } from './lists/drug-list';
import { LAB_ENTRIES, matchLabTestName } from './lists/lab-list';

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
});
