-- Runtime role and grant acceptance checks.
-- Run as the database security administrator after runtime-grants.sql.
-- This file is assertion-only and does not mutate roles or application data.

do $$
declare
  role_name text;
  table_name text;
begin
  foreach role_name in array array[
    'hid_identity_runtime', 'hid_ehr_runtime', 'hid_api_runtime',
    'hid_identity_api_runtime', 'hid_ehr_api_runtime', 'hid_ocr_api_runtime',
    'hid_audit_writer', 'hid_document_scanner', 'hid_ocr_runtime', 'hid_ocr_worker',
    'hid_lab_runtime', 'hid_lab_api_runtime', 'hid_pharmacy_runtime',
    'hid_pharmacy_api_runtime', 'hid_outreach_runtime',
    'hid_outreach_api_runtime', 'hid_migration_admin',
    'hid_schema_test_runtime', 'hid_event_delivery_commands',
    'hid_event_dispatcher', 'hid_notification_runtime',
    'hid_notification_api_runtime', 'hid_notification_worker'
  ] loop
    if not exists (select 1 from pg_roles where rolname = role_name) then
      raise exception 'required HID role is missing: %', role_name;
    end if;
    if (select rolsuper or rolcreaterole or rolcreatedb or rolbypassrls or rolcanlogin
          from pg_roles where rolname = role_name) then
      raise exception 'HID group role has unsafe attributes: %', role_name;
    end if;
  end loop;

  if pg_has_role('hid_api_runtime', 'hid_identity_runtime', 'member')
     or pg_has_role('hid_api_runtime', 'hid_ehr_runtime', 'member')
     or pg_has_role('hid_api_runtime', 'hid_ocr_runtime', 'member')
     or pg_has_role('hid_api_runtime', 'hid_audit_writer', 'member')
     or has_table_privilege('hid_api_runtime', 'identity.patients', 'INSERT')
     or has_table_privilege('hid_api_runtime', 'ehr.encounters', 'INSERT') then
    raise exception 'retired modular-monolith aggregate retains active persistence privileges';
  end if;
  if not pg_has_role('hid_identity_api_runtime', 'hid_identity_runtime', 'member')
     or not pg_has_role('hid_identity_api_runtime', 'hid_audit_writer', 'member')
     or pg_has_role('hid_identity_api_runtime', 'hid_ehr_runtime', 'member')
     or pg_has_role('hid_identity_api_runtime', 'hid_ocr_runtime', 'member') then
    raise exception 'Identity API aggregate violates extracted service ownership';
  end if;
  if not pg_has_role('hid_ehr_api_runtime', 'hid_ehr_runtime', 'member')
     or not pg_has_role('hid_ehr_api_runtime', 'hid_audit_writer', 'member')
     or pg_has_role('hid_ehr_api_runtime', 'hid_identity_runtime', 'member')
     or pg_has_role('hid_ehr_api_runtime', 'hid_ocr_runtime', 'member') then
    raise exception 'EHR API aggregate violates extracted service ownership';
  end if;
  if not has_table_privilege('hid_ehr_api_runtime', 'ehr.patient_record_embeddings', 'SELECT')
     or not has_table_privilege('hid_ehr_api_runtime', 'ehr.patient_record_embeddings', 'INSERT')
     or has_table_privilege('hid_ehr_api_runtime', 'ehr.patient_record_embeddings', 'UPDATE')
     or has_table_privilege('hid_ehr_api_runtime', 'ehr.patient_record_embeddings', 'DELETE')
     or not (select relrowsecurity and relforcerowsecurity from pg_class
              where oid = 'ehr.patient_record_embeddings'::regclass) then
    raise exception 'patient chat index privileges or forced RLS are inconsistent';
  end if;
  if not pg_has_role('hid_ocr_api_runtime', 'hid_ocr_runtime', 'member')
     or not pg_has_role('hid_ocr_api_runtime', 'hid_audit_writer', 'member')
     or pg_has_role('hid_ocr_api_runtime', 'hid_identity_runtime', 'member')
     or pg_has_role('hid_ocr_api_runtime', 'hid_ehr_runtime', 'member') then
    raise exception 'OCR API aggregate violates extracted service ownership';
  end if;
  if not pg_has_role('hid_lab_api_runtime','hid_lab_runtime','member')
     or not pg_has_role('hid_lab_api_runtime','hid_audit_writer','member')
     or pg_has_role('hid_lab_api_runtime','hid_ehr_runtime','member')
     or pg_has_role('hid_lab_api_runtime','hid_identity_runtime','member') then
    raise exception 'Lab API aggregate violates extracted service ownership';
  end if;
  if has_table_privilege('hid_api_runtime', 'lab.results', 'UPDATE')
     or has_table_privilege('hid_api_runtime', 'lab.work_items', 'INSERT') then
    raise exception 'EHR API aggregate must not mutate extracted Lab persistence';
  end if;
  if not pg_has_role('hid_pharmacy_api_runtime','hid_pharmacy_runtime','member')
     or not pg_has_role('hid_pharmacy_api_runtime','hid_audit_writer','member')
     or pg_has_role('hid_pharmacy_api_runtime','hid_ehr_runtime','member')
     or pg_has_role('hid_pharmacy_api_runtime','hid_identity_runtime','member')
     or pg_has_role('hid_pharmacy_api_runtime','hid_lab_runtime','member') then
    raise exception 'Pharmacy API aggregate violates extracted service ownership';
  end if;
  if has_table_privilege('hid_api_runtime', 'pharmacy.work_items', 'INSERT')
     or has_table_privilege('hid_api_runtime', 'pharmacy.dispensings', 'INSERT') then
    raise exception 'EHR API aggregate must not mutate extracted Pharmacy persistence';
  end if;
  if not pg_has_role('hid_outreach_api_runtime','hid_outreach_runtime','member')
     or not pg_has_role('hid_outreach_api_runtime','hid_audit_writer','member')
     or pg_has_role('hid_outreach_api_runtime','hid_ehr_runtime','member')
     or pg_has_role('hid_outreach_api_runtime','hid_identity_runtime','member')
     or pg_has_role('hid_outreach_api_runtime','hid_lab_runtime','member')
     or pg_has_role('hid_outreach_api_runtime','hid_pharmacy_runtime','member') then
    raise exception 'Outreach API aggregate violates extracted service ownership';
  end if;
  if has_table_privilege('hid_api_runtime', 'outreach.registration_cases', 'INSERT')
     or has_table_privilege('hid_api_runtime', 'outreach.patient_mappings', 'INSERT') then
    raise exception 'EHR API aggregate must not mutate extracted Outreach persistence';
  end if;
  if pg_has_role('hid_ehr_runtime', 'hid_identity_runtime', 'member')
     or pg_has_role('hid_identity_runtime', 'hid_ehr_runtime', 'member') then
    raise exception 'domain roles must not inherit each other';
  end if;
  if pg_has_role('hid_migration_admin', 'hid_api_runtime', 'member')
     or pg_has_role('hid_schema_test_runtime', 'hid_api_runtime', 'member') then
    raise exception 'migration and schema-test roles must not inherit the application aggregate';
  end if;
  if not has_table_privilege('hid_migration_admin', 'migration.source_rows', 'SELECT')
     or not has_table_privilege('hid_migration_admin', 'migration.source_rows', 'INSERT')
     or not has_column_privilege('hid_migration_admin', 'migration.source_rows', 'promoted_at', 'UPDATE')
     or has_column_privilege('hid_migration_admin', 'migration.source_rows', 'payload', 'UPDATE')
     or has_column_privilege('hid_migration_admin', 'migration.source_rows', 'payload_sha256', 'UPDATE') then
    raise exception 'migration source ledger is not restricted to append-only staging and promotion marking';
  end if;
  if pg_has_role('hid_event_dispatcher', 'hid_event_delivery_commands', 'member')
     or pg_has_role('hid_event_delivery_commands', 'hid_event_dispatcher', 'member') then
    raise exception 'event dispatcher must not inherit its security-definer command owner';
  end if;
  if not pg_has_role('hid_notification_api_runtime', 'hid_notification_runtime', 'member')
     or not pg_has_role('hid_notification_worker', 'hid_notification_runtime', 'member')
     or pg_has_role('hid_notification_api_runtime', 'hid_identity_runtime', 'member')
     or pg_has_role('hid_notification_worker', 'hid_event_delivery_commands', 'member')
     or pg_has_role('hid_notification_worker', 'hid_event_dispatcher', 'member') then
    raise exception 'notification aggregate role boundaries are inconsistent';
  end if;
  if has_table_privilege('hid_identity_api_runtime', 'auth.accounts', 'UPDATE')
     or not has_function_privilege('hid_identity_api_runtime',
       'auth.complete_recovery_otp(uuid,text,text,text)', 'EXECUTE')
     or has_function_privilege('hid_ehr_api_runtime',
       'auth.complete_recovery_otp(uuid,text,text,text)', 'EXECUTE')
     or has_function_privilege('hid_notification_worker',
       'auth.complete_recovery_otp(uuid,text,text,text)', 'EXECUTE') then
    raise exception 'OTP recovery must use the isolated Identity command without generic account mutation';
  end if;
  if not has_table_privilege('hid_identity_runtime', 'auth.otp_challenges', 'SELECT,INSERT,UPDATE')
     or not has_table_privilege('hid_identity_runtime', 'auth.otp_rate_limits', 'SELECT,INSERT,UPDATE')
     or has_table_privilege('hid_identity_runtime', 'identity.patient_assurance_states', 'SELECT')
     or has_table_privilege('hid_identity_runtime', 'identity.patient_assurance_states', 'INSERT')
     or has_table_privilege('hid_identity_runtime', 'identity.patient_assurance_states', 'UPDATE')
     or has_table_privilege('hid_identity_runtime', 'identity.patient_assurance_states', 'DELETE')
     or has_table_privilege('hid_identity_runtime', 'notification.device_registrations', 'SELECT') then
    raise exception 'Identity OTP or evidence-bound progressive-assurance boundary is inconsistent';
  end if;
  if not has_table_privilege('hid_notification_runtime', 'notification.device_registrations', 'SELECT,INSERT,UPDATE')
     or not has_table_privilege('hid_notification_runtime', 'notification.delivery_attempts', 'SELECT,INSERT')
     or has_table_privilege('hid_notification_runtime', 'auth.otp_challenges', 'SELECT')
     or has_table_privilege('hid_notification_runtime', 'identity.patients', 'SELECT') then
    raise exception 'notification persistence ownership is inconsistent';
  end if;
  if not has_function_privilege(
       'hid_notification_worker',
       'integration.claim_inbox_message(text,uuid,text,text,integer,text,character,text,integer)',
       'EXECUTE'
     ) or not has_function_privilege(
       'hid_notification_worker', 'integration.complete_inbox_message(text,uuid,uuid)', 'EXECUTE'
     ) or not has_function_privilege(
       'hid_notification_worker',
       'integration.fail_inbox_message(text,uuid,uuid,text,boolean,timestamptz,integer)',
       'EXECUTE'
     ) or has_table_privilege(
       'hid_notification_worker', 'integration.inbox_messages', 'SELECT,INSERT,UPDATE,DELETE'
     ) then
    raise exception 'notification worker durable inbox boundary is inconsistent';
  end if;
  if not has_function_privilege(
       'hid_event_dispatcher',
       'integration.claim_outbox_events(text,integer,integer,integer)', 'EXECUTE'
     )
     or not has_function_privilege(
       'hid_event_dispatcher',
       'integration.record_outbox_delivered(text,uuid,uuid,text,text)', 'EXECUTE'
     )
     or not has_function_privilege(
       'hid_event_dispatcher',
       'integration.record_outbox_failure(text,uuid,uuid,text,text,text,boolean,timestamptz,integer)',
       'EXECUTE'
     )
     or not has_function_privilege(
       'hid_event_dispatcher', 'integration.event_delivery_status()', 'EXECUTE'
     )
     or not has_function_privilege(
       'hid_event_dispatcher', 'integration.list_terminal_event_failures(integer)', 'EXECUTE'
     )
     or has_function_privilege(
       'hid_event_dispatcher',
       'integration.claim_inbox_message(text,uuid,text,text,integer,text,character,text,integer)',
       'EXECUTE'
     ) then
    raise exception 'event dispatcher command surface is inconsistent';
  end if;
  if has_table_privilege('hid_event_dispatcher', 'identity.outbox_events', 'SELECT')
     or has_table_privilege('hid_event_dispatcher', 'ocr.outbox_events', 'SELECT')
     or has_table_privilege('hid_event_dispatcher', 'lab.outbox_events', 'SELECT')
     or has_table_privilege('hid_event_dispatcher', 'pharmacy.outbox_events', 'SELECT')
     or has_table_privilege('hid_event_dispatcher', 'outreach.outbox_events', 'SELECT')
     or has_table_privilege(
       'hid_event_dispatcher', 'integration.outbox_delivery_state', 'SELECT,INSERT,UPDATE,DELETE'
     )
     or has_schema_privilege('hid_event_dispatcher', 'integration', 'CREATE') then
    raise exception 'event dispatcher has direct persistence or schema authority';
  end if;
  if not has_table_privilege('hid_event_delivery_commands', 'identity.outbox_events', 'SELECT')
     or not has_table_privilege('hid_event_delivery_commands', 'ocr.outbox_events', 'SELECT')
     or not has_table_privilege('hid_event_delivery_commands', 'lab.outbox_events', 'SELECT')
     or not has_table_privilege('hid_event_delivery_commands', 'pharmacy.outbox_events', 'SELECT')
     or not has_table_privilege('hid_event_delivery_commands', 'outreach.outbox_events', 'SELECT')
     or has_table_privilege('hid_event_delivery_commands', 'identity.outbox_events', 'INSERT')
     or has_table_privilege('hid_event_delivery_commands', 'ocr.outbox_events', 'UPDATE')
     or has_table_privilege('hid_event_delivery_commands', 'lab.outbox_events', 'DELETE') then
    raise exception 'event delivery command owner is not constrained to domain outbox reads';
  end if;
  if has_function_privilege(
       'public', 'integration.claim_outbox_events(text,integer,integer,integer)', 'EXECUTE'
     ) then
    raise exception 'PUBLIC can execute an event delivery command';
  end if;
  if has_function_privilege(
       'public', 'identity.admin_transition_facility(uuid,bigint,text,text,text,character)', 'EXECUTE'
     ) or has_function_privilege(
       'public', 'auth.admin_transition_account(uuid,bigint,text,text,text,character)', 'EXECUTE'
     ) or has_function_privilege(
       'public', 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)', 'EXECUTE'
     ) or has_function_privilege(
       'public', 'auth.admin_revoke_account_sessions(uuid,text,text,character)', 'EXECUTE'
     ) then
    raise exception 'PUBLIC can execute a governed platform administration command';
  end if;
  if not has_function_privilege(
       'hid_identity_runtime', 'identity.admin_transition_facility(uuid,bigint,text,text,text,character)', 'EXECUTE'
     ) or not has_function_privilege(
       'hid_identity_runtime', 'identity.admin_platform_overview()', 'EXECUTE'
     ) or not has_function_privilege(
       'hid_identity_runtime', 'auth.admin_transition_account(uuid,bigint,text,text,text,character)', 'EXECUTE'
     ) or not has_function_privilege(
       'hid_identity_runtime', 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)', 'EXECUTE'
     ) or not has_function_privilege(
       'hid_identity_runtime', 'auth.admin_revoke_account_sessions(uuid,text,text,character)', 'EXECUTE'
     ) or has_table_privilege('hid_identity_runtime', 'auth.account_roles', 'INSERT,UPDATE,DELETE')
     or has_table_privilege('hid_identity_runtime', 'identity.facilities', 'UPDATE,DELETE')
     or has_table_privilege('hid_identity_runtime', 'audit.events', 'UPDATE,DELETE') then
    raise exception 'Identity administration runtime boundary is inconsistent';
  end if;
  if not has_table_privilege('hid_identity_api_runtime', 'identity.patients', 'INSERT')
     or has_table_privilege('hid_identity_api_runtime', 'ehr.encounters', 'INSERT')
     or not has_table_privilege('hid_identity_api_runtime', 'audit.events', 'INSERT')
     or not has_table_privilege('hid_ehr_api_runtime', 'ehr.encounters', 'INSERT')
     or has_table_privilege('hid_ehr_api_runtime', 'identity.patients', 'INSERT')
     or has_table_privilege('hid_ehr_api_runtime', 'ocr.jobs', 'INSERT')
     or not has_table_privilege('hid_ehr_api_runtime', 'audit.events', 'INSERT')
     or not has_table_privilege('hid_ocr_api_runtime', 'ocr.jobs', 'INSERT')
     or has_table_privilege('hid_ocr_api_runtime', 'ehr.encounters', 'INSERT')
     or has_table_privilege('hid_ocr_api_runtime', 'identity.patients', 'INSERT')
     or not has_table_privilege('hid_ocr_api_runtime', 'audit.events', 'INSERT') then
    raise exception 'extracted API aggregate privileges are inconsistent';
  end if;

  foreach table_name in array array[
    'patients', 'patient_identifiers', 'registration_cases',
    'registration_case_candidates', 'registration_case_events',
    'access_requests', 'consent_grants', 'consent_directives',
    'consent_directive_versions', 'organizations', 'facilities',
    'staff', 'staff_facility_memberships'
  ] loop
    if has_table_privilege('hid_ehr_runtime', 'identity.' || table_name, 'SELECT')
       or has_table_privilege('hid_ehr_runtime', 'identity.' || table_name, 'INSERT')
       or has_table_privilege('hid_ehr_runtime', 'identity.' || table_name, 'UPDATE')
       or has_table_privilege('hid_ehr_runtime', 'identity.' || table_name, 'DELETE') then
      raise exception 'EHR runtime has direct Identity table privilege: identity.%', table_name;
    end if;
  end loop;

  foreach table_name in array array[
    'encounters', 'clinical_notes', 'clinical_note_revisions', 'vitals',
    'vital_corrections', 'diagnoses', 'prescriptions', 'lab_requests',
    'documents', 'document_scan_events', 'idempotency_keys', 'record_versions',
    'patient_record_embeddings'
  ] loop
    if has_table_privilege('hid_identity_runtime', 'ehr.' || table_name, 'SELECT')
       or has_table_privilege('hid_identity_runtime', 'ehr.' || table_name, 'INSERT')
       or has_table_privilege('hid_identity_runtime', 'ehr.' || table_name, 'UPDATE')
       or has_table_privilege('hid_identity_runtime', 'ehr.' || table_name, 'DELETE') then
      raise exception 'Identity runtime has direct EHR table privilege: ehr.%', table_name;
    end if;
  end loop;

  if not has_table_privilege('hid_identity_runtime', 'identity.patients', 'SELECT')
     or not has_table_privilege('hid_identity_runtime', 'identity.patients', 'INSERT')
     or not has_table_privilege('hid_identity_runtime', 'identity.patient_identifiers', 'INSERT')
     or not has_table_privilege('hid_identity_runtime', 'identity.registration_cases', 'UPDATE')
     or not has_table_privilege('hid_identity_runtime', 'identity.registration_case_events', 'INSERT')
     or not has_table_privilege('hid_identity_runtime', 'identity.outbox_events', 'INSERT') then
    raise exception 'Identity runtime is missing required governed registration privileges';
  end if;
  if not has_function_privilege(
       'hid_identity_runtime', 'identity.record_my_nin_verification_evidence(text,uuid,text,text,text,text)', 'EXECUTE'
     ) or not has_function_privilege(
       'hid_identity_runtime', 'identity.record_organization_cac_verification_evidence(text,text,text,text)', 'EXECUTE'
     ) or not has_function_privilege(
       'hid_identity_runtime', 'identity.patient_self_nin_binding_matches(text,uuid,text)', 'EXECUTE'
     ) or has_function_privilege(
       'public', 'identity.record_my_nin_verification_evidence(text,uuid,text,text,text,text)', 'EXECUTE'
     ) or has_function_privilege(
       'public', 'identity.patient_self_nin_binding_matches(text,uuid,text)', 'EXECUTE'
     ) or has_function_privilege(
       'public', 'identity.record_organization_cac_verification_evidence(text,text,text,text)', 'EXECUTE'
     ) or has_table_privilege('hid_identity_runtime', 'identity.verification_evidence', 'SELECT,INSERT,UPDATE,DELETE')
     or has_table_privilege('hid_ehr_runtime', 'identity.verification_evidence', 'SELECT,INSERT,UPDATE,DELETE') then
    raise exception 'QoreID verification evidence command boundary is inconsistent';
  end if;

  if not has_table_privilege('hid_ocr_runtime', 'ocr.jobs', 'INSERT')
     or not has_table_privilege('hid_ocr_runtime', 'ocr.extractions', 'INSERT')
     or not has_table_privilege('hid_ocr_runtime', 'ocr.validations', 'INSERT')
     or has_table_privilege('hid_ocr_runtime', 'identity.patients', 'INSERT')
     or has_table_privilege('hid_ocr_runtime', 'ehr.encounters', 'INSERT') then
    raise exception 'OCR runtime ownership boundary is invalid';
  end if;
  if not has_table_privilege('hid_ocr_runtime', 'ocr.publications', 'INSERT')
     or not has_table_privilege('hid_ehr_runtime', 'ehr.ocr_import_provenance', 'INSERT')
     or has_table_privilege('hid_ocr_runtime', 'ehr.ocr_import_provenance', 'INSERT')
     or has_table_privilege('hid_ocr_worker', 'ehr.clinical_notes', 'INSERT')
     or has_table_privilege('hid_ocr_worker', 'identity.patients', 'INSERT') then
    raise exception 'OCR publication ownership boundary is invalid';
  end if;
  if not has_table_privilege('hid_lab_runtime','lab.imported_evidence','INSERT')
     or not has_table_privilege('hid_lab_runtime','lab.imported_observations','INSERT')
     or not has_table_privilege('hid_lab_runtime','lab.outbox_events','INSERT')
     or has_table_privilege('hid_lab_runtime','identity.patients','INSERT')
     or has_table_privilege('hid_lab_runtime','ehr.lab_requests','INSERT')
     or has_table_privilege('hid_lab_runtime','ocr.publications','UPDATE')
     or has_table_privilege('hid_ehr_runtime','lab.imported_evidence','INSERT')
     or has_table_privilege('hid_ocr_runtime','lab.imported_evidence','INSERT') then
    raise exception 'Lab imported-evidence ownership boundary is invalid';
  end if;
  if not has_table_privilege('hid_lab_runtime','lab.accessions','INSERT')
     or not has_table_privilege('hid_lab_runtime','lab.specimens','UPDATE')
     or not has_table_privilege('hid_lab_runtime','lab.specimen_events','INSERT')
     or has_table_privilege('hid_ehr_runtime','lab.accessions','INSERT')
     or has_table_privilege('hid_ehr_runtime','lab.specimens','UPDATE')
     or has_table_privilege('hid_ocr_runtime','lab.accessions','INSERT')
     or has_table_privilege('hid_ocr_runtime','lab.specimens','UPDATE')
     or has_table_privilege('hid_ocr_worker','lab.specimens','UPDATE')
     or has_table_privilege('hid_lab_runtime','identity.patients','INSERT') then
    raise exception 'Lab accession/specimen ownership boundary is invalid';
  end if;
  if not has_table_privilege('hid_lab_runtime','lab.test_executions','INSERT')
     or not has_table_privilege('hid_lab_runtime','lab.test_executions','UPDATE')
     or not has_table_privilege('hid_lab_runtime','lab.result_revisions','INSERT')
     or has_table_privilege('hid_ehr_runtime','lab.test_executions','INSERT')
     or has_table_privilege('hid_ehr_runtime','lab.results','UPDATE')
     or has_table_privilege('hid_ocr_runtime','lab.result_revisions','INSERT')
     or has_table_privilege('hid_ocr_worker','lab.test_executions','UPDATE') then
    raise exception 'Lab execution/result ownership boundary is invalid';
  end if;
  if not has_table_privilege('hid_pharmacy_runtime','pharmacy.work_items','INSERT')
     or not has_table_privilege('hid_pharmacy_runtime','pharmacy.dispensings','INSERT')
     or not has_table_privilege('hid_pharmacy_runtime','pharmacy.dispensing_reversals','INSERT')
     or not has_table_privilege('hid_pharmacy_runtime','pharmacy.imported_medication_evidence','INSERT')
     or not has_table_privilege('hid_pharmacy_runtime','pharmacy.outbox_events','INSERT')
     or has_table_privilege('hid_pharmacy_runtime','identity.patients','INSERT')
     or has_table_privilege('hid_pharmacy_runtime','ehr.prescriptions','UPDATE')
     or has_table_privilege('hid_pharmacy_runtime','lab.work_items','INSERT')
     or has_table_privilege('hid_ehr_runtime','pharmacy.dispensings','INSERT')
     or has_table_privilege('hid_ocr_runtime','pharmacy.imported_medication_evidence','INSERT')
     or has_table_privilege('hid_ocr_worker','pharmacy.dispensings','INSERT') then
    raise exception 'Pharmacy persistence ownership boundary is invalid';
  end if;
  if not has_table_privilege('hid_outreach_runtime','outreach.registration_cases','INSERT')
     or not has_table_privilege('hid_outreach_runtime','outreach.registration_cases','UPDATE')
     or not has_table_privilege('hid_outreach_runtime','outreach.patient_mappings','INSERT')
     or not has_table_privilege('hid_outreach_runtime','outreach.registration_case_events','INSERT')
     or not has_table_privilege('hid_outreach_runtime','outreach.outbox_events','INSERT')
     or has_table_privilege('hid_outreach_runtime','identity.patients','INSERT')
     or has_table_privilege('hid_outreach_runtime','ehr.encounters','INSERT')
     or has_table_privilege('hid_outreach_runtime','lab.work_items','INSERT')
     or has_table_privilege('hid_outreach_runtime','pharmacy.work_items','INSERT')
     or has_table_privilege('hid_outreach_runtime','ocr.jobs','INSERT')
     or has_table_privilege('hid_ehr_runtime','outreach.registration_cases','INSERT')
     or has_table_privilege('hid_ocr_runtime','outreach.registration_cases','INSERT') then
    raise exception 'Outreach persistence ownership boundary is invalid';
  end if;
  if not has_function_privilege('hid_ocr_worker', 'ocr.claim_worker_job(text,integer)', 'EXECUTE')
     or not has_function_privilege('hid_ocr_worker', 'ocr.complete_worker_job(uuid,uuid,text,text,text,text,text,jsonb,numeric,jsonb,text)', 'EXECUTE')
     or has_function_privilege('hid_ocr_worker', 'ocr.claim_next_job(text)', 'EXECUTE')
     or has_table_privilege('hid_ocr_worker', 'ocr.jobs', 'SELECT')
     or has_table_privilege('hid_ocr_worker', 'ocr.jobs', 'UPDATE') then
    raise exception 'OCR worker is not constrained to lease-bound commands';
  end if;

  if not has_table_privilege(
       'hid_schema_test_runtime', 'ehr.document_scan_events', 'SELECT'
     )
     or has_table_privilege(
       'hid_schema_test_runtime', 'ehr.document_scan_events', 'INSERT'
     ) then
    raise exception 'schema-test runtime lacks read-only scanner evidence access';
  end if;

  if not has_function_privilege(
       'hid_ehr_runtime',
       'identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamptz)',
       'EXECUTE'
     ) then
    raise exception 'EHR runtime cannot call the constrained Identity authorization decision';
  end if;
  if not has_function_privilege(
       'hid_schema_test_runtime',
       'ehr.context_allows(uuid,uuid,text)',
       'EXECUTE'
     ) then
    raise exception 'schema-test runtime cannot exercise EHR RLS authorization policies';
  end if;
  if has_function_privilege(
       'hid_ehr_runtime',
       'identity.create_access_request(text,text,text,integer)',
       'EXECUTE'
     ) then
    raise exception 'EHR runtime has direct Identity consent mutation execution privilege';
  end if;
  if has_schema_privilege('hid_ehr_runtime', 'identity', 'CREATE') then
    raise exception 'EHR runtime can create objects in the Identity schema';
  end if;

  if not has_table_privilege('hid_audit_writer', 'audit.events', 'INSERT')
     or has_table_privilege('hid_audit_writer', 'audit.events', 'SELECT')
     or has_table_privilege('hid_audit_writer', 'audit.events', 'UPDATE')
     or has_table_privilege('hid_audit_writer', 'audit.events', 'DELETE') then
    raise exception 'audit writer is not append-only';
  end if;

  if exists (
    select 1
    from pg_class relation
    join pg_namespace namespace_row on namespace_row.oid = relation.relnamespace
    join pg_roles owner_role on owner_role.oid = relation.relowner
    where namespace_row.nspname in ('platform', 'auth', 'identity', 'ehr', 'audit', 'ocr', 'lab', 'pharmacy', 'outreach', 'integration')
      and relation.relkind in ('r', 'p', 'S')
      and owner_role.rolname in (
        'hid_identity_runtime', 'hid_ehr_runtime', 'hid_api_runtime',
        'hid_identity_api_runtime', 'hid_ehr_api_runtime', 'hid_ocr_api_runtime',
        'hid_audit_writer', 'hid_document_scanner', 'hid_ocr_runtime',
        'hid_ocr_worker', 'hid_lab_runtime', 'hid_pharmacy_runtime',
        'hid_pharmacy_api_runtime', 'hid_outreach_runtime',
        'hid_outreach_api_runtime', 'hid_schema_test_runtime',
        'hid_event_delivery_commands', 'hid_event_dispatcher'
      )
  ) then
    raise exception 'a runtime or test role owns a protected application relation';
  end if;
end
$$;

do $$
declare signature text; role_name text;
begin
  if not exists (select 1 from identity.purpose_of_use_codes where code='direct-care' and active) then
    raise exception 'Standard direct-care reference is missing';
  end if;
  foreach signature in array array[
    'identity.list_my_staff_access_requests(text)', 'identity.list_my_access_requests()',
    'identity.approve_access_request(uuid)', 'identity.deny_access_request(uuid,text)'
  ] loop
    if not has_function_privilege('hid_identity_api_runtime',signature,'EXECUTE') then
      raise exception 'Identity runtime cannot execute %', signature;
    end if;
    foreach role_name in array array['hid_ehr_api_runtime','hid_lab_api_runtime','hid_pharmacy_api_runtime'] loop
      if has_function_privilege(role_name,signature,'EXECUTE') then
        raise exception 'Unrelated service % can execute %', role_name, signature;
      end if;
    end loop;
    if exists (select 1 from pg_proc p,
      lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl
      where p.oid=signature::regprocedure and acl.grantee=0 and acl.privilege_type='EXECUTE') then
      raise exception 'PUBLIC can execute %', signature;
    end if;
  end loop;
end;
$$;

-- Prescription refills (0154, ORD-12), once 0154 is applied: exactly the
-- grants its block of runtime-grants.sql gives. The bootstrap revokes every
-- runtime grant before it applies a file, so an older file (Release E's
-- 49b378f5..., or Release C's 1c10c2e0...) run after 0154 would drop six of
-- them (the two readers' EXECUTE from hid_pharmacy_runtime and
-- hid_schema_test_runtime, the last day's from hid_ehr_runtime and
-- hid_schema_test_runtime) and still report "provisioned and verified":
-- ehr-api could then not write a prescription with refills (the open
-- refills' index runs the last day as the writer: 42501) and the work list
-- would say refillsUnavailable (Rahman's review of 25 November 2026). Here
-- that bootstrap fails instead. Before 0154 (an older database) nothing is
-- asked; a database with only part of 0154 fails (a missing function).
do $$
declare
  role_name text;
  readers text[] := array['pharmacy.work_item_refills(uuid[])', 'pharmacy.open_refill_work_items()'];
  last_day text := 'ehr.prescription_refills_end_on(timestamptz,smallint,integer,text,date)';
  signature text;
begin
  if to_regprocedure(readers[1]) is null and to_regprocedure(readers[2]) is null
     and to_regprocedure(last_day) is null and to_regprocedure('pharmacy.refill_scan_open()') is null then
    return;
  end if;
  foreach role_name in array array['hid_pharmacy_runtime', 'hid_schema_test_runtime'] loop
    foreach signature in array readers loop
      if not has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception '0154 refills: % cannot execute % (an older runtime-grants.sql after 0154?)', role_name, signature;
      end if;
    end loop;
  end loop;
  foreach role_name in array array['hid_ehr_runtime', 'hid_schema_test_runtime'] loop
    if not has_function_privilege(role_name, last_day, 'EXECUTE') then
      raise exception '0154 refills: % cannot execute % (an older runtime-grants.sql after 0154?)', role_name, last_day;
    end if;
  end loop;
  foreach role_name in array array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_lab_runtime', 'hid_ocr_runtime',
      'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher'] loop
    foreach signature in array readers loop
      if has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception '0154 refills: % may execute %, which only the Pharmacy and schema test runtimes may',
          role_name, signature;
      end if;
    end loop;
  end loop;
  foreach role_name in array array['hid_identity_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime', 'hid_ocr_runtime',
      'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher'] loop
    if has_function_privilege(role_name, last_day, 'EXECUTE') then
      raise exception '0154 refills: % may execute %, which only the EHR and schema test runtimes may', role_name, last_day;
    end if;
  end loop;
  foreach signature in array readers || last_day loop
    if exists (select 1 from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                where proc.oid = signature::regprocedure and acl.grantee = 0 and acl.privilege_type = 'EXECUTE') then
      raise exception '0154 refills: PUBLIC can execute %', signature;
    end if;
  end loop;
  -- The refill scan marker: its test is PUBLIC's (every role that reads
  -- ehr.prescriptions plans the policy that calls it), its table no runtime's.
  if not has_function_privilege('public', 'pharmacy.refill_scan_open()', 'EXECUTE') then
    raise exception '0154 refills: PUBLIC cannot execute pharmacy.refill_scan_open()';
  end if;
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                and not pg_has_role(role_row.oid, (select relation.relowner from pg_class relation
                                                    where relation.oid = 'pharmacy.refill_scans'::regclass), 'MEMBER')
                and has_table_privilege(role_row.oid, 'pharmacy.refill_scans', 'SELECT,INSERT,UPDATE,DELETE')) then
    raise exception '0154 refills: a runtime role may read or write pharmacy.refill_scans';
  end if;
end
$$;

-- Appointments (0155 and 0156, APPT-1), once each is applied: exactly the
-- grants the Appointments block of runtime-grants.sql gives. The bootstrap
-- revokes every runtime grant before it applies a file, so a grants file
-- without that block (release G's 57e06a12..., or a later union that dropped
-- it) run after 0155 or 0156 would take away the EHR runtime's EXECUTE on the
-- appointment routes, the reminder sweep and the portal list, and the Identity
-- runtime's on the call list and the email and SMS senders, would leave the
-- schema-wide sequence grants on the history's sequence_no, and would still
-- report "provisioned and verified" (Rahman's check of release H, 28 November
-- 2026, #258 7244582494). Here that bootstrap fails instead. Each file is
-- asked about once it is applied (the runner applies them one by one, so a
-- release can stop between them); before 0155 nothing is asked, and a
-- database with only part of a file fails (a missing function or table).
do $$
declare
  role_name text;
  signature text;
  owner_oid oid;
  grantee_names text[];
  expected_names text[];
  ehr_0155 text[] := array[
    'ehr.appointment_book(text,uuid,text,uuid,uuid,timestamptz,integer,text,text,text,text)',
    'ehr.appointment_list(date,uuid,uuid,text[],integer,timestamptz,timestamptz,uuid)',
    'ehr.appointment_read(uuid)',
    'ehr.appointment_patient_list(uuid)',
    'ehr.appointment_reschedule(uuid,bigint,timestamptz,integer,uuid,boolean,text,text,text)',
    'ehr.appointment_cancel(uuid,bigint,text,text,text)',
    'ehr.appointment_mark_no_show(uuid,bigint,text,text)',
    'ehr.appointment_check_in(uuid,bigint,boolean,text,text,text)',
    'ehr.appointment_bookable_staff()',
    'ehr.appointment_clinic_list(boolean)',
    'ehr.appointment_clinic_save(uuid,bigint,text,text,integer,boolean,boolean,text,text)',
    'ehr.appointment_settings_read()',
    'ehr.appointment_settings_save(bigint,integer,text,text)'];
  helpers_0155 text[] := array[
    'ehr.appointment_cards(uuid[],uuid,uuid,uuid)',
    'ehr.appointment_caller(text[],text[])',
    'ehr.appointment_audit(text,uuid,uuid,uuid,uuid,text,text,uuid,text,text,text,text,jsonb)',
    'ehr.appointment_idempotency(uuid,text,text)',
    'ehr.appointment_events_immutable()'];
  tables_0155 text[] := array['ehr.appointment_settings', 'ehr.appointment_clinics', 'ehr.appointments',
    'ehr.appointment_events'];
  ehr_0156 text[] := array[
    'ehr.appointment_send_reminders(integer)',
    'ehr.appointment_my_list(uuid,text,integer,timestamptz,uuid)'];
  identity_0156 text[] := array[
    'identity.appointment_call_list(date,uuid,uuid)',
    'identity.appointment_sms_claim(text,integer)',
    'identity.appointment_sms_record(uuid,text,text,text)',
    'identity.appointment_email_claim(text,integer,integer)',
    'identity.appointment_email_record(uuid,text,text,text)'];
  helpers_0156 text[] := array[
    'ehr.appointment_notice(uuid,text,timestamptz)',
    'ehr.appointment_events_notify()'];
  tables_0156 text[] := array['ehr.appointment_email_outbox', 'ehr.appointment_sms_outbox'];
  applied_0155 boolean;
  applied_0156 boolean;
  functions text[];
  tables text[];
begin
  applied_0155 := exists (select 1 from unnest(tables_0155) as name where to_regclass(name) is not null)
    or exists (select 1 from unnest(ehr_0155 || helpers_0155) as name where to_regprocedure(name) is not null);
  applied_0156 := exists (select 1 from unnest(tables_0156) as name where to_regclass(name) is not null)
    or exists (select 1 from unnest(ehr_0156 || identity_0156 || helpers_0156) as name
                where to_regprocedure(name) is not null);
  if applied_0156 and not applied_0155 then
    raise exception 'appointments: 0156''s objects without 0155''s';
  end if;
  if not applied_0155 then
    return;
  end if;
  functions := ehr_0155 || helpers_0155;
  tables := tables_0155;
  if applied_0156 then
    functions := functions || ehr_0156 || identity_0156 || helpers_0156;
    tables := tables || tables_0156;
  end if;
  foreach signature in array functions loop
    if to_regprocedure(signature) is null then
      raise exception 'appointments: % is missing (only part of 0155 or 0156 applied?)', signature;
    end if;
  end loop;
  foreach signature in array tables loop
    if to_regclass(signature) is null then
      raise exception 'appointments: table % is missing (only part of 0155 or 0156 applied?)', signature;
    end if;
  end loop;

  -- The grants the block gives: the EHR runtime runs 0155's thirteen routes
  -- and 0156's sweep and portal list; the Identity runtime 0156's call list
  -- and its email and SMS senders' claim and record.
  foreach signature in array ehr_0155 || case when applied_0156 then ehr_0156 else '{}'::text[] end loop
    if not has_function_privilege('hid_ehr_runtime', signature, 'EXECUTE') then
      raise exception 'appointments: hid_ehr_runtime cannot execute % (a runtime-grants.sql without the Appointments block?)',
        signature;
    end if;
  end loop;
  if applied_0156 then
    foreach signature in array identity_0156 loop
      if not has_function_privilege('hid_identity_runtime', signature, 'EXECUTE') then
        raise exception 'appointments: hid_identity_runtime cannot execute % (a runtime-grants.sql without the Appointments block?)',
          signature;
      end if;
    end loop;
  end if;

  -- And no one else: the only direct EXECUTE grants (the owner's own aside)
  -- are those, so none to PUBLIC and none on the card, caller, audit,
  -- idempotency and notice helpers or the two trigger functions.
  foreach signature in array functions loop
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    expected_names := case when signature = any(ehr_0155 || ehr_0156) then array['hid_ehr_runtime']
                           when signature = any(identity_0156) then array['hid_identity_runtime']
                           else '{}'::text[] end;
    if grantee_names is distinct from expected_names then
      raise exception 'appointments: EXECUTE on % is held by %, not by % as the Appointments block grants it',
        signature, grantee_names, expected_names;
    end if;
  end loop;
  -- Nor through membership: no other runtime reaches them.
  foreach role_name in array array['hid_identity_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime', 'hid_ocr_runtime',
      'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
      'hid_schema_test_runtime'] loop
    foreach signature in array ehr_0155 || case when applied_0156 then ehr_0156 else '{}'::text[] end loop
      if has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'appointments: % may execute %, which only the EHR runtime may', role_name, signature;
      end if;
    end loop;
  end loop;
  if applied_0156 then
    foreach role_name in array array['hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime', 'hid_ocr_runtime',
        'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
        'hid_schema_test_runtime'] loop
      foreach signature in array identity_0156 loop
        if has_function_privilege(role_name, signature, 'EXECUTE') then
          raise exception 'appointments: % may execute %, which only the Identity runtime may', role_name, signature;
        end if;
      end loop;
    end loop;
  end if;

  -- The tables: only the functions read and write them, as their owner.
  foreach signature in array tables loop
    select relation.relowner into owner_oid from pg_class relation where relation.oid = signature::regclass;
    if exists (select 1 from pg_roles role_row
                where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                  and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                  and has_table_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')) then
      raise exception 'appointments: a runtime role may read or write %', signature;
    end if;
  end loop;
  -- The history's sequence_no: the block takes back what the schema-wide
  -- sequence grants give the EHR and schema test runtimes.
  select relation.relowner into owner_oid from pg_class relation
   where relation.oid = 'ehr.appointment_events_sequence_no_seq'::regclass;
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                and has_sequence_privilege(role_row.oid, 'ehr.appointment_events_sequence_no_seq', 'USAGE,SELECT,UPDATE')) then
    raise exception 'appointments: a runtime role may use or read ehr.appointment_events_sequence_no_seq (a runtime-grants.sql without the Appointments block?)';
  end if;
end
$$;

-- Billing (0157-0162, BILL-1, Backend release I; booked as 0162-0167), once
-- each file is applied: exactly the grants Billing's block of runtime-grants.sql
-- gives, which are also the grants each file gives where the role exists. The
-- bootstrap revokes every runtime grant in the schemas it resets (pharmacy
-- among them, commercial not) before it applies a file, so a grants file
-- without Billing's block (release H's 29e2a535..., or an older one) run after
-- 0161 would take away the Pharmacy and schema test runtimes' EXECUTE on the
-- eight stock and counter-sale functions and would still report "provisioned
-- and verified" (Rahman's check of release I, 1 December 2026, #258
-- 7318190178). Here that bootstrap fails instead. On a database whose runtime
-- roles were made after 0158-0160 (so those files granted nothing), the same
-- file would leave the commercial functions without their runtimes; that
-- fails here too. Each file is asked about once it is applied (the runner
-- applies them one by one, so a release can stop between them, and release
-- H's file is the one for a stop after 0157-0160, where the files' own grants
-- on schema commercial stay); before 0158 nothing is asked, and a database
-- with only part of a file fails (a missing function or table).
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime',
    'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
    'hid_schema_test_runtime'];
  -- Each file's functions as 'signature=grantee,grantee'; no grantee: no runtime may execute it (helpers and trigger
  -- functions, which run as their owner).
  functions_0158 constant text[] := array[
    'commercial.billing_switched_on(boolean)=hid_ehr_runtime,hid_pharmacy_runtime,hid_schema_test_runtime',
    'commercial.audit_refusal(text,text,text,uuid,text)=hid_ehr_runtime,hid_pharmacy_runtime,hid_schema_test_runtime',
    'commercial.settings_get()=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.settings_put(jsonb,bigint,boolean,boolean,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.catalogue_list(text,text,boolean,integer)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.catalogue_create(jsonb,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.catalogue_update(uuid,jsonb,bigint,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.catalogue_unpriced_codes()=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.lagos_day(timestamptz)=', 'commercial.caller(text)=', 'commercial.holds(text)=',
    'commercial.audit(text,text,text,text,uuid,jsonb,text)=', 'commercial.command_replay(text,text,text)=',
    'commercial.command_record(text,text,text,uuid)=', 'commercial.next_number(uuid,text,integer)=',
    'commercial.search_text(text)=', 'commercial.name_matches(text,text)=', 'commercial.national_code_ok(text,text)=',
    'commercial.facility_item_ok(text,text)=', 'commercial.member_name(uuid)=', 'commercial.settings_json(uuid)=',
    'commercial.catalogue_item_json(uuid)=', 'commercial.catalogue_write_prices(uuid,uuid,jsonb)=',
    'commercial.catalogue_check(uuid,uuid,text,text,text,text,text,jsonb,text,text,jsonb)='];
  tables_0158 constant text[] := array['commercial.payment_settings', 'commercial.facility_hmos', 'commercial.tills',
    'commercial.catalogue_items', 'commercial.catalogue_item_prices', 'commercial.catalogue_events',
    'commercial.number_counters', 'commercial.commands', 'commercial.unpriced_code_hits'];
  functions_0159 constant text[] := array[
    'commercial.bill_list(text,text,text,date,integer)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.bill_summary(date)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.bill_get(uuid)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.bill_create(jsonb,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.bill_line_add(uuid,jsonb,bigint,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.bill_line_cancel(uuid,uuid,text,bigint,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.bill_void(uuid,text,bigint,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.bill_defer(uuid,text,text,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.bill_attach_patient(uuid,text,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.hmo_cover_cancel(uuid,uuid,text,bigint,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.outstanding(integer,integer)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.hmo_receivables(uuid,integer)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.work_item_bills(text,uuid[])=hid_ehr_runtime,hid_lab_runtime,hid_pharmacy_runtime,hid_schema_test_runtime',
    'commercial.staff_source(uuid)=', 'commercial.patient_card(uuid)=', 'commercial.bill_json(uuid)=',
    'commercial.bill_sums(uuid)=', 'commercial.bill_recompute(uuid)=', 'commercial.bill_totals_agree(uuid)=',
    'commercial.bill_lock(uuid,uuid,bigint)=', 'commercial.bill_event(uuid,uuid,text,uuid,jsonb)=',
    'commercial.bill_defer_put(uuid,text,text,text,uuid)=',
    'commercial.bill_new(uuid,text,uuid,uuid,text,boolean,uuid,text,text)=',
    'commercial.bill_line_put(uuid,uuid,integer,text,text,uuid,boolean,text,uuid,text,text)=',
    'commercial.bill_for_work(uuid,uuid,text)=', 'commercial.resolve_health_id(text,text)='];
  tables_0159 constant text[] := array['commercial.bills', 'commercial.bill_lines', 'commercial.payments',
    'commercial.hmo_covers', 'commercial.bill_events'];
  functions_0160 constant text[] := array[
    'commercial.day_current(uuid)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.day_open(uuid,bigint,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.day_close(uuid,bigint,text,bigint,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.day_list(date,boolean)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.payment_record(uuid,jsonb,bigint,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.payment_confirm(uuid,uuid,bigint,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.payment_void(uuid,uuid,text,bigint,uuid,text,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.receipt(uuid,uuid)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.payment_record_online(uuid,bigint,text)=hid_ehr_runtime,hid_schema_test_runtime',
    'commercial.till_day_closed_guard()=', 'commercial.day_scope(uuid,uuid,uuid)=',
    'commercial.open_day(uuid,text,uuid,uuid)=', 'commercial.open_day_locked(uuid,text,uuid,uuid)=',
    'commercial.counter_staff_only(uuid)=', 'commercial.day_json(uuid)='];
  tables_0160 constant text[] := array['commercial.till_days'];
  -- The eight stock and counter-sale functions are the Pharmacy runtime's (and the schema test runtime's).
  functions_0161 constant text[] := array[
    'pharmacy.stock_list(text,text,integer)=hid_pharmacy_runtime,hid_schema_test_runtime',
    'pharmacy.stock_settings_put(uuid,text,integer,bigint,text,text)=hid_pharmacy_runtime,hid_schema_test_runtime',
    'pharmacy.stock_receive(jsonb,text,text)=hid_pharmacy_runtime,hid_schema_test_runtime',
    'pharmacy.stock_adjust(jsonb,text,text)=hid_pharmacy_runtime,hid_schema_test_runtime',
    'pharmacy.stock_movement_list(uuid,integer)=hid_pharmacy_runtime,hid_schema_test_runtime',
    'pharmacy.counter_sale_create(jsonb,text,text)=hid_pharmacy_runtime,hid_schema_test_runtime',
    'pharmacy.sale_hand_over(uuid,bigint,text,text)=hid_pharmacy_runtime,hid_schema_test_runtime',
    'pharmacy.stock_for_codes(jsonb)=hid_pharmacy_runtime,hid_schema_test_runtime',
    'pharmacy.stock_item_for_code(uuid,text,text)=', 'pharmacy.stock_ledger_agrees(uuid)=',
    'pharmacy.stock_line_json(uuid)=', 'pharmacy.take_stock_expiry_first(uuid,uuid,integer,uuid,text,uuid,uuid,uuid)='];
  tables_0161 constant text[] := array['pharmacy.stock_items', 'pharmacy.stock_batches', 'pharmacy.stock_receipts',
    'pharmacy.stock_receipt_lines', 'pharmacy.stock_adjustments', 'pharmacy.stock_movements'];
  -- 0162's hooks run as their owner from triggers; no runtime executes them.
  functions_0162 constant text[] := array['commercial.hook_facility(uuid)=',
    'commercial.pay_before_refusal(uuid,text,uuid)=',
    'commercial.work_item_line(uuid,uuid,text,uuid,text,text,text,numeric,text)=', 'commercial.hook_check_in()=',
    'commercial.hook_triage()=', 'commercial.hook_pharmacy_acceptance()=', 'commercial.hook_lab_work_item()=',
    'commercial.hook_dispensing()=', 'commercial.hook_dispensing_reversal()=', 'commercial.hook_specimen_collected()='];
  applied boolean[];
  file_functions text[];
  file_tables text[];
  functions text[] := '{}';
  tables text[] := '{}';
  entry text;
  signature text;
  role_name text;
  expected_names text[];
  grantee_names text[];
  owner_oid oid;
  schema_grantees text[];
  index integer;
begin
  for index in 1..5 loop
    file_functions := case index when 1 then functions_0158 when 2 then functions_0159 when 3 then functions_0160
                                 when 4 then functions_0161 else functions_0162 end;
    file_tables := case index when 1 then tables_0158 when 2 then tables_0159 when 3 then tables_0160
                              when 4 then tables_0161 else '{}'::text[] end;
    applied[index] := exists (select 1 from unnest(file_tables) as name where to_regclass(name) is not null)
      or exists (select 1 from unnest(file_functions) as item where to_regprocedure(split_part(item, '=', 1)) is not null);
    if applied[index] and index > 1 and not applied[index - 1] then
      raise exception 'billing: 0%''s objects without 0%''s', 157 + index, 156 + index;
    end if;
    if applied[index] then
      functions := functions || file_functions;
      tables := tables || file_tables;
    end if;
  end loop;
  if not applied[1] then
    return;
  end if;
  foreach entry in array functions loop
    if to_regprocedure(split_part(entry, '=', 1)) is null then
      raise exception 'billing: % is missing (only part of a file of 0158-0162 applied?)', split_part(entry, '=', 1);
    end if;
  end loop;
  foreach signature in array tables loop
    if to_regclass(signature) is null then
      raise exception 'billing: table % is missing (only part of a file of 0158-0162 applied?)', signature;
    end if;
  end loop;

  -- Schema commercial: USAGE for the EHR, Pharmacy and schema test runtimes from 0158, and the Lab runtime's from
  -- 0159 (the work items' bills), and for no one else.
  expected_names := array['hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_schema_test_runtime']
    || case when applied[2] then array['hid_lab_runtime'] else '{}'::text[] end;
  select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into schema_grantees
    from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
            from pg_namespace namespace, lateral aclexplode(coalesce(namespace.nspacl,
                   acldefault('n', namespace.nspowner))) acl
           where namespace.nspname = 'commercial' and acl.privilege_type = 'USAGE'
             and acl.grantee <> namespace.nspowner) names;
  select coalesce(array_agg(name order by name), '{}'::text[]) into expected_names from unnest(expected_names) name;
  if schema_grantees is distinct from expected_names then
    raise exception 'billing: USAGE on schema commercial is held by %, not by % as Billing''s block grants it',
      schema_grantees, expected_names;
  end if;

  foreach entry in array functions loop
    signature := split_part(entry, '=', 1);
    select coalesce(array_agg(name order by name), '{}'::text[]) into expected_names
      from unnest(string_to_array(nullif(split_part(entry, '=', 2), ''), ',')) name;
    -- The grants the block gives (the stock and counter-sale functions among them) ...
    foreach role_name in array expected_names loop
      if not has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'billing: % cannot execute % (a runtime-grants.sql without Billing''s block, such as release H''s 29e2a535..., after 0161?)',
          role_name, signature;
      end if;
    end loop;
    -- ... and no other direct EXECUTE grant (the owner's own aside; PUBLIC included) ...
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    if grantee_names is distinct from expected_names then
      raise exception 'billing: EXECUTE on % is held by %, not by % as Billing''s block grants it',
        signature, grantee_names, expected_names;
    end if;
    -- ... nor through membership.
    foreach role_name in array runtimes loop
      if not role_name = any (expected_names) and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'billing: % may execute %, which Billing''s block does not grant it', role_name, signature;
      end if;
    end loop;
  end loop;

  -- The tables: only the functions read and write them, as their owner.
  foreach signature in array tables loop
    select relation.relowner into owner_oid from pg_class relation where relation.oid = signature::regclass;
    if exists (select 1 from pg_roles role_row
                where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                  and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                  and has_table_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')) then
      raise exception 'billing: a runtime role may read or write %', signature;
    end if;
  end loop;
end
$$;

-- The payer of a bill (0183, billing 2c; number provisional), once 0183 is
-- applied: exactly the grants its block of runtime-grants.sql gives. The
-- payer command, commercial.bill_payer_set, to the EHR runtime and the schema
-- test runtime (as every bill command), directly and to no one else; the
-- helper commercial.bill_payer_put, which the command and bill_create run as
-- their owner, to no runtime. The bootstrap revokes no runtime grant in
-- schema commercial before it applies a file, so this asks what is there:
-- a grants file without the block leaves the migration's own grants, and a
-- grant beyond them fails here. Before 0183 nothing is asked, and a database
-- with only one of the two functions fails.
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime',
    'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
    'hid_schema_test_runtime'];
  command_signature constant text := 'commercial.bill_payer_set(uuid,jsonb,bigint,text,text)';
  helper_signature constant text := 'commercial.bill_payer_put(uuid,jsonb,uuid,boolean)';
  expected_names constant text[] := array['hid_ehr_runtime', 'hid_schema_test_runtime'];
  grantee_names text[];
  role_name text;
  signature text;
begin
  if to_regprocedure(command_signature) is null and to_regprocedure(helper_signature) is null then
    return;
  end if;
  if to_regprocedure(command_signature) is null or to_regprocedure(helper_signature) is null then
    raise exception 'billing payer: only one of 0183''s two functions is there (only part of 0183 applied?)';
  end if;
  foreach signature in array array[command_signature, helper_signature] loop
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    if grantee_names is distinct from (case when signature = command_signature then expected_names else '{}'::text[] end)
    then
      raise exception 'billing payer: EXECUTE on % is held by %, not as 0183''s block grants it', signature, grantee_names;
    end if;
    foreach role_name in array runtimes loop
      if (signature = helper_signature or not role_name = any (expected_names))
         and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'billing payer: % may execute %, which 0183''s block does not grant it', role_name, signature;
      end if;
      if signature = command_signature and role_name = any (expected_names)
         and not has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'billing payer: % cannot execute % (a runtime-grants.sql without 0183''s block?)', role_name,
          signature;
      end if;
    end loop;
  end loop;
end
$$;

-- Emergency (0163 and 0164, ED-1, Backend release I; booked as 0168 and 0169),
-- once 0163 is applied: exactly the grants Emergency's block of
-- runtime-grants.sql gives (0164, who holds the four codes, adds none). The
-- bootstrap revokes every runtime grant in schema ehr before it applies a
-- file, so a grants file without that block (release H's 29e2a535..., or
-- release H's file followed by Billing's block, d07626da...) run after 0163
-- would take away the EHR runtime's EXECUTE on the board's 11 functions
-- (arrival, the board, one record, triage, move, the visit link, the
-- disposition, leave, cancel, the waiting list's helper and its update while
-- the board is off), would leave the schema-wide sequence grants on the
-- history's sequence_no, and would still report "provisioned and verified"
-- (Rahman's check of release I, 1 December 2026, #258 7318190178). Here that
-- bootstrap fails instead. Before 0163 nothing is asked, and a database with
-- only part of 0163 fails (a missing function or table).
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime',
    'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
    'hid_schema_test_runtime'];
  board constant text[] := array[
    'ehr.ed_arrive(text,uuid,text,timestamptz,smallint,text,text,text)',
    'ehr.ed_board(boolean)',
    'ehr.ed_read(uuid)',
    'ehr.ed_triage(uuid,bigint,smallint,text,boolean,text,text)',
    'ehr.ed_move(uuid,bigint,text,uuid,boolean,text,text)',
    'ehr.ed_link_visit(uuid,bigint,uuid,text,text)',
    'ehr.ed_record_disposition(uuid,bigint,text,text,uuid,text,text,text,text)',
    'ehr.ed_leave(uuid,bigint,text,text)',
    'ehr.ed_cancel(uuid,bigint,text,text,text)',
    'ehr.visit_queue_ed_attendances(uuid[])',
    'ehr.visit_queue_ed_board_off_update(uuid,bigint,text,smallint,boolean,uuid,boolean)'];
  helpers constant text[] := array[
    'ehr.ed_cards(uuid[],uuid,uuid,uuid,boolean)',
    'ehr.ed_caller(text,text[])',
    'ehr.ed_audit(text,uuid,uuid,uuid,uuid,text,text,uuid,text,text,text,text,jsonb)',
    'ehr.ed_idempotency(uuid,text,text)',
    'ehr.ed_attendance_events_immutable()',
    'ehr.visit_queue_ed_close_mirror()',
    'ehr.visit_queue_ed_guard()'];
  tables constant text[] := array['ehr.ed_attendances', 'ehr.ed_attendance_events'];
  role_name text;
  signature text;
  owner_oid oid;
  grantee_names text[];
  expected_names text[];
begin
  if not exists (select 1 from unnest(tables) as name where to_regclass(name) is not null)
     and not exists (select 1 from unnest(board || helpers) as name where to_regprocedure(name) is not null) then
    return;
  end if;
  foreach signature in array board || helpers loop
    if to_regprocedure(signature) is null then
      raise exception 'emergency: % is missing (only part of 0163 applied?)', signature;
    end if;
  end loop;
  foreach signature in array tables || array['ehr.ed_attendance_events_sequence_no_seq'] loop
    if to_regclass(signature) is null then
      raise exception 'emergency: % is missing (only part of 0163 applied?)', signature;
    end if;
  end loop;

  -- The grants the block gives: the EHR runtime runs the board's 11 functions.
  foreach signature in array board loop
    if not has_function_privilege('hid_ehr_runtime', signature, 'EXECUTE') then
      raise exception 'emergency: hid_ehr_runtime cannot execute % (a runtime-grants.sql without Emergency''s block, such as release H''s 29e2a535..., after 0163?)',
        signature;
    end if;
  end loop;
  -- And no one else: no other direct EXECUTE grant (the owner's own aside; PUBLIC included), none on the card,
  -- caller, audit and idempotency helpers, the history's immutability trigger or the waiting list's close mirror
  -- and guard, and no other runtime through membership (the schema test runtime included).
  foreach signature in array board || helpers loop
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    expected_names := case when signature = any(board) then array['hid_ehr_runtime'] else '{}'::text[] end;
    if grantee_names is distinct from expected_names then
      raise exception 'emergency: EXECUTE on % is held by %, not by % as Emergency''s block grants it',
        signature, grantee_names, expected_names;
    end if;
    foreach role_name in array runtimes loop
      if not role_name = any (expected_names) and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'emergency: % may execute %, which Emergency''s block does not grant it', role_name, signature;
      end if;
    end loop;
  end loop;

  -- The tables: only the functions read and write them, as their owner.
  foreach signature in array tables loop
    select relation.relowner into owner_oid from pg_class relation where relation.oid = signature::regclass;
    if exists (select 1 from pg_roles role_row
                where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                  and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                  and has_table_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')) then
      raise exception 'emergency: a runtime role may read or write %', signature;
    end if;
  end loop;
  -- The history's sequence_no: the block takes back what the schema-wide sequence grants give the EHR and schema
  -- test runtimes.
  select relation.relowner into owner_oid from pg_class relation
   where relation.oid = 'ehr.ed_attendance_events_sequence_no_seq'::regclass;
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                and has_sequence_privilege(role_row.oid, 'ehr.ed_attendance_events_sequence_no_seq', 'USAGE,SELECT,UPDATE')) then
    raise exception 'emergency: a runtime role may use or read ehr.ed_attendance_events_sequence_no_seq (a runtime-grants.sql without Emergency''s block?)';
  end if;
end
$$;

-- Outreach sensitive test results (0171, Backend release J), once 0171 is
-- applied: exactly the grants 0171 and its block of runtime-grants.sql give.
-- The bootstrap revokes every runtime grant in schema outreach before it
-- applies a file, so a grants file without that block run after 0171 would
-- take away the Outreach runtime's read, insert and update on the results and
-- its EXECUTE on outreach.sensitive_tests_enabled, and every screening read
-- would then answer 500 (it asks which tests are on), while the bootstrap
-- still reported "provisioned and verified" (Rahman's review of #438, 17
-- December 2026, 7797234530). Here that bootstrap fails instead. Before 0171
-- nothing is asked, and a database with only part of 0171 fails (a missing
-- function or table).
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime',
    'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
    'hid_schema_test_runtime'];
  functions constant text[] := array[
    'outreach.sensitive_tests_enabled(uuid)',
    'outreach.validate_registration_sensitive_tests()',
    'outreach.registration_case_sensitive_tests_redact()',
    'outreach.sensitive_test_settings_stamp()'];
  tables constant text[] := array['outreach.registration_sensitive_tests', 'outreach.sensitive_test_settings'];
  privilege text;
  role_name text;
  signature text;
  owner_oid oid;
  grantee_names text[];
  expected_names text[];
begin
  if not exists (select 1 from unnest(tables) as name where to_regclass(name) is not null)
     and not exists (select 1 from unnest(functions) as name where to_regprocedure(name) is not null) then
    return;
  end if;
  foreach signature in array functions loop
    if to_regprocedure(signature) is null then
      raise exception 'outreach sensitive tests: % is missing (only part of 0171 applied?)', signature;
    end if;
  end loop;
  foreach signature in array tables loop
    if to_regclass(signature) is null then
      raise exception 'outreach sensitive tests: % is missing (only part of 0171 applied?)', signature;
    end if;
  end loop;

  -- The grants: the Outreach runtime reads, records and updates the results (never deletes or truncates them), and
  -- reads which tests are on at a facility.
  foreach privilege in array array['SELECT', 'INSERT', 'UPDATE'] loop
    if not has_table_privilege('hid_outreach_runtime', 'outreach.registration_sensitive_tests', privilege) then
      raise exception 'outreach sensitive tests: hid_outreach_runtime lacks % on outreach.registration_sensitive_tests (a runtime-grants.sql without 0171''s block, after 0171?)',
        privilege;
    end if;
  end loop;
  if not has_function_privilege('hid_outreach_runtime', 'outreach.sensitive_tests_enabled(uuid)', 'EXECUTE') then
    raise exception 'outreach sensitive tests: hid_outreach_runtime cannot execute outreach.sensitive_tests_enabled(uuid) (a runtime-grants.sql without 0171''s block, after 0171?)';
  end if;

  -- And no one else: no other direct EXECUTE grant (PUBLIC included), none on the trigger functions, and no other
  -- runtime through membership (the schema test runtime included).
  foreach signature in array functions loop
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    expected_names := case when signature = 'outreach.sensitive_tests_enabled(uuid)'
                           then array['hid_outreach_runtime'] else '{}'::text[] end;
    if grantee_names is distinct from expected_names then
      raise exception 'outreach sensitive tests: EXECUTE on % is held by %, not by % as 0171 grants it',
        signature, grantee_names, expected_names;
    end if;
    foreach role_name in array runtimes loop
      if not role_name = any (expected_names) and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'outreach sensitive tests: % may execute %, which 0171 does not grant it', role_name, signature;
      end if;
    end loop;
  end loop;

  -- The tables: no runtime deletes or truncates a result, none but the Outreach runtime (and its login role, a member)
  -- reads or writes one, and none touches the owner's OFF list.
  select relation.relowner into owner_oid from pg_class relation
   where relation.oid = 'outreach.registration_sensitive_tests'::regclass;
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                and (has_table_privilege(role_row.oid, 'outreach.registration_sensitive_tests',
                                         'DELETE,TRUNCATE,REFERENCES,TRIGGER')
                     or (not pg_has_role(role_row.oid, 'hid_outreach_runtime', 'MEMBER')
                         and has_table_privilege(role_row.oid, 'outreach.registration_sensitive_tests',
                                                 'SELECT,INSERT,UPDATE')))) then
    raise exception 'outreach sensitive tests: a runtime role holds a privilege on outreach.registration_sensitive_tests that 0171 does not grant it';
  end if;
  select relation.relowner into owner_oid from pg_class relation
   where relation.oid = 'outreach.sensitive_test_settings'::regclass;
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                and has_table_privilege(role_row.oid, 'outreach.sensitive_test_settings',
                                        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then
    raise exception 'outreach sensitive tests: a runtime role may read or write the owner''s OFF list (outreach.sensitive_test_settings)';
  end if;
end
$$;

-- The super admin's dashboard counts (0172, admin dashboard counts; monitoring
-- plan of 3 December 2026), once 0172 is applied: exactly the grants 0172's
-- block of runtime-grants.sql gives, which are also the grants 0172 itself
-- gives. The bootstrap revokes every runtime grant in schema identity before
-- it applies a file, so a grants file without 0172's block (staging's
-- 520db65f..., or the production image's) run after 0172 would take away the
-- Identity runtime's EXECUTE on the three functions, and would still report
-- "provisioned and verified" (the final check of the monitoring release, 9
-- December 2026); the dashboard and System health routes would then fail with
-- 42501. Here that bootstrap fails instead. Before 0172 nothing is asked, and
-- a database with only part of 0172 fails (a missing function).
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime',
    'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
    'hid_schema_test_runtime'];
  counts constant text[] := array[
    'identity.admin_activity_counts(integer)',
    'identity.admin_message_failures(integer)',
    'identity.admin_activity_summary(integer)'];
  expected_names constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  role_name text;
  signature text;
  grantee_names text[];
begin
  if not exists (select 1 from unnest(counts) as name where to_regprocedure(name) is not null) then
    return;
  end if;
  foreach signature in array counts loop
    if to_regprocedure(signature) is null then
      raise exception '0172 (admin dashboard counts): % is missing (only part of 0172 applied?)', signature;
    end if;
  end loop;

  foreach signature in array counts loop
    -- The grants the block gives: the Identity runtime (and the schema test runtime) runs the three functions ...
    foreach role_name in array expected_names loop
      if not has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception '0172 (admin dashboard counts): % cannot execute % (a runtime-grants.sql without 0172''s block, such as staging''s 520db65f..., after 0172?)',
          role_name, signature;
      end if;
    end loop;
    -- ... and no other direct EXECUTE grant (the owner's own aside; PUBLIC included) ...
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    if grantee_names is distinct from expected_names then
      raise exception '0172 (admin dashboard counts): EXECUTE on % is held by %, not by % as 0172''s block grants it',
        signature, grantee_names, expected_names;
    end if;
    -- ... nor through membership.
    foreach role_name in array runtimes loop
      if not role_name = any (expected_names) and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception '0172 (admin dashboard counts): % may execute %, which 0172''s block does not grant it',
          role_name, signature;
      end if;
    end loop;
  end loop;
end
$$;

-- Own password and name (0173, SX-6, release J), once 0173 is applied:
-- exactly the grants 0173's block of runtime-grants.sql gives, which are also
-- the grants 0173 gives where the role exists. The bootstrap revokes every
-- runtime grant in schema auth before it applies a file, so a grants file
-- without that block (release K's 16160f89..., or an older one) run after
-- 0173 would take away the Identity runtime's EXECUTE on the password change,
-- the name edit and the own profile version, and would still report
-- "provisioned and verified" (Ola's review of #349, 7 December 2026). With
-- STAFF_NAME_CHANGE_ENABLED on, "My profile" would then fail for every staff
-- member. Here that bootstrap fails instead. Before 0173 nothing is asked,
-- and a database with only part of 0173 fails (a missing function or table).
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime',
    'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
    'hid_schema_test_runtime'];
  entry_points constant text[] := array[
    'auth.change_own_password(uuid,uuid,text,text,text,uuid,uuid,text,timestamptz,inet,text)',
    'auth.change_own_display_name(text,bigint,text,uuid,inet,text)',
    'auth.own_profile_version()'];
  -- The name rule and the record name run only inside 0173's functions and readers, as their owner.
  helpers constant text[] := array['auth.staff_person_name_acceptable(text)', 'identity.staff_record_name(text,text)'];
  tables constant text[] := array['auth.staff_name_changes', 'auth.password_change_requests'];
  role_name text;
  signature text;
  owner_oid oid;
  grantee_names text[];
  expected_names text[];
begin
  if not exists (select 1 from unnest(tables) as name where to_regclass(name) is not null)
     and not exists (select 1 from unnest(entry_points || helpers) as name where to_regprocedure(name) is not null) then
    return;
  end if;
  foreach signature in array entry_points || helpers loop
    if to_regprocedure(signature) is null then
      raise exception 'own password and name: % is missing (only part of 0173 applied?)', signature;
    end if;
  end loop;
  foreach signature in array tables loop
    if to_regclass(signature) is null then
      raise exception 'own password and name: % is missing (only part of 0173 applied?)', signature;
    end if;
  end loop;

  -- The grants the block gives: the Identity runtime runs the three entry points.
  foreach signature in array entry_points loop
    if not has_function_privilege('hid_identity_runtime', signature, 'EXECUTE') then
      raise exception 'own password and name: hid_identity_runtime cannot execute % (a runtime-grants.sql without 0173''s block, such as release K''s 16160f89..., after 0173?)',
        signature;
    end if;
  end loop;
  -- And no one else: no other direct EXECUTE grant (the owner's own aside; PUBLIC included), none at all on the name
  -- rule or the record name, and no other runtime through membership (the schema test runtime included).
  foreach signature in array entry_points || helpers loop
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    expected_names := case when signature = any(entry_points) then array['hid_identity_runtime'] else '{}'::text[] end;
    if grantee_names is distinct from expected_names then
      raise exception 'own password and name: EXECUTE on % is held by %, not by % as 0173''s block grants it',
        signature, grantee_names, expected_names;
    end if;
    foreach role_name in array runtimes loop
      if not role_name = any (expected_names) and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'own password and name: % may execute %, which 0173''s block does not grant it', role_name, signature;
      end if;
    end loop;
  end loop;

  -- The two tables: no privilege for any role but their owner (row-level security on, no policy; only the functions
  -- read and write them, as the owner).
  foreach signature in array tables loop
    select relation.relowner into owner_oid from pg_class relation where relation.oid = signature::regclass;
    select coalesce(array_agg(role_row.rolname::text order by role_row.rolname), '{}'::text[]) into grantee_names
      from pg_roles role_row
     where not role_row.rolsuper and role_row.rolname not like 'pg\_%'
       and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
       and has_table_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER');
    if grantee_names <> '{}'::text[]
       or exists (select 1 from pg_class relation, lateral aclexplode(coalesce(relation.relacl,
                    acldefault('r', relation.relowner))) acl
                   where relation.oid = signature::regclass and acl.grantee <> relation.relowner) then
      raise exception 'own password and name: % has a privilege for a role other than its owner (%)', signature,
        grantee_names;
    end if;
  end loop;
end
$$;

-- Merge by link (0175, ID-8b), once 0175 is applied: exactly the grants its
-- block of runtime-grants.sql gives. The bootstrap revokes every runtime
-- grant before it applies a file, so an older file (Release G's, or one with
-- only 0174's block) run after 0175 would drop the chart helper's EXECUTE
-- from the EHR, Lab, Pharmacy, Identity and schema test runtimes (every read
-- that takes the helper would fail with 42501) and approve's and undo's from
-- the Identity runtime, and still report "provisioned and verified". Here
-- that bootstrap fails instead. Before 0175 (an older database) nothing is
-- asked; a database with only part of 0175 fails (a missing function).
do $$
declare
  role_name text;
  helper text := 'identity.patient_record_ids(uuid)';
  commands text[] := array['identity.approve_patient_merge(uuid,bigint,text,text)',
    'identity.undo_patient_merge(uuid,bigint,text,text,text)'];
  readers text[] := array['identity.record_merge_source_held(uuid)',
    'identity.record_merge_target_deletion_pending(uuid)'];
  signature text;
begin
  if to_regprocedure(helper) is null and to_regprocedure(commands[1]) is null and to_regprocedure(commands[2]) is null
     and to_regprocedure(readers[1]) is null and to_regprocedure(readers[2]) is null then
    return;
  end if;
  foreach role_name in array array['hid_ehr_runtime', 'hid_lab_runtime', 'hid_pharmacy_runtime', 'hid_identity_runtime',
      'hid_schema_test_runtime'] loop
    if not has_function_privilege(role_name, helper, 'EXECUTE') then
      raise exception '0175 merge link: % cannot execute % (an older runtime-grants.sql after 0175?)', role_name, helper;
    end if;
  end loop;
  foreach signature in array commands loop
    if not has_function_privilege('hid_identity_runtime', signature, 'EXECUTE') then
      raise exception '0175 merge link: hid_identity_runtime cannot execute % (an older runtime-grants.sql after 0175?)',
        signature;
    end if;
  end loop;
  foreach role_name in array array['hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime',
      'hid_event_dispatcher', 'hid_audit_writer', 'hid_document_scanner'] loop
    if has_function_privilege(role_name, helper, 'EXECUTE') then
      raise exception '0175 merge link: % may execute %, which only the EHR, Lab, Pharmacy, Identity and schema test runtimes may',
        role_name, helper;
    end if;
  end loop;
  foreach role_name in array array['hid_ehr_runtime', 'hid_lab_runtime', 'hid_pharmacy_runtime', 'hid_schema_test_runtime',
      'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
      'hid_ehr_api_runtime', 'hid_lab_api_runtime', 'hid_pharmacy_api_runtime'] loop
    foreach signature in array commands loop
      if has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception '0175 merge link: % may execute %, which only the Identity runtime may', role_name, signature;
      end if;
    end loop;
  end loop;
  -- The two owner readers: no hid_ role (the owner apart) may run them.
  foreach signature in array readers loop
    if exists (select 1 from pg_roles role_row
                where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                  and not pg_has_role(role_row.oid, (select proc.proowner from pg_proc proc
                                                      where proc.oid = signature::regprocedure), 'MEMBER')
                  and has_function_privilege(role_row.oid, signature, 'EXECUTE')) then
      raise exception '0175 merge link: a runtime role may execute %', signature;
    end if;
  end loop;
  foreach signature in array array[helper] || commands || readers loop
    if exists (select 1 from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
                where proc.oid = signature::regprocedure and acl.grantee = 0 and acl.privilege_type = 'EXECUTE') then
      raise exception '0175 merge link: PUBLIC can execute %', signature;
    end if;
  end loop;
end
$$;

-- One-person lab check (0179, owner decision 33.3), once 0179 is applied:
-- exactly the grants its block of runtime-grants.sql gives. The bootstrap
-- revokes every runtime grant before it applies a file, so an older file
-- (release 3's 9330de9c..., or any earlier one) run after 0179 would drop the
-- setter's and the state's EXECUTE from hid_identity_runtime and
-- lab.one_person_lab_enabled()'s from hid_lab_runtime, and still report
-- "provisioned and verified": the Identity API's facility settings and the
-- Lab API's onePersonLab would then fail (42501). This suite fails instead,
-- so it stops this release's bootstrap run with such a file, and its
-- --verify-only shows the loss after an older release's bootstrap, which
-- runs that release's own suite and does report "verified": never run one
-- after 0179 (docs/MIGRATION_RUNBOOK.md, "Before 0179"). Before 0179 (an older database) nothing is asked; a database with
-- only part of 0179 fails (a missing function).
do $$
declare
  role_name text;
  identity_functions text[] := array['identity.set_facility_one_person_lab(boolean,text)',
    'identity.facility_one_person_lab_state()'];
  lab_read text := 'lab.one_person_lab_enabled()';
  demo_install text := 'identity.demo_one_person_lab_install()';
  signature text;
  table_name text;
  owner_oid oid;
  grantee_names text[];
  expected_names text[];
begin
  if to_regprocedure(identity_functions[1]) is null and to_regprocedure(identity_functions[2]) is null
     and to_regprocedure(lab_read) is null and to_regprocedure(demo_install) is null then
    return;
  end if;
  foreach signature in array identity_functions loop
    if not has_function_privilege('hid_identity_runtime', signature, 'EXECUTE') then
      raise exception '0179 one-person lab: hid_identity_runtime cannot execute % (an older runtime-grants.sql after 0179?)',
        signature;
    end if;
  end loop;
  if not has_function_privilege('hid_lab_runtime', lab_read, 'EXECUTE') then
    raise exception '0179 one-person lab: hid_lab_runtime cannot execute % (an older runtime-grants.sql after 0179?)',
      lab_read;
  end if;
  foreach role_name in array array['hid_ehr_runtime', 'hid_lab_runtime', 'hid_pharmacy_runtime', 'hid_ocr_runtime',
      'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
      'hid_schema_test_runtime'] loop
    foreach signature in array identity_functions loop
      if has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception '0179 one-person lab: % may execute %, which only the Identity runtime may', role_name, signature;
      end if;
    end loop;
  end loop;
  foreach role_name in array array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_ocr_runtime',
      'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
      'hid_schema_test_runtime'] loop
    if has_function_privilege(role_name, lab_read, 'EXECUTE') then
      raise exception '0179 one-person lab: % may execute %, which only the Lab runtime may', role_name, lab_read;
    end if;
  end loop;
  -- And no one else, whatever its name: no other direct EXECUTE grant on the four (the owner's own aside; PUBLIC
  -- included). The demo seed's install is the owner's alone.
  foreach signature in array identity_functions || lab_read || demo_install loop
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    expected_names := case when signature = any(identity_functions) then array['hid_identity_runtime']
                           when signature = lab_read then array['hid_lab_runtime'] else '{}'::text[] end;
    if grantee_names is distinct from expected_names then
      raise exception '0179 one-person lab: EXECUTE on % is held by %, not by % as 0179''s block grants it',
        signature, grantee_names, expected_names;
    end if;
  end loop;
  -- The two tables: no privilege for any role but the owner, on the table or on a column (the owner's functions and the
  -- governance trigger read and write them).
  foreach table_name in array array['identity.facility_lab_check_settings', 'identity.facility_lab_check_current'] loop
    select relation.relowner into owner_oid from pg_class relation where relation.oid = table_name::regclass;
    select coalesce(array_agg(distinct names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_class relation,
                   lateral aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
             where relation.oid = table_name::regclass and acl.grantee <> owner_oid
            union all
            select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end
              from pg_attribute attribute_row, lateral aclexplode(attribute_row.attacl) acl
             where attribute_row.attrelid = table_name::regclass and attribute_row.attnum > 0
               and not attribute_row.attisdropped and acl.grantee <> owner_oid) names;
    if grantee_names <> '{}'::text[] then
      raise exception '0179 one-person lab: % or one of its columns is granted to %, and 0179''s block grants it to no role',
        table_name, grantee_names;
    end if;
  end loop;
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                and (has_function_privilege(role_row.oid, demo_install, 'EXECUTE')
                     or has_table_privilege(role_row.oid, 'identity.facility_lab_check_settings',
                          'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
                     or has_table_privilege(role_row.oid, 'identity.facility_lab_check_current',
                          'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
                and not pg_has_role(role_row.oid, (select relation.relowner from pg_class relation
                                                    where relation.oid = 'identity.facility_lab_check_settings'::regclass),
                                    'MEMBER')) then
    raise exception '0179 one-person lab: a runtime role may run the demo install or use a one-person lab table';
  end if;
end
$$;

-- "Discussed with the patient" (0180, lane D), once 0180 is
-- applied: exactly the grants 0180's block of runtime-grants.sql gives, which
-- are also the grants 0180 gives where the role exists. The bootstrap revokes
-- every function in schema lab from the Lab and schema test runtimes before it
-- applies a file, so a grants file without 0180's block (an older one, or a
-- union that dropped it) run after 0180 would take away their EXECUTE on
-- 0180's four commands (the patient gate, the mark, the withdrawal and the
-- list) and would still report "provisioned and verified": the patient chat
-- would then carry no Lab result, and the clinician's three routes would fail
-- (the backend review of #404, S3, 7427580230). This suite fails instead:
-- this release's bootstrap run with such a file, and its --verify-only after
-- an older release's bootstrap, which runs that release's own suite and does
-- report "verified" (never run one after 0180). Before 0180 nothing is asked, and a database with only part of
-- 0180 fails (a missing function or table).
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime',
    'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
    'hid_schema_test_runtime'];
  commands constant text[] := array[
    'lab.patient_self_result_gates(uuid,uuid[],uuid[])',
    'lab.record_result_discussion(uuid,uuid,bigint,text,text)',
    'lab.withdraw_result_discussion(uuid,uuid,bigint,text,text,text,text)',
    'lab.list_result_discussions(uuid,uuid,integer)'];
  helpers constant text[] := array[
    'lab.result_visit_finished(uuid,uuid,uuid)',
    'lab.result_discussion_target(uuid,uuid)',
    'lab.result_discussion_link_check(uuid,uuid)',
    'lab.withdraw_marks_on_merge_undo()'];
  callers constant text[] := array['hid_lab_runtime', 'hid_schema_test_runtime'];
  role_name text;
  signature text;
  owner_oid oid;
  grantee_names text[];
  expected_names text[];
begin
  if to_regclass('lab.result_discussion_events') is null
     and not exists (select 1 from unnest(commands || helpers) as name where to_regprocedure(name) is not null) then
    return;
  end if;
  foreach signature in array commands || helpers loop
    if to_regprocedure(signature) is null then
      raise exception 'lab result discussions: % is missing (only part of 0180 applied?)', signature;
    end if;
  end loop;
  if to_regclass('lab.result_discussion_events') is null then
    raise exception 'lab result discussions: lab.result_discussion_events is missing (only part of 0180 applied?)';
  end if;

  -- The grants the block gives: the Lab and schema test runtimes run the four commands.
  foreach signature in array commands loop
    foreach role_name in array callers loop
      if not has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'lab result discussions: % cannot execute % (a runtime-grants.sql without 0180''s block, run after 0180?)',
          role_name, signature;
      end if;
    end loop;
  end loop;
  -- And no one else: no other direct EXECUTE grant (the owner's own aside; PUBLIC included), none on the visit check
  -- or the target helper, and no other runtime through membership.
  foreach signature in array commands || helpers loop
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    expected_names := case when signature = any(commands) then callers else '{}'::text[] end;
    if grantee_names is distinct from expected_names then
      raise exception 'lab result discussions: EXECUTE on % is held by %, not by % as 0180''s block grants it',
        signature, grantee_names, expected_names;
    end if;
    foreach role_name in array runtimes loop
      if not role_name = any (expected_names) and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'lab result discussions: % may execute %, which 0180''s block does not grant it', role_name, signature;
      end if;
    end loop;
  end loop;

  -- The event table: no privilege for any role but its owner, on the table or on a column (the two commands write it
  -- and the list and the gate read it, as its owner), and no runtime role may read or write it.
  select relation.relowner into owner_oid from pg_class relation
   where relation.oid = 'lab.result_discussion_events'::regclass;
  if exists (select 1 from pg_class relation,
                    lateral aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
              where relation.oid = 'lab.result_discussion_events'::regclass and acl.grantee <> relation.relowner)
     or exists (select 1 from pg_attribute attribute_row
                 where attribute_row.attrelid = 'lab.result_discussion_events'::regclass and attribute_row.attnum > 0
                   and not attribute_row.attisdropped and attribute_row.attacl is not null)
     or exists (select 1 from pg_roles role_row
                 where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                   and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                   and (has_table_privilege(role_row.oid, 'lab.result_discussion_events',
                          'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
                        or has_any_column_privilege(role_row.oid, 'lab.result_discussion_events',
                          'SELECT,INSERT,UPDATE,REFERENCES'))) then
    raise exception 'lab result discussions: a role other than its owner holds a privilege on lab.result_discussion_events or one of its columns';
  end if;
end
$$;

-- Records patients add themselves (0185), once 0185 is applied: exactly the
-- grants 0185 and its block of runtime-grants.sql give. The bootstrap revokes
-- every runtime grant in schema ehr before it applies a file, so a grants file
-- without that block run after 0185 would take away the EHR runtime's SELECT
-- on the entries and its EXECUTE on the two commands: the records page, the
-- staff read and both chats would then fail, while the bootstrap still
-- reported "provisioned and verified". Here that bootstrap fails instead.
-- Before 0185 nothing is asked, and a database with only part of 0185 fails.
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime',
    'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher'];
  commands constant text[] := array['ehr.create_my_patient_entry(text,text,text,date,text,text,text)',
    'ehr.withdraw_my_patient_entry(uuid)'];
  guard constant text := 'ehr.patient_entries_guard()';
  callers constant text[] := array['hid_ehr_runtime', 'hid_schema_test_runtime'];
  role_name text;
  signature text;
  owner_oid oid;
  grantee_names text[];
  expected_names text[];
begin
  if to_regclass('ehr.patient_entries') is null
     and not exists (select 1 from unnest(commands || guard) as name where to_regprocedure(name) is not null) then
    return;
  end if;
  if to_regclass('ehr.patient_entries') is null then
    raise exception 'patient entries: ehr.patient_entries is missing (only part of 0185 applied?)';
  end if;
  foreach signature in array commands || guard loop
    if to_regprocedure(signature) is null then
      raise exception 'patient entries: % is missing (only part of 0185 applied?)', signature;
    end if;
  end loop;

  -- The grants: both callers read the entries and run the two commands.
  foreach role_name in array callers loop
    if not has_table_privilege(role_name, 'ehr.patient_entries', 'SELECT') then
      raise exception 'patient entries: % lacks SELECT on ehr.patient_entries (a runtime-grants.sql without 0185''s block, after 0185?)',
        role_name;
    end if;
    foreach signature in array commands loop
      if not has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'patient entries: % cannot execute % (a runtime-grants.sql without 0185''s block, after 0185?)',
          role_name, signature;
      end if;
    end loop;
  end loop;

  -- And no one else: no other direct EXECUTE grant (PUBLIC included), none on the guard, and no other runtime
  -- through membership.
  foreach signature in array commands || guard loop
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    expected_names := case when signature = any (commands) then callers else '{}'::text[] end;
    if grantee_names is distinct from expected_names then
      raise exception 'patient entries: EXECUTE on % is held by %, not by % as 0185 grants it',
        signature, grantee_names, expected_names;
    end if;
    foreach role_name in array runtimes loop
      if has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'patient entries: % may execute %, which 0185 does not grant it', role_name, signature;
      end if;
    end loop;
  end loop;

  -- The table: no runtime writes it (only the two commands do, as its owner), and none but the two callers (and
  -- their login roles, members) reads it.
  select relation.relowner into owner_oid from pg_class relation where relation.oid = 'ehr.patient_entries'::regclass;
  if exists (select 1 from pg_roles role_row
              where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                and (has_table_privilege(role_row.oid, 'ehr.patient_entries',
                                         'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
                     or has_any_column_privilege(role_row.oid, 'ehr.patient_entries', 'INSERT,UPDATE,REFERENCES')
                     or (not pg_has_role(role_row.oid, 'hid_ehr_runtime', 'MEMBER')
                         and not pg_has_role(role_row.oid, 'hid_schema_test_runtime', 'MEMBER')
                         and has_table_privilege(role_row.oid, 'ehr.patient_entries', 'SELECT')))) then
    raise exception 'patient entries: a runtime role holds a privilege on ehr.patient_entries that 0185 does not grant it';
  end if;
end
$$;

-- Card links (0186), once 0186 is applied: exactly the grants 0186 and its
-- block of runtime-grants.sql give. The bootstrap revokes every runtime grant
-- in schemas identity and ehr before it applies a file, so a grants file
-- without that block run after 0186 would take away the 13 commands' and the
-- three EHR functions' EXECUTE: every card-link route would answer 503, and
-- every read of the eleven EHR tables with a card-link policy would fail for
-- the EHR runtime (a policy's function needs EXECUTE by the reader), while
-- the bootstrap still reported "provisioned and verified". Here that
-- bootstrap fails instead. Before 0186 nothing is asked, and a database with
-- only part of 0186 fails.
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime',
    'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher',
    'hid_schema_test_runtime'];
  tables constant text[] := array['identity.card_shares', 'identity.card_share_codes', 'identity.card_share_views',
    'identity.card_share_patient_emails', 'identity.card_share_address_blocks'];
  identity_commands constant text[] := array[
    'identity.create_my_card_share(text,uuid,uuid,text,text,bytea,text,text,text,text,text,text,text)',
    'identity.list_my_card_shares(text,uuid)', 'identity.end_my_card_share(text,uuid,uuid)',
    'identity.record_my_card_share_delivery(text,uuid,uuid,text,text,text)',
    'identity.issue_card_share_code(text,uuid,text,text,text,text)', 'identity.record_card_share_code_delivery(uuid,text)',
    'identity.verify_card_share_code(text,text,text,uuid,text,text)', 'identity.card_share_view(uuid,text)',
    'identity.end_card_share_view(uuid,text)', 'identity.stop_card_share_emails(uuid,text)',
    'identity.close_expired_card_shares(integer)', 'identity.claim_card_share_emails(text,integer,integer)',
    'identity.record_card_share_email_outcome(uuid,text,text,text,text)'];
  ehr_functions constant text[] := array['ehr.card_share_read_context(uuid,text)', 'ehr.card_share_view_context()',
    'ehr.note_visit_entered_in_error(uuid,uuid,uuid)'];
  helpers text[];
  name_row text;
  role_name text;
  signature text;
  grantee_names text[];
  expected_names text[];
begin
  if not exists (select 1 from unnest(tables) as name where to_regclass(name) is not null)
     and not exists (select 1 from unnest(identity_commands || ehr_functions) as name
                      where to_regprocedure(name) is not null) then
    return;
  end if;
  foreach name_row in array tables loop
    if to_regclass(name_row) is null then
      raise exception 'card links: % is missing (only part of 0186 applied?)', name_row;
    end if;
  end loop;
  foreach signature in array identity_commands || ehr_functions loop
    if to_regprocedure(signature) is null then
      raise exception 'card links: % is missing (only part of 0186 applied?)', signature;
    end if;
  end loop;
  -- Every other card-link function is a helper, a guard, a trigger's or the runbook's (the owner's): no role runs it.
  select array_agg(proc.oid::regprocedure::text) into helpers
    from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
   where namespace.nspname in ('identity', 'ehr') and proc.proname like '%card\_share%'
     and proc.oid <> all (select name::regprocedure from unnest(identity_commands || ehr_functions) as name);
  if cardinality(helpers) is distinct from 16 then
    raise exception 'card links: % helpers, not the 16 of 0186', cardinality(helpers);
  end if;

  foreach signature in array identity_commands || ehr_functions || helpers loop
    expected_names := case
      when signature = any (identity_commands) then array['hid_identity_runtime', 'hid_schema_test_runtime']
      when signature = any (ehr_functions) then array['hid_ehr_runtime', 'hid_schema_test_runtime']
      else '{}'::text[] end;
    foreach role_name in array expected_names loop
      if not has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'card links: % cannot execute % (a runtime-grants.sql without 0186''s block, after 0186?)',
          role_name, signature;
      end if;
    end loop;
    -- And no one else: no other direct EXECUTE grant (PUBLIC included), and no other runtime through membership.
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    if grantee_names is distinct from expected_names then
      raise exception 'card links: EXECUTE on % is held by %, not by % as 0186 grants it',
        signature, grantee_names, expected_names;
    end if;
    foreach role_name in array runtimes loop
      if not role_name = any (expected_names) and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'card links: % may execute %, which 0186 does not grant it', role_name, signature;
      end if;
    end loop;
  end loop;

  -- The tables: only the commands touch them, as their owner.
  if exists (select 1 from pg_roles role_row
              cross join unnest(tables) as table_name
              join pg_class relation on relation.oid = table_name::regclass
              where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                and not pg_has_role(role_row.oid, relation.relowner, 'MEMBER')
                and (has_table_privilege(role_row.oid, relation.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
                     or has_any_column_privilege(role_row.oid, relation.oid, 'SELECT,INSERT,UPDATE,REFERENCES'))) then
    raise exception 'card links: a runtime role holds a privilege on a card-link table, which 0186 gives nobody';
  end if;
end
$$;

-- Photos and files on those records (0187), once 0187 is applied: exactly the
-- grants 0187 and its block of runtime-grants.sql give, for the same reason as
-- 0185's above. A grants file without that block run after 0187 would take
-- away the EHR runtime's reads and its two commands, and the document
-- scanner's three: the records page, uploads, the clinician's download and the
-- virus scan of these files would fail. Before 0187 nothing is asked, and a
-- database with only part of 0187 fails.
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_pharmacy_runtime', 'hid_lab_runtime',
    'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime', 'hid_event_dispatcher'];
  patient_commands constant text[] := array[
    'ehr.create_my_patient_entry_document_intent(uuid,text,text,bigint,text,text,text,text,text)',
    'ehr.complete_my_patient_entry_document(uuid,uuid,text,bigint,text)'];
  scanner_commands constant text[] := array[
    'ehr.resolve_patient_entry_document_scan_target(text,text,text,text)',
    'ehr.list_patient_entry_documents_awaiting_scan(integer,integer,text)',
    'ehr.append_patient_entry_document_scan_event(uuid,text,text,text,text,text,text,text,text,text)'];
  guard constant text := 'ehr.patient_entry_documents_guard()';
  callers constant text[] := array['hid_ehr_runtime', 'hid_schema_test_runtime'];
  readable constant text[] := array['ehr.patient_entry_documents', 'ehr.patient_entry_document_scan_events',
    'ehr.patient_entry_documents_effective'];
  extractions constant text := 'ehr.patient_entry_document_extractions';
  role_name text;
  signature text;
  relation_name text;
  wanted text;
  owner_oid oid;
  grantee_names text[];
  expected_names text[];
begin
  if not exists (select 1 from unnest(readable || extractions) as name where to_regclass(name) is not null)
     and not exists (select 1 from unnest(patient_commands || scanner_commands || guard) as name
                      where to_regprocedure(name) is not null) then
    return;
  end if;
  foreach relation_name in array readable || extractions loop
    if to_regclass(relation_name) is null then
      raise exception 'patient files: % is missing (only part of 0187 applied?)', relation_name;
    end if;
  end loop;
  foreach signature in array patient_commands || scanner_commands || guard loop
    if to_regprocedure(signature) is null then
      raise exception 'patient files: % is missing (only part of 0187 applied?)', signature;
    end if;
  end loop;

  -- The grants: both callers read the files, their scans and the view and run the patient's two commands; the EHR
  -- runtime writes the chat's readings; the scanner runs its three.
  foreach role_name in array callers loop
    foreach relation_name in array readable loop
      if not has_table_privilege(role_name, relation_name, 'SELECT') then
        raise exception 'patient files: % lacks SELECT on % (a runtime-grants.sql without 0187''s block, after 0187?)',
          role_name, relation_name;
      end if;
    end loop;
    foreach signature in array patient_commands loop
      if not has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'patient files: % cannot execute % (a runtime-grants.sql without 0187''s block, after 0187?)',
          role_name, signature;
      end if;
    end loop;
  end loop;
  foreach wanted in array array['SELECT', 'INSERT', 'UPDATE'] loop
    if not has_table_privilege('hid_ehr_runtime', extractions, wanted) then
      raise exception 'patient files: hid_ehr_runtime lacks % on % (a runtime-grants.sql without 0187''s block, after 0187?)',
        wanted, extractions;
    end if;
  end loop;
  foreach signature in array scanner_commands loop
    if not has_function_privilege('hid_document_scanner', signature, 'EXECUTE') then
      raise exception 'patient files: hid_document_scanner cannot execute % (a runtime-grants.sql without 0187''s block, after 0187?)',
        signature;
    end if;
  end loop;

  -- And no one else: no other direct EXECUTE grant (PUBLIC included), none on the guard, and no other runtime
  -- through membership.
  foreach signature in array patient_commands || scanner_commands || guard loop
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = signature::regprocedure and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    expected_names := case when signature = any (patient_commands) then callers
      when signature = any (scanner_commands) then array['hid_document_scanner'] else '{}'::text[] end;
    if grantee_names is distinct from expected_names then
      raise exception 'patient files: EXECUTE on % is held by %, not by % as 0187 grants it',
        signature, grantee_names, expected_names;
    end if;
    foreach role_name in array runtimes loop
      if has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'patient files: % may execute %, which 0187 does not grant it', role_name, signature;
      end if;
    end loop;
  end loop;

  -- The tables: no runtime writes the files or their scans (only the commands do, as their owner), the EHR runtime
  -- alone writes the readings (never deletes one), and none but the two callers (and their login roles, members)
  -- reads anything here, the scanner included.
  foreach relation_name in array readable || extractions loop
    select relation.relowner into owner_oid from pg_class relation where relation.oid = relation_name::regclass;
    if exists (select 1 from pg_roles role_row
                where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                  and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                  and (has_table_privilege(role_row.oid, relation_name, 'DELETE,TRUNCATE,REFERENCES,TRIGGER')
                       or has_any_column_privilege(role_row.oid, relation_name, 'REFERENCES')
                       or ((has_table_privilege(role_row.oid, relation_name, 'INSERT,UPDATE')
                            or has_any_column_privilege(role_row.oid, relation_name, 'INSERT,UPDATE'))
                           and not (relation_name = extractions and pg_has_role(role_row.oid, 'hid_ehr_runtime', 'MEMBER')))
                       or (has_table_privilege(role_row.oid, relation_name, 'SELECT')
                           and not pg_has_role(role_row.oid, 'hid_ehr_runtime', 'MEMBER')
                           and not (relation_name <> extractions
                                    and pg_has_role(role_row.oid, 'hid_schema_test_runtime', 'MEMBER'))))) then
      raise exception 'patient files: a runtime role holds a privilege on % that 0187 does not grant it', relation_name;
    end if;
  end loop;
end
$$;

select
  rolname,
  rolcanlogin,
  rolsuper,
  rolcreaterole,
  rolcreatedb,
  rolbypassrls,
  rolinherit
from pg_roles
where rolname like 'hid_%'
order by rolname;
