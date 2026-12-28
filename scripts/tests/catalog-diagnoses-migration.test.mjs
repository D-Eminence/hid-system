import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import test from 'node:test'

// ORD-9 (0152): its post-checks pin what the file makes (Rahman's re-review of #320, nit 6), so an edited file whose
// sealed-release trigger fires on other events, or whose trigger function lost a check, is refused. Read from the
// file itself: each CREATE TRIGGER's events as pg_trigger.tgtype, and the trigger function's body as md5(prosrc).
const repository = resolve(import.meta.dirname, '..', '..')
const sql = readFileSync(resolve(repository, 'services/ehr-api/database/migrations/0152_catalog_diagnoses.sql'), 'utf8')
const postChecks = sql.slice(sql.indexOf('-- 6. Post-checks.'))

/** pg_trigger.tgtype: 1 for each row, 2 before, 4 insert, 8 delete, 16 update, 32 truncate (64 instead of). */
function tgtype(timing, events, level) {
  const bits = { insert: 4, delete: 8, update: 16, truncate: 32 }
  return (level === 'row' ? 1 : 0) + (timing === 'before' ? 2 : timing === 'instead of' ? 64 : 0)
    + events.split(/\s+or\s+/).reduce((sum, event) => sum + bits[event], 0)
}

const triggers = [...sql.matchAll(
  /create trigger (\w+)\s+(before|after|instead of) ([a-z ]+?) on ehr\.catalog_diagnoses\s+for each (row|statement) execute function ([\w.]+)\(\);/g,
)].map(([, name, timing, events, level, fn]) => ({ name, type: tgtype(timing, events, level), fn }))

test('0152 makes three triggers on the diagnosis list, of types 27, 34 and 7', () => {
  assert.deepEqual(triggers, [
    { name: 'catalog_diagnoses_append_only', type: 27, fn: 'platform.reject_mutation' },
    { name: 'catalog_diagnoses_no_truncate', type: 34, fn: 'platform.reject_mutation' },
    { name: 'catalog_diagnoses_not_sealed', type: 7, fn: 'ehr.catalog_diagnosis_not_sealed' },
  ])
})

test('0152\'s post-checks pin each trigger by name, tgtype and function', () => {
  for (const trigger of triggers) {
    assert.match(postChecks, new RegExp(String.raw`trigger_row\.tgname = '${trigger.name}' and trigger_row\.tgtype = ${trigger.type}\b`),
      `${trigger.name} is pinned at tgtype ${trigger.type}`)
  }
  assert.match(postChecks, /trigger_row\.tgfoid = 'platform\.reject_mutation\(\)'::regprocedure/)
  assert.match(postChecks, /trigger_row\.tgfoid = 'ehr\.catalog_diagnosis_not_sealed\(\)'::regprocedure/)
})

test('0152\'s post-checks pin each trigger with no WHEN condition, no column list and no arguments', () => {
  // A trigger edited to fire only WHEN (...), or on UPDATE OF one column, keeps its tgtype, so the type alone does
  // not pin it: each post-check that names a trigger also requires tgqual, tgattr and tgnargs as CREATE TRIGGER
  // above leaves them (found in our own review of round 6).
  const plain = "trigger_row.tgqual is null and trigger_row.tgattr = ''::int2vector and trigger_row.tgnargs = 0"
  const checks = postChecks.split(/from pg_trigger trigger_row/).slice(1).map((rest) => rest.slice(0, rest.indexOf(' then')))
  for (const trigger of triggers) {
    const naming = checks.filter((check) => check.includes(`trigger_row.tgname = '${trigger.name}'`))
    assert.equal(naming.length, 1, `one post-check names ${trigger.name}`)
    assert.ok(naming[0].replace(/\s+/g, ' ').includes(plain), `${trigger.name}'s post-check requires: ${plain}`)
  }
})

test('0152\'s post-checks pin the sealed-release function\'s body: the md5 is of its body in this file', () => {
  const start = sql.indexOf('create function ehr.catalog_diagnosis_not_sealed()')
  const bodyStart = sql.indexOf('as $$', start) + 'as $$'.length
  const body = sql.slice(bodyStart, sql.indexOf('$$;', bodyStart))
  // The body refuses another kind's version and a sealed one (nit 7 and Rahman's #318 finding 2).
  assert.match(body, /if target\.kind <> 'diagnosis' then/)
  assert.match(body, /if target\.sealed then/)
  const pins = [...postChecks.matchAll(/md5\(proc\.prosrc\) = '([0-9a-f]{32})'/g)].map((match) => match[1])
  assert.deepEqual(pins, [createHash('md5').update(body).digest('hex')])
  assert.match(postChecks, /proc\.oid = 'ehr\.catalog_diagnosis_not_sealed\(\)'::regprocedure and not proc\.prosecdef\s+and md5\(proc\.prosrc\) =/)
})

// 0167 (ORD-9, Rahman's two ranking fixes after his last look at #320): one CREATE OR REPLACE of the diagnosis
// search. Its preconditions pin 0152's search by the md5 of its body, and its post-checks the md5 of its own; both
// are read here from the files, as above. Neither body names 0152 or 0167 (both name only 0149, in comments), so a
// new number at integration keeps both.
const rankingFile = 'services/ehr-api/database/migrations/0167_diagnosis_search_ranking.sql'
const ranking = readFileSync(resolve(repository, rankingFile), 'utf8')
const searchHead = 'ehr.search_catalog_diagnoses(requested_q text, requested_limit integer)'

/** The text between a function's $$ markers, as PostgreSQL stores it in pg_proc.prosrc. */
function bodyOf(text, head) {
  const start = text.indexOf(head)
  assert.ok(start >= 0, head)
  const bodyStart = text.indexOf('as $$', start) + 'as $$'.length
  return text.slice(bodyStart, text.indexOf('$$;', bodyStart))
}
const md5 = (text) => createHash('md5').update(text).digest('hex')
/** A body or file without its comment lines. */
const code = (text) => text.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n')
const searchBefore = bodyOf(sql, `create function ${searchHead}`)
const searchAfter = bodyOf(ranking, `create or replace function ${searchHead}`)
// The file's statements, after its header, with each comment line set aside (the header names what the code does).
const rankingCode = code(ranking.slice(ranking.indexOf('\n-- 0. Preconditions.\n')))

test('0167 pins 0152\'s search by the md5 of its body in 0152, and its own by the md5 of its body in 0167', () => {
  assert.equal(md5(searchBefore), '43f331b780d76226347dcf4cba313f74')
  const sections = ranking.slice(ranking.indexOf('\n-- 0. Preconditions.\n'))
  const preconditions = sections.slice(0, sections.indexOf('\n-- 1. The search ('))
  const rest = sections.slice(sections.indexOf('\n-- 3. Post-checks.\n'))
  assert.ok(preconditions.length > 0 && rest.length > 0)
  // The before-pin, once, in the preconditions; the after-pin in the "already applied" check and the post-check.
  assert.deepEqual([...preconditions.matchAll(/md5\(proc\.prosrc\) = '([0-9a-f]{32})'/g)].map((match) => match[1]), [md5(searchBefore)])
  assert.match(preconditions, new RegExp(`= '${md5(searchAfter)}' then\\s+raise exception using errcode = '55000', message = '0167: already applied';`))
  assert.deepEqual([...rest.matchAll(/md5\(proc\.prosrc\) = '([0-9a-f]{32})'/g)].map((match) => match[1]),
    [md5(searchAfter), '8b3c964d6b9f34c557210acfe1f986ff'])
  assert.notEqual(md5(searchAfter), md5(searchBefore))
  // 0149's query helper, which both bodies call, pinned as 0152 pins it.
  assert.ok(sql.includes("is distinct from '8b3c964d6b9f34c557210acfe1f986ff'"))
  assert.ok(preconditions.includes("is distinct from '8b3c964d6b9f34c557210acfe1f986ff'"))
  for (const body of [searchBefore, searchAfter]) assert.doesNotMatch(body, /\b01[56][0-9]\b/)
})

test('0167 restates the search\'s signature, columns, language, STABLE, SECURITY DEFINER and search_path', () => {
  const declaration = (text, create) => {
    const start = text.indexOf(`${create} ${searchHead}`)
    return text.slice(start + create.length + 1, text.indexOf('as $$', start)).trim().replace(/\s+/g, ' ')
  }
  const made = declaration(sql, 'create function')
  assert.equal(made, `${searchHead} returns table (code text, title text, matched_name text, list_version text, more boolean) `
    + 'language plpgsql stable security definer set search_path = pg_catalog, pg_temp')
  assert.equal(declaration(ranking, 'create or replace function'), made)
  assert.ok(searchAfter.startsWith('\n#variable_conflict use_column\ndeclare\n'))
  // No lock and no busy refusal; declarations of plain types only (a %TYPE or %ROWTYPE would look up a table).
  assert.doesNotMatch(rankingCode, /\block table\b|'55P03'|%rowtype|%type\b/i)
  // Every refusal of the file's own (the search's body keeps 22023 CATALOG_SEARCH_INVALID) is 55000 "0167: ...".
  const outside = rankingCode.replace(code(searchAfter), '')
  assert.ok(outside.length < rankingCode.length)
  const refusals = [...outside.matchAll(/errcode = '([0-9A-Z]{5})',\s*message = '([^']*)/g)]
  assert.equal(refusals.length, 8)
  for (const [, code, message] of refusals) {
    assert.equal(code, '55000', message)
    assert.ok(message.startsWith('0167: '), message)
  }
})

test('0167\'s body is 0152\'s but for the two fixes, the new key, Ola\'s four addenda and their comments', () => {
  // Fix 1 (Rahman's form): the shortened word or the word as typed is one of the entry's own words, listed once per row.
  assert.match(searchAfter, /where not \(array\[word\.shortened_word, word\.shortened_word \|\| 's'\] && found\.entry_words\)/)
  assert.match(searchAfter, /string_to_array\(btrim\(candidate\.title_words \|\| ' '\s+\|\| regexp_replace\(lower\(candidate\.other_names\), '\[\^\[:alnum:\]\]\+', ' ', 'g'\)\), ' '\) as entry_words/)
  // Fix 2: every word of q, cut to 40 characters, not stopped at 6; 0 for a one-word q, and for a q of an ICD-11 code's
  // shape, the first key's with a digit third (Ola's two addenda: "type 1" and "lung ca" have the first key's shape but
  // are counted); the fourth key.
  // Ola's third addendum: for the count only, the text the words are split from (typed_text) reads "w/o", "w.o" and
  // "w/out" (any case, spaces at the mark or not, no letter or digit just before or after) as without, then "w/" (no
  // letter or digit just before, no digit just after) as with. Once each, in that order, with no backslash; the match,
  // exact and starts still read searched (the line-by-line check below).
  const withoutShorthand = "'(?<![[:alnum:]])w[[:space:]]*(/[[:space:]]*o(ut)?|[.][[:space:]]*o)(?![[:alnum:]])'"
  const withShorthand = "'(?<![[:alnum:]])w[[:space:]]*/(?![[:digit:]])', 'with ', 'g'"
  assert.equal(searchAfter.split(withoutShorthand).length - 1, 1)
  assert.equal(searchAfter.split(withShorthand).length - 1, 1)
  for (const pattern of [withoutShorthand, withShorthand]) assert.ok(!pattern.includes('\\'), pattern)
  assert.match(searchAfter, /typed_text := regexp_replace\(regexp_replace\(lower\(searched\),\s+'[^']+',\s+'without', 'g'\),\s+'[^']+', 'with ', 'g'\);\s+typed_words := array\(select left\(split\.word, 40\)\s+from regexp_split_to_table\(typed_text, '\[\^\[:alnum:\]\]\+'\) as split\(word\)\s+where split\.word <> ''\);/)
  assert.ok(searchAfter.indexOf(withoutShorthand) < searchAfter.indexOf(withShorthand))
  assert.match(searchAfter, /case when cardinality\(typed_words\) < 2\s+or \(typed_code is not null and substr\(typed_code, 3, 1\) ~ '\[0-9\]'\) then 0/)
  // Ola's addenda: when q has the word with (the fourth: with or without the word without), the count reads the
  // entry's words with each "without ..." clause (the word without, as q is split, to the next , or ; or the next word
  // with, or the end: a , is first put before each word with) taken out of the title and of our other names, listed
  // once per row beside entry_words; null, so the entry's own words, for any other q or an entry with no such letters.
  // The patterns have no backslash, so standard_conforming_strings cannot change them. Fix 1's whole-word check still
  // reads every word (entry_words, above). The same two patterns mark q's own clauses and the entry's clause words
  // (the fourth addendum, below): twice in counted_words, once each in positive_words, excluded_words and clause_words.
  const clause = "'(?<![[:alnum:]])without(?![[:alnum:]])[^,;]*'"
  const withComma = "'(?<![[:alnum:]])with(?![[:alnum:]])', ',with', 'g'"
  assert.equal(searchAfter.split(clause).length - 1, 5)
  assert.equal(searchAfter.split(withComma).length - 1, 5)
  assert.equal(searchAfter.split(`${clause}, ' ', 'g')`).length - 1, 3)
  assert.equal(searchAfter.split(`${clause}, 'g') as clause(clause_text)`).length - 1, 2)
  assert.doesNotMatch(code(searchAfter), /\\[mMyY]/)
  assert.match(searchAfter, /case when 'with' = any\(typed_words\)\s+and \(strpos\(candidate\.title_words, 'without'\) > 0\s+or strpos\(lower\(candidate\.other_names\), 'without'\) > 0\)\s+then string_to_array\(btrim\(regexp_replace\(regexp_replace\(regexp_replace\(lower\(candidate\.title\),/)
  assert.match(searchAfter, /unnest\(coalesce\(found\.counted_words, found\.entry_words\)\) as entry\(word\)\s+where starts_with\(entry\.word, typed\.word\)/)
  assert.equal(searchAfter.split('found.counted_words').length - 1, 1)
  // Ola's fourth addendum: q's own "without ..." clauses, read as an entry's are, give its excluded words (the word
  // without itself not counted); every other word of q is a positive word, counted as above (the words outside the
  // entry's clauses when q has the word with, else all its words); the excluded words count only in the words of the
  // entry's own clauses (the word without not among them either), listed once per row only for a q with excluded words
  // and an entry with the letters without. With no word without in q every word is positive and nothing is excluded,
  // so the count is as before. Each rule below is one a mutant of the body breaks: excluded words counted as positive
  // or against all the entry's words, the word without counted, or the clause rule applied by another test of q than
  // its word with (for a q with no word without, say).
  assert.match(searchAfter, /positive_words := array\(select left\(split\.word, 40\)\s+from regexp_split_to_table\(regexp_replace\(regexp_replace\(typed_text,\s+'[^']+', ',with', 'g'\),\s+'[^']+', ' ', 'g'\), '\[\^\[:alnum:\]\]\+'\)\s+as split\(word\)\s+where split\.word <> ''\);/)
  assert.match(searchAfter, /excluded_words := array\(select left\(split\.word, 40\)\s+from regexp_matches\(regexp_replace\(typed_text,\s+'[^']+', ',with', 'g'\),\s+'[^']+', 'g'\) as clause\(clause_text\)\s+cross join lateral regexp_split_to_table\(clause\.clause_text\[1\], '\[\^\[:alnum:\]\]\+'\)\s+as split\(word\)\s+where split\.word <> '' and split\.word <> 'without'\);/)
  assert.match(searchAfter, /case when cardinality\(excluded_words\) > 0\s+and \(strpos\(candidate\.title_words, 'without'\) > 0\s+or strpos\(lower\(candidate\.other_names\), 'without'\) > 0\)\s+then array\(select split\.word\s+from regexp_matches\(regexp_replace\(lower\(candidate\.title \|\| '; '\s+\|\| candidate\.other_names\), '[^']+', ',with', 'g'\),\s+'[^']+', 'g'\) as clause\(clause_text\)\s+cross join lateral regexp_split_to_table\(clause\.clause_text\[1\], '\[\^\[:alnum:\]\]\+'\)\s+as split\(word\)\s+where split\.word <> '' and split\.word <> 'without'\)\s+end as clause_words,/)
  assert.match(searchAfter, /else \(select count\(\*\)::integer from unnest\(positive_words\) as typed\(word\)\s+where exists \(select 1\s+from unnest\(coalesce\(found\.counted_words, found\.entry_words\)\) as entry\(word\)\s+where starts_with\(entry\.word, typed\.word\)\)\)\s+\+ \(select count\(\*\)::integer from unnest\(excluded_words\) as typed\(word\)\s+where exists \(select 1 from unnest\(found\.clause_words\) as entry\(word\)\s+where starts_with\(entry\.word, typed\.word\)\)\) end as words_named/)
  assert.equal(searchAfter.split('found.clause_words').length - 1, 1)
  assert.equal(searchAfter.split("split.word <> 'without'").length - 1, 2)
  // typed_words is read for the one-word rule and the word with only; the count reads positive_words and
  // excluded_words, and the clause rule is chosen by the word with alone.
  assert.equal(code(searchAfter).split('typed_words').length - 1, 4)
  assert.equal(code(searchAfter).split("'without' <> all").length - 1, 0)
  assert.equal(code(searchAfter).split("'without' = any").length - 1, 0)
  assert.match(searchAfter, /order by shown\.code_hit desc, shown\.name_is_q desc, shown\.starts_with_q desc,\s+shown\.words_named desc, length\(shown\.title\), lower\(shown\.title\) collate "C", shown\.code collate "C"\)/)
  // Line by line, with comments set aside and indentation kept, 0167's body is 0152's with these edits, in this order
  // and nowhere else: so a line moved (typed_words set before the loop, say, where the second attempt would count the
  // words as typed) or re-indented fails here even with the md5 pins updated to match.
  const edits = [
    {
      find: ['  exact text;'],
      put: ['  exact text;', '  typed_words text[];', '  typed_text text;', '  positive_words text[];', '  excluded_words text[];'],
    },
    {
      find: ["    exact := btrim(regexp_replace(lower(searched), '[^[:alnum:]]+', ' ', 'g'));"],
      put: [
        "    exact := btrim(regexp_replace(lower(searched), '[^[:alnum:]]+', ' ', 'g'));",
        '    typed_text := regexp_replace(regexp_replace(lower(searched),',
        `                    ${withoutShorthand},`,
        "                    'without', 'g'),",
        `                    ${withShorthand});`,
        '    typed_words := array(select left(split.word, 40)',
        "                           from regexp_split_to_table(typed_text, '[^[:alnum:]]+') as split(word)",
        "                          where split.word <> '');",
        '    positive_words := array(select left(split.word, 40)',
        '                              from regexp_split_to_table(regexp_replace(regexp_replace(typed_text,',
        `                                     ${withComma}),`,
        `                                     ${clause}, ' ', 'g'), '[^[:alnum:]]+')`,
        '                                     as split(word)',
        "                             where split.word <> '');",
        '    excluded_words := array(select left(split.word, 40)',
        '                              from regexp_matches(regexp_replace(typed_text,',
        `                                     ${withComma}),`,
        `                                     ${clause}, 'g') as clause(clause_text)`,
        "                                   cross join lateral regexp_split_to_table(clause.clause_text[1], '[^[:alnum:]]+')",
        '                                     as split(word)',
        "                             where split.word <> '' and split.word <> 'without');",
      ],
    },
    {
      // The coordinator's review of 4 Dec 2026: found is read once, so PostgreSQL inlined it and made each row's
      // counted_words and clause_words again for each word of q inside the count's subqueries; kept, they are made once.
      find: ['      found as ('],
      put: ['      found as materialized ('],
    },
    {
      find: ['               compared.title as compared_title,'],
      put: [
        '               compared.title as compared_title,',
        "               string_to_array(btrim(candidate.title_words || ' '",
        "                 || regexp_replace(lower(candidate.other_names), '[^[:alnum:]]+', ' ', 'g')), ' ') as entry_words,",
        "               case when 'with' = any(typed_words)",
        "                         and (strpos(candidate.title_words, 'without') > 0",
        "                              or strpos(lower(candidate.other_names), 'without') > 0)",
        '                    then string_to_array(btrim(regexp_replace(regexp_replace(regexp_replace(lower(candidate.title),',
        `                           ${withComma}),`,
        `                           ${clause}, ' ', 'g'), '[^[:alnum:]]+', ' ', 'g') || ' '`,
        '                         || regexp_replace(regexp_replace(regexp_replace(lower(candidate.other_names),',
        `                           ${withComma}),`,
        `                           ${clause}, ' ', 'g'), '[^[:alnum:]]+', ' ', 'g')), ' ')`,
        '               end as counted_words,',
        '               case when cardinality(excluded_words) > 0',
        "                         and (strpos(candidate.title_words, 'without') > 0",
        "                              or strpos(lower(candidate.other_names), 'without') > 0)",
        '                    then array(select split.word',
        "                                 from regexp_matches(regexp_replace(lower(candidate.title || '; '",
        `                                        || candidate.other_names), ${withComma}),`,
        `                                        ${clause}, 'g') as clause(clause_text)`,
        "                                      cross join lateral regexp_split_to_table(clause.clause_text[1], '[^[:alnum:]]+')",
        '                                        as split(word)',
        "                                where split.word <> '' and split.word <> 'without')",
        '               end as clause_words,',
      ],
    },
    {
      find: ['                 as compared_other'],
      put: [
        '                 as compared_other,',
        '               case when cardinality(typed_words) < 2',
        "                         or (typed_code is not null and substr(typed_code, 3, 1) ~ '[0-9]') then 0",
        '                    else (select count(*)::integer from unnest(positive_words) as typed(word)',
        '                           where exists (select 1',
        '                                           from unnest(coalesce(found.counted_words, found.entry_words)) as entry(word)',
        '                                          where starts_with(entry.word, typed.word)))',
        '                         + (select count(*)::integer from unnest(excluded_words) as typed(word)',
        '                             where exists (select 1 from unnest(found.clause_words) as entry(word)',
        '                                            where starts_with(entry.word, typed.word))) end as words_named',
      ],
    },
    {
      find: [
        "                                where word.shortened_word <> all (string_to_array(btrim(found.title_words || ' '",
        "                                        || regexp_replace(lower(found.other_names), '[^[:alnum:]]+', ' ', 'g')), ' '))))),",
      ],
      put: ["                                where not (array[word.shortened_word, word.shortened_word || 's'] && found.entry_words)))),"],
    },
    {
      find: [
        '               row_number() over (order by shown.code_hit desc, shown.name_is_q desc, shown.starts_with_q desc,',
        '                 length(shown.title), lower(shown.title) collate "C", shown.code collate "C") as position',
      ],
      put: [
        '               row_number() over (order by shown.code_hit desc, shown.name_is_q desc, shown.starts_with_q desc,',
        '                 shown.words_named desc, length(shown.title), lower(shown.title) collate "C", shown.code collate "C")',
        '                 as position',
      ],
    },
  ]
  const expected = code(searchBefore).split('\n')
  let from = 0
  for (const { find, put } of edits) {
    const at = (index) => find.every((line, offset) => expected[index + offset] === line)
    const places = expected.map((_, index) => index).filter(at)
    assert.equal(places.length, 1, `0152's body has once: ${find[0].trim()}`)
    assert.ok(places[0] >= from, `in order: ${find[0].trim()}`)
    expected.splice(places[0], find.length, ...put)
    from = places[0] + put.length
  }
  assert.deepEqual(code(searchAfter).split('\n'), expected)
})

test('0167\'s comment on the search names both fixes, the four addenda and the order as built', () => {
  // The third review: no other check read the comment, so a stale description of the order (a clause that no longer
  // ends at the word with, say) passed every test. Its text is pinned whole here, its quotes undoubled.
  const comments = [...ranking.matchAll(/^comment on function ([^\n]+) is\n {2}'((?:[^']|'')*)';$/gm)]
  assert.equal(comments.length, 1)
  const [statement, target, quoted] = comments[0]
  assert.equal(target, 'ehr.search_catalog_diagnoses(text, integer)')
  // Set after the search is made, and before the post-checks.
  assert.ok(ranking.indexOf(statement) > ranking.indexOf(`create or replace function ${searchHead}`))
  assert.ok(ranking.indexOf(statement) < ranking.indexOf('\n-- 3. Post-checks.\n'))
  // The whole comment, in its parts: what matches (fix 1), the code first, then the order with the count (fix 2) and
  // the addenda's rules (the shorthand, the clause rule, q's own clauses), the limit and the refusal.
  const parts = [
    "0152 (ORD-9), 0167 (ORD-9, Rahman's two ranking fixes, with Ola's four addenda): ",
    "the active ICD-11 release's entries whose code and title or one other name has a word starting with "
      + 'each word of q ',
    "(a word-final 's dropped from q; when nothing matched, once more with a final s dropped from words of 4 or more "
      + 'letters, each word so shortened, or the word as typed, then a whole word of the title or of one other name); ',
    'the entry whose code q is (with or without its dot, or with spaces at its dot, and with any run of characters '
      + 'that are neither letters nor digits taken off both ends; its own dot stays) first, ',
    'then a title or other name that is q, then names starting with q, ',
    'then, for q of 2 or more words (w/o, w.o and w/out read as the word without, and w/ as the word with) not shaped '
      + "like an ICD-11 code, entries naming more of q's words (every word of q, not only the first 6, that starts a word "
      + 'of the title or of one other name, never a code part, ',
    'nor, when q has the word with, a word of a "without ..." clause, which ends at the next comma, semicolon or word '
      + 'with; ',
    'a word of a "without ..." clause of q itself counts only when it starts a word of such a clause of the entry, and '
      + 'the word without of q not at all), ',
    'then shorter titles, then A to Z; at most limit (1-25) and whether more matched. ',
    '22023 CATALOG_SEARCH_INVALID for q outside 2-100 characters or a limit outside 1-25.',
  ]
  assert.equal(quoted.replaceAll("''", "'"), parts.join(''))
})
