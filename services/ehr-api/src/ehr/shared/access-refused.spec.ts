import { isAccessRefused } from './access-refused';

describe('isAccessRefused', () => {
  it.each([
    ['42501', 'new row violates row-level security policy for table "documents"', true],
    ['42501', 'Active facility membership is required', true],
    ['42501', 'permission denied for table documents', false],
    ['42501', 'must be owner of table documents', false],
    ['23505', 'new row violates row-level security policy', false],
    [undefined, 'Active facility membership is required', false],
  ])('%s "%s": %s', (code, message, refused) => expect(isAccessRefused(Object.assign(new Error(message), { code }))).toBe(refused));
  it('takes nothing that is not an error for one', () => {
    for (const value of [null, undefined, '42501', 42501]) expect(isAccessRefused(value)).toBe(false);
  });
});
