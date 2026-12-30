import { readFileSync } from 'node:fs';
import { join } from 'node:path';

/**
 * The 10,000 most used passwords of 8 characters or more, in lower case, one
 * a line (source and licence: common-passwords.LICENSE.txt). nest-cli.json
 * copies both files beside the built module. Read once, when the service
 * starts; without the list it does not start.
 *
 * Why 10,000: it holds the ones many people share. Further down the list are
 * mostly a person's own name with a number, which few people share.
 */
const COMMON_PASSWORDS: ReadonlySet<string> = new Set(
  readFileSync(join(__dirname, 'common-passwords.txt'), 'utf8').split('\n').filter(Boolean),
);

/** Digits, the alphabet and the letter rows of a keyboard: a password that only walks along one is a plain run. */
const RUNS = ['1234567890', 'abcdefghijklmnopqrstuvwxyz', 'qwertyuiopasdfghjklzxcvbnm'];

/**
 * Our own words, and the words people reach for first, alone or with a simple
 * ending: signs, then up to six digits, then signs ("Nigeria@2026",
 * "health id 123!").
 */
const OWN_WORDS = ['(?:my[^a-z0-9]*)?health[^a-z0-9]*id(?:entity(?:directory)?)?', 'hospital', 'clinic', 'pharmacy',
  'laboratory', 'doctor', 'nurse', 'patient', 'outreach', 'nigeria', 'naija', 'lagos', 'abuja', 'welcome', 'admin',
  'change[^a-z0-9]*me', 'qwerty', 'abcd'];
const OWN_WORD_WITH_SIMPLE_ENDING = new RegExp(`^(?:${OWN_WORDS.join('|')})[^\\p{L}\\p{N}]*\\d{0,6}[^\\p{L}\\p{N}]*$`, 'u');

/** The word "password" itself, once or more, also with "@", "$" or "0" in it, alone or with any digits and signs after it. */
const PASSWORD_WORD = /^(?:my[^a-z0-9]*)?(?:p[a@][s$]{2}w[o0]rd)+[^\p{L}\p{N}]*\d*[^\p{L}\p{N}]*$/u;

function isPlainRun(password: string): boolean {
  return RUNS.some((run) => {
    const repeated = run.repeat(Math.ceil(password.length / run.length) + 1);
    return repeated.includes(password) || [...repeated].reverse().join('').includes(password);
  });
}

/**
 * Whether a new password is very common, compared without regard to case and
 * to spaces at the ends: it is on the list, one character repeated, a plain
 * run along the digits, the alphabet or the keyboard, forwards or backwards,
 * or one of our own words, or "password", with a simple ending. There is no
 * rule about capitals, digits or signs. The password stays in this process: it is never
 * logged and never sent anywhere.
 */
export function isCommonPassword(password: string): boolean {
  const compared = password.trim().toLowerCase();
  return new Set(compared).size <= 1 || COMMON_PASSWORDS.has(compared) || isPlainRun(compared)
    || OWN_WORD_WITH_SIMPLE_ENDING.test(compared) || PASSWORD_WORD.test(compared);
}
