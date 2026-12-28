-- 0170 Outreach: more routine health checks on a registration's screening.
-- Written on staging-novu-ci-20261005 at f38f5dbc (0001-0169 applied),
-- booked as 0222 above every number an open pull request had booked on 17
-- December 2026, and renumbered 0170 to follow staging's last file (0169):
-- the release contract (release/scripts/verify-release-contract.mjs) needs
-- every prefix up to the last, with no gap. The renumber rewrote the number
-- everywhere it appears in this file (the file name, this header, the
-- refusal and notice texts, the dollar-quote tags), as 0155 and 0156 were
-- renumbered; this file writes no audit row. No function body here names a
-- migration number, so every md5 stayed; the sha256 changed, and with it the
-- ledger, components.json, the staging ledger test and the declaration. Open
-- pull requests that booked 0170 or above renumber after this lands. The
-- declaration in config/production-schema-compatibility.json is signed
-- separately: its reviewed_by stays empty until the owner signs this file
-- under this number.
--
-- Owner decisions (D-Eminence, 17 December 2026), verbatim:
--   "yes add respiration, HIV, AID and hepatitis A, B, C and others if theres
--    any"; then "ok go ahead".
-- Then (verbatim, 17 December 2026): "Yeah it's optional but you're not
--   writing "optional" to the front. Just make sure no field is required not
--   to be able to summit. Cause multiple people can be imputing things on the
--   same simultaneously or after the other. They should be able to save at any
--   point". So a part left incomplete never stops a save where it still means
--   something: a blood sugar value without its timing (fasting or random)
--   saves with the timing unknown, a meter limit (LO or HI) saves without a
--   timing, and "referred to" saves while "referred" is unanswered (the
--   website already saves "referred" without "referred to"). The website
--   preselects mmol/L, so a blood sugar or cholesterol value always has a
--   unit; a lone blood pressure number still means nothing and the website
--   leaves it out of the save.
-- The clinical lead's review of 17 December 2026 ("approve with changes") set
-- the entry ranges below and asked for "below meter range" and "above meter
-- range" choices for the haemoglobin, blood sugar and cholesterol meters (they
-- show LO or HI), so nobody types a made-up number.
-- This file is the routine part ("Tier A"): ordinary health data, recorded,
-- read, kept offline and exported exactly like 0118's checks. The sensitive
-- results (HIV, hepatitis B, C and A, syphilis, pregnancy, genotype) are 0171's, in their
-- own table with their own permissions and the owner's OFF list. The database
-- keeps only the entry ranges (typo guards), never a clinical threshold: the
-- FLAG and REFER TODAY prompts are computed by the website and never saved.
--
-- WHAT IT ADDS (outreach.registration_screenings, 0118)
--   respiratory_rate        smallint 4-100, breaths a minute, counted for 60 s
--   spo2_percent            smallint 50-100, at rest on room air
--   haemoglobin_g_dl        numeric(3,1) 2.0-25.0, g/dL
--   haemoglobin_meter_limit 'below' | 'above' (the meter showed LO or HI);
--                           never with a value
--                           (registration_screenings_haemoglobin_ck)
--   pcv_percent             smallint 6-75, packed cell volume (recorded as
--                           measured; never converted from or to Hb)
--   urine_protein           'negative' | 'trace' | 'plus1' | 'plus2' |
--                           'plus3' | 'plus4' | 'not_done' (urine dipstick)
--   urine_glucose           the same choices
--   cholesterol_value       numeric(4,1), with cholesterol_unit 'mmol/L'
--   cholesterol_unit        (1.0-20.0) or 'mg/dL' (39-770): both or neither;
--   cholesterol_meter_limit or a meter limit 'below' | 'above' with no value
--                           (the unit is then optional)
--                           (registration_screenings_cholesterol_ck)
--   glucose_meter_limit     'below' | 'above' for 0118's blood sugar: never
--                           with glucose_value; its timing (fasting or random)
--                           and its unit optional.
-- CHANGES 0118's registration_screenings_glucose_ck (same name) from "value,
-- unit and timing all or none" to: with no meter limit, a value and its unit
-- together (0118's ranges), and a timing only with a value (optional there);
-- with a meter limit, no value (unit and timing optional).
-- CHANGES 0118's registration_screenings_referral_ck (same name) from
-- "referred_to only when referred is true" to "referred_to unless referred is
-- false" (a place typed while "referred" is unanswered is kept).
-- Every row 0118's rules admit is admitted by the new ones (a stored row has
-- no meter limit), and both texts are checked before and after.
-- Every new column is optional (null) and is added at the end of the table.
-- The single-column checks take PostgreSQL's automatic names
-- (registration_screenings_<column>_check), so outreach-api's existing
-- refusal mapping (any registration_screenings_* check is 422) covers them.
-- Not changed: the validate trigger (it names no value column; its body stays
-- at the md5 pinned below), the redaction trigger (it deletes the whole row,
-- so the new columns go with it), the row-level security policies, and the
-- grants: hid_outreach_runtime holds SELECT, INSERT and UPDATE on the whole
-- table (no column-level privilege exists, checked below), so it reads and
-- writes the new columns with no grant change and runtime-grants.sql is
-- unchanged. No audit row: no role, permission or control changes.
--
-- Old website pages and offline saves queued before the release send bodies
-- without the new keys; outreach-api keeps a stored value when its key is
-- absent (INTERFACE_CONTRACT §48.2), so nothing here needs a default.
--
-- Locks: ACCESS EXCLUSIVE on outreach.registration_screenings only (ADD COLUMN
-- with no default rewrites nothing; the replaced glucose check scans the
-- table once, which is small), taken first with NOWAIT: 50 attempts 100 ms
-- apart (about 5 seconds), else 55P03 "...stayed busy for 5 seconds; nothing
-- applied; run the release again at a quieter time". When the transaction
-- already holds an earlier migration's strong locks (the runner's dry run of
-- every pending file), one attempt and 55P03 "...so it does not wait; nothing
-- applied; run the release again at a quieter time" at once. Both are the
-- runner's retryable busy refusals.
--
-- Undo (not in the ledger; a migration only if the owner signs it): put back
-- 0118's glucose check after clearing the meter limit rows' timing and unit
-- and the timing-less values, and 0118's referral check after setting
-- referred to true where referred_to is set, then drop the eleven columns and
-- the two pair checks. Nothing else refers to them.
--
-- 0. Preconditions (55000, nothing applied):
--    0118 is applied and the table's columns are exactly as 0118 left them
--    ("0170: already applied" when they are exactly as this file leaves them;
--    any other column list: "not in the reviewed state"); 0118's glucose and
--    referral checks are exactly as 0118 wrote them; the validate and
--    redaction trigger functions
--    are at 0118's md5; no column-level ACL.
-- 1. The lock. 2. The columns and the pair checks. 3. Post-checks.

do $pre0170$
declare
  columns_now text := (select string_agg(attribute_row.attname, ',' order by attribute_row.attnum)
                         from pg_attribute attribute_row
                        where attribute_row.attrelid = to_regclass('outreach.registration_screenings')
                          and attribute_row.attnum > 0 and not attribute_row.attisdropped);
  columns_0118 constant text := 'registration_case_id,facility_id,bp_systolic,bp_diastolic,pulse_bpm,temperature_c,'
    || 'weight_kg,height_cm,glucose_value,glucose_unit,glucose_timing,malaria_rdt,hearing_left,hearing_right,'
    || 'main_complaint,seen_by_clinician,clinician_name,outcome,medicines_given,referred,referred_to,version,'
    || 'recorded_at,recorded_by_account_id,recorded_by_membership_id,updated_at,updated_by_account_id,'
    || 'updated_by_membership_id,idempotency_key,request_sha256';
  columns_0170 constant text := columns_0118 || ',respiratory_rate,spo2_percent,haemoglobin_g_dl,'
    || 'haemoglobin_meter_limit,pcv_percent,urine_protein,urine_glucose,cholesterol_value,cholesterol_unit,'
    || 'cholesterol_meter_limit,glucose_meter_limit';
begin
  if to_regclass('outreach.registration_screenings') is null
     or to_regprocedure('outreach.validate_registration_screening()') is null
     or to_regprocedure('outreach.registration_case_screening_redact()') is null then
    raise exception using errcode = '55000', message = '0170: 0118 (outreach screening) must be applied first';
  end if;
  if columns_now = columns_0170 then
    raise exception using errcode = '55000', message = '0170: already applied';
  end if;
  if columns_now is distinct from columns_0118 then
    raise exception using errcode = '55000',
      message = '0170: outreach.registration_screenings is not in the reviewed state (its columns differ from 0118''s); '
        || 'nothing applied';
  end if;
  if (select pg_get_constraintdef(constraint_row.oid) from pg_constraint constraint_row
       where constraint_row.conrelid = 'outreach.registration_screenings'::regclass
         and constraint_row.conname = 'registration_screenings_glucose_ck' and constraint_row.contype = 'c'
         and constraint_row.convalidated)
     is distinct from 'CHECK ((((glucose_value IS NULL) = (glucose_unit IS NULL)) AND ((glucose_value IS NULL) = '
       || '(glucose_timing IS NULL)) AND ((glucose_value IS NULL) OR ((glucose_unit = ''mmol/L''::text) AND '
       || '((glucose_value >= 1.0) AND (glucose_value <= 40.0))) OR ((glucose_unit = ''mg/dL''::text) AND '
       || '((glucose_value >= 18.0) AND (glucose_value <= 720.0))))))' then
    raise exception using errcode = '55000',
      message = '0170: outreach.registration_screenings'' glucose check is not 0118''s; nothing applied';
  end if;
  if (select pg_get_constraintdef(constraint_row.oid) from pg_constraint constraint_row
       where constraint_row.conrelid = 'outreach.registration_screenings'::regclass
         and constraint_row.conname = 'registration_screenings_referral_ck' and constraint_row.contype = 'c'
         and constraint_row.convalidated)
     is distinct from 'CHECK (((referred_to IS NULL) OR (referred IS TRUE)))' then
    raise exception using errcode = '55000',
      message = '0170: outreach.registration_screenings'' referral check is not 0118''s; nothing applied';
  end if;
  if (select md5(proc.prosrc) from pg_proc proc
       where proc.oid = 'outreach.validate_registration_screening()'::regprocedure)
       is distinct from '985d6ec20c4b496cced44b5ee708ecc3'
     or (select md5(proc.prosrc) from pg_proc proc
          where proc.oid = 'outreach.registration_case_screening_redact()'::regprocedure)
       is distinct from '957f6d6c3e8bf3d67de6704b9141225a' then
    raise exception using errcode = '55000',
      message = '0170: the screening''s validate or redaction trigger is not 0118''s; nothing applied';
  end if;
  if exists (select 1 from pg_attribute attribute_row
              where attribute_row.attrelid = 'outreach.registration_screenings'::regclass
                and attribute_row.attnum > 0 and attribute_row.attacl is not null) then
    raise exception using errcode = '55000',
      message = '0170: outreach.registration_screenings has a column-level privilege, so new columns would need '
        || 'their own grants; nothing applied';
  end if;
end
$pre0170$;

-- 1. The lock, NOWAIT.
do $lock0170$
declare
  attempt integer := 0;
  holding boolean := exists (
    select 1 from pg_locks held
      join pg_class relation on relation.oid = held.relation
      join pg_namespace namespace on namespace.oid = relation.relnamespace
     where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
       and held.database = (select database_row.oid from pg_database database_row
                             where database_row.datname = current_database())
       and held.mode in ('ShareLock', 'ShareRowExclusiveLock', 'ExclusiveLock', 'AccessExclusiveLock')
       and namespace.nspname <> 'migration');
begin
  loop
    attempt := attempt + 1;
    begin
      lock table outreach.registration_screenings in access exclusive mode nowait;
      exit;
    exception when lock_not_available then
      if holding then
        raise exception using errcode = '55P03',
          message = '0170: outreach.registration_screenings is busy, and this transaction already holds an earlier '
            || 'migration''s locks, so it does not wait; nothing applied; run the release again at a quieter time';
      end if;
      if attempt >= 50 then
        raise exception using errcode = '55P03',
          message = '0170: outreach.registration_screenings stayed busy for 5 seconds; nothing applied; run the '
            || 'release again at a quieter time';
      end if;
      perform pg_sleep(0.1);
    end;
  end loop;
end
$lock0170$;

-- 2. The columns, the pair checks, and the glucose and referral checks (one statement).
alter table outreach.registration_screenings
  add column respiratory_rate smallint check (respiratory_rate between 4 and 100),
  add column spo2_percent smallint check (spo2_percent between 50 and 100),
  add column haemoglobin_g_dl numeric(3,1) check (haemoglobin_g_dl between 2.0 and 25.0),
  add column haemoglobin_meter_limit text check (haemoglobin_meter_limit in ('below', 'above')),
  add column pcv_percent smallint check (pcv_percent between 6 and 75),
  add column urine_protein text
    check (urine_protein in ('negative', 'trace', 'plus1', 'plus2', 'plus3', 'plus4', 'not_done')),
  add column urine_glucose text
    check (urine_glucose in ('negative', 'trace', 'plus1', 'plus2', 'plus3', 'plus4', 'not_done')),
  add column cholesterol_value numeric(4,1),
  add column cholesterol_unit text check (cholesterol_unit in ('mmol/L', 'mg/dL')),
  add column cholesterol_meter_limit text check (cholesterol_meter_limit in ('below', 'above')),
  add column glucose_meter_limit text check (glucose_meter_limit in ('below', 'above')),
  add constraint registration_screenings_haemoglobin_ck check (
    haemoglobin_g_dl is null or haemoglobin_meter_limit is null),
  add constraint registration_screenings_cholesterol_ck check (
    (cholesterol_meter_limit is null
     and (cholesterol_value is null) = (cholesterol_unit is null)
     and (cholesterol_value is null
          or (cholesterol_unit = 'mmol/L' and cholesterol_value between 1.0 and 20.0)
          or (cholesterol_unit = 'mg/dL' and cholesterol_value between 39.0 and 770.0)))
    or (cholesterol_meter_limit is not null and cholesterol_value is null)),
  drop constraint registration_screenings_glucose_ck,
  add constraint registration_screenings_glucose_ck check (
    (glucose_meter_limit is null
     and (glucose_value is null) = (glucose_unit is null) and (glucose_timing is null or glucose_value is not null)
     and (glucose_value is null
          or (glucose_unit = 'mmol/L' and glucose_value between 1.0 and 40.0)
          or (glucose_unit = 'mg/dL' and glucose_value between 18.0 and 720.0)))
    or (glucose_meter_limit is not null and glucose_value is null)),
  drop constraint registration_screenings_referral_ck,
  add constraint registration_screenings_referral_ck check (referred_to is null or referred is distinct from false);

comment on column outreach.registration_screenings.respiratory_rate is
  '0170: breathing rate, breaths a minute (4-100), counted for a full 60 seconds; optional.';
comment on column outreach.registration_screenings.spo2_percent is
  '0170: oxygen saturation by pulse oximeter at rest on room air, % (50-100); optional.';
comment on column outreach.registration_screenings.haemoglobin_g_dl is
  '0170: haemoglobin, g/dL (2.0-25.0); optional; never with haemoglobin_meter_limit.';
comment on column outreach.registration_screenings.haemoglobin_meter_limit is
  '0170: the haemoglobin meter showed LO (below) or HI (above) instead of a number; never with haemoglobin_g_dl.';
comment on column outreach.registration_screenings.pcv_percent is
  '0170: packed cell volume (PCV), % (6-75); optional; recorded as measured, never converted from haemoglobin.';
comment on column outreach.registration_screenings.urine_protein is
  '0170: urine dipstick protein: negative, trace, plus1-plus4 (1+ to 4+) or not_done; optional.';
comment on column outreach.registration_screenings.urine_glucose is
  '0170: urine dipstick glucose: negative, trace, plus1-plus4 (1+ to 4+) or not_done; optional.';
comment on column outreach.registration_screenings.cholesterol_value is
  '0170: total cholesterol, with cholesterol_unit (mmol/L 1.0-20.0 or mg/dL 39-770); both or neither; never with cholesterol_meter_limit.';
comment on column outreach.registration_screenings.cholesterol_unit is
  '0170: the unit of cholesterol_value: mmol/L or mg/dL (optional with a meter limit).';
comment on column outreach.registration_screenings.cholesterol_meter_limit is
  '0170: the cholesterol meter showed LO (below) or HI (above) instead of a number; never with cholesterol_value.';
comment on column outreach.registration_screenings.glucose_meter_limit is
  '0170: the blood sugar meter showed LO (below) or HI (above) instead of a number; never with glucose_value; glucose_timing and glucose_unit optional.';

-- 3. Post-checks.
do $post0170$
declare
  expected_checks constant text :=
    'registration_screenings_cholesterol_ck=CHECK ((((cholesterol_meter_limit IS NULL) AND ((cholesterol_value IS NULL) '
    || '= (cholesterol_unit IS NULL)) AND ((cholesterol_value IS NULL) OR ((cholesterol_unit = ''mmol/L''::text) AND '
    || '((cholesterol_value >= 1.0) AND (cholesterol_value <= 20.0))) OR ((cholesterol_unit = ''mg/dL''::text) AND '
    || '((cholesterol_value >= 39.0) AND (cholesterol_value <= 770.0))))) OR ((cholesterol_meter_limit IS NOT NULL) '
    || 'AND (cholesterol_value IS NULL))))'
    || '|registration_screenings_cholesterol_meter_limit_check=CHECK ((cholesterol_meter_limit = ANY (ARRAY['
    || '''below''::text, ''above''::text])))'
    || '|registration_screenings_cholesterol_unit_check=CHECK ((cholesterol_unit = ANY (ARRAY[''mmol/L''::text, '
    || '''mg/dL''::text])))'
    || '|registration_screenings_glucose_ck=CHECK ((((glucose_meter_limit IS NULL) AND ((glucose_value IS NULL) = '
    || '(glucose_unit IS NULL)) AND ((glucose_timing IS NULL) OR (glucose_value IS NOT NULL)) AND ((glucose_value IS '
    || 'NULL) OR ((glucose_unit = ''mmol/L''::text) AND ((glucose_value >= 1.0) AND (glucose_value <= 40.0))) OR '
    || '((glucose_unit = ''mg/dL''::text) AND ((glucose_value >= 18.0) AND (glucose_value <= 720.0))))) OR '
    || '((glucose_meter_limit IS NOT NULL) AND (glucose_value IS NULL))))'
    || '|registration_screenings_glucose_meter_limit_check=CHECK ((glucose_meter_limit = ANY (ARRAY[''below''::text, '
    || '''above''::text])))'
    || '|registration_screenings_haemoglobin_ck=CHECK (((haemoglobin_g_dl IS NULL) OR (haemoglobin_meter_limit IS '
    || 'NULL)))'
    || '|registration_screenings_haemoglobin_g_dl_check=CHECK (((haemoglobin_g_dl >= 2.0) AND '
    || '(haemoglobin_g_dl <= 25.0)))'
    || '|registration_screenings_haemoglobin_meter_limit_check=CHECK ((haemoglobin_meter_limit = ANY (ARRAY['
    || '''below''::text, ''above''::text])))'
    || '|registration_screenings_pcv_percent_check=CHECK (((pcv_percent >= 6) AND (pcv_percent <= 75)))'
    || '|registration_screenings_referral_ck=CHECK (((referred_to IS NULL) OR (referred IS DISTINCT FROM false)))'
    || '|registration_screenings_respiratory_rate_check=CHECK (((respiratory_rate >= 4) AND '
    || '(respiratory_rate <= 100)))'
    || '|registration_screenings_spo2_percent_check=CHECK (((spo2_percent >= 50) AND (spo2_percent <= 100)))'
    || '|registration_screenings_urine_glucose_check=CHECK ((urine_glucose = ANY (ARRAY[''negative''::text, '
    || '''trace''::text, ''plus1''::text, ''plus2''::text, ''plus3''::text, ''plus4''::text, ''not_done''::text])))'
    || '|registration_screenings_urine_protein_check=CHECK ((urine_protein = ANY (ARRAY[''negative''::text, '
    || '''trace''::text, ''plus1''::text, ''plus2''::text, ''plus3''::text, ''plus4''::text, ''not_done''::text])))';
begin
  if (select string_agg(attribute_row.attname || ' ' || format_type(attribute_row.atttypid, attribute_row.atttypmod)
                        || case when attribute_row.attnotnull then ' not null' else '' end
                        || case when attribute_row.atthasdef then ' default' else '' end, ',' order by attribute_row.attnum)
        from pg_attribute attribute_row
       where attribute_row.attrelid = 'outreach.registration_screenings'::regclass
         and attribute_row.attname in ('respiratory_rate', 'spo2_percent', 'haemoglobin_g_dl',
                                       'haemoglobin_meter_limit', 'pcv_percent', 'urine_protein', 'urine_glucose',
                                       'cholesterol_value', 'cholesterol_unit', 'cholesterol_meter_limit',
                                       'glucose_meter_limit')
         and not attribute_row.attisdropped)
     is distinct from 'respiratory_rate smallint,spo2_percent smallint,haemoglobin_g_dl numeric(3,1),'
       || 'haemoglobin_meter_limit text,pcv_percent smallint,urine_protein text,urine_glucose text,'
       || 'cholesterol_value numeric(4,1),cholesterol_unit text,cholesterol_meter_limit text,glucose_meter_limit text' then
    raise exception using errcode = '55000', message = '0170: post-check failed: the new columns are not as written';
  end if;
  if (select string_agg(constraint_row.conname || '=' || pg_get_constraintdef(constraint_row.oid), '|'
                        order by constraint_row.conname collate "C")
        from pg_constraint constraint_row
       where constraint_row.conrelid = 'outreach.registration_screenings'::regclass
         and constraint_row.contype = 'c' and constraint_row.convalidated
         and constraint_row.conname in ('registration_screenings_respiratory_rate_check',
           'registration_screenings_spo2_percent_check', 'registration_screenings_haemoglobin_g_dl_check',
           'registration_screenings_haemoglobin_meter_limit_check', 'registration_screenings_haemoglobin_ck',
           'registration_screenings_pcv_percent_check', 'registration_screenings_urine_protein_check',
           'registration_screenings_urine_glucose_check', 'registration_screenings_cholesterol_unit_check',
           'registration_screenings_cholesterol_meter_limit_check', 'registration_screenings_cholesterol_ck',
           'registration_screenings_glucose_meter_limit_check', 'registration_screenings_glucose_ck',
           'registration_screenings_referral_ck'))
     is distinct from expected_checks then
    raise exception using errcode = '55000', message = '0170: post-check failed: the new checks are not as written';
  end if;
  -- 0118's other checks are untouched: 22 check constraints before, 22 - 2 + 14 after.
  if (select count(*) from pg_constraint constraint_row
       where constraint_row.conrelid = 'outreach.registration_screenings'::regclass
         and constraint_row.contype = 'c') <> 34 then
    raise exception using errcode = '55000', message = '0170: post-check failed: the table''s check count is not 34';
  end if;
  if (select md5(proc.prosrc) from pg_proc proc
       where proc.oid = 'outreach.validate_registration_screening()'::regprocedure)
       is distinct from '985d6ec20c4b496cced44b5ee708ecc3'
     or not exists (select 1 from pg_class class_row
                     where class_row.oid = 'outreach.registration_screenings'::regclass
                       and class_row.relrowsecurity and class_row.relforcerowsecurity)
     or exists (select 1 from pg_attribute attribute_row
                 where attribute_row.attrelid = 'outreach.registration_screenings'::regclass
                   and attribute_row.attnum > 0 and attribute_row.attacl is not null) then
    raise exception using errcode = '55000',
      message = '0170: post-check failed: the trigger, row-level security or privileges changed';
  end if;
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%'
                and role_row.oid <> (select relowner from pg_class where oid = 'outreach.registration_screenings'::regclass)
                and has_table_privilege(role_row.oid, 'outreach.registration_screenings', 'DELETE')) then
    raise exception using errcode = '55000', message = '0170: post-check failed: a runtime role may delete a screening';
  end if;
  raise notice '0170: outreach screenings take breathing rate, oxygen saturation, haemoglobin or PCV, urine protein and glucose, cholesterol, and meter limits (LO/HI) for haemoglobin, blood sugar and cholesterol; a blood sugar saves without its timing and "referred to" without "referred"; no grant, policy or trigger changed.';
end
$post0170$;
