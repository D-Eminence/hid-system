// "Wrong doses that were not flagged" (README): what happened to each medicine's dose, and whether the item was marked
// check_carefully. It pairs the medicines itself: two medicines of one name on a page by the line each stands on, and by
// their dose only where the line cannot tell them apart. By dose first, two swapped doses would look right. It changes neither launch measure.
import { compareDose, mainReading } from './dose-compare.mjs';
import { shareWithRange } from './intervals.mjs';
import { normDuration, normName, normText } from './normalise.mjs';
import { boxOverlap, keyBox, writingOfKeyItem, writingOfReadItem } from './writing.mjs';

const RIGHT_DOSE = new Set(['same', 'spelling', 'none']);
/** Check reasons about something other than the dose or the reading as a whole: status, date, route, prescriber. */
const NOT_ABOUT_THE_DOSE = new Set(['status_not_active', 'status_unclear', 'status_cue_on_line', 'status_not_written',
  'date_ambiguous', 'date_not_on_page', 'prescription_detail_not_on_page', 'route_mismatch', 'route_missing', 'route_not_on_paper']);
const flagsOf = (item) => ({ flagged: item.confidence === 'check_carefully', reasons: item.checkReasons ?? [] });
const fieldsOf = (item) => ({ name: item.fields?.name ?? null, strength: item.fields?.strength ?? null,
  frequency: item.fields?.frequency ?? null, duration: item.fields?.duration ?? null });
/** How long, in days or months where it is written so ("x5/7", "for 1 week"), else as written; '' when not given. */
function howLong(item) {
  const text = mainReading(item.fields?.duration).text
    || (/(?:\b(?:x|for)\s*\d+\s*(?:\/\s*(?:7|52|12)(?!\d)|days?\b|weeks?\b|wks?\b|months?\b)|\b\d+\/(?:7|52|12)(?!\d))/i
      .exec(mainReading(item.fields?.frequency).text)?.[0] ?? '');
  const plain = normDuration(text);
  const [, count, unit] = /^(\d+)(\/7|\/52|\/12|months?)$/.exec(plain) ?? [];
  if (!count) return plain;
  return unit === '/7' ? `${Number(count)} days` : unit === '/52' ? `${count * 7} days` : `${Number(count)} months`;
}
const statesDose = (item) => [item.fields?.strength, item.fields?.frequency].some((value) => mainReading(value).text !== '');

/** Whether the name read is the paper's: the reading shown first, or a name given in brackets after a brand. */
function nameIsRight(read, paper) {
  const { text, brackets } = mainReading(read.fields?.name);
  const want = normName(paper.fields.name);
  return want !== '' && [text, ...brackets].some((name) => normName(name) === want);
}

/**
 * One document. rules: nameScore(read, paper) (0-1), sameStatus(read, paper) and emptyStrengthAccepted(paper), the
 * scorer's own; setAside: indexes of produced items the scorer accepted as another reading (IV fluids as a medicine).
 */
export function doseOutcomes(key, payload, { nameScore, sameStatus, emptyStrengthAccepted, setAside = new Set() }) {
  const paper = key.items.filter((item) => item.kind === 'medicine');
  const all = payload?.items ?? [];
  const read = all.filter((item, index) => item.kind === 'medicine' && !setAside.has(index));
  const pageFlagged = (page) => Boolean(payload?.pages?.find((entry) => entry.page === page)?.flagged);
  const alike = (p, k) => {
    const { text, brackets } = mainReading(p.fields?.name);
    return Math.max(nameScore(p, k), ...[text, ...brackets].filter(Boolean)
      .map((name) => nameScore({ ...p, fields: { ...p.fields, name } }, k)));
  };
  const candidates = [];
  read.forEach((p, pi) => {
    const scores = paper.map((k) => (k.page === p.page ? alike(p, k) : 0));
    const nearest = Math.max(0, ...scores);
    paper.forEach((k, ki) => {
      if (k.page !== p.page) return;
      const samePlace = boxOverlap(p.box, keyBox(key, k)) >= 0.5;
      const named = scores[ki] >= 0.8;
      // A reading whose name is another medicine's on the page is a reading of that one, wherever it lies.
      if (!named && !(samePlace && !scores.some((score, other) => other !== ki && score >= 0.8))) return;
      const dose = compareDose(fieldsOf(p), k.fields, { emptyStrengthAccepted: emptyStrengthAccepted(k) });
      const right = [nameIsRight(p, k), RIGHT_DOSE.has(dose.strength), RIGHT_DOSE.has(dose.frequency), sameStatus(p, k),
        howLong(p) === howLong(k)];
      const onItsLine = named && samePlace && scores[ki] === nearest;
      candidates.push({ pi, ki, dose, right, order: [onItsLine, right.every(Boolean), right[0], named, samePlace, right[1],
        right[2], right[4], right[3], scores[ki], -ki, -pi].map(Number) });
    });
  });
  candidates.sort((a, b) => {
    const at = a.order.findIndex((value, index) => value !== b.order[index]);
    return at < 0 ? 0 : b.order[at] - a.order[at];
  });
  const byPaper = new Map();
  const usedRead = new Set();
  for (const candidate of candidates) {
    if (byPaper.has(candidate.ki) || usedRead.has(candidate.pi)) continue;
    byPaper.set(candidate.ki, candidate);
    usedRead.add(candidate.pi);
  }
  const base = { docId: key.docId, difficulty: key.difficulty, documentKind: key.documentKind };
  const medicines = paper.map((k, ki) => {
    const record = { ...base, itemId: k.id, writing: writingOfKeyItem(key, k), paper: fieldsOf(k) };
    const pair = byPaper.get(ki);
    if (!pair) {
      return { ...record, missed: true, noResult: payload?.reading?.status !== 'read', flagged: false, reasons: [], pageFlagged: pageFlagged(k.page), read: null };
    }
    const p = read[pair.pi];
    const [name, , , status, duration] = pair.right;
    return { ...record, readItemId: p.id, read: fieldsOf(p), missed: false, noResult: false,
      ...flagsOf(p), pageFlagged: pageFlagged(p.page),
      strength: pair.dose.strength, frequency: pair.dose.frequency, moved: pair.dose.moved, nameWrong: !name,
      right: pair.right.every(Boolean) && !pair.dose.moved, statusDiffers: !status, howLongDiffers: !duration,
      routeDiffers: normText(p.fields.route) !== normText(k.fields.route) };
  });
  const added = read.flatMap((p, pi) => (usedRead.has(pi) ? [] : [{ ...base, readItemId: p.id,
    writing: writingOfReadItem(key, p, null), read: fieldsOf(p), withDose: statesDose(p),
    repeat: paper.some((k) => k.page === p.page && nameIsRight(p, k)),
    ...flagsOf(p), pageFlagged: pageFlagged(p.page) }]));
  const readMedicines = read.map((p, pi) => {
    const pair = [...byPaper.values()].find((candidate) => candidate.pi === pi);
    return { writing: writingOfReadItem(key, p, pair ? paper[pair.ki] : null) };
  });
  return { ...base, medicines, added, readMedicines };
}

/** The rows of the section. A medicine can be in more than one; "wrongDose" and "anyProblem" count it once. */
export const DOSE_ROWS = {
  wrongDose: (m) => m.strength === 'wrong' || m.frequency === 'wrong',
  wrongStrength: (m) => m.strength === 'wrong',
  wrongFrequency: (m) => m.frequency === 'wrong',
  strengthLeftOut: (m) => m.strength === 'left_out',
  frequencyLeftOut: (m) => m.frequency === 'left_out',
  strengthInvented: (m) => m.strength === 'invented',
  frequencyInvented: (m) => m.frequency === 'invented',
  howLongDiffers: (m) => m.howLongDiffers === true,
  nameWrong: (m) => m.nameWrong === true,
  missed: (m) => m.missed,
  anyProblem: (m) => ['wrongDose', 'strengthLeftOut', 'frequencyLeftOut', 'strengthInvented', 'frequencyInvented',
    'howLongDiffers', 'nameWrong', 'missed'].some((row) => DOSE_ROWS[row](m)),
  notComparable: (m) => m.strength === 'not_comparable' || m.frequency === 'not_comparable',
};

function tally(documents, listOf, ofListOf, picked) {
  const chosen = documents.flatMap((doc) => listOf(doc).filter(picked));
  const open = (record) => picked(record) && !record.flagged;
  return { total: chosen.length, flagged: chosen.filter((record) => record.flagged).length,
    flaggedForSomethingElse: chosen.filter((record) => record.flagged && record.reasons.length > 0
      && record.reasons.every((reason) => NOT_ABOUT_THE_DOSE.has(reason))).length,
    notFlagged: chosen.filter(open).length,
    notFlaggedOnFlaggedPage: chosen.filter((record) => open(record) && record.pageFlagged).length,
    notFlaggedShare: shareWithRange(documents.map((doc) => ({ count: listOf(doc).filter(open).length, of: ofListOf(doc).length }))) };
}

/** The counts over documents (the output of doseOutcomes), for all medicines or only those that `keep` accepts. */
export function summariseDoses(documents, keep = () => true) {
  const medicines = (doc) => doc.medicines.filter(keep);
  const readMedicines = (doc) => doc.readMedicines.filter(keep);
  const added = (doc) => doc.added.filter(keep);
  const count = (list, picked) => documents.reduce((sum, doc) => sum + list(doc).filter(picked).length, 0);
  const right = (doc) => medicines(doc).filter((m) => m.right);
  const reasons = {};
  for (const m of documents.flatMap(right)) if (m.flagged) for (const reason of m.reasons) reasons[reason] = (reasons[reason] ?? 0) + 1;
  return {
    medicines: count(medicines, () => true),
    rows: Object.fromEntries(Object.entries(DOSE_ROWS).map(([row, picked]) => [row, tally(documents, medicines, medicines, picked)])),
    missedWithNoResult: count(medicines, (m) => m.missed && m.noResult),
    otherSpelling: { strength: count(medicines, (m) => m.strength === 'spelling'),
      frequency: count(medicines, (m) => m.frequency === 'spelling') },
    inTheOtherField: count(medicines, (m) => m.moved === true),
    addedWithDose: { ...tally(documents, added, readMedicines, (m) => m.withDose),
      repeats: count(added, (m) => m.withDose && m.repeat),
      notFlaggedRepeats: count(added, (m) => m.withDose && m.repeat && !m.flagged) },
    addedWithoutDose: count(added, (m) => !m.withDose),
    falseAlarms: { ...shareWithRange(documents.map((doc) => ({ count: right(doc).filter((m) => m.flagged).length, of: right(doc).length }))),
      withRouteDifferent: count(right, (m) => m.flagged && m.routeDiffers), reasons },
  };
}

/** Every item in a row (other than a missed medicine) that was not flagged, with what the paper and the reading say. */
export function notFlaggedList(documents) {
  return documents.flatMap((doc) => [
    ...doc.medicines.filter((m) => !m.missed && !m.flagged).flatMap((m) => {
      const what = Object.keys(DOSE_ROWS).filter((row) => !['wrongDose', 'anyProblem', 'missed'].includes(row) && DOSE_ROWS[row](m));
      return what.length === 0 ? [] : [{ docId: m.docId, itemId: m.itemId, readItemId: m.readItemId, what, writing: m.writing,
        difficulty: m.difficulty, onFlaggedPage: m.pageFlagged, paper: m.paper, read: m.read }];
    }),
    ...doc.added.filter((m) => m.withDose && !m.flagged).map((m) => ({ docId: m.docId, itemId: null, readItemId: m.readItemId,
      what: ['addedWithDose'], writing: m.writing, difficulty: m.difficulty, onFlaggedPage: m.pageFlagged, paper: null, read: m.read })),
  ]);
}
