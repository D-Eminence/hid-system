-- 0182 NOT SIGNED: one place for the comparison that lists existing patients
-- for an approver when a patient is registered, and the search again before a
-- registration without a NIN is approved. Written on staging-novu-ci-20261005
-- (0001-0171 applied), after #430's 0172, SX-6's 0173, ID-8's 0174-0175 and
-- CHW-1's 0176, none of which it reads or replaces, and 0177 (a second person
-- approves a new patient), which must be applied first: this file refuses
-- without it. The declaration in config/production-schema-compatibility.json
-- is signed separately: its reviewed_by stays empty until the owner signs.
--
-- A listed patient is a prompt for a person to review, never proof of
-- identity. Nothing here links, merges or creates a record.
--
-- WHAT IT DOES (nothing else)
-- 1. Ten functions, each with the desk command's owner. Six compare, all
--    SECURITY INVOKER, STABLE or IMMUTABLE, no table written, run only by the
--    others as their owner:
--      identity.registration_name(text): a name for comparing (no marks, no
--        case, words separated by one space);
--      identity.registration_words(text): its words without titles;
--      identity.registration_word_level(text, text, boolean) and
--      identity.registration_name_level(text, text, boolean): 3 the same,
--        2 close, 0 neither;
--      identity.registration_match_score(...): 75-95 for two sets of names and
--        date of birth an approver should compare, else null (75: the same date
--        of birth and the same last name, whatever is written there);
--      identity.registration_scores(text, text, date): the active patients
--        with a score.
--    One is the list for a registration with a NIN, SECURITY DEFINER, STABLE:
--      identity.registration_candidates(text, text, date): those patients,
--        best first, for a member who may register or approve here, of this
--        facility's seal: the rows patients_registration_read shows, its
--        permission asked once and not of every patient born that year.
--    Two are the list for a registration without a NIN, SECURITY INVOKER and
--    STABLE, run only by the commands below as their owner:
--      identity.registration_matches_without_nin(...): those patients, and
--        0130's and 0145's others: the same phone, the stated Health ID;
--      identity.unlisted_matches_without_nin(uuid): those who match a
--        registration now and are not listed for it.
--    One is a command, SECURITY DEFINER:
--      identity.search_again_without_nin(uuid): for an approver of the
--        registration's facility who did not start it, while it is under
--        review: lists those patients, moves its version, so an approver who
--        read it before must read it again, writes its event, and answers how
--        many. It decides nothing.
-- 2. identity.register_patient_without_nin(...) (0130, 0145) uses them for its
--    list, for open registrations, for an unknown record in review, and for the
--    kinds it records. Its phone, stated Health ID and sealed facility rules do
--    not change; it still lists 20, the stated Health ID's patient first and
--    then the best. It counts the open registrations before it reads the list,
--    so one approved meanwhile is in the count or in the list.
-- 3. identity.review_patient_without_nin(...) (0130): "a new patient" searches
--    again first and is refused, REGISTRATION_NEW_MATCH_FOUND, while someone
--    who matches is not listed, as 0177's release does for a NIN case. Linking
--    and rejecting do not search. One approval of a new patient at a time: it
--    takes the lock 'registration-approve-new', as Identity's approve-new for a
--    NIN case does with this release, then the desk's for the date of birth.
--    Its two outbox events carry the version the case has after the decision (it
--    was always 2, and the search again can move it).
-- 4. identity.validate_registration_case_write() (0011, 0130, 0177): for a case
--    without a NIN, one more transition, review_required -> review_required,
--    only when a patient was listed for it since the transaction began, by an
--    approver who did not start it. It names no reviewer (the table's checks).
-- 5. One policy, registration_candidates_command_create on
--    identity.registration_case_candidates: the table's owner may list a
--    patient, so the command can where the owner is not a superuser (row
--    security is forced on the table, and its other insert policy is for the
--    member who started a case or, for a NIN case, an approver). No runtime
--    role is the owner, so none may do anything new.
-- 2, 3 and 4 are exact replacements in each function's own text, its md5 pinned
-- before and after. CREATE OR REPLACE keeps owner, ACL, SECURITY DEFINER and
-- search_path.
-- The search again has one form of the phone, the usual one (0130 stores no
-- other); the desk's first search also has the older +2340 form. For a child
-- registered without a phone there is no row that keeps the stated Health ID
-- (0130), so only the desk's first search has it.
-- Two desks registering the same person at the same moment wait for each other
-- for the same date of birth only, as since 0130.
-- identity.identify_unknown_patient (0145) is not changed and keeps its own
-- comparison. Identity's NIN route calls identity.registration_candidates with
-- this release and lists those from 76. Runtime grant: EXECUTE for
-- hid_identity_runtime on that list and on the command, nothing else.
--
-- Old services on this schema: today's identity-api registers, links and rejects
-- as before. The new refusal is raised as VERSION_CONFLICT, which it has words
-- for ("This registration has changed. Reload it and try again.", 412), with the
-- reason, REGISTRATION_NEW_MATCH_FOUND, as the detail; nothing is written. Its
-- own reading does not list the new match: that takes this release's.
--
-- Locks: ACCESS EXCLUSIVE on identity.registration_case_candidates for CREATE
-- POLICY, held to commit: a few milliseconds. NOWAIT, 50 attempts 100 ms apart
-- (about 5 seconds), else 55P03 "...stayed busy for 5 seconds; nothing applied;
-- run the release again at a quieter time". When this transaction already holds
-- an earlier migration's strong locks (the runner's dry run), one attempt and
-- 55P03 "...so it does not wait; ..." at once. Both are the runner's retryable
-- busy refusals. The rest is pg_proc rows only. Undo: the policy; 0145's body of
-- identity.register_patient_without_nin, 0130's of
-- identity.review_patient_without_nin and 0177's of the trigger function; then,
-- once no Identity image of this release is running and 0182's lines are out of
-- runtime-grants.sql, drop the ten functions. It becomes a migration only if
-- the owner signs it.

do $migration$
declare
  desk constant regprocedure := to_regprocedure('identity.register_patient_without_nin(uuid, text, text, date, text, text, text, bytea, bytea, text, text, text, text, text)');
  -- The three functions it edits in place, their md5 before and after.
  edited constant regprocedure[] := array[desk,
    to_regprocedure('identity.review_patient_without_nin(uuid, bigint, text, uuid, text, text, text, text)'),
    to_regprocedure('identity.validate_registration_case_write()')];
  body_before constant text[] := array['9d52fa7bac6a2eeb0761104ebba2a4ed', '3882239423c8ff89004346b744d1fa50',
    '996995a64e17c2ae7971f44d25be7c0d'];
  body_after constant text[] := array['159e55d242ec3e78d48b2dc2d9979110', 'c5b8f122bb0fd04f155a7ece335997e3',
    '90b94b357723b70c2b3f53921416e8d8'];
  functions constant text[] := array[
    'identity.registration_name(text)',
    'identity.registration_words(text)',
    'identity.registration_word_level(text, text, boolean)',
    'identity.registration_name_level(text, text, boolean)',
    'identity.registration_match_score(text, text, date, text, text, date)',
    'identity.registration_scores(text, text, date)',
    'identity.registration_candidates(text, text, date)',
    'identity.registration_matches_without_nin(text, text, date, character[], text)',
    'identity.unlisted_matches_without_nin(uuid)',
    'identity.search_again_without_nin(uuid)'];
  -- The two Identity runs, as their owner. Only they, the desk command and the approver's run the others.
  commands constant text[] := array[
    'identity.registration_candidates(text, text, date)',
    'identity.search_again_without_nin(uuid)'];
  desk_owner regrole;
  signature text;
  attributes_before text[];
  source text;
  target integer;
  old_part text[];
  new_part text[];
  part_of constant integer[] := array[1, 1, 1, 1, 2, 2, 2, 3]; -- which of the three each part is in
  part integer;
  attempt integer := 0;
  holding constant boolean := exists (
    select 1 from pg_locks held
      join pg_class relation on relation.oid = held.relation
      join pg_namespace namespace on namespace.oid = relation.relnamespace
     where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
       and held.database = (select database_row.oid from pg_database database_row
                             where database_row.datname = current_database())
       and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')
       and namespace.nspname <> 'migration');
begin
  if desk is null or to_regclass('identity.unknown_patients') is null then
    raise exception using errcode = '55000', message = '0182: 0001-0171 must be applied first';
  end if;
  -- 0177 lets an approver who did not start a case answer "a new patient"; it comes first.
  if coalesce((select position('0177' in proc.prosrc) from pg_proc proc
                where proc.oid = to_regprocedure('identity.validate_registration_case_write()')), 0) = 0 then
    raise exception using errcode = '55000', message = '0182: 0177 must be applied first; nothing applied';
  end if;
  if to_regprocedure('identity.registration_candidates(text, text, date)') is not null then
    raise exception using errcode = '55000', message = '0182: already applied';
  end if;
  if getdatabaseencoding() <> 'UTF8' then
    raise exception using errcode = '55000', message = '0182: the database encoding must be UTF8';
  end if;
  -- PL/pgSQL would only miss it at the first call.
  if to_regcollation('pg_catalog."und-x-icu"') is null then
    raise exception using errcode = '55000', message = '0182: the database has no und-x-icu collation; nothing applied';
  end if;
  for target in 1 .. cardinality(edited) loop
    if (select md5(proc.prosrc) from pg_proc proc where proc.oid = edited[target]) is distinct from body_before[target] then
      raise exception using errcode = '55000',
        message = format('0182: function %s of the three is not as 0130, 0145 and 0177 left it; nothing applied', target);
    end if;
    if not pg_has_role(current_user, (select proc.proowner from pg_proc proc where proc.oid = edited[target]), 'USAGE') then
      raise exception using errcode = '42501',
        message = format('0182: the applier does not own %s (nor inherit its owner)', edited[target]);
    end if;
    attributes_before[target] := (select format('%s|%s|%s|%s|%s', proc.proowner, proc.proacl, proc.prosecdef,
      proc.provolatile, proc.proconfig) from pg_proc proc where proc.oid = edited[target]);
  end loop;
  desk_owner := (select proc.proowner::regrole from pg_proc proc where proc.oid = desk);
  if (select relation.relowner from pg_class relation where relation.oid = 'identity.registration_case_candidates'::regclass)
     <> desk_owner then
    raise exception using errcode = '55000',
      message = '0182: identity.registration_case_candidates and the desk command have different owners; nothing applied';
  end if;
  loop
    attempt := attempt + 1;
    begin
      lock table identity.registration_case_candidates in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0182: identity.registration_case_candidates is busy, and this transaction already holds an earlier '
            || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0182: identity.registration_case_candidates stayed busy for 5 seconds; nothing applied; run the '
            || 'release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;

  -- 1. The comparison.
  create function identity.registration_name(name_value text) returns text
  language plpgsql immutable strict parallel safe
  set search_path = pg_catalog, pg_temp
  as $function$
begin
  -- 'N/A' is no name; the initials N. A. are.
  if name_value collate "C" ~* '^\s*n\s*/\s*a[\s.]*$' then return ''; end if;
  -- Capitals and marks go; letters that decomposition leaves whole (such as the hooked letters in Hausa names) are
  -- written plainly. The collations are named, so the answer does not depend on the database's locale.
  return left(btrim(regexp_replace(regexp_replace(
    translate(regexp_replace(lower(normalize(name_value, NFKD) collate "und-x-icu") collate "C",
        '[\u0300-\u036f\u0610-\u061a\u064b-\u065f\u0670\u1ab0-\u1aff\u1dc0-\u1dff\u20d0-\u20ff\ufe20-\ufe2f]', '', 'g'),
      'ɓɗƙƴŋɛɔəǝıłøđ', 'bdkyneoeeilod'),
    '[\u0027\u0060\u02bb\u02bc\u2018\u2019]', '', 'g'),
    '[\u0001-\u002f\u003a-\u0040\u005b-\u0060\u007b-\u00bf\u2000-\u206f]+', ' ', 'g')), 100);
end
$function$;

  create function identity.registration_words(name_value text) returns text[]
  language sql immutable strict parallel safe
  set search_path = pg_catalog, pg_temp
  as $function$
  -- The words that say who: 'baby' and the like never do, a title or a joined opening only when it stands alone. Short
  -- and other everyday forms of three names are written as the name.
  select coalesce(array_agg(said order by place) filter (where word <> all (array['alhaji', 'alhaja', 'alh', 'hajiya',
             'hajia', 'hajj', 'haj', 'mallam', 'malam', 'malama', 'mall', 'mal', 'chief', 'elder', 'otunba', 'mr', 'mrs',
             'miss', 'ms', 'madam', 'sir', 'dr', 'doctor', 'engr', 'engineer', 'barr', 'barrister', 'pastor', 'evang', 'rev',
             'reverend', 'prof', 'professor', 'hon', 'of', 'abdul', 'abdu', 'abd', 'al', 'el', 'oluwa', 'nana', 'ibn', 'bin',
             'bint', 'dan'])),
           array_agg(said order by place), '{}')
    from unnest(string_to_array(name_value, ' ')) with ordinality given(word, place)
   cross join lateral (select case when word in ('mohd', 'muhd', 'md', 'moh', 'muh') then 'mohammed'
           when word in ('ahmadu', 'amadu') then 'ahmad' when word = 'umoru' then 'umar' else word end as said) written
   where word <> all (array['baby', 'boy', 'girl', 'twin', 'infant', 'newborn', 'child', 'unknown', 'nil', 'nill',
           'none', 'na', 'xxx'])
$function$;

  create function identity.registration_word_level(one_word text, other_word text, close_too boolean) returns integer
  language plpgsql immutable strict parallel safe
  set search_path = pg_catalog, pg_temp
  as $function$
declare
  heard text[];
  one_rest text;
  other_rest text;
  shorter text;
  longer text;
  most integer;
  row_before integer[];
  row_previous integer[];
  row_current integer[];
  edits integer;
begin
  if one_word = other_word then return case when one_word <> '' then 3 else 0 end; end if;
  if not close_too or least(length(one_word), length(other_word)) < 3 then return 0; end if;

  -- One spelling for letters and pairs that are written more than one way.
  select array_agg(regexp_replace(regexp_replace(regexp_replace(regexp_replace(
           replace(replace(replace(replace(replace(replace(replace(replace(replace(given.word,
             'ph', 'f'), 'kh', 'k'), 'th', 't'), 'ck', 'k'), 'q', 'k'), 'ou', 'u'), 'oo', 'u'), 'ee', 'i'), 'y', 'i'),
           '(.)h(?![aeiou])', '\1', 'g'), '(.)\1+', '\1', 'g'), 'ie$', 'i'), '^oluwa', 'olu') order by given.place) into heard
    from unnest(array[one_word, other_word]) with ordinality given(word, place);
  if length(heard[1]) <= length(heard[2]) then shorter := heard[1]; longer := heard[2];
  else shorter := heard[2]; longer := heard[1]; end if;
  -- The same, the same with another ending, or a short form inside the long one.
  if length(shorter) >= 3 and (longer = shorter
     or longer = any (array[shorter || 'a', shorter || 'e', shorter || 'i', shorter || 'u', shorter || 't', shorter || 'at',
       shorter || 'tu', shorter || 'atu'])
     -- Ahmad and Ahmed are not short for Muhammad and Mohammed.
     or (length(shorter) >= 4 and position(shorter in longer) > 0
         and not (shorter in ('amad', 'amed', 'amadu') and longer like 'm%'))) then
    return 2;
  end if;

  -- At most one edit (two in a long word), as typed or as heard; a swap of neighbours is one. In a three-letter word
  -- only a letter more. An 'abdul' they share is not counted.
  for attempt in 1 .. 2 loop
    one_rest := case attempt when 1 then one_word else heard[1] end;
    other_rest := case attempt when 1 then other_word else heard[2] end;
    if one_rest like 'abdul_%' and other_rest like 'abdul_%' then
      one_rest := substr(one_rest, 6); other_rest := substr(other_rest, 6);
    end if;
    continue when least(length(one_rest), length(other_rest)) < 3
      or (length(one_rest) = 3 and length(other_rest) = 3);
    most := case when least(length(one_rest), length(other_rest)) >= 8 then 2 else 1 end;
    continue when abs(length(one_rest) - length(other_rest)) > most;
    while one_rest <> '' and left(one_rest, 1) = left(other_rest, 1) loop
      one_rest := substr(one_rest, 2); other_rest := substr(other_rest, 2);
    end loop;
    while one_rest <> '' and right(one_rest, 1) = right(other_rest, 1) loop
      one_rest := left(one_rest, -1); other_rest := left(other_rest, -1);
    end loop;
    if greatest(length(one_rest), length(other_rest)) <= most
       or (length(one_rest) = 2 and one_rest = reverse(other_rest)) then
      return 2;
    end if;
    continue when most < 2;
    row_previous := array(select generate_series(0, length(other_rest)));
    for i in 1 .. length(one_rest) loop
      row_current := array[i];
      for j in 1 .. length(other_rest) loop
        edits := least(row_previous[j + 1] + 1, row_current[j] + 1, row_previous[j]
          + case when substr(one_rest, i, 1) = substr(other_rest, j, 1) then 0 else 1 end);
        if i > 1 and j > 1 and substr(one_rest, i, 1) = substr(other_rest, j - 1, 1)
           and substr(one_rest, i - 1, 1) = substr(other_rest, j, 1) then
          edits := least(edits, row_before[j - 1] + 1);
        end if;
        row_current := row_current || edits;
      end loop;
      row_before := row_previous;
      row_previous := row_current;
    end loop;
    if row_previous[length(other_rest) + 1] <= most then return 2; end if;
  end loop;

  -- The same consonants, at least three of them, in names that differ in their vowels.
  if length(shorter) < 4 then return 0; end if;
  -- After an 'abdul' they share, z and s are one sound and h may be left out.
  if shorter like 'abdul_%' and longer like 'abdul_%' then
    heard := array[translate(heard[1], 'zh', 's'), translate(heard[2], 'zh', 's')];
  end if;
  select array_agg(regexp_replace(left(sound.word, 1) || regexp_replace(substr(sound.word, 2), '[aeiou]', '', 'g'),
           '(.)\1+', '\1', 'g') order by sound.place) into heard
    from (select given.place, regexp_replace(regexp_replace(given.word, '(atu|at|a|u)$', ''), '^[aeiou]+', '*') as word
            from unnest(heard) with ordinality given(word, place)) sound;
  return case when heard[1] = heard[2] and length(ltrim(heard[1], '*')) >= 3 then 2 else 0 end;
end
$function$;

  create function identity.registration_name_level(one_name text, other_name text, close_too boolean) returns integer
  language plpgsql immutable strict parallel safe
  set search_path = pg_catalog, pg_temp
  as $function$
declare
  one_words constant text[] := identity.registration_words(one_name);
  other_words constant text[] := identity.registration_words(other_name);
  best integer;
begin
  -- As typed first, then word by word. Neither says who: the same, as far as it goes.
  if one_words = '{}' or other_words = '{}' then return case when one_words = other_words then 3 else 0 end; end if;
  best := identity.registration_word_level(replace(one_name, ' ', ''), replace(other_name, ' ', ''), close_too);
  if best < 3 and (one_words <> array[one_name] or other_words <> array[other_name]) then
    best := greatest(best, coalesce((
      select max(identity.registration_word_level(one_part, other_part, close_too))
        from unnest(one_words) one_part, unnest(other_words) other_part
       where length(one_part) >= 3 and length(other_part) >= 3), 0));
  end if;
  return best;
end
$function$;

  create function identity.registration_match_score(
    one_first text, one_last text, one_dob date, other_first text, other_last text, other_dob date) returns smallint
  language plpgsql immutable strict parallel safe
  set search_path = pg_catalog, pg_temp
  as $function$
declare
  same_year constant boolean := extract(year from one_dob) = extract(year from other_dob);
  one_month constant integer := extract(month from one_dob);
  one_day constant integer := extract(day from one_dob);
  other_month constant integer := extract(month from other_dob);
  other_day constant integer := extract(day from other_dob);
  same_date constant boolean := one_dob = other_dob;
  -- A near date: a day or a year either side, or the day and the month exchanged.
  near_date constant boolean := abs(one_dob - other_dob) = 1
    or (one_month = other_month and one_day = other_day and abs(extract(year from one_dob) - extract(year from other_dob)) = 1)
    or (same_year and one_month = other_day and one_day = other_month and not one_dob = other_dob);
  -- 1 January stands for a year of birth.
  year_only constant boolean := same_year and ((one_month = 1 and one_day = 1) or (other_month = 1 and other_day = 1));
  close_too constant boolean := one_dob = other_dob or near_date;
  first_one text; last_one text; first_other text; last_other text;
  first_one_words text[]; last_one_words text[]; first_other_words text[]; last_other_words text[];
  one_words text[]; other_words text[];
  -- As written, but for capitals and spaces around: the two names of one, then of the other.
  written constant text[] := array(select lower(btrim(name) collate "und-x-icu")
    from unnest(array[one_first, one_last, other_first, other_last]) with ordinality given(name, place) order by place);
  all_there boolean;
  first_level integer; last_level integer; crossed_first integer := 0; crossed_last integer := 0;
  direct integer; crossed integer; names integer;
begin
  if not (same_date or near_date or year_only) then return null; end if;
  first_one := identity.registration_name(one_first); last_one := identity.registration_name(one_last);
  first_other := identity.registration_name(other_first); last_other := identity.registration_name(other_last);
  first_one_words := identity.registration_words(first_one); last_one_words := identity.registration_words(last_one);
  first_other_words := identity.registration_words(first_other); last_other_words := identity.registration_words(last_other);
  one_words := first_one_words || last_one_words; other_words := first_other_words || last_other_words;
  first_level := identity.registration_name_level(first_one, first_other, close_too);
  last_level := identity.registration_name_level(last_one, last_other, close_too);
  direct := case when first_level > 0 and last_level > 0 then first_level + last_level else 0 end;
  if direct < 6 then
    crossed_first := identity.registration_name_level(first_one, last_other, close_too);
    crossed_last := identity.registration_name_level(last_one, first_other, close_too);
  end if;
  crossed := case when crossed_first > 0 and crossed_last > 0 then crossed_first + crossed_last else 0 end;
  names := greatest(direct, crossed);
  if same_date and names > 0 and one_words <> '{}' and other_words <> '{}' then
    return 95 - (6 - names) * 5 - case when direct >= crossed then 0 else 5 end;
  end if;
  -- Every word of the shorter full name (two at least) is in the longer one: a third name, or names in other boxes.
  one_words := array(select distinct word from unnest(one_words) word where length(word) >= 3);
  other_words := array(select distinct word from unnest(other_words) word where length(word) >= 3);
  all_there := least(cardinality(one_words), cardinality(other_words)) >= 2
    and (one_words <@ other_words or other_words <@ one_words);
  if same_date then
    if all_there then return 80; end if;
    -- The same date of birth and the same last name; one that says nobody's name ('Nil', 'Baby', '.') counts when it is
    -- written the same, or when both names are and are exchanged.
    if (last_level = 3 and last_one_words <> '{}') or written[2] = written[4]
       or (written[1] = written[4] and written[2] = written[3]) then
      return 75;
    end if;
    return null;
  end if;
  -- Another date: both names are there and agree, or every word of the shorter full name is in the longer one.
  if '{}' in (first_one_words, last_one_words, first_other_words, last_other_words) then names := 0; end if;
  if near_date and names > 0 then return 73 + names; end if;
  return case when names = 6 or all_there then 76 end;
end
$function$;

  create function identity.registration_scores(requested_first_name text, requested_last_name text, requested_dob date)
  returns table (patient_id uuid, score integer, reasons text[])
  language plpgsql stable strict
  set search_path = pg_catalog, pg_temp
  as $function$
#variable_conflict use_column
declare
  first_of_year constant date := make_date(extract(year from requested_dob)::integer, 1, 1);
  last_of_year constant date := make_date(extract(year from requested_dob)::integer, 12, 31);
  near constant date[] := array[requested_dob, requested_dob - 1, requested_dob + 1, first_of_year,
    (requested_dob - interval '1 year')::date, (requested_dob + interval '1 year')::date,
    case when extract(day from requested_dob) <= 12 then make_date(extract(year from requested_dob)::integer,
      extract(day from requested_dob)::integer, extract(month from requested_dob)::integer) end];
begin
  return query
    select scored.id, scored.points::integer,
           case when scored.points between 76 and 79 then array['first_name', 'last_name']
                when scored.points = 75 then array['date_of_birth', 'last_name']
                else array['date_of_birth', 'first_name', 'last_name'] end
      from (select patient.id, identity.registration_match_score(requested_first_name, requested_last_name,
                     requested_dob, patient.first_name, patient.last_name, patient.dob) as points
              from identity.patients patient
             where patient.status = 'active'
               and (patient.dob = any (near)
                    or (requested_dob = first_of_year and patient.dob between first_of_year and last_of_year))
            offset 0) scored
     where scored.points is not null;
end
$function$;

  -- For Identity's NIN route. The permission and the seals are those of the policy patients_registration_read: as the
  -- caller, the policies would run for every active patient with a date read here (a whole year for 1 January).
  create function identity.registration_candidates(requested_first_name text, requested_last_name text, requested_dob date)
  returns table (patient_id uuid, score integer, reasons text[])
  language plpgsql stable strict security definer
  set search_path = pg_catalog, pg_temp
  as $function$
#variable_conflict use_column
declare
  actor_subject constant text := platform.current_actor_subject();
  actor_membership constant uuid := platform.current_membership_id();
  actor_facility constant uuid := platform.current_facility_id();
begin
  if auth.membership_has_permission(actor_subject, actor_membership, actor_facility, 'identity.registration.write')
     or auth.membership_has_permission(actor_subject, actor_membership, actor_facility, 'identity.registration.approve') then
    return query
      select found.patient_id, found.score, found.reasons
        from identity.registration_scores(requested_first_name, requested_last_name, requested_dob) found
       where identity.sealed_demo_patient(found.patient_id) = identity.sealed_demo_facility(actor_facility)
         and identity.sealed_qa_patient(found.patient_id) = identity.sealed_qa_facility(actor_facility)
       order by found.score desc, found.patient_id;
  end if;
end
$function$;

  create function identity.registration_matches_without_nin(requested_first_name text, requested_last_name text,
    requested_dob date, phone_hmacs character(64)[], requested_stated_hid text)
  returns table (patient_id uuid, score integer, reasons text[])
  language plpgsql stable
  set search_path = pg_catalog, pg_temp
  as $function$
#variable_conflict use_column
begin
  return query
  select hits.patient_id, max(hits.score) as score,
         array_agg(distinct hits.reason order by hits.reason) as reasons
    from (
      -- The names and the date of birth.
      select listed.patient_id, listed.score, unnest(listed.reasons) as reason
        from identity.registration_scores(requested_first_name, requested_last_name, requested_dob) listed
       where not exists (select 1 from identity.unknown_patients unknown_record
                          where unknown_record.patient_id = listed.patient_id and unknown_record.status <> 'identified')
      -- The same phone: a sign-in phone, or one a desk recorded.
      union all
      select patient.id, 80, 'phone'
        from identity.patients patient
       where phone_hmacs is not null and patient.status = 'active'
         and patient.phone_lookup_hmac = any (phone_hmacs)
         and not exists (select 1 from identity.unknown_patients unknown_record
                          where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
      union all
      select lookup.patient_id, 80, 'phone'
        from identity.desk_registration_phone_lookups lookup
        join identity.patients patient on patient.id = lookup.patient_id and patient.status = 'active'
       where phone_hmacs is not null and lookup.phone_lookup_hmac = any (phone_hmacs)
         and not exists (select 1 from identity.unknown_patients unknown_record
                          where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
      -- 0145: an identified unknown record's phone, held on its row.
      union all
      select held.patient_id, 80, 'phone'
        from identity.unknown_patients held
        join identity.patients patient on patient.id = held.patient_id and patient.status = 'active'
       where phone_hmacs is not null and held.status = 'identified'
         and held.contact_phone_lookup_hmac = any (phone_hmacs)
      -- The Health ID the patient stated.
      union all
      select patient.id, 65, 'stated_hid'
        from identity.patients patient
       where requested_stated_hid is not null and patient.status = 'active'
         and upper(patient.hid_code) = requested_stated_hid
         and not exists (select 1 from identity.unknown_patients unknown_record
                          where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
    ) hits
   -- No facility that registers without a NIN is sealed (0130), so a sealed demo or QA patient never counts.
   where not identity.sealed_demo_patient(hits.patient_id)
     and not identity.sealed_qa_patient(hits.patient_id)
   group by hits.patient_id;
end
$function$;

  create function identity.unlisted_matches_without_nin(requested_case_id uuid)
  returns table (patient_id uuid, score integer, reasons text[])
  language plpgsql stable strict
  set search_path = pg_catalog, pg_temp
  as $function$
#variable_conflict use_column
begin
  return query
    select found.patient_id, found.score, found.reasons
      from identity.registration_cases registration
      left join identity.registration_case_contacts contact
        on contact.registration_case_id = registration.id and contact.erased_at is null
      cross join lateral identity.registration_matches_without_nin(registration.first_name, registration.last_name,
        registration.dob, (select array_agg(lookup.phone_lookup_hmac) from identity.desk_registration_phone_lookups lookup
                            where lookup.registration_case_id = registration.id), contact.stated_hid_code) found
     where registration.id = requested_case_id
       and not exists (select 1 from identity.registration_case_candidates candidate
                        where candidate.case_id = registration.id and candidate.patient_id = found.patient_id);
end
$function$;

  -- The approver's search again.
  create function identity.search_again_without_nin(requested_case_id uuid) returns integer
  language plpgsql volatile strict security definer
  set search_path = pg_catalog, pg_temp
  as $function$
#variable_conflict use_column
declare
  actor_subject text := platform.current_actor_subject();
  actor_account uuid := auth.account_id_for_subject(actor_subject);
  actor_membership uuid := platform.current_membership_id();
  actor_facility uuid := platform.current_facility_id();
  case_row identity.registration_cases%rowtype;
  newly_listed integer;
begin
  -- Whatever the purpose: it is part of opening the case, which every purpose may (docs/INTERFACE_CONTRACT.md, SX-10).
  if actor_account is null or actor_membership is null or actor_facility is null
     or platform.current_correlation_id() is null
     or not exists (select 1 from identity.staff_facility_memberships membership
                     where membership.id = actor_membership and membership.account_id = actor_account
                       and membership.facility_id = actor_facility and membership.active
                       and membership.migration_hold_reason is null)
     or not auth.membership_has_permission(actor_subject, actor_membership, actor_facility, 'identity.registration.approve') then
    raise exception using errcode = '42501', message = 'NO_NIN_REVIEW_DENIED';
  end if;
  select * into case_row from identity.registration_cases registration
   where registration.id = requested_case_id and registration.facility_id = actor_facility
   for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'REGISTRATION_CASE_NOT_FOUND';
  end if;
  -- Only what this approver may decide (0130): without a NIN, still under review, started by someone else. A sealed
  -- facility has no such case (0130 refuses it there).
  if case_row.identity_evidence <> 'none' or case_row.status <> 'review_required'
     or case_row.created_by_account_id = actor_account
     or identity.sealed_demo_facility(actor_facility) or identity.sealed_qa_facility(actor_facility) then
    return 0;
  end if;
  insert into identity.registration_case_candidates (case_id, patient_id, match_score, match_reasons)
  select case_row.id, found.patient_id, found.score::smallint, to_jsonb(found.reasons)
    from identity.unlisted_matches_without_nin(case_row.id) found;
  get diagnostics newly_listed = row_count;
  if newly_listed = 0 then return 0; end if;
  insert into identity.no_nin_case_writes (case_id) values (case_row.id);
  update identity.registration_cases registration
     set row_version = registration.row_version + 1, updated_at = clock_timestamp()
   where registration.id = case_row.id;
  delete from identity.no_nin_case_writes marker
   where marker.case_id = case_row.id and marker.transaction_id = pg_current_xact_id();
  insert into identity.registration_case_events (
    case_id, event_type, actor_account_id, actor_membership_id, facility_id, details
  ) values (case_row.id, 'review_required', actor_account, actor_membership, actor_facility,
    jsonb_build_object('withoutNin', true, 'newlyListed', newly_listed,
      'candidateCount', (select count(*) from identity.registration_case_candidates candidate where candidate.case_id = case_row.id)));
  return newly_listed;
end
$function$;

  foreach signature in array functions loop
    execute format('revoke all on function %s from public', signature);
    if signature = any (commands) and exists (select 1 from pg_roles where rolname = 'hid_identity_runtime') then
      execute format('grant execute on function %s to hid_identity_runtime', signature);
    end if;
    -- The commands run as their owner, so they have the same one.
    if desk_owner <> (select role.oid from pg_roles role where role.rolname = current_user) then
      execute format('alter function %s owner to %s', signature, desk_owner);
    end if;
  end loop;
  comment on function identity.registration_candidates(text, text, date) is
    '0182: for a member who may register or approve at this facility, the active patients (of its seal) whose names and date of birth compare with these, best first, with a score (75-95) and the parts compared (75: the date of birth and the last name only). A prompt for an approver, never proof of identity.';

  comment on function identity.search_again_without_nin(uuid) is
    '0182: for an approver of the facility who did not start it, lists for a registration without a NIN under review the patients who match it now and are not listed, and answers how many; the registration moves to its next version when there are any. Decides nothing.';

  -- 2. The desk command: its list, open registrations and recorded kinds. 3. The approver's command searches again.
  -- 4. The case trigger lets that approver list the patients it finds.
  old_part := array[$old$  select coalesce(jsonb_agg(jsonb_build_object('patientId', ranked.patient_id, 'score', ranked.score,
           'reasons', to_jsonb(ranked.reasons)) order by ranked.score desc, ranked.patient_id), '[]'::jsonb)
    into candidate_json
    from (
      select hits.patient_id, max(hits.score) as score,
             array_agg(distinct hits.reason order by hits.reason) as reasons
        from (
          -- The same date of birth with the same last name, or the names swapped.
          select patient.id as patient_id, 90 as score, unnest(case
                   when lower(patient.first_name) = lower(first_value)
                     then array['date_of_birth', 'first_name', 'last_name']
                   else array['date_of_birth', 'last_name'] end) as reason
            from identity.patients patient
           where patient.status = 'active' and patient.dob = requested_dob
             and lower(patient.last_name) = lower(last_value)
             and not exists (select 1 from identity.unknown_patients unknown_record
                              where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
          union all
          select patient.id, 85, unnest(array['date_of_birth', 'first_name', 'last_name'])
            from identity.patients patient
           where patient.status = 'active' and patient.dob = requested_dob
             and lower(patient.last_name) = lower(first_value) and lower(patient.first_name) = lower(last_value)
             and not exists (select 1 from identity.unknown_patients unknown_record
                              where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
          -- The same phone: a sign-in phone, or one a desk recorded.
          union all
          select patient.id, 80, 'phone'
            from identity.patients patient
           where phone_hmacs is not null and patient.status = 'active'
             and patient.phone_lookup_hmac = any (phone_hmacs)
             and not exists (select 1 from identity.unknown_patients unknown_record
                              where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
          union all
          select lookup.patient_id, 80, 'phone'
            from identity.desk_registration_phone_lookups lookup
            join identity.patients patient on patient.id = lookup.patient_id and patient.status = 'active'
           where phone_hmacs is not null and lookup.phone_lookup_hmac = any (phone_hmacs)
             and not exists (select 1 from identity.unknown_patients unknown_record
                              where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
          -- 0145: an identified unknown record's phone, held on its row.
          union all
          select held.patient_id, 80, 'phone'
            from identity.unknown_patients held
            join identity.patients patient on patient.id = held.patient_id and patient.status = 'active'
           where phone_hmacs is not null and held.status = 'identified'
             and held.contact_phone_lookup_hmac = any (phone_hmacs)
          -- The Health ID the patient stated.
          union all
          select patient.id, 65, 'stated_hid'
            from identity.patients patient
           where stated_value is not null and patient.status = 'active'
             and upper(patient.hid_code) = stated_value
             and not exists (select 1 from identity.unknown_patients unknown_record
                              where unknown_record.patient_id = patient.id and unknown_record.status <> 'identified')
        ) hits
       -- This facility is not sealed (refused above), so a sealed demo or QA
       -- patient is never a candidate here.
       where not identity.sealed_demo_patient(hits.patient_id)
         and not identity.sealed_qa_patient(hits.patient_id)
       group by hits.patient_id
       order by max(hits.score) desc, hits.patient_id
       limit 20
    ) ranked;
  candidates_found := jsonb_array_length(candidate_json);

  -- Open registrations without a NIN that look like the same person.
$old$,
    $old$((registration.dob = requested_dob and lower(registration.last_name) = lower(last_value))$old$,
    $old$((held.proposed_dob = requested_dob and lower(held.proposed_last_name) = lower(last_value))$old$,
    $old$  kinds := array_remove(array[
    case when exists (select 1 from jsonb_array_elements(candidate_json) item where item -> 'reasons' ? 'date_of_birth')$old$,
    $old$  elsif requested_decision = 'create_new' then
    target_patient := pg_catalog.gen_random_uuid();$old$,
    $old$('PatientRegistered', case_row.id, 2,$old$,
    $old$('PatientIdentityResolved', case_row.id, 2,$old$,
    $old$       or new.row_version <> old.row_version + 1
       or new.reviewed_by_account_id is distinct from actor_account
       or new.reviewed_by_membership_id is distinct from actor_membership
       or actor_account = old.created_by_account_id
       or old.status <> 'review_required'
       or new.status not in ('approved_new_identity', 'linked_existing', 'rejected')
$old$];
  new_part := array[$new$  -- 0182: counted before the list is read, so one approved meanwhile is in the count or in the list.
  -- Open registrations without a NIN that look like the same person.
$new$,
    $new$(identity.registration_match_score(first_value, last_value, requested_dob, -- 0182
            registration.first_name, registration.last_name, registration.dob) is not null$new$,
    $new$(identity.registration_match_score(first_value, last_value, requested_dob, -- 0182
              held.proposed_first_name, held.proposed_last_name, held.proposed_dob) is not null$new$,
    $new$  -- 0182: the patients who match; the same list is read again before an approver decides "a new patient".
  select coalesce(jsonb_agg(jsonb_build_object('patientId', ranked.patient_id, 'score', ranked.score,
           'reasons', to_jsonb(ranked.reasons)) order by ranked.score desc, ranked.patient_id), '[]'::jsonb)
    into candidate_json
    from (select found.patient_id, found.score, found.reasons
            from identity.registration_matches_without_nin(first_value, last_value, requested_dob, phone_hmacs, stated_value) found
           -- Only this search is sure to have the stated Health ID.
           order by 'stated_hid' = any (found.reasons) desc, found.score desc, found.patient_id
           limit 20) ranked;
  candidates_found := jsonb_array_length(candidate_json);

  kinds := array_remove(array[
    case when exists (select 1 from jsonb_array_elements(candidate_json) item where item -> 'reasons' ?| array['first_name', 'last_name'])$new$,
    $new$  elsif requested_decision = 'create_new' then
    -- 0182: nobody is registered as new past a match the approver was not shown; opening the case lists it. One
    -- approval of a new patient at a time, with a NIN (Identity's approve-new) or without, and none beside a desk
    -- registration with the same date of birth, so each sees the patient the other made.
    perform pg_advisory_xact_lock(hashtextextended('registration-approve-new', 0));
    perform pg_advisory_xact_lock(hashtextextended('no-nin-registration-dob:' || case_row.dob::text, 0));
    if exists (select 1 from identity.unlisted_matches_without_nin(case_row.id)) then
      -- To the approver the case has changed: an image before this release has words for that alone. The reason is the detail.
      raise exception using errcode = '55000', message = 'VERSION_CONFLICT', detail = 'REGISTRATION_NEW_MATCH_FOUND';
    end if;
    target_patient := pg_catalog.gen_random_uuid();$new$,
    $new$('PatientRegistered', case_row.id, case_row.row_version + 1,$new$,
    $new$('PatientIdentityResolved', case_row.id, case_row.row_version + 1,$new$,
    $new$       or new.row_version <> old.row_version + 1
       or (new.status <> 'review_required'
           and (new.reviewed_by_account_id is distinct from actor_account
                or new.reviewed_by_membership_id is distinct from actor_membership))
       or actor_account = old.created_by_account_id
       or old.status <> 'review_required'
       or not (new.status in ('approved_new_identity', 'linked_existing', 'rejected')
         -- 0182: or nothing is decided: the search ran again and a patient not listed before is listed now.
         or (new.status = 'review_required' and new.created_at = old.created_at
             and exists (select 1 from identity.registration_case_candidates candidate
                          where candidate.case_id = old.id
                            and candidate.created_at between transaction_timestamp() and clock_timestamp())))
$new$];
  for target in 1 .. cardinality(edited) loop
    source := pg_get_functiondef(edited[target]);
    for part in 1 .. cardinality(old_part) loop
      continue when part_of[part] <> target;
      if (length(source) - length(replace(source, old_part[part], ''))) <> length(old_part[part]) then
        raise exception using errcode = '55000',
          message = format('0182: part %s, in %s, is not as it was written; nothing applied', part, edited[target]);
      end if;
      source := replace(source, old_part[part], new_part[part]);
    end loop;
    execute source;
  end loop;
  comment on function identity.register_patient_without_nin(uuid, text, text, date, text, text, text, bytea, bytea, text, text, text, text, text) is
    '0130 (ID-2, owner Q106 of 18 November 2026), with 0145 (ID-7) and 0182: the desk registers a patient without a NIN. No possible duplicate: the same desk person creates the patient at once (approved_new_identity, source hid-desk-registration). Any possible duplicate (names and date of birth that compare, identity.registration_match_score; the same phone, including an identified unknown record''s held phone; the stated Health ID; an open registration without a NIN, or an unknown record in review whose held details compare): review_required, for an approver. A record that is still unknown is never a candidate; a stated Health ID of this facility''s unknown record is refused (PATIENT_RECORD_UNKNOWN: identify it), and of another facility''s sends the case for review with no candidate. Phone and address required unless the reason is child (under 18). No daily limit (owner Q109); the count at the facility today is returned for an operations alert. Refused at sealed demo and QA facilities. Audited with criteria kinds only, a replay too.';

  -- 5. The command lists for a case someone else started, as the table's owner.
  create policy registration_candidates_command_create on identity.registration_case_candidates for insert
    with check (pg_has_role((select relation.relowner from pg_class relation
      where relation.oid = 'identity.registration_case_candidates'::regclass), 'USAGE'));

  -- 6. The post-check.
  for target in 1 .. cardinality(edited) loop
    if (select md5(proc.prosrc) from pg_proc proc where proc.oid = edited[target]) <> body_after[target]
       or attributes_before[target] is distinct from (
         select format('%s|%s|%s|%s|%s', proc.proowner, proc.proacl, proc.prosecdef, proc.provolatile, proc.proconfig)
           from pg_proc proc where proc.oid = edited[target]) then
      raise exception using errcode = '55000',
        message = format('0182: the post-check of %s failed; nothing applied', edited[target]);
    end if;
  end loop;
  if exists (select 1 from unnest(functions) given(name) left join pg_proc proc on proc.oid = to_regprocedure(given.name)
              where proc.oid is null or proc.prosecdef <> (given.name = any (commands))
                 or proc.proowner <> desk_owner
                 or exists (select 1 from aclexplode(proc.proacl) grant_row where grant_row.grantee = 0)) then
    raise exception using errcode = '55000',
      message = '0182: one of the ten functions is missing, public or not the desk command''s owner''s; nothing applied';
  end if;
end
$migration$;
