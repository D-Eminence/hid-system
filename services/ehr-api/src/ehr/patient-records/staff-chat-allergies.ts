import { namesMedicineWithClass } from '../allergies/allergy-match';

/**
 * The staff record chat reads the allergies of an old Health ID's profile, not those saved in the chart since (recorded
 * by a health worker, or by the patient). An answer would look complete without them, so the server adds this line
 * itself; the model is told never to say that there are none.
 */
export const ALLERGIES_NOT_READ = 'Record chat does not read the allergies saved in the chart. Check them in the chart.';

/** A staff answer stays below this, so the line still fits the 4000-character limit of a saved answer. */
export const STAFF_ANSWER_LIMIT = 4000 - ALLERGIES_NOT_READ.length - 2;

/**
 * Allergies and reactions, also as they are misspelt and shortened in notes, and giving or taking a medicine. Only for a
 * conversation: the model is told to answer a question about a medicine from the record, where the line always stands.
 */
const ABOUT_ALLERGIES = new RegExp(['al+[ae]r?g', 'anaphyla', 'sensitiv', '\\bn\\.?k\\.?(d\\.?)?a\\b', '\\breact', 'intoleran', '\\btolerat', 'contra-?\\s?indic', 'side.?effect',
  'adverse', '\\bavoid', '\\b(un)?safe', '\\brash', '\\bitch', '\\bhives\\b', 'urticaria', 'stevens',
  '\\b(giv|tak|start|continue|inject|prescri|administer)', '\\bdos(e|es|age|ing)\\b', '\\bdrug', '\\bmedic(ine|ation)', '\\btablet', 'antibiotic', 'vaccin', '\\btreatment', '\\bsurgery',
  '\\bok(ay)? to\\b', '\\bis (it|this|that) ok'].join('|'), 'i');

const comesNear = (text: string): boolean => ABOUT_ALLERGIES.test(text) || namesMedicineWithClass(text);

/**
 * The line of a staff answer: on every answer from the record, whatever was asked ("Can I give her penicillin?" names no
 * allergy), and in a conversation wherever the question or the reply comes near allergies or medicines.
 */
export function staffLines(question: string, answer: string, fromRecord: boolean): string[] {
  return fromRecord || comesNear(question) || comesNear(answer) ? [ALLERGIES_NOT_READ] : [];
}
