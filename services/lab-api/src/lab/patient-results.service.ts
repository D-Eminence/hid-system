import { Injectable } from '@nestjs/common';
import { IdentityApiClient,IdentityApiProblem } from '@hid/api-client';
import { AuditService } from '../audit/audit.service';
import { LabWorkloadIdentityService } from '../auth/lab-workload-identity.service';
import { getEnvironment } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { DomainProblem } from '../common/problem';
import type { PoolClient } from 'pg';
import { requireRequestContext } from '../common/request-context';
import type { HidRequest } from '../common/request-context';
import { chartRecordIds, mergedReadDetails, queryChartRecords } from '../common/patient-record-ids';

/*
 * Staff chat and the chart's recent results: every released current version,
 * with the correction reason. ID-8b (0175): the chart patient's results and,
 * while a merge links a record to it, that record's too (the chart's record
 * ids, identity.patient_record_ids, called once, from the materialized `chart`
 * CTE; lab.context_allows still decides every row). Each row answers
 * `fromMergedRecord` (its patient is not the chart's) and, for the audit row
 * only, `patientId`; readStaff answers neither patientId nor any other id of
 * the linked record. $1 the chart patient, $2 the cursor.
 */
export const STAFF_LAB_QUERY = `with chart as materialized (select ${chartRecordIds(1)} as record_ids)
 select r.id, r.current_version::text||':'||rel.id::text version,t.name title,
 rel.released_at as "recordedAt",s.collected_at as "effectiveAt",
 jsonb_build_object('test',t.name,'codeSystem',t.code_system,'code',t.code,
 'specimen',s.specimen_type,'resultType',v.result_type,'numericValue',v.numeric_value::text,
 'textValue',v.text_value,'unit',v.unit,'referenceRange',v.reference_range,'recordedFlag',v.abnormal_flag,
 'revisionKind',v.revision_kind,'correctionReason',v.correction_reason,
 'collectedAt',s.collected_at,'releasedAt',rel.released_at,'verification','exact-version manually verified and released') fields,
 r.patient_id::text as "patientId",r.patient_id<>(select chart.record_ids[1] from chart) as "fromMergedRecord"
 from lab.results r join lab.result_revisions v on v.result_id=r.id and v.version=r.current_version
 and v.patient_id=r.patient_id and v.facility_id=r.facility_id
 join lab.result_releases rel on rel.result_id=r.id and rel.result_version=r.current_version
 and rel.patient_id=r.patient_id and rel.facility_id=r.facility_id
 join lab.result_verifications ver on ver.id=rel.verification_id and ver.result_id=r.id and ver.result_version=r.current_version
 and ver.patient_id=r.patient_id and ver.facility_id=r.facility_id
 join lab.test_executions e on e.id=r.execution_id and e.patient_id=r.patient_id and e.facility_id=r.facility_id
 join lab.work_item_requested_tests t on t.id=e.requested_test_id and t.patient_id=r.patient_id and t.facility_id=r.facility_id
 join lab.specimens s on s.id=e.specimen_id and s.patient_id=r.patient_id and s.facility_id=r.facility_id
 where r.patient_id=any((select chart.record_ids from chart)::uuid[]) and r.id::text>$2 and not exists(select 1 from lab.result_invalidations i
 where i.result_id=r.id and i.result_version=r.current_version and i.patient_id=r.patient_id)
 order by r.id::text limit 201`;

/** A row of STAFF_LAB_QUERY; `patientId` is read for the audit row and never answered. */
interface StaffLabRow { id:string; version:string; title:string; recordedAt:string; effectiveAt:string|null;
  fields:Record<string,unknown>; patientId:string; fromMergedRecord:boolean }

/*
 * Sensitive tests (S4), left out of the patient's own chat until a clinician
 * has discussed them. A constant default list for Ola to approve; it matches
 * the test pattern of ehr-api's patient-evidence.policy.ts, which filters the
 * same names again. No value from a request is interpolated.
 * SENSITIVE_LOINC_CODES (identical to ehr-api's) are left out when the code
 * system is LOINC, whatever the name: HIV 1+2 Ab/Ag and HIV 1 Ab, HIV 1 RNA
 * viral load, CD4 count, HBsAg, HCV Ab, hCG, PSA, AFP, CEA and CA-125. The
 * code system is LOINC by name or URL, or by its OID (LOINC_SYSTEM_SQL_PATTERN,
 * identical to ehr-api's).
 *
 * SENSITIVE_TEST_INITIALISMS, dottedInitialism and initialismForm are
 * ehr-api's, letter for letter (SGBV, GBV and GNID joined in Ola's fourth
 * list, #258, 27 Nov 2026): each initialism is also matched however its
 * letters are set apart, by dots, hyphens, spaces or any other mark, or by
 * nothing ("R.V.S.", "C.D.4", "H-I-V"), then digits only ("H.I.V1"), so "Hb
 * value" is not read as H-B-V. Only the plain fragments take letters after
 * them ("HIVAb"). Where a name has two or more parts, any marks or none may
 * set them apart ('[^a-z0-9]*'). The list is in ehr-api's order: the
 * fragments ehr-api also reads in a diagnosis's name, the initialism forms,
 * then the fragments it reads in test names only. So both services build one
 * pattern string: patient-results.query.spec.ts checks it is ehr-api's
 * string, and it and ehr-api's patient-evidence.query.spec.ts pin the same
 * sha256. Like ehr-api's, the fragments use only syntax that means the same
 * in PostgreSQL and JavaScript, {m,n} and one look-ahead, (?!ydophila),
 * included, and only ASCII but the accented letters and combining marks of
 * kanjamau and kogboogun (anyAccents), written in both cases so PostgreSQL
 * reads them as JavaScript does under any collation.
 */
export const SENSITIVE_TEST_INITIALISMS=[
  'hiv','aids','rvs','rvst','cd4','vl','hbv','hcv','hsv','hpv','vdrl','rpr','tpha','sti','std','hcg','bhcg','upt',
  'psa','afp','cea','phq','brca','pmtct','gbv','sgbv','gnid',
] as const;
/** An initialism with any run of marks that are not letters or digits, or none, between its letters: 'rvs' gives 'r[^a-z0-9]*v[^a-z0-9]*s'. */
export const dottedInitialism=(letters:string):string=>[...letters].join('[^a-z0-9]*');
/**
 * dottedInitialism, then digits only: 'hiv' gives 'h[^a-z0-9]*i[^a-z0-9]*v[0-9]*'. An initialism that ends in a digit
 * takes no more ('cd4' gives 'c[^a-z0-9]*d[^a-z0-9]*4'), so CD40, CD44 and CD45 are shown (ehr-api's rule, Ola's call
 * on Rahman's review of #347).
 */
export const initialismForm=(letters:string):string=>`${dottedInitialism(letters)}${/[0-9]$/.test(letters)?'':'[0-9]*'}`;
/**
 * ehr-api's oneLetterTypos, letter for letter (Ola's calls for round 2 of her list of 7 Dec 2026, #258, 7496653943):
 * every spelling one letter away from a word, as a whole word (a letter left out, changed or added, or two different
 * letters side by side swapped: "Epatitis", "Hepaitis", "Gentotype", "Genotpe").
 */
export const oneLetterTypos=(word:string):string=>{
  const forms:string[]=[];
  for(let i=0;i<=word.length;i++){
    forms.push(`${word.slice(0,i)}[a-z]${word.slice(i)}`);
    if(i<word.length)forms.push(`${word.slice(0,i)}[a-z]?${word.slice(i+1)}`);
    if(i<word.length-1&&word[i]!==word[i+1])forms.push(`${word.slice(0,i)}${word[i+1]}${word[i]}${word.slice(i+2)}`);
  }
  return `(?:${forms.join('|')})`;
};
/*
 * ehr-api's table of accented letters, letter for letter: each character from U+0080 to U+FFFF whose canonical
 * decomposition (NFD) is the letter, in either case, then at least one accent or tone mark and nothing else (so not
 * the Kelvin sign, a plain "K" in NFD; the Hausa hooked k, a letter of its own, is read in kanjamau only, below), both
 * cases written out so PostgreSQL reads them alike under any collation.
 */
const ACCENTED_FORMS:Readonly<Record<string,string>>={
  a:'\u00c0-\u00c5\u00e0-\u00e5\u0100-\u0105\u01cd\u01ce\u01de-\u01e1\u01fa\u01fb\u0200-\u0203\u0226\u0227\u1e00\u1e01\u1ea0-\u1eb7\u212b',
  b:'\u1e02-\u1e07',
  g:'\u011c-\u0123\u01e6\u01e7\u01f4\u01f5\u1e20\u1e21',
  j:'\u0134\u0135\u01f0',
  k:'\u0136\u0137\u01e8\u01e9\u1e30-\u1e35',
  m:'\u1e3e-\u1e43',
  n:'\u00d1\u00f1\u0143-\u0148\u01f8\u01f9\u1e44-\u1e4b',
  o:'\u00d2-\u00d6\u00f2-\u00f6\u014c-\u0151\u01a0\u01a1\u01d1\u01d2\u01ea-\u01ed\u020c-\u020f\u022a-\u0231\u1e4c-\u1e53\u1ecc-\u1ee3',
  u:'\u00d9-\u00dc\u00f9-\u00fc\u0168-\u0173\u01af\u01b0\u01d3-\u01dc\u0214-\u0217\u1e72-\u1e7b\u1ee4-\u1ef1',
};
/**
 * ehr-api's anyAccents: each letter or an accented form of it, then any run of combining marks (U+0300 to U+036F but
 * U+0345, which JavaScript reads as a capital iota when case is ignored and PostgreSQL under a C collation does not),
 * with `between`, if given, between the letters (kogboogun split by spaces or hyphens; Ola's call 4 for round 3).
 */
export const anyAccents=(word:string,between=''):string=>[...word].map(letter=>`[${letter}${ACCENTED_FORMS[letter]??''}][\u0300-\u0344\u0346-\u036f]*`).join(between);
/**
 * ehr-api's test-only initialisms, letter for letter (Ola's list of 7 Dec 2026, #258, 7496653943): RVD, RVT, HEI,
 * HBsAg and HTC in every form ("R.V.D.", "H.E.I.", "H.B.s.Ag", "H B S Ag", "H.T.C"), at the end of the pattern as in
 * ehr-api.
 */
export const SENSITIVE_TEST_ONLY_INITIALISMS=['rvd','rvt','hei','hbsag','htc'] as const;
/** ehr-api's antenatal visit, letter for letter: before a panel's word, the antenatal panel; before "booking", the booking visit. */
const ANTENATAL='(?:(?:ante|pre)[^a-z0-9]*natal|anc|booking|obstetric[a-z]*)(?:[^a-z0-9]+(?:[a-z0-9]+[^a-z0-9]+){0,3})?';
/**
 * ehr-api's pregnancy words, letter for letter (Ola's call 2 for round 3, #258, 8 Dec 2026): the antenatal booking
 * visit and "preg", pregnan... and its misspellings. They stay in their places in the list below, so the test pattern
 * reads them as before; a reference range is read without them (SENSITIVE_RANGE_SQL_PATTERN), so a pregnancy row in an
 * Hb, TSH or prolactin range no longer leaves the result out, while HIV, hepatitis and the list's other words in a range
 * still do. The antenatal panel (it includes the HIV, hepatitis B and syphilis tests; the review of round 3) and the
 * names of the pregnancy tests ("pregnancy test" itself, below; hCG, UPT, QhCG, Gravindex, urine PT, NIPT, PAPP-A) are
 * not in the group, so a range that names one still leaves the result out. hCG's own cut-off written with pregnancy
 * words alone ("Not pregnant: < 5 mIU/mL") is shown, as a prolactin row is: Ola is to decide on it.
 */
export const SENSITIVE_PREGNANCY_FRAGMENTS=[`${ANTENATAL}booking`,'preg','pregnan[a-z]*','pr[ae]g?n?[ae]n?cy[a-z]*'] as const;
const [ANTENATAL_BOOKING,...PREGNANCY_TEST_WORDS]=SENSITIVE_PREGNANCY_FRAGMENTS;
/** ehr-api's "Determined" before a kit's result, letter for letter: "result(s)" or the first test or line may come between. */
const DETERMINED_RESULT='determined[^a-z0-9]*(?:(?:results?|(?:1st|first)[^a-z0-9]*(?:line|tests?))[^a-z0-9]*)?';
const SENSITIVE_TEST_LIST:readonly string[]=[
  // "Anti" or "rapid" glued to HIV or HCV, and a kit's name glued to HIV, each by name: never '[a-z]*hiv' ("Archive").
  '(?:anti|rapid)?hiv[a-z0-9]*','(?:unigold|statpak|oraquick|determine)hiv[a-z0-9]*','aids','rvs','retro[^a-z0-9]*vir[a-z]*',
  // CD4 with letters after it ("CD4count"), never a digit ("CD45" is another marker).
  'cd[^a-z0-9]*4(?:[a-z][a-z0-9]*)?','viral[^a-z0-9]*loa?ds?',
  'hepatit[a-z]*','hbsag','hbe[^a-z0-9]*ag','anti[^a-z0-9]*hbc','hbc[^a-z0-9]*ab','hbv[a-z]*','(?:anti|rapid)?hcv[a-z]*',
  // 'chlam' is not read in "Chlamydophila", a cause of pneumonia ('(?!ydophila)' looks ahead, the same in SQL and JS).
  'syph[a-z]*','vdrls?','rprs?','tphas?','treponem[a-z]*','chlam(?!ydophila)[a-z]*','gonor[a-z]*','gonococc[a-z]*',
  'herpes','hsv[a-z0-9]*','trich?omon[a-z]*','stis?','stds?',
  '(?:beta|b|urine|serum)?hcgs?','upts?',
  '[ft]?psas?','afps?','ceas?','ca[^a-z0-9]*125','ca[^a-z0-9]*19[^a-z0-9]*9','ca[^a-z0-9]*15[^a-z0-9]*3','tumou?r[^a-z0-9]*markers?',
  // Pap smear: a Pap or Paps smear or test with any marks or none between ("Paps smear"), Papanicolaou, and "Pap" alone
  // (Ola's fifth list). "Paps" alone is a test word only (below; Ola's fourth list).
  'biops[a-z]*','histolog[a-z]*','histopath[a-z]*','cytolog[a-z]*','paps?[^a-z0-9]*(?:smears?|tests?)','papanicolaou[a-z]*',
  'pap',
  'karyotyp[a-z]*','brca[0-9]*s?','genetic[a-z]*','genotyp[a-z]*',
  'phq[^a-z0-9]*[0-9]*','gad[^a-z0-9]*[27]','psych[a-z]*',
  // GAD only as the anxiety scales GAD-2 and GAD-7 ("G.A.D.-7"); "GAD", "GAD65" and "Anti-GAD65 antibody" stay shown.
  'g[^a-z0-9]*a[^a-z0-9]*d[^a-z0-9]*[27]',
  'vls?','hb[^a-z0-9]*electrophoresis','ha?emoglobin[^a-z0-9]*electrophoresis',
  'prostate[^a-z0-9]*specific','[a-z]*fetoprotein','carcino[^a-z0-9]*embryonic','cancer[^a-z0-9]*(?:ag|antigen|screen[a-z]*)',
  'chorionic','choriogonadotrop[a-z]*','human[^a-z0-9]*immuno[^a-z0-9]*deficiency',
  // Hep A to Hep E, with any marks or none ("Hep A", "Hep-B", "HepC", "Hep. B s Ag").
  'hep[^a-z0-9]*[abcde](?:[^a-z0-9]*[sec])?(?:[^a-z0-9]*a[gb])?',
  'hbs[^a-z0-9]*ag',
  // HIV rapid-test kits named alone (Determine, Uni-Gold and Stat-Pak: Nigeria's serial HIV algorithm; OraQuick:
  // self-testing). A facility's own test (0165) is hidden by its name only. "Determine" is the kit as a whole word, or
  // run on into anything else ("Determine1/2", "DetermineHBsAg", "DetermineHepB", "DetermineTBLAM", "DetermineR"), but
  // for the everyday "determined", "determinedly" and "determines" (Ola's call 3 for round 2, #258, 7496653943, and the
  // review of round 2; "Determiner" reads as "DetermineR", the safe side); and "Determined" before a result (reactive,
  // non-reactive, NR, R, +ve or -ve) is the kit written with a d. Ola's call 1 for round 3 (#258) adds the kit's other
  // results and test words after "Determined" (positive, neg, P, N, weakly reactive, invalid, indeterminate; 1/2, 1&2,
  // I/II, test, kit, RDT, rapid, screening), as round 1 hid them. The review of round 3 added "result(s)" or the first
  // test or line between "Determined" and the result, "+" and the kit's lines as results, and Ag/Ab, Combo, TP, Early
  // Detect, finger prick, strip, cassette and 4th gen as test words ("Determined result: positive", "Determined: +",
  // "Determined Ag/Ab Combo"). An everyday "determined" before one of those words is hidden too ("Not determined; test
  // repeated", "Not determined (N/A)"), the safe side Ola accepts. ehr-api's comment says how each part reads. The
  // parts of the others may be set apart by any marks or none ("Uni.Gold", "Stat Pack").
  'determine(?:[a-ce-qt-z0-9][a-z0-9]*|r[a-z0-9]*|s[a-z0-9]+|d(?:[a-km-z0-9][a-z0-9]*|l(?:[a-xz0-9][a-z0-9]*|y[a-z0-9]+)?))?',
  `${DETERMINED_RESULT}(?:non[^a-z0-9]*)?(?:reactive|n?r|ve)`,
  `${DETERMINED_RESULT}(?:(?:weak(?:ly)?|strong(?:ly)?)[^a-z0-9]*)?(?:pos(?:itive)?|neg(?:ative)?|p|n|reactive|invalid|indeterminate|[+]`
    +'|(?:faint|1|2|one|two)[^a-z0-9]*lines?)',
  'determined[^a-z0-9]*(?:1[^a-z0-9]*(?:2|&[^a-z0-9]*2)|i+[^a-z0-9]*i+|tests?|kits?|rdts?|rapid|screen[a-z]*|ag[^a-z0-9]*ab|combo|tp'
    +'|early[^a-z0-9]*detect|finger[^a-z0-9]*pricks?|strips?|cassettes?|(?:4th|fourth)[^a-z0-9]*gen[a-z]*)',
  'uni[^a-z0-9]*gold','stat[^a-z0-9]*pac?k','ora[^a-z0-9]*quick',
  // Names that were missed (Ola, #258, 27 Nov 2026): hepatitis B markers; syphilis, CT/NG and HPV; cancer pathology
  // and tumour markers written out; HIV programme tests; panels, drug screens and paternity tests.
  'hbs[^a-z0-9]*ab','anti[^a-z0-9]*hbs','hbe[^a-z0-9]*ab','anti[^a-z0-9]*hbe','hbc[^a-z0-9]*igm','hbc[^a-z0-9]*ag',
  // TP-PA takes only a space, dot or hyphen, so "TP & PA" and "TP/PA" (two tests side by side) are shown.
  'tppas?','tp[ .-]?pa','t[^a-z0-9]*pallidum','fta[^a-z0-9]*abs','ct[^a-z0-9]*(?:ng|gc)','(?:ng|gc)[^a-z0-9]*ct',
  'hpv[a-z0-9]*',
  'fnac?s?','ihcs?','er[^a-z0-9]*pr','her[^a-z0-9]*2(?:[^a-z0-9]*neu)?','frozen[^a-z0-9]*sections?',
  'alpha[^a-z0-9]*fo?e?to[^a-z0-9]*proteins?','ca[^a-z0-9]*72[^a-z0-9]*4',
  'eids?','recency','double[^a-z0-9]*check[^a-z0-9]*gold','insti',
  // An antenatal, prenatal, ANC, booking or obstetric panel, with up to three words between its first and last words
  // (read in a reference range too), and the antenatal booking visit beside it (a pregnancy word, above).
  'pre[^a-z0-9]*marital',
  `${ANTENATAL}(?:profiles?|panels?|screen[a-z]*|tests?|investigations?|labs?|bloods?)`,ANTENATAL_BOOKING,
  'drugs?[^a-z0-9]*(?:(?:of[^a-z0-9]*)?abuse(?:[^a-z0-9]*(?:screen[a-z]*|panels?))?|screen[a-z]*)','urine[^a-z0-9]*drug[a-z]*','paternity',
  // Ola's second list (#258, 27 Nov 2026), as in ehr-api: every name of a national lab test the list already hid by
  // another name (bone marrow aspirate, cervical smear, "Cyto stain", TORCH, T helper cells); hepatitis misspelt, A, D
  // and E, HBs and HBe antigens set apart, Australia antigen; HIV typos and tests, CrAg and TB-LAM (advanced HIV
  // disease) and the other names of those two national tests; other STIs; pregnancy screening; cancer tests. Ola's
  // third list (27 Nov) added bone marrow (or BM) trephine and biopsy, and hides a wet mount or prep only when it is
  // vaginal (vaginal, HVS or high vaginal swab before it, or vaginal, HVS or TV up to two words before or after it):
  // a stool, urine, skin, semen or KOH wet mount is shown, and so are "Wet mount", "Wet prep" and "Saline wet mount".
  // Ola's fourth list (27 Nov) added BMAT and BMB, "Clamidia", a urethral swab (any words after), and VIA written out.
  '(?:bone[^a-z0-9]*marrow|bm)[^a-z0-9]*(?:aspirat[a-z]*|trephines?|biops[a-z]*)','bmas?','bmats?','bmbs?',
  'cervi(?:cal|x)[^a-z0-9]*(?:smears?|screen[a-z]*)','cyto[^a-z0-9]*stain[a-z]*','torch','t[^a-z0-9]*helper',
  '(?:vaginal|hvs|high[^a-z0-9]*vaginal(?:[^a-z0-9]*swab)?)[^a-z0-9]*(?:(?:saline|koh)[^a-z0-9]*)?wet[^a-z0-9]*(?:mount|prep[a-z]*)',
  '(?:vaginal|hvs|tv)(?:[^a-z0-9]+[a-z]+){1,2}[^a-z0-9]+wet[^a-z0-9]*(?:mount|prep[a-z]*)',
  'tv[^a-z0-9]*wet[^a-z0-9]*(?:mount|prep[a-z]*)',
  'wet[^a-z0-9]*(?:mount|prep[a-z]*)(?:[^a-z0-9]+[a-z]+){0,2}[^a-z0-9]+(?:vaginal|hvs|tv)',
  'hep[a-z]{0,3}t[aiy]t[aiy]s','(?:anti)?h[ade]v(?:ab|ag|igg|igm|rna)?','hb[^a-z0-9]*s[^a-z0-9]*ag',
  'australia[^a-z0-9]*(?:antigen|ag)',
  'h[1l]v[a-z0-9]*','retro[^a-z0-9]*(?:screen[a-z]*|tests?)','p[^a-z0-9]*24[^a-z0-9]*(?:antigen|ag)','western[^a-z0-9]*blots?',
  'lag[^a-z0-9]*avidity','infant[^a-z0-9]*dna[^a-z0-9]*pcr','cr[^a-z0-9]*ags?','(?:tb|lf)[^a-z0-9]*lam',
  'cryptococ[a-z]*(?:[^a-z0-9]+[a-z]+)?[^a-z0-9]+(?:antigen|ag)','lipoarabinomannan',
  // Ola's third list: AlereLAM, urine LAM ("LAM" alone is a test-only word below), crypto Ag or antigen, CSF crypto...,
  // and India ink (LAB-0087).
  '(?:alere|urine)[^a-z0-9]*lam','crypto[^a-z0-9]*(?:antigen|ag)','csf[^a-z0-9]*crypto[a-z]*','india[^a-z0-9]*ink',
  's[iy][pf]h?[iy]l[a-z]*','vener[a-z]*','v[^a-z0-9]*d[^a-z0-9]*screen[a-z]*','gc[^a-z0-9]*cultures?','clam[iy]d[a-z]*',
  // Ola's fifth list (27 Nov): "Klamydia", a urethral discharge or smear (any words after), a TV antigen.
  'klamyd[a-z]*','urethral[^a-z0-9]*swabs?','urethral[^a-z0-9]*(?:discharges?|smears?)','tv[^a-z0-9]*(?:antigen|ag)',
  '(?:c[^a-z0-9]*)?trachomatis','t[^a-z0-9]*vaginalis','human[^a-z0-9]*papilloma[^a-z0-9]*vir[a-z]*',
  'nipts?','triple[^a-z0-9]*tests?','quad(?:ruple)?[^a-z0-9]*(?:screen[a-z]*|tests?)','papp[^a-z0-9]*a',
  'immuno[^a-z0-9]*histochem[a-z]*','fine[^a-z0-9]*needle[^a-z0-9]*aspirat[a-z]*','o?estrogen[^a-z0-9]*receptors?',
  'progesterone[^a-z0-9]*receptors?','hormone[^a-z0-9]*receptors?[^a-z0-9]*status','er[^a-z0-9]*status','ki[^a-z0-9]*67',
  'ca[^a-z0-9]*27[^a-z0-9]*29','cytopath[a-z]*','bcr[^a-z0-9]*abl[0-9]*',
  'bence[^a-z0-9]*jones?','bjps?','cell[^a-z0-9]*blocks?','lbcs?','malignan[a-z]*[^a-z0-9]*screen[a-z]*',
  // Ola's third list (#258, 27 Nov 2026), as in ehr-api. Flow cytometry alone is shown (it also counts reticulocytes
  // and platelets). VIA screening: VIA/VILI, VILI, a VIA screen; VIA alone and "Glucose via test strip" are shown.
  // Ola's fifth list: VIAA, colposcopy, ThinPrep and SurePath; the "s" of Lugol's after its own marks or not at all, so
  // a long run of marks stays fast.
  'via[^a-z0-9]*(?:and[^a-z0-9]*)?vili','vili','via[^a-z0-9]*screen[a-z]*','viaa','colposcop[a-z]*','thin[^a-z0-9]*prep',
  'sure[^a-z0-9]*path',
  'visual[^a-z0-9]*inspection[^a-z0-9]*(?:with[^a-z0-9]*)?(?:acetic[^a-z0-9]*acid|lugol(?:[^a-z0-9]*s)?[^a-z0-9]*iodine)',
  // Tumour markers (not beta-2 microglobulin): HE4, ROMA, NSE, Cyfra 21-1, SCC antigen, CA 242, chromogranin (A),
  // immunophenotyping, a leukaemia or lymphoma panel or screen, free light chains; and, from Ola's fourth list,
  // neuron-specific enolase, squamous cell carcinoma antigen, cytokeratin 19 fragment, free kappa or lambda; from the
  // fifth, the kappa/lambda ratio, SPEP and immunofixation.
  'he[^a-z0-9]*4','roma','nse','cyfra(?:[^a-z0-9]*21[^a-z0-9]*1)?','scc[^a-z0-9]*(?:antigen|ag)','ca[^a-z0-9]*242',
  'chromogranin(?:[^a-z0-9]*a)?','immuno[^a-z0-9]*phenotyp[a-z]*','(?:leuka?emia|lymphoma)[^a-z0-9]*(?:panels?|screen[a-z]*)',
  'free[^a-z0-9]*light[^a-z0-9]*chains?','neurone?[^a-z0-9]*specific[^a-z0-9]*enolase',
  'squamous[^a-z0-9]*cell[^a-z0-9]*carcinoma[^a-z0-9]*(?:antigen|ag)','cytokeratin[^a-z0-9]*19[^a-z0-9]*fragments?',
  'free[^a-z0-9]*(?:kappa|lambda)','kappa[^a-z0-9]*lambda[^a-z0-9]*ratios?','spep','immuno[^a-z0-9]*fixation',
  // HIV programme tests: PrEP labs, screening, monitoring or baseline ("KOH prep" is shown); ART (baseline) monitoring
  // or labs, ART baseline (tests), HAART monitoring, PEP labs or baseline; HTS, VCT and PITC as whole words.
  'prep[^a-z0-9]*(?:labs?|screen[a-z]*|monitoring|baseline)',
  'art[^a-z0-9]*(?:(?:baseline[^a-z0-9]*)?(?:monitoring|labs?)|baseline(?:[^a-z0-9]*tests?)?)','haart[^a-z0-9]*monitoring',
  'pep[^a-z0-9]*(?:labs?|baseline)',
  'hts','vct','pitc',
  // Relationship and assault tests: maternity (DNA), sibling and kinship DNA tests, rape kit, forensic swabs; and (Ola's
  // fourth list) sexual assault, abuse or violence, rape, raped or rapes as whole words ("Grape" and "Rapeseed" are
  // shown). SGBV and GBV are in the initialisms.
  'maternity[^a-z0-9]*(?:dna(?:[^a-z0-9]*tests?)?|tests?)','sibling[^a-z0-9]*dna','dna[^a-z0-9]*(?:relationship|kinship)',
  'kinship[^a-z0-9]*(?:dna|tests?|analysis)','sexual[^a-z0-9]*(?:assaults?|abuse|violence)','rape[^a-z0-9]*kits?','rape[sd]?',
  'forensic[^a-z0-9]*swabs?',
  // Ola's fifth list, as in ehr-api: sexually assaulted or abused, assault (sexual), indecent assault, defile...,
  // sodom..., unlawful carnal knowledge, incest, molest..., (sexual and) gender-based, intimate partner and domestic
  // violence, semen detection; DSH and MDD as plain initialisms.
  'sexually[^a-z0-9]*(?:assaulted|abused)','assaults?[^a-z0-9]*sexual','indecent[^a-z0-9]*assaults?','defile[a-z]*','sodom[a-z]*',
  'unlawful[^a-z0-9]*carnal[^a-z0-9]*knowledge','incest(?:uous)?','molest[a-z]*','gender[^a-z0-9]*based[^a-z0-9]*violence',
  'intimate[^a-z0-9]*partner[^a-z0-9]*violence','domestic[^a-z0-9]*violence','semen[^a-z0-9]*detection','dsh','mdd',
  // Kanjamau (Hausa) and kogboogun (Yoruba), HIV, with or without tone marks or other accents on any letter
  // ("Kògbóògùn"; anyAccents, above), and kanjamau with Hausa's hooked k (U+0199, U+0198) or a k set apart by any marks
  // ("ƙanjamau", "K'anjamau"; the review of round 2). In this shared part since Ola's call 3 for round 3, as ehr-api
  // reads them in a diagnosis's name too ("Cutar kanjamau"); kogboogun split by spaces or hyphens between any two
  // letters ("Kò-gbóògùn", "Kog boogun", "Arun kogbo ogun"; her call 4), with up to three o's ("Kò gbó oògùn").
  `[k${ACCENTED_FORMS.k}\u0198\u0199][^a-z0-9]*${anyAccents('anjamau')}`,
  `${anyAccents('kogb','[ -]*')}(?:[ -]*${anyAccents('o')}){1,3}[ -]*${anyAccents('gun','[ -]*')}`,
  ...SENSITIVE_TEST_INITIALISMS.map(initialismForm),
  // Test wording only (ehr-api does not read these in a diagnosis's name): pregnancy tests ("preg" as a word,
  // pregnan..., misspellings, "Serum PT" and "Urine PT"; "Pregnenolone" is shown, and so is "PT" alone, which is
  // prothrombin time to every clinician); "LAM" alone (urine TB LAM) and "Paps" alone; the genotype tests; DBS, and a
  // dried blood spot written out (the national list's specimen of the infant HIV test, LAB-0045); mental
  // health and drug tests by their test names; lithium only with a test word after it (level, assay, concentration,
  // moles, serum or plasma), a lithium carbonate level, "Li level" and "Serum Li" (Ola's fifth list: "Plasma (lithium
  // heparin)", a tube, is shown, and so are "Serum lithium" and "Lithium" alone, misses Ola accepts); and clozapine levels.
  ...PREGNANCY_TEST_WORDS,'(?:serum|urine)[^a-z0-9]*p[^a-z0-9]*t',
  // The pregnancy test by name ("Pregnancy test", "Preg test", "Pregtest"): not a pregnancy word, so a reference range
  // that names the test leaves the result out (the review of round 3).
  '(?:preg(?:nan[a-z]*)?|pr[ae]g?n?[ae]n?cy[a-z]*)[^a-z0-9]*tests?',
  'lam','paps',
  'sickl(?:ing|edex)(?:[^a-z0-9]*(?:preps?|tests?))?','sickl[a-z]*[^a-z0-9]*(?:cell[^a-z0-9]*)?(?:tests?|screen[a-z]*|status)',
  '(?:sickl[a-z]*|h(?:a?emoglobin|gb|b)[^a-z0-9]*s)(?:[^a-z0-9]+[a-z]+){0,5}[^a-z0-9]*solubility',
  'hgb[^a-z0-9]*electrophoresis','hb[^a-z0-9]*typing','h(?:a?emoglobin|gb|b)[^a-z0-9]*(?:variants?|hplc|pattern)',
  'ha?emoglobinopath[a-z]*[^a-z0-9]*(?:screen[a-z]*|tests?)',
  'dbs(?:[^a-z0-9]*pcr)?','dried[^a-z0-9]*blood[^a-z0-9]*spots?',
  '(?:depression|anxiety)[^a-z0-9]*screen[a-z]*','epds','hads','mental[^a-z0-9]*status','tox(?:icology)?[^a-z0-9]*screen[a-z]*',
  'urine[^a-z0-9]*tox(?:icology)?','uds','doas?',
  '(?:cannabis|thc|opiates?|cocaine|amphetamines?|benzodiazepines?)[^a-z0-9]*(?:screen[a-z]*|tests?)',
  'lithium[^a-z0-9]*(?:serum|plasma|levels?|assay|concentrations?|moles)','lithium[^a-z0-9]*carbonate[^a-z0-9]*levels?',
  'li[^a-z0-9]*levels?','serum[^a-z0-9]*li','clozapine(?:[^a-z0-9]*levels?)?',
  // Ola's list of 7 Dec 2026 (#258, 7496653943), test words only, as in ehr-api (whose comments say what each one
  // hides and which near names stay shown: "Review", "Retrograde pyelogram", "Artery", "Serology", "Index finger X-ray").
  // HIV: "Retro" alone; retroviral misspelt ("Rertroviral", "Retroviarl", "Retrovial", "Retoviral", "Retrovral",
  // "Retrvoiral", "Reteroviral", "Retriviral", "Rtroviral"; "Retrieval", "Revival" and "Rotaviral" are shown) and retro
  // VS; RV scr..., test or status; sero status and seroconversion; early infant diagnosis (or Dx), infant PCR and DNA
  // PCR (almost always the infant HIV test here, so hidden whatever it is for: the safe side); PICT (HTC is an
  // initialism above); the tie-breaker; HAART labs, the ART or HAART clinic, and ARV clinic, labs, monitoring or
  // baseline; viral load misspelt ("Viral lode", "Viraload", "Viral ld", "Virol load") and viral suppression; p24
  // alone; T cell and T-lymphocyte counts; index (case or client), couple and partner testing. Kanjamau and kogboogun
  // are in the shared part above since Ola's call 3 for round 3.
  'retro','r[ae]?r?t[aeiou]?r?[aeiou]?v[a-z]{0,4}l','retro[^a-z0-9]*v[^a-z0-9]*s','r[^a-z0-9]*v[^a-z0-9]*(?:scr[a-z]*|tests?|status)',
  'sero[^a-z0-9]*status','sero[^a-z0-9]*conver[a-z]*',
  'early[^a-z0-9]*infant[^a-z0-9]*(?:diagnos[a-z]*|dx)','infant[^a-z0-9]*pcr','dna[^a-z0-9]*pcr',
  'pict','tie[^a-z0-9]*breakers?',
  'haart[^a-z0-9]*labs?','(?:haart|art)[^a-z0-9]*clinic(?:[^a-z0-9]*labs?)?',
  'arvs?[^a-z0-9]*(?:clinic(?:[^a-z0-9]*labs?)?|labs?|monitoring|baseline)',
  'vir[ao]?l?[^a-z0-9]*lo?a?de?s?','viral[^a-z0-9]*suppress[a-z]*',
  'p[^a-z0-9]*24','t[^a-z0-9]*(?:cells?|lymphocytes?)[^a-z0-9]*counts?',
  'index[^a-z0-9]*(?:(?:case|client)s?[^a-z0-9]*)?testing','(?:couples?|partners?)[^a-z0-9]*(?:testing|tests?)',
  // Hepatitis B misspelt with no "e" or an "a" for it ("Hpatitis B", "Hapatitis B"). Pregnancy: QhCG, Gravindex, "Urine
  // for PT" ("PT" alone stays shown).
  'ha?patit[a-z]*',
  'q[^a-z0-9]*(?:b|beta)?[^a-z0-9]*hcgs?','gravindex','urine[^a-z0-9]*for[^a-z0-9]*p[^a-z0-9]*t',
  // Genotype: geno type set apart, Hb gen, Hb type, Hb electro or E/P, the Hb genotypes AS, AC, SS, SC and CC (run
  // together or set apart) and the pairs AS/SS, AS/SC and SS/SC, sickle cell, haemoglobin phenotype, chromosome analysis
  // ("Hb A1c", "Hb A2", "Hb E" and "Electrophoresis" alone are shown: serum protein electrophoresis is not genetic).
  'geno[^a-z0-9]*typ[a-z]*','h(?:a?emoglobin|gb|b)[^a-z0-9]*geno?','h(?:a?emoglobin|gb|b)[^a-z0-9]*types?',
  'h(?:a?emoglobin|gb|b)[^a-z0-9]*(?:electro|e[^a-z0-9]*p)',
  'h(?:a?emoglobin|gb|b)[^a-z0-9]*(?:a[^a-z0-9]*[sc]|s[^a-z0-9]*[sc]|cc)','(?:as|ss)[^a-z0-9]*(?:ss|sc)','sickle?[^a-z0-9]*cells?',
  'h(?:a?emoglobin|gb|b)[^a-z0-9]*phenotyp[a-z]*','chromosom[a-z]*',
  // Drug screens: a drug test, tramadol, codeine, opioid(s), marijuana, Indian hemp, toxicology, cotinine, an alcohol
  // test or blood alcohol, Rohypnol, methamphetamine.
  'drugs?[^a-z0-9]*test[a-z]*','tramadol','codeine','opioids?','mari[jh]uana','indian[^a-z0-9]*hemp','toxicolog[a-z]*',
  'cotinine','alcohol[^a-z0-9]*test[a-z]*','blood[^a-z0-9]*alcohol','rohypnol','methamphetamines?',
  // An alcohol level, and serum, plasma, urine or breath alcohol (Ola's call 4 for round 3), and since the review of round
  // 3 an alcohol assay, screen or concentration; "Alcohol" alone and alcohol before a specimen ("Alcohol (serum)") are shown.
  'alcohol[^a-z0-9]*(?:levels?|lvls?|assays?|screen[a-z]*|conc(?:entrations?)?)','(?:serum|plasma|urine|breath)[^a-z0-9]*alcohol',
  // Ola's calls for round 2 (#258, 7496653943), as in ehr-api (whose comments say what each hides and which near names
  // stay shown): hepatitis and genotype one letter out; PT before urine; electrophoresis before Hb; HbS as a level,
  // percentage or fraction, and Hb with marks between its letters before a genotype ("H.b SS"); ethanol as a test; the
  // infant HIV PCR named by the baby or its age ("Baby PCR", "6-week PCR"). The review of round 2 added: electrophoresis
  // of or for Hb and Hb by or on electrophoresis; ethanol with "lvl", "conc." or its specimen after it, and "S. ethanol";
  // babies and the possessive ("Baby's PCR", "Infant's PCR"), the sixth week and the week first ("Week 6 PCR").
  oneLetterTypos('hepatitis'),`${oneLetterTypos('genotype')}s?`,
  'p[^a-z0-9]*t[^a-z0-9]*urine',
  'electrophoresis[^a-z0-9]*(?:(?:of|for)[^a-z0-9]*)?h(?:a?emoglobin|gb|b)','h(?:a?emoglobin|gb|b)[^a-z0-9]*(?:by|on)[^a-z0-9]*electrophoresis',
  'h(?:a?emoglobin|gb|[^a-z0-9]*b)[^a-z0-9]*s[^a-z0-9]*(?:levels?|%|percent(?:age)?|quant[a-z]*|fractions?)',
  // Ola's call 4 for round 3: "H.b" with no space between the H and the b ("Verified by H. BSc" is shown), and EtOH
  // read as ethanol ("EtOH level", "Serum EtOH"; "EtOH" alone is shown, as "Ethanol" alone is).
  'h[^a-z0-9 ]+b[^a-z0-9]*(?:a[^a-z0-9]*[sc]|s[^a-z0-9]*[sc]|cc)',
  '(?:ethanol|etoh)[^a-z0-9]*(?:levels?|lvls?|tests?|assays?|screen[a-z]*|conc[a-z]*|serum|plasma|blood|urine|breath)',
  '(?:s|serum|plasma|blood|urine|breath)[^a-z0-9]*(?:ethanol|etoh)',
  'bab(?:y|ie)s?[^a-z0-9]*(?:s[^a-z0-9]*)?pcr','pcr[^a-z0-9]*(?:for[^a-z0-9]*)?(?:the[^a-z0-9]*)?bab(?:y|ie)s?',
  'infants?[^a-z0-9]*(?:s[^a-z0-9]*)?pcr','(?:6|six)(?:th)?[^a-z0-9]*w(?:ee)?ks?[^a-z0-9]*pcr',
  'w(?:ee)?ks?[^a-z0-9]*(?:6|six)[^a-z0-9]*pcr','pcr[^a-z0-9]*(?:at[^a-z0-9]*)?(?:6|six)[^a-z0-9]*w(?:ee)?ks?',
  ...SENSITIVE_TEST_ONLY_INITIALISMS.map(initialismForm),
];
export const SENSITIVE_TEST_SQL_PATTERN = '(^|[^a-z0-9])(?:'+SENSITIVE_TEST_LIST.join('|')+')($|[^a-z0-9])';
const PREGNANCY_WORDS=new Set<string>(SENSITIVE_PREGNANCY_FRAGMENTS);
/** The same list without its pregnancy words, in the same order, for the reference range: ehr-api's string (both specs pin it). */
export const SENSITIVE_RANGE_SQL_PATTERN = '(^|[^a-z0-9])(?:'+SENSITIVE_TEST_LIST.filter(fragment=>!PREGNANCY_WORDS.has(fragment)).join('|')
  +')($|[^a-z0-9])';
export const SENSITIVE_LOINC_CODES=[
  '75622-1','56888-1','7917-8','68961-2','20447-9','24467-3','5196-1','5195-3','16128-1','13955-0',
  '2106-3','21198-7','2119-6','2857-1','35741-8','1834-1','19176-1','2039-6','10334-1',
  '7918-6','29893-5','31201-7','5221-7','10351-5','25836-8','2118-8','19080-2',
] as const;
export const LOINC_SYSTEM_SQL_PATTERN='(loinc|(^|[^0-9.])2[.]16[.]840[.]1[.]113883[.]6[.]1($|[^0-9.]))';
/** Codes hold only digits and a hyphen, so the quoted list cannot break out of the SQL. */
export const SENSITIVE_LOINC_SQL_LIST=SENSITIVE_LOINC_CODES.map(code=>`'${code}'`).join(',');

/**
 * Whether one version of a result is held by its own text: the text of its
 * value or its unit matches the test list, or its reference range matches the
 * list without the pregnancy words. `revision` is the alias of the version's
 * lab.result_revisions row.
 */
const revisionTextSql=(revision:string)=>`coalesce(${revision}.text_value,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}' or coalesce(${revision}.unit,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'
 or coalesce(${revision}.reference_range,'') ~* '${SENSITIVE_RANGE_SQL_PATTERN}'`;
/** The released version shown, `v`: its own text, or its specimen's type, `s`, matches. */
export const OWN_TEXT_SQL=`${revisionTextSql('v')}
 or coalesce(s.specimen_type,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'`;
/**
 * `earlier.held` is true when a version of the result released before `version`
 * was held by what can differ between versions: its own text (as for the
 * version shown) or its critical flag. Read by the result's key, stopping at
 * the first held one. A version never released has no release row, so it does
 * not count; one entered in error keeps its row, so it does. An earlier
 * release whose revision the session could not read counts as held.
 * This and OWN_TEXT_SQL are written once, for the patient's query and for the
 * clinician's list (RESULT_DISCUSSION_OWN_TEXT_QUERY), so the two read every
 * version alike. For a result reported back through an order route the list
 * judges the reported text by the same patterns (isHeldByOwnText).
 */
export const earlierHeldSql=(result:string,patient:string,facility:string,version:string)=>`left join lateral(select true held from lab.result_releases x
 left join lateral(select h.text_value,h.unit,h.reference_range,h.abnormal_flag from lab.result_revisions h
 where h.result_id=x.result_id and h.version=x.result_version
 and h.patient_id=x.patient_id and h.facility_id=x.facility_id limit 1) h on true
 where x.result_id=${result} and x.patient_id=${patient} and x.facility_id=${facility} and x.result_version<${version}
 and (h.abnormal_flag is null or h.abnormal_flag='critical_candidate'
 or ${revisionTextSql('h')}) limit 1) earlier on true`;

/*
 * The patient's own released results. The latest release of each result is
 * found first. When it is the current version, the row is as staff see it,
 * less the lab's correction reason. When a correction is pending (the current
 * version is not released yet), the patient gets a placeholder that says the
 * lab is correcting the result and carries no value. A result whose current or
 * last released version was entered in error is left out.
 *
 * "Discussed with the patient" (0182; owner Q24): lab.patient_self_result_gates
 * gives, for each of the patient's results among the ids it is given, its last
 * released version, whether its visit is finished and whether a clinician's
 * mark is active on that version. Only results from a finished visit are read
 * (D-F: a completed encounter that is not an Imported paper records visit, a
 * request that is active, on hold or completed, and a route that did not end
 * wrong_patient or entered_in_error). A gated result is read only while that
 * version is marked discussed; a mark changes only whether a gated result is
 * read, never which results are gated. `_discussed` tells ehr-api's policy so,
 * which strips it. Before 0182 is applied the gate function does not exist and
 * this query fails, so the patient chat treats Lab as unavailable (0182's
 * release order). The staff query is unchanged and keeps full access.
 *
 * A result is gated when its last released version `v` or an earlier released
 * one is held. A version is held, shown here for `v`, when it is a
 * critical result (critical_candidate) or a sensitive test. A test is
 * sensitive by its name, by a listed LOINC code, or (the clinical owner's decision of 7 Dec
 * 2026, #258, 7496653943; #426) by the result's own text: the text of its
 * value for the released version, or its specimen type, matches the test
 * list. So a vague or missed name cannot carry a result that names the
 * disease ("Rapid test" with the value "HIV-1/2 antibodies: REACTIVE",
 * "Infant PCR" on a DBS specimen). Since the clinical owner's call 2 for round 2, the unit and
 * the reference range of that value are read the same way: they reach the
 * patient too and are free text (up to 80 and 240 characters, 0020), so a
 * range that reads "Non-reactive (HIV-1/2)" gates the result. A version has
 * one value (unique (result_id, version), 0020), so `v` is the row #426's
 * `not exists` over the version's values read; a numeric value has no text,
 * but may have a unit and a range. The whole test list is read in the value,
 * the unit and the specimen, so a few ordinary words gate a result too ("P
 * 24%" in a differential reads as p24, "Hb as expected" as Hb AS): the safe
 * side, which the clinical owner kept. Since the clinical owner's call 2 for round 3 the range is read
 * without the pregnancy words (SENSITIVE_RANGE_SQL_PATTERN), so an Hb, TSH or
 * prolactin range with a pregnancy row ("Women (non-pregnant): 12-16 g/dL")
 * does not gate the result; a range with HIV, hepatitis or any other word of
 * the list still does. "Could not be determined" is shown since the clinical owner's call 3
 * for round 2. ehr-api's policy reads the same four fields again.
 *
 * A result of a test with no code is gated too (the clinical owner's decision of the same
 * day): a test ordered by name only (0166; both codes null), since no list can
 * foresee every typo, local term or vague name. #426 kept it out of the
 * patient's record chat until 0182's "Discussed with the patient" mark is
 * live, and named 0182 as where the rule is relaxed. Only that path gives a
 * requested test a null code: before 0166 code and code_system were NOT NULL
 * (0018), and both writers copy the EHR request's pair (accept-ehr-order, and
 * 0086's acceptance of a routed order). Lab imports, whose code may be null,
 * are kept in other tables that no patient read touches.
 *
 * The clinical owner's call when #426 met 0182 (#258, 8 Dec 2026): a result #426 holds back
 * (by its name, its value's text, specimen, unit or range, or because it has
 * no code) is released once a clinician marks it "Discussed with the
 * patient", as a result with a sensitive name is. So each of #426's rules is a
 * part of `gated`, not a filter of its own: a result that is not marked stays
 * out for every one of them, exactly as #426 leaves it out, and a marked one
 * is read with its fields whole. The critical-result gate is unchanged.
 *
 * A corrected result keeps its hold (0182, D-B, D-E): when any earlier released
 * version of it was held, the last released one is gated too, though it is
 * itself neither sensitive nor critical, until a clinician marks that last
 * one. The test's name and code and the specimen never change between a
 * result's versions, so they gate every version alike; `earlier`
 * (earlierHeldSql) reads what can differ, each earlier released version's own
 * text and flag. The patient's own session reads those releases and revisions
 * (lab_patient_self_read asks for the patient only, never for a version).
 * `_earlierHeld` tells ehr-api's policy so, which cannot see the earlier
 * versions and strips it.
 *
 * The page is bounded (the clinical owner's call S2): the gate runs for the page's
 * candidates only, never for every result of the patient. One statement takes
 * the next $3 candidates after $2 (r.id::text order, as before: the results
 * that pass every other condition), runs the gate once for their ids, naming the
 * gated ones among them (the gate answers no row for one of those without an
 * active mark, and does not read its visit), and
 * answers the ones it lets through (`shown`), with `scanned` (how many
 * candidates it took) and `last_key` (the last one's sort key) on every row; a
 * batch that lets none through answers one row of nulls with the two. Each
 * step from a result to its release, revision, verification, execution, test
 * and specimen is a lookup by its key (limit 1: each is a unique key), and
 * `earlier` reads the result's own earlier releases by that same key and stops
 * at the first that was held, so the work follows the batch, not the patient's
 * history. readPatientLabPage takes
 * batches until the page has its 201 rows or the candidates run out; the page,
 * its order and its rows are exactly those of the one statement before it.
 */
export const PATIENT_SELF_LAB_QUERY = `with page as materialized (select r.id,
 case when rel.result_version=r.current_version then r.current_version::text||':'||rel.id::text
 else r.current_version::text||':pending:'||rel.id::text end version,t.name title,
 rel.released_at as "recordedAt",s.collected_at as "effectiveAt",
 case when rel.result_version=r.current_version then jsonb_build_object('test',t.name,'codeSystem',t.code_system,'code',t.code,
 'specimen',s.specimen_type,'resultType',v.result_type,'numericValue',v.numeric_value::text,
 'textValue',v.text_value,'unit',v.unit,'referenceRange',v.reference_range,'recordedFlag',v.abnormal_flag,
 'revisionKind',v.revision_kind,
 'collectedAt',s.collected_at,'releasedAt',rel.released_at,'verification','exact-version manually verified and released')
 else jsonb_build_object('test',t.name,'codeSystem',t.code_system,'code',t.code,'specimen',s.specimen_type,
 'collectedAt',s.collected_at,'correctionPending',true,'status','The lab is correcting this result.') end fields,
 r.sort_key,rel.result_version released_version,
 (coalesce(t.name,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'
 or (btrim(coalesce(t.code_system,'')) ~* '${LOINC_SYSTEM_SQL_PATTERN}' and btrim(coalesce(t.code,'')) in (${SENSITIVE_LOINC_SQL_LIST}))
 or ${OWN_TEXT_SQL}
 or t.code is null
 or v.abnormal_flag='critical_candidate'
 or earlier.held is not null) gated,
 earlier.held is not null earlier_held
 from (select r.id,r.current_version,r.execution_id,r.patient_id,r.facility_id,r.id::text sort_key from lab.results r
 where r.patient_id=$1 and r.id::text>$2 order by r.id::text) r
 join lateral(select x.id,x.result_version,x.released_at,x.verification_id from lab.result_releases x
 where x.result_id=r.id and x.patient_id=r.patient_id and x.facility_id=r.facility_id
 order by x.result_version desc limit 1) rel on true
 join lateral(select v.result_type,v.numeric_value,v.text_value,v.unit,v.reference_range,v.abnormal_flag,v.revision_kind
 from lab.result_revisions v where v.result_id=r.id and v.version=rel.result_version
 and v.patient_id=r.patient_id and v.facility_id=r.facility_id limit 1) v on true
 join lateral(select 1 from lab.result_verifications ver where ver.id=rel.verification_id and ver.result_id=r.id
 and ver.result_version=rel.result_version and ver.patient_id=r.patient_id and ver.facility_id=r.facility_id limit 1) ver on true
 join lateral(select e.requested_test_id,e.specimen_id from lab.test_executions e
 where e.id=r.execution_id and e.patient_id=r.patient_id and e.facility_id=r.facility_id limit 1) e on true
 join lateral(select t.name,t.code_system,t.code from lab.work_item_requested_tests t
 where t.id=e.requested_test_id and t.patient_id=r.patient_id and t.facility_id=r.facility_id limit 1) t on true
 join lateral(select s.specimen_type,s.collected_at from lab.specimens s
 where s.id=e.specimen_id and s.patient_id=r.patient_id and s.facility_id=r.facility_id limit 1) s on true
 ${earlierHeldSql('r.id','r.patient_id','r.facility_id','rel.result_version')}
 where not exists(select 1 from lab.result_invalidations i
 where i.result_id=r.id and i.result_version=r.current_version and i.patient_id=r.patient_id)
 and not exists(select 1 from lab.result_invalidations i
 where i.result_id=r.id and i.result_version=rel.result_version and i.patient_id=r.patient_id)
 order by r.sort_key limit $3),
 g as materialized (select g.result_id,g.released_version,g.finished_visit,g.discussed
 from lab.patient_self_result_gates($1,array(select page.id from page),
 array(select page.id from page where page.gated)) g)
 select shown.id,shown.version,shown.title,shown."recordedAt",shown."effectiveAt",shown.fields,batch.scanned,batch.last_key
 from (select count(*)::integer scanned,max(page.sort_key) last_key from page) batch
 left join lateral(select page.id,page.version,page.title,page."recordedAt",page."effectiveAt",
 page.fields||jsonb_build_object('_discussed',g.discussed,'_earlierHeld',page.earlier_held) fields,page.sort_key
 from page join g on g.result_id=page.id and g.released_version=page.released_version
 where g.finished_visit and (g.discussed or not page.gated)) shown on true
 order by shown.sort_key`;

/**
 * Said once before the page is read, and before the clinician's list of
 * results to discuss, for its transaction only. The query is
 * some hundred short lookups, each with its table's row-level policies in the
 * plan, so from a few hundred results on its estimated cost passes the point
 * where PostgreSQL compiles the plan (jit_above_cost). That compiles thousands
 * of small functions for each batch, above a second, and saves nothing here.
 */
export const PATIENT_LAB_JIT_OFF='set local jit = off';

const SENSITIVE_TEST=new RegExp(SENSITIVE_TEST_SQL_PATTERN,'i');
const SENSITIVE_RANGE=new RegExp(SENSITIVE_RANGE_SQL_PATTERN,'i');
const LOINC_SYSTEM=new RegExp(LOINC_SYSTEM_SQL_PATTERN,'i');
const LOINC_CODES=new Set<string>(SENSITIVE_LOINC_CODES);
const text=(value:unknown)=>typeof value==='string'?value:'';
/** A facility's own test (0165): code system HID-FACILITY and the item's id, a UUID that means nothing. */
const FACILITY_ITEM_CODE=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/**
 * Whether a released result is held back from the patient chat until a
 * clinician marks it "Discussed with the patient" (0182, D-B): a sensitive
 * test or a critical result (abnormal flag critical_candidate), judged on the
 * last released version (an earlier version's hold is judged beside it, in
 * the list and in the patient query). The test is read as ehr-api's isSensitiveTest reads
 * it under 0165's rule (#347, in this tree since release J), so the two
 * services agree on names and codes: the name, then the code against the same
 * names, except a facility test's UUID code under HID-FACILITY, which is never
 * read as a name ("cd4a" in a UUID is not CD4), and a listed LOINC code under
 * LOINC. A test with no code (0166's name-only path; a blank code counts as
 * none, as ehr-api counts it) is sensitive too: #426 holds it back, and the clinical owner's
 * call of 8 Dec 2026 (#258) releases it with a mark, as a sensitive name is
 * released. The list is the patient query's, unchanged.
 */
export function isGatedLabResult(name:unknown,code:unknown,codeSystem:unknown,abnormalFlag:unknown):{sensitive:boolean;critical:boolean} {
  const facilityItemCode=text(codeSystem).trim().toUpperCase()==='HID-FACILITY'&&FACILITY_ITEM_CODE.test(text(code).trim());
  const sensitive=text(code).trim()===''||SENSITIVE_TEST.test(text(name))||(!facilityItemCode&&SENSITIVE_TEST.test(text(code)))
    ||(LOINC_SYSTEM.test(text(codeSystem).trim())&&LOINC_CODES.has(text(code).trim()));
  return {sensitive,critical:abnormalFlag==='critical_candidate'};
}
/**
 * Whether one version of a result is held by its own text: revisionTextSql's rule, by the same two patterns, for a
 * version whose text lab-api holds rather than reads in the statement. The clinician's list asks it of what an order
 * route reported back (0182's reported_text and the columns beside it).
 */
export function isHeldByOwnText(value:unknown,unit:unknown,referenceRange:unknown):boolean {
  return SENSITIVE_TEST.test(text(value))||SENSITIVE_TEST.test(text(unit))||SENSITIVE_RANGE.test(text(referenceRange));
}

/** The patient's page: 200 records and the one more that says another page follows (as before 0182). */
export const PATIENT_LAB_PAGE_ROWS=201;
/**
 * Candidates the first statement takes: the page and about a tenth more, so a
 * page with a few results held back (gated and not marked, or from an
 * unfinished visit) needs no second statement, which would sort the patient's
 * results again.
 */
export const PATIENT_LAB_FIRST_BATCH=225;
/** The most candidates one statement takes (each costs a few milliseconds of row-level security). */
export const PATIENT_LAB_BATCH_MAX=1608;
export interface PatientLabRecord {id:string;version:string;title:string|null;recordedAt:Date|string|null;effectiveAt:Date|string|null;fields:Record<string,unknown>}
interface PatientLabBatchRow {id:string|null;version:string|null;title:string|null;recordedAt:Date|string|null;effectiveAt:Date|string|null;
  fields:Record<string,unknown>|null;scanned:number|string;last_key:string|null}
/**
 * The next statement's candidates: as many as the page still needs at the
 * rate the candidates so far were let through, with a quarter more and 8 to
 * spare (at least 32); twice as many as so far when none was let through.
 */
export function nextPatientLabBatch(needed:number,scanned:number,shown:number):number {
  const wanted=shown===0?scanned*2:Math.ceil(needed*scanned/shown*1.25)+8;
  return Math.min(PATIENT_LAB_BATCH_MAX,Math.max(32,wanted));
}
/**
 * The first 201 results after the cursor (r.id::text order) that the patient
 * may read: batches of candidates, each gated in the statement that reads it,
 * until the page is full or the candidates run out. A batch that took fewer
 * candidates than it asked for was the last. When nothing commits between the
 * batches, the page is exactly what one unbounded statement would give. Each
 * batch is its own READ COMMITTED statement, so a release or a mark committed
 * between two batches is seen by the later one only; every row is still gated
 * when it is read, so no gated row is shown early (the backend review of #404,
 * nit).
 */
export async function readPatientLabPage(client:{query:PoolClient['query']},patientId:string,cursor:string):Promise<PatientLabRecord[]> {
  const records:PatientLabRecord[]=[];
  let after=cursor,batch=PATIENT_LAB_FIRST_BATCH,scanned=0;
  for(;;) {
    const rows=(await client.query<PatientLabBatchRow>(PATIENT_SELF_LAB_QUERY,[patientId,after,batch])).rows;
    for(const {scanned:_scanned,last_key:_lastKey,...row} of rows) {
      if(row.id===null) continue;
      records.push(row as PatientLabRecord);
      if(records.length===PATIENT_LAB_PAGE_ROWS) return records;
    }
    const taken=Number(rows[0]?.scanned??0),lastKey=rows[0]?.last_key??null;
    if(taken<batch||lastKey===null) return records;
    scanned+=taken;after=lastKey;
    batch=nextPatientLabBatch(PATIENT_LAB_PAGE_ROWS-records.length,scanned,records.length);
  }
}

@Injectable()
export class PatientResultsService {
  private readonly identity:IdentityApiClient;
  constructor(private readonly database:DatabaseService,workload:LabWorkloadIdentityService,private readonly audit:AuditService) {
    this.identity=new IdentityApiClient({baseUrl:getEnvironment().IDENTITY_API_URL,caller:'lab-api',timeoutMs:5000,workloadHeaders:()=>workload.identityHeaders()});
  }
  async readStaff(request:HidRequest,patientId:string,cursor='') {
    if(cursor&&!/^[a-f0-9]{8}-[a-f0-9]{4}-[1-8][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(cursor))
      throw new DomainProblem(400,'INVALID_CURSOR','Invalid record cursor');
    if(request.actor?.kind==='patient'||!request.actor?.sessionId||!request.actor.permissions.includes('lab.result.released.read'))
      throw new DomainProblem(403,'PERMISSION_DENIED','Required Lab permission is missing');
    if(request.header('x-purpose-of-use')!=='direct-care') throw new DomainProblem(400,'PURPOSE_OF_USE_REQUIRED','Direct care is required');
    const context=requireRequestContext(request,'direct-care');
    const decision=await this.identity.authorizeStaffRecordRead(patientId,{
      correlationId:request.correlationId,facilityId:context.facilityId,purposeOfUse:'direct-care',
      authorization:context.authorization,cookie:context.userCookie,csrfToken:context.csrfToken,origin:context.origin,
    }).catch(error=>{if(error instanceof IdentityApiProblem)throw new DomainProblem(error.status,error.code??'PATIENT_ACCESS_DENIED',error.message);
      throw new DomainProblem(503,'IDENTITY_SERVICE_UNAVAILABLE','Patient authorization is unavailable');});
    if(!decision.allowed||decision.breakGlass||decision.patientId!==patientId||decision.facilityId!==context.facilityId
      ||decision.membershipId!==context.membershipId) throw new DomainProblem(403,'PATIENT_ACCESS_DENIED','Patient access is not authorized');
    return this.database.withTransaction(context,async client=>{
      // ID-8b: through the chart's linked records where the database has 0175, else the chart patient alone.
      const rows=(await queryChartRecords<StaffLabRow>(client,STAFF_LAB_QUERY,[patientId,cursor])).rows;
      const page=rows.slice(0,200);
      const records=page.map(({patientId:_rowPatientId,...record})=>({...record,fromMergedRecord:record.fromMergedRecord===true}));
      // A read that reached a linked record keeps its action under the chart patient, with viaMerge and the linked ids.
      await this.audit.recordWithClient(client,{correlationId:request.correlationId,actorType:'staff',actorSubject:context.actor.subject,
        actorAccountId:context.actor.accountId,actorMembershipId:context.membershipId,facilityId:context.facilityId,
        organizationId:context.actor.facility?.organizationId,patientId,action:'lab.staff.chat.released-results.read',
        resourceType:'released-result-collection',outcome:'success',purposeOfUse:'direct-care',
        details:{recordCount:records.length,...mergedReadDetails(page.map(row=>row.patientId),patientId)}});
      return {records,nextCursor:rows.length>200?records.at(-1)!.id:null};
    });
  }
  async read(request:HidRequest,cursor='') {
    if (cursor && !/^[a-f0-9]{8}-[a-f0-9]{4}-[1-8][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(cursor)) throw new DomainProblem(400,'INVALID_CURSOR','Invalid record cursor');
    const actor=request.actor;
    if (actor?.kind!=='patient'||!actor.patientId||!actor.sessionId) throw new DomainProblem(403,'PATIENT_SESSION_REQUIRED','An active patient session is required');
    const auth=await this.identity.authorizePatientSelf({correlationId:request.correlationId,
      authorization:request.header('authorization'),cookie:request.header('cookie'),origin:request.header('origin')})
      .catch(error=>{if(error instanceof IdentityApiProblem)throw new DomainProblem(error.status,error.code??'PATIENT_ACCESS_DENIED',error.message);
        throw new DomainProblem(503,'IDENTITY_SERVICE_UNAVAILABLE','Patient authorization is unavailable');});
    if(auth.patientId!==actor.patientId||auth.accountId!==actor.accountId||auth.subject!==actor.subject||auth.sessionId!==actor.sessionId)
      throw new DomainProblem(403,'PATIENT_ACCESS_DENIED','Patient authorization changed');
    return this.database.withPatientTransaction(auth,request.correlationId,async client=>{
      await client.query(PATIENT_LAB_JIT_OFF);
      const rows=await readPatientLabPage(client,auth.patientId,cursor);
      const records=rows.slice(0,200);
      await this.audit.recordWithClient(client,{correlationId:request.correlationId,actorType:'patient',actorSubject:auth.subject,
        actorAccountId:auth.accountId,patientId:auth.patientId,action:'lab.patient.released-results.read',resourceType:'released-result-collection',
        outcome:'success',purposeOfUse:'patient-self',details:{recordCount:records.length}});
      return {records,nextCursor:rows.length>200?records.at(-1)!.id:null};
    });
  }
}
