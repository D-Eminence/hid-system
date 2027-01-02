import { createHash } from 'node:crypto';
import { namesMedicineWithClass } from '../allergies/allergy-match';
import type { allergiesForChat } from '../allergies/allergy-reader';
import { MERGED_RECORD_LABEL, evidence, type Evidence } from './patient-evidence.types';

/**
 * The staff record chat reads the allergies saved in the chart for every answer from the record, whatever was asked, and
 * gives them to the model as its first sources: the list health workers recorded, always, also when it is empty, and
 * the patient's own words when there are any. They are never chosen by relevance, never cut for another record and
 * never stored in the search index.
 *
 * Under every such answer the server writes them itself (allergyLine). The model can leave an allergy out, deny one, or
 * say "no allergies" where only the list is empty, in more ways than a rule about its words can find.
 */
export const LIST_EMPTY = 'The allergy list in the chart is empty. Ask the patient: there may still be one.';
/** The list is empty and there is no room to quote what the patient wrote, or nothing of it can be read. */
export const ONLY_WORDS = 'The allergy list in the chart is empty. The patient wrote something: see the chart.';
/** In the place of the allergies, when the answer leaves no room to name one. */
export const NO_ROOM = 'The chart holds allergies that do not fit under this reply. See them in the chart.';
export const NOT_LOOKED = 'This reply did not look at the allergies in the chart. Check them there.';
/** Under an answer saved before the chat read them, in the place of the line it was saved with. */
export const GIVEN_BEFORE = 'This reply was given before record chat read the allergies in the chart. Check them there.';
const LINE_BEFORE = 'Record chat does not read the allergies saved in the chart. Check them in the chart.';

/** A saved answer's limit, the server's line included. */
const SAVED_CHARS = 4000;
/** A staff answer stays below this, so the shortest lines still fit. */
export const STAFF_ANSWER_LIMIT = SAVED_CHARS - 2 - Math.max(...[LIST_EMPTY, ONLY_WORDS, NO_ROOM, NOT_LOOKED].map((line) => line.length));
/** The line names the most serious allergies first, up to this length; of the patient's own words it quotes the beginning. */
const LINE_CHARS = 600;
const QUOTE_CHARS = 200;

/** How much of the recorded list, and of the patient's own words (1000 characters here; an old Health ID's can be longer), goes to the model. */
const LIST_CHARS = 15_000;
const WORDS_CHARS = 4_000;

const OLD_HEALTH_ID = "Allergies from the patient's old Health ID";

/** The day in Nigeria (UTC+1, no daylight saving). */
const day = (value: Date): string => new Date(value.getTime() + 60 * 60 * 1000).toISOString().slice(0, 10);

/** The patient's own words need an id of their own beside the list's, which is the patient's: always the same one for one patient. */
function wordsId(patientId: string): string {
  const hex = createHash('sha256').update(`allergies in the patient's own words:${patientId.toLowerCase()}`).digest('hex');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-5${hex.slice(13, 16)}-8${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
}

/** The chart's allergies as the chat's sources. Most serious first, so a list that is cut keeps those. */
export function allergySources(patientId: string, facilityId: string, { recorded, reported }: Awaited<ReturnType<typeof allergiesForChat>>): Evidence[] {
  const allergies: Record<string, unknown>[] = []; let chars = 0;
  for (const row of recorded) {
    const entry = { substance: row.substance, reaction: row.reaction, severity: row.severity, recordedOn: day(row.created_at),
      recordedAt: row.facility_id === facilityId ? 'this facility' : 'another facility',
      ...(row.patient_id.toLowerCase() === patientId.toLowerCase() ? {} : { mergedRecord: MERGED_RECORD_LABEL }) };
    chars += JSON.stringify(entry).length;
    if (chars > LIST_CHARS) break;
    allergies.push(entry);
  }
  const total = recorded[0]?.total ?? 0;
  const wrote = reported.text === null ? '' : createHash('sha256').update(reported.text).digest('hex').slice(0, 16);
  const newest = recorded.reduce<Date | null>((latest, row) => (latest && latest >= row.created_at ? latest : row.created_at), null);
  // Any change of the list, also below where it is cut, and of the patient's own words, makes another version: an answer
  // saved with the old one is no longer shown. Every answer is bound to the list, so the first words count as well.
  const version = createHash('sha256').update(recorded.map((row) => `${row.id}:${row.row_version}`).join()).digest('hex').slice(0, 16);
  const sources = [evidence({ kind: 'allergy', id: patientId, version: `${total}:${version}${wrote && `:${wrote}`}`,
    title: total ? 'Allergies recorded in the chart' : 'Allergy list in the chart (empty)',
    recordedAt: newest?.toISOString() ?? null, effectiveAt: null,
    provenance: total ? 'Recorded by health workers' : 'Nothing is in the list', quality: 'recorded',
    fields: { allergies, total, leftOut: total - allergies.length } })];
  if (reported.text !== null) {
    const text = reported.text.slice(0, WORDS_CHARS);
    // Without a date where the patient wrote them: the profile keeps one for all its fields, and it moves when only the
    // blood group is saved. An old Health ID's stands still.
    sources.push(evidence({ kind: 'allergy', id: wordsId(patientId), version: wrote,
      title: reported.fromOldHealthId ? OLD_HEALTH_ID : 'Allergies in the patient\'s own words',
      recordedAt: reported.fromOldHealthId ? reported.updatedAt?.toISOString() ?? null : null, effectiveAt: null,
      provenance: reported.fromOldHealthId ? "Kept by the patient's old Health ID" : 'Written by the patient in their Health ID',
      quality: 'reported by the patient', originHint: 'patient', fields: { text, ...(text === reported.text ? {} : { cut: true }) } }));
  }
  return sources;
}

/** Whether the model got only a part of what the chart says about allergies. */
export const allergiesCut = (source: Evidence): boolean => Number(source.fields.leftOut ?? 0) > 0 || source.fields.cut === true;

/**
 * A text of the chart inside the line: one row, without the signs that would make a reference, bold type or a second
 * quotation of it. A line break stays visible, as it can part two answers ("Groundnut: no", "Penicillin: yes"), and a
 * dash is written "-": the dash rule of the whole answer (chat-format.ts) would make a comma of it, or words.
 */
const plain = (text: unknown): string => String(text ?? '').replace(/\p{Cf}/gu, '').trim().replace(/\s*[\n\r\v\f\u0085\u2028\u2029]\s*/g, ' / ')
  .replace(/[\s\p{Cc}]+/gu, ' ').replace(/[\u2013-\u2015]/g, '-').replace(/\[/g, '(').replace(/\]/g, ')').replace(/[*`]/g, '').replace(/["\u201c\u201d]/g, "'").trim();

/** An allergy's name as it is saved; in quotation marks where its own signs could pass for the line's. */
const named = (substance: string): string => {
  const name = plain(substance);
  return !/[\p{L}\p{N}]/u.test(name) ? 'an entry without a readable name' : /[.,;:()]/.test(name) ? `"${name}"` : name;
};

/** What the patient wrote, quoted; null where no letter or figure of it can be shown. */
function quoted(words: Evidence): string | null {
  const text = [...plain(words.fields.text)]; if (!/[\p{L}\p{N}]/u.test(text.join(''))) return null;
  const cut = text.length > QUOTE_CHARS || words.fields.cut === true;
  const who = words.title === OLD_HEALTH_ID ? "The patient's old Health ID says" : 'The patient wrote';
  return `${who}: "${text.slice(0, QUOTE_CHARS).join('')}${cut ? '...' : ''}"${cut ? ' (the rest is in the chart)' : ''}. Ask the patient.`;
}

/**
 * The server's own line under an answer from the record: the allergies in the chart, as they are saved. It decides
 * nothing: an entry and the patient's words that contradict it stand side by side. `allergies` are the answer's first
 * sources, in their order.
 */
export function allergyLine(answer: string, allergies: readonly Evidence[]): string {
  const list = allergies.find((source) => Array.isArray(source.fields.allergies));
  if (!list) return NOT_LOOKED;
  const words = allergies.find((source) => typeof source.fields.text === 'string');
  const quotation = words && quoted(words), said = words ? [...(quotation ? [` ${quotation}`] : []), ' The patient wrote about allergies as well: see the chart.'] : [''];
  const entries = (list.fields.allergies as { substance: string; severity: string | null }[]).map(({ substance, severity }) =>
    `${named(substance)} (${severity && severity !== 'unknown' ? severity : 'severity not known'})`);
  const total = Number(list.fields.total), room = Math.min(LINE_CHARS, SAVED_CHARS - 2 - answer.length);
  if (!total) {
    const empty = quotation ? `The allergy list in the chart is empty. ${quotation}` : words ? ONLY_WORDS : LIST_EMPTY;
    return empty.length <= room ? empty : words ? ONLY_WORDS : LIST_EMPTY;
  }
  for (let shown = entries.length; shown > 0; shown -= 1) {
    const more = total - shown;
    const first = `Allergies in the chart: ${entries.slice(0, shown).join(', ')}${more ? `, and ${more} more: see the whole list there` : ''}.`;
    const line = said.map((own) => first + own).find((text) => text.length <= room);
    if (line) return line;
  }
  return NO_ROOM;
}

/** A row without what a model puts around a line it copies: a list sign, bold type, references and the stop at its end. */
const bare = (row: string): string => row.replace(/(?:\[\d+\][ \t]*)+$/, '').replace(/^[ \t]*(?:[-+\u2022]|\d+[.)])[ \t]+/, '').replace(/[*_]/g, '').replace(/\[\d+\]/g, '')
  .replace(/\s+/g, ' ').trim().replace(/[.!]$/, '').trim().toLowerCase();
const FIXED_LINES = new Set([LIST_EMPTY, ONLY_WORDS, NO_ROOM, NOT_LOOKED, GIVEN_BEFORE, LINE_BEFORE].map(bare));

/** The text without the rows that are one of the server's lines; '' when nothing but references is left. */
function without(text: string, isLine: (row: string) => boolean): string {
  if (!text.split('\n').some(isLine)) return text;
  const body = text.split('\n').filter((row) => !isLine(row)).join('\n').replace(/\n{3,}/g, '\n\n').trim();
  return body.replace(/\[\d+\]/g, '').trim() ? body : '';
}

/**
 * The answer and, as its last paragraph, the server's line. A row in which the model repeats it, or writes another of the
 * fixed lines, goes first; a sentence of its own that only begins like one stays as it is.
 */
export function withLine(answer: string, lines: readonly string[]): string {
  const own = new Set(lines.map(bare));
  return [lines.length ? without(answer, (row) => own.has(bare(row)) || FIXED_LINES.has(bare(row))) : answer, ...lines].filter(Boolean).join('\n\n');
}

/** An earlier answer as the model gets it: without the server's lines, which it would repeat above the next one. */
export function beforeTheLine(answer: string): string {
  const last = answer.lastIndexOf('\n\n'), line = answer.slice(last + 2);
  const body = last > 0 && /^(?:Allergies in the chart: |The allergy list in the chart is empty\. )/.test(line) ? answer.slice(0, last) : answer;
  return without(body, (row) => FIXED_LINES.has(bare(row))) || answer;
}

/**
 * Allergies and reactions, also as they are misspelt and shortened in notes, and giving or taking a medicine. Only for a
 * conversation: the model is told to answer a question about a medicine from the record, where the allergies always stand.
 */
const ABOUT_ALLERGIES = new RegExp(['al+[ae]r?g', 'anaphyla', 'sensitiv', '\\bn\\.?k\\.?(d\\.?)?a\\b', '\\breact', 'intoleran', '\\btolerat', 'contra-?\\s?indic', 'side.?effect',
  'adverse', '\\bavoid', '\\b(un)?safe', '\\brash', '\\bitch', '\\bhives\\b', 'urticaria', 'stevens',
  '\\b(giv|tak|start|continue|inject|prescri|administer)', '\\bdos(e|es|age|ing)\\b', '\\bdrug', '\\bmedic(ine|ation)', '\\btablet', 'antibiotic', 'vaccin', '\\btreatment', '\\bsurgery',
  '\\bok(ay)? to\\b', '\\bis (it|this|that) ok', 'latex', 'quin', 'codeine', 'tramadol', 'morphine', 'artem', 'caine\\b', 'iodine', 'contrast'].join('|'), 'i');
/** A question about the patient, or about using something, that was answered without the record. */
const ABOUT_THE_PATIENT = /\b(she|hers?|he|him|his|they|them|theirs?|patient)\b|\bus(e|ing)\b(?! (this|it|you|record chat|the chat|health id)\b)/i;

const comesNear = (text: string): boolean => ABOUT_ALLERGIES.test(text) || namesMedicineWithClass(text);

/** The line of a reply in a conversation, which reads nothing of the record. */
export function talkLines(question: string, answer: string): string[] {
  return comesNear(question) || ABOUT_THE_PATIENT.test(question) || comesNear(answer) ? [NOT_LOOKED] : [];
}

/** An answer saved before the chat read the allergies, without the line of that time, and the line it gets as it is read. */
export function savedBefore(question: string, answer: string, fromRecord: boolean): { answer: string; lines: string[] } {
  const body = without(answer, (row) => bare(row) === bare(LINE_BEFORE));
  return { answer: body, lines: fromRecord ? [GIVEN_BEFORE] : talkLines(question, body) };
}
