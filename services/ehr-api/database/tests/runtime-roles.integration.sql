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

-- EARN-1 (Partner Hub; docs/PARTNER_HUB_CONTRACT.md 5.1, Q-R5 A), once E1 has
-- made schema partner; before E1 nothing is asked. E1 and the EARN-1 block at
-- the end of runtime-grants.sql give USAGE on the schema to the identity and
-- schema test runtimes and to no other role, and nobody but its owner may
-- create in it. A grants file without that block, run on a database whose
-- runtime roles were made after E1 (so E1 granted nothing), leaves identity-api
-- without USAGE: its start-up probe then raises 42501 and every partner route
-- answers 503. That fails here. E2-E5 add their tables (row level security
-- enabled and forced, exactly one policy, the owner's ACL entry only) and their
-- functions to this block.
do $$
declare
  usage_roles constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  runtime_role text;
  offender text;
begin
  if to_regnamespace('partner') is null then
    return;
  end if;
  select string_agg(granted.entry, ', ' order by granted.entry collate "C") into offender
    from (select case when acl.grantee = 0 then 'PUBLIC' else pg_get_userbyid(acl.grantee) end
                   || ':' || acl.privilege_type || case when acl.is_grantable then ' with grant option' else '' end
                   as entry, acl.grantee, acl.privilege_type, acl.is_grantable
            from pg_namespace namespace,
                 lateral aclexplode(coalesce(namespace.nspacl, acldefault('n', namespace.nspowner))) acl
           where namespace.nspname = 'partner' and acl.grantee <> namespace.nspowner) granted
   where not (granted.privilege_type = 'USAGE' and not granted.is_grantable
              and granted.grantee <> 0 and pg_get_userbyid(granted.grantee) = any (usage_roles));
  if offender is not null then
    raise exception 'partner: schema partner grants more than USAGE to the identity and schema test runtimes: %',
      offender;
  end if;
  foreach runtime_role in array usage_roles loop
    if exists (select 1 from pg_roles where rolname = runtime_role)
       and not has_schema_privilege(runtime_role, 'partner', 'USAGE') then
      raise exception 'partner: % has no USAGE on schema partner (a runtime-grants.sql without the EARN-1 block?)',
        runtime_role;
    end if;
  end loop;
end
$$;

-- EARN-1 E2 (Partner Hub members, invitations and agreements; contract 5.1 and
-- 6, Q-R5 A), once E2 is applied, found by its objects: nothing is asked while
-- none of its tables and functions exists, and any one of them means all must
-- be there. Then EXECUTE on each of its 29 entry points is held directly by
-- exactly the identity and schema test runtimes (each where it exists), never
-- by PUBLIC, never with grant option, and by no other runtime through
-- membership; its helpers are granted to nobody; and each of its nine tables
-- has row level security enabled and forced, exactly one policy
-- (partner_owner_rows: permissive, for all, to PUBLIC, USING equal to WITH
-- CHECK, its expression's md5, read under a fixed search_path), an ACL of the
-- owner's entry only, no column-level grant, and no privilege for a runtime
-- role that is not a member of its owner. Every table and function is owned by
-- schema partner's owner, which is no runtime and has no runtime among its
-- members (an owner can turn row level security off).
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime',
    'hid_lab_runtime', 'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime',
    'hid_event_dispatcher', 'hid_schema_test_runtime'];
  granted_roles constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  entry_points constant text[] := array['partner.session_member(uuid)', 'partner.account_is_partner(uuid)',
    'partner.invitation_email(uuid)', 'partner.invitation_open(uuid,text,text,text,text,boolean)',
    'partner.invitation_accept(uuid,uuid,text,boolean)', 'partner.invitation_send_result(uuid,boolean)',
    'partner.audit_refusal(text,text,uuid)', 'partner.me()', 'partner.agreement_current()',
    'partner.agreement_accept(text,text,text,text)', 'partner.members_list(jsonb,integer,integer)',
    'partner.member_get(uuid)', 'partner.member_invite(jsonb,uuid,text,text,text,text,text)',
    'partner.member_update(uuid,jsonb,bigint,text,text)',
    'partner.invitation_resend(uuid,text,uuid,text,text,text,text,text)', 'partner.team_performance()',
    'partner.activity_list(integer,integer)', 'partner.admin_members_list(jsonb,integer,integer)',
    'partner.admin_member_get(uuid)', 'partner.admin_member_create(jsonb,uuid,text,text,text,boolean,text,text)',
    'partner.admin_member_update(uuid,jsonb,bigint,text,text)',
    'partner.admin_invitation_resend(uuid,text,uuid,text,text,text,boolean,text,text)',
    'partner.admin_agreements_list()', 'partner.admin_agreement_publish(text,text,date,text,boolean,text,text)',
    'partner.admin_agreement_activate(text,text,text)', 'partner.admin_acceptances_list(jsonb,integer,integer)',
    'partner.admin_settings_get()', 'partner.admin_settings_put(jsonb,bigint,text,text)',
    'partner.admin_events_list(jsonb,integer,integer)'];
  helpers constant text[] := array['partner.lagos_day(timestamptz)', 'partner.normalize_email(text)',
    'partner.body_sha256(text)', 'partner.caller(text,boolean)', 'partner.admin_caller(text)',
    'partner.visible_members(uuid)', 'partner.finance_member(uuid)', 'partner.gate_open(uuid)',
    'partner.audit(text,text,text,uuid,jsonb)', 'partner.record_event(text,uuid,uuid,uuid,text,text,text,uuid,jsonb)',
    'partner.command_replay(text,text,text)', 'partner.command_record(text,text,text,uuid)',
    'partner.invitation_issue(uuid,uuid,uuid,uuid,text,text,text)', 'partner.override_beneficiary(uuid,date)',
    'partner.member_totals(uuid)', 'partner.validate_rates()', 'partner.member_json(uuid,boolean)',
    'partner.event_json(partner.events,boolean)', 'partner.members_guard()', 'partner.members_hierarchy()',
    'partner.invitations_guard()', 'partner.agreement_versions_guard()', 'partner.acceptances_guard()'];
  -- Each table and the md5 of its policy's expression (contract 5.1).
  tables constant text[] := array[
    'partner.settings=832cdc1f5fe5c5f271473093c16e0292', 'partner.members=c3d7b318d19bcded51ce068cf143bdd6',
    'partner.member_parent_history=295a84e04fc7e51e1cb2aec615452630',
    'partner.invitations=5ac2b279c7ebe60b1637cd5a99f0c245', 'partner.role_grants=b5a2117d39917a0baa5ce69490db9ec2',
    'partner.agreement_versions=6501d370a597aba5f62b09647b8e4e20',
    'partner.agreement_acceptances=0f8b0558effe7baaef7e381de949901b', 'partner.events=bf518bae2bf3ba29a5f8917859f48341',
    'partner.commands=faa584e72f39a851b17b34a98fc076cb'];
  saved_path text := current_setting('search_path');
  present integer;
  entry text;
  signature text;
  role_name text;
  expected_names text[];
  grantee_names text[];
  owner_oid oid;
begin
  select count(*) into present
    from (select to_regclass(split_part(item, '=', 1))::oid as object_id from unnest(tables) item
          union all select to_regprocedure(item)::oid from unnest(entry_points || helpers) item) objects
   where objects.object_id is not null;
  if present = 0 then
    return;
  end if;
  foreach signature in array entry_points || helpers loop
    if to_regprocedure(signature) is null then
      raise exception 'partner: % is missing (only part of E2 applied?)', signature;
    end if;
  end loop;
  foreach entry in array tables loop
    if to_regclass(split_part(entry, '=', 1)) is null then
      raise exception 'partner: table % is missing (only part of E2 applied?)', split_part(entry, '=', 1);
    end if;
  end loop;
  select coalesce(array_agg(name order by name), '{}'::text[]) into expected_names
    from unnest(granted_roles) name where exists (select 1 from pg_roles where rolname = name);
  foreach signature in array entry_points || helpers loop
    -- Directly: exactly the two runtimes on an entry point, nobody on a helper; never PUBLIC or with grant option.
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end
                   || case when acl.is_grantable then ' with grant option' else '' end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = to_regprocedure(signature) and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    if grantee_names is distinct from (case when signature = any (entry_points) then expected_names
                                            else '{}'::text[] end) then
      raise exception 'partner: EXECUTE on % is held by %, not by % (a runtime-grants.sql without the EARN-1 E2 lines?)',
        signature, grantee_names, case when signature = any (entry_points) then expected_names else '{}'::text[] end;
    end if;
    -- Through membership: no other runtime of the usual list.
    foreach role_name in array runtimes loop
      if exists (select 1 from pg_roles where rolname = role_name)
         and not (signature = any (entry_points) and role_name = any (expected_names))
         and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'partner: % may execute %, which the EARN-1 E2 lines do not grant it', role_name, signature;
      end if;
    end loop;
  end loop;
  -- The owner: schema partner's, of every table and function, and neither a runtime nor held by one.
  select namespace.nspowner into owner_oid from pg_namespace namespace where namespace.nspname = 'partner';
  select string_agg(role_row.rolname, ', ' order by role_row.rolname) into role_name
    from pg_roles role_row
   where role_row.rolname ~ '^hid_.*(runtime|worker|dispatcher)$' and pg_has_role(role_row.oid, owner_oid, 'MEMBER');
  if role_name is not null then
    raise exception 'partner: schema partner is owned by %, which these runtimes are or are members of: %',
      owner_oid::regrole, role_name;
  end if;
  foreach entry in array tables loop
    if (select relation.relowner from pg_class relation where relation.oid = split_part(entry, '=', 1)::regclass)
       <> owner_oid then
      raise exception 'partner: table % is not owned by schema partner''s owner %', split_part(entry, '=', 1),
        owner_oid::regrole;
    end if;
  end loop;
  foreach signature in array entry_points || helpers loop
    if (select proc.proowner from pg_proc proc where proc.oid = to_regprocedure(signature)) <> owner_oid then
      raise exception 'partner: % is not owned by schema partner''s owner %', signature, owner_oid::regrole;
    end if;
  end loop;
  -- The tables, read under a fixed search_path (a policy's text names its schema only when the schema is not on
  -- the path), which is then put back.
  perform set_config('search_path', 'pg_catalog, pg_temp', true);
  foreach entry in array tables loop
    signature := split_part(entry, '=', 1);
    if not exists (select 1 from pg_class relation
                    where relation.oid = signature::regclass and relation.relrowsecurity
                      and relation.relforcerowsecurity)
       or (select count(*) from pg_policy policy_row where policy_row.polrelid = signature::regclass) <> 1
       or not exists (select 1 from pg_policy policy_row
                       where policy_row.polrelid = signature::regclass and policy_row.polname = 'partner_owner_rows'
                         and policy_row.polpermissive and policy_row.polcmd = '*'
                         and policy_row.polroles = array[0]::oid[]
                         and pg_get_expr(policy_row.polqual, policy_row.polrelid)
                             = pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
                         and md5(pg_get_expr(policy_row.polqual, policy_row.polrelid)) = split_part(entry, '=', 2)) then
      raise exception 'partner: % lacks row level security enabled and forced, or its one owner policy', signature;
    end if;
    if exists (select 1 from pg_class relation,
                      lateral aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
                where relation.oid = signature::regclass and acl.grantee <> relation.relowner)
       or exists (select 1 from pg_attribute attribute_row
                   where attribute_row.attrelid = signature::regclass and attribute_row.attnum > 0
                     and attribute_row.attacl is not null)
       or exists (select 1 from pg_roles role_row
                   where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                     and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                     and (has_table_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
                          or has_any_column_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,REFERENCES'))) then
      raise exception 'partner: a role other than the owner holds a privilege on % (or on one of its columns)', signature;
    end if;
  end loop;
  perform set_config('search_path', saved_path, true);
end
$$;

-- EARN-1 E3 (Partner Hub leads and catalogue; contract 5.1, 5.3 and 6, Q-R5 A),
-- once E3 is applied, found by its objects: nothing is asked while none of its
-- six tables and 23 functions exists, and any one of them means all must be
-- there. Then EXECUTE on each of its 16 entry points is held directly by
-- exactly the identity and schema test runtimes (each where it exists), never
-- by PUBLIC, never with grant option, and by no other runtime through
-- membership; its seven helpers, and partner.member_totals which it replaces,
-- are granted to nobody; every one of its tables and functions is owned by
-- schema partner's owner; and each of its six tables has row level security
-- enabled and forced, exactly one policy (partner_owner_rows: permissive, for
-- all, to PUBLIC, USING equal to WITH CHECK, its expression's md5, read under
-- a fixed search_path), an ACL of the owner's entry only, no column-level
-- grant, and no privilege for a runtime role that is not a member of its
-- owner. (The owner being no runtime and having none among its members is
-- E2's block's check.)
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime',
    'hid_lab_runtime', 'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime',
    'hid_event_dispatcher', 'hid_schema_test_runtime'];
  granted_roles constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  entry_points constant text[] := array['partner.leads_list(jsonb,integer,integer)', 'partner.lead_get(uuid)',
    'partner.lead_create(jsonb,uuid[],text,text)', 'partner.lead_update(uuid,jsonb,uuid[],bigint,text,text)',
    'partner.services_list()', 'partner.categories_list()', 'partner.admin_services_list()',
    'partner.admin_services_save(uuid,jsonb,bigint,text,text)', 'partner.admin_categories_list()',
    'partner.admin_categories_save(uuid,jsonb,bigint,text,text)', 'partner.admin_leads_list(jsonb,integer,integer)',
    'partner.admin_lead_get(uuid)', 'partner.admin_lead_create(jsonb,uuid[],text,text,text)',
    'partner.admin_lead_update(uuid,jsonb,uuid[],text,bigint,text,text)',
    'partner.admin_lead_link(uuid,uuid,uuid,uuid,bigint,text,text)', 'partner.admin_lead_unlink(uuid,bigint,text,text)'];
  helpers constant text[] := array['partner.normalize_name_key(text)', 'partner.normalize_phone_digits(text)',
    'partner.duplicate_matches(text,text,text,uuid,boolean)', 'partner.identity_name_match(text)',
    'partner.lead_json(uuid,boolean)', 'partner.lead_commissions(uuid,uuid)', 'partner.lead_services_guard()'];
  -- Each table and the md5 of its policy's expression (contract 5.1).
  tables constant text[] := array[
    'partner.categories=34b331850ffdc5064f3a5ec56a1b90b4', 'partner.services=b48d684ceaf6b9b75679b1a069793076',
    'partner.leads=8d5295012116b0936850d61d1bb869f4', 'partner.lead_services=e65d843788d16602b591393d232b10bb',
    'partner.lead_status_history=b9396535e2e8f29286c83002930dd727',
    'partner.duplicate_reviews=2a85f6df0783b262e0f4798a1f01d974'];
  saved_path text := current_setting('search_path');
  present integer;
  entry text;
  signature text;
  role_name text;
  expected_names text[];
  grantee_names text[];
  owner_oid oid;
begin
  select count(*) into present
    from (select to_regclass(split_part(item, '=', 1))::oid as object_id from unnest(tables) item
          union all select to_regprocedure(item)::oid from unnest(entry_points || helpers) item) objects
   where objects.object_id is not null;
  if present = 0 then
    return;
  end if;
  foreach signature in array entry_points || helpers loop
    if to_regprocedure(signature) is null then
      raise exception 'partner: % is missing (only part of E3 applied?)', signature;
    end if;
  end loop;
  foreach entry in array tables loop
    if to_regclass(split_part(entry, '=', 1)) is null then
      raise exception 'partner: table % is missing (only part of E3 applied?)', split_part(entry, '=', 1);
    end if;
  end loop;
  select coalesce(array_agg(name order by name), '{}'::text[]) into expected_names
    from unnest(granted_roles) name where exists (select 1 from pg_roles where rolname = name);
  foreach signature in array entry_points || helpers || 'partner.member_totals(uuid)'::text loop
    -- Directly: exactly the two runtimes on an entry point, nobody on a helper; never PUBLIC or with grant option.
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end
                   || case when acl.is_grantable then ' with grant option' else '' end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = to_regprocedure(signature) and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    if grantee_names is distinct from (case when signature = any (entry_points) then expected_names
                                            else '{}'::text[] end) then
      raise exception 'partner: EXECUTE on % is held by %, not by % (a runtime-grants.sql without the EARN-1 E3 lines?)',
        signature, grantee_names, case when signature = any (entry_points) then expected_names else '{}'::text[] end;
    end if;
    -- Through membership: no other runtime of the usual list.
    foreach role_name in array runtimes loop
      if exists (select 1 from pg_roles where rolname = role_name)
         and not (signature = any (entry_points) and role_name = any (expected_names))
         and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'partner: % may execute %, which the EARN-1 E3 lines do not grant it', role_name, signature;
      end if;
    end loop;
  end loop;
  -- The owner: schema partner's, of every table and function.
  select namespace.nspowner into owner_oid from pg_namespace namespace where namespace.nspname = 'partner';
  foreach entry in array tables loop
    if (select relation.relowner from pg_class relation where relation.oid = split_part(entry, '=', 1)::regclass)
       <> owner_oid then
      raise exception 'partner: table % is not owned by schema partner''s owner %', split_part(entry, '=', 1),
        owner_oid::regrole;
    end if;
  end loop;
  foreach signature in array entry_points || helpers loop
    if (select proc.proowner from pg_proc proc where proc.oid = to_regprocedure(signature)) <> owner_oid then
      raise exception 'partner: % is not owned by schema partner''s owner %', signature, owner_oid::regrole;
    end if;
  end loop;
  -- The tables, read under a fixed search_path (a policy's text names its schema only when the schema is not on
  -- the path), which is then put back.
  perform set_config('search_path', 'pg_catalog, pg_temp', true);
  foreach entry in array tables loop
    signature := split_part(entry, '=', 1);
    if not exists (select 1 from pg_class relation
                    where relation.oid = signature::regclass and relation.relrowsecurity
                      and relation.relforcerowsecurity)
       or (select count(*) from pg_policy policy_row where policy_row.polrelid = signature::regclass) <> 1
       or not exists (select 1 from pg_policy policy_row
                       where policy_row.polrelid = signature::regclass and policy_row.polname = 'partner_owner_rows'
                         and policy_row.polpermissive and policy_row.polcmd = '*'
                         and policy_row.polroles = array[0]::oid[]
                         and pg_get_expr(policy_row.polqual, policy_row.polrelid)
                             = pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
                         and md5(pg_get_expr(policy_row.polqual, policy_row.polrelid)) = split_part(entry, '=', 2)) then
      raise exception 'partner: % lacks row level security enabled and forced, or its one owner policy', signature;
    end if;
    if exists (select 1 from pg_class relation,
                      lateral aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
                where relation.oid = signature::regclass and acl.grantee <> relation.relowner)
       or exists (select 1 from pg_attribute attribute_row
                   where attribute_row.attrelid = signature::regclass and attribute_row.attnum > 0
                     and attribute_row.attacl is not null)
       or exists (select 1 from pg_roles role_row
                   where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                     and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                     and (has_table_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
                          or has_any_column_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,REFERENCES'))) then
      raise exception 'partner: a role other than the owner holds a privilege on % (or on one of its columns)', signature;
    end if;
  end loop;
  perform set_config('search_path', saved_path, true);
end
$$;

-- EARN-1 E4 (Partner Hub commission ledger; contract 5.1, 5.4 and 6, Q-R5 A),
-- once E4 is applied, found by its objects: nothing is asked while none of its
-- five tables and 15 functions exists, and any one of them means all must be
-- there. Then EXECUTE on each of its 8 entry points is held directly by
-- exactly the identity and schema test runtimes (each where it exists), never
-- by PUBLIC, never with grant option, and by no other runtime through
-- membership; its seven helpers, and partner.validate_rates,
-- partner.member_totals and partner.lead_commissions which it replaces, are
-- granted to nobody (E2's block keeps checking partner.admin_member_create
-- and partner.member_invite, which it also replaces); every one of its tables
-- and functions is owned by schema partner's owner; and each of its five
-- tables has row level security enabled and forced, exactly one policy
-- (partner_owner_rows: permissive, for all, to PUBLIC, USING equal to WITH
-- CHECK, its expression's md5, read under a fixed search_path), an ACL of the
-- owner's entry only, no column-level grant, and no privilege for a runtime
-- role that is not a member of its owner. (The owner being no runtime and
-- having none among its members is E2's block's check.)
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime',
    'hid_lab_runtime', 'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime',
    'hid_event_dispatcher', 'hid_schema_test_runtime'];
  granted_roles constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  entry_points constant text[] := array['partner.transactions_list(jsonb,integer,integer)',
    'partner.admin_rules_list(jsonb,integer,integer)', 'partner.admin_rules_save(uuid,jsonb,bigint,text,text)',
    'partner.admin_rule_revisions(uuid)', 'partner.admin_preview(uuid,uuid,bigint,date)',
    'partner.admin_transactions_list(jsonb,integer,integer)', 'partner.admin_record_transaction(jsonb,text,text,text)',
    'partner.admin_commissions_list(jsonb,integer,integer)'];
  helpers constant text[] := array['partner.resolve_rate(uuid,uuid,date,text)', 'partner.commission_balance(uuid)',
    'partner.rule_json(uuid)', 'partner.lead_moved(uuid,uuid)', 'partner.transaction_json(uuid,boolean,uuid)',
    'partner.earning_json(uuid,boolean,uuid)', 'partner.compute_commissions(uuid,uuid,bigint,date)',
    'partner.commission_rules_guard()'];
  -- The functions E4 replaces that are granted to nobody.
  replaced constant text[] := array['partner.validate_rates()', 'partner.member_totals(uuid)',
    'partner.lead_commissions(uuid,uuid)'];
  -- Each table and the md5 of its policy's expression (contract 5.1).
  tables constant text[] := array[
    'partner.commission_rules=8cf58e6ad0a52e38eaa946109a1a3e1d',
    'partner.commission_rule_revisions=5d17351f04d82f8fd6527c7bc3372080',
    'partner.transactions=7173fe7a708932f007fee87347c742d4', 'partner.commissions=b278f6822bce4d90350cd012ed5244cc',
    'partner.commission_adjustments=8adc3ca02fefbd23b9da278d75184e16'];
  saved_path text := current_setting('search_path');
  present integer;
  entry text;
  signature text;
  role_name text;
  expected_names text[];
  grantee_names text[];
  owner_oid oid;
begin
  select count(*) into present
    from (select to_regclass(split_part(item, '=', 1))::oid as object_id from unnest(tables) item
          union all select to_regprocedure(item)::oid from unnest(entry_points || helpers) item) objects
   where objects.object_id is not null;
  if present = 0 then
    return;
  end if;
  foreach signature in array entry_points || helpers loop
    if to_regprocedure(signature) is null then
      raise exception 'partner: % is missing (only part of E4 applied?)', signature;
    end if;
  end loop;
  foreach entry in array tables loop
    if to_regclass(split_part(entry, '=', 1)) is null then
      raise exception 'partner: table % is missing (only part of E4 applied?)', split_part(entry, '=', 1);
    end if;
  end loop;
  select coalesce(array_agg(name order by name), '{}'::text[]) into expected_names
    from unnest(granted_roles) name where exists (select 1 from pg_roles where rolname = name);
  foreach signature in array entry_points || helpers || replaced loop
    -- Directly: exactly the two runtimes on an entry point, nobody on a helper; never PUBLIC or with grant option.
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end
                   || case when acl.is_grantable then ' with grant option' else '' end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = to_regprocedure(signature) and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    if grantee_names is distinct from (case when signature = any (entry_points) then expected_names
                                            else '{}'::text[] end) then
      raise exception 'partner: EXECUTE on % is held by %, not by % (a runtime-grants.sql without the EARN-1 E4 lines?)',
        signature, grantee_names, case when signature = any (entry_points) then expected_names else '{}'::text[] end;
    end if;
    -- Through membership: no other runtime of the usual list.
    foreach role_name in array runtimes loop
      if exists (select 1 from pg_roles where rolname = role_name)
         and not (signature = any (entry_points) and role_name = any (expected_names))
         and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'partner: % may execute %, which the EARN-1 E4 lines do not grant it', role_name, signature;
      end if;
    end loop;
  end loop;
  -- The owner: schema partner's, of every table and function.
  select namespace.nspowner into owner_oid from pg_namespace namespace where namespace.nspname = 'partner';
  foreach entry in array tables loop
    if (select relation.relowner from pg_class relation where relation.oid = split_part(entry, '=', 1)::regclass)
       <> owner_oid then
      raise exception 'partner: table % is not owned by schema partner''s owner %', split_part(entry, '=', 1),
        owner_oid::regrole;
    end if;
  end loop;
  foreach signature in array entry_points || helpers loop
    if (select proc.proowner from pg_proc proc where proc.oid = to_regprocedure(signature)) <> owner_oid then
      raise exception 'partner: % is not owned by schema partner''s owner %', signature, owner_oid::regrole;
    end if;
  end loop;
  -- The tables, read under a fixed search_path (a policy's text names its schema only when the schema is not on
  -- the path), which is then put back.
  perform set_config('search_path', 'pg_catalog, pg_temp', true);
  foreach entry in array tables loop
    signature := split_part(entry, '=', 1);
    if not exists (select 1 from pg_class relation
                    where relation.oid = signature::regclass and relation.relrowsecurity
                      and relation.relforcerowsecurity)
       or (select count(*) from pg_policy policy_row where policy_row.polrelid = signature::regclass) <> 1
       or not exists (select 1 from pg_policy policy_row
                       where policy_row.polrelid = signature::regclass and policy_row.polname = 'partner_owner_rows'
                         and policy_row.polpermissive and policy_row.polcmd = '*'
                         and policy_row.polroles = array[0]::oid[]
                         and pg_get_expr(policy_row.polqual, policy_row.polrelid)
                             = pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
                         and md5(pg_get_expr(policy_row.polqual, policy_row.polrelid)) = split_part(entry, '=', 2)) then
      raise exception 'partner: % lacks row level security enabled and forced, or its one owner policy', signature;
    end if;
    if exists (select 1 from pg_class relation,
                      lateral aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
                where relation.oid = signature::regclass and acl.grantee <> relation.relowner)
       or exists (select 1 from pg_attribute attribute_row
                   where attribute_row.attrelid = signature::regclass and attribute_row.attnum > 0
                     and attribute_row.attacl is not null)
       or exists (select 1 from pg_roles role_row
                   where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                     and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                     and (has_table_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
                          or has_any_column_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,REFERENCES'))) then
      raise exception 'partner: a role other than the owner holds a privilege on % (or on one of its columns)', signature;
    end if;
  end loop;
  perform set_config('search_path', saved_path, true);
end
$$;

-- EARN-1 E5 (Partner Hub payments and reports; contract 5.1, 5.5 and 6, Q-R5
-- A), once E5 is applied, found by its objects: nothing is asked while none of
-- its three tables and 15 functions exists, and any one of them means all must
-- be there. Then EXECUTE on each of its 12 entry points is held directly by
-- exactly the identity and schema test runtimes (each where it exists), never
-- by PUBLIC, never with grant option, and by no other runtime through
-- membership; its three helpers are granted to nobody (E4's block keeps
-- checking partner.commission_balance and E2's and E4's partner.member_totals,
-- which it replaces); every one of its tables and functions is owned by schema
-- partner's owner; and each of its three tables has row level security
-- enabled and forced, exactly one policy
-- (partner_owner_rows: permissive, for all, to PUBLIC, USING equal to WITH
-- CHECK, its expression's md5, read under a fixed search_path), an ACL of the
-- owner's entry only, no column-level grant, and no privilege for a runtime
-- role that is not a member of its owner. (The owner being no runtime and
-- having none among its members is E2's block's check.)
do $$
declare
  runtimes constant text[] := array['hid_identity_runtime', 'hid_ehr_runtime', 'hid_pharmacy_runtime',
    'hid_lab_runtime', 'hid_ocr_runtime', 'hid_ocr_worker', 'hid_outreach_runtime', 'hid_notification_runtime',
    'hid_event_dispatcher', 'hid_schema_test_runtime'];
  granted_roles constant text[] := array['hid_identity_runtime', 'hid_schema_test_runtime'];
  entry_points constant text[] := array['partner.overview()', 'partner.earnings_list(jsonb,integer,integer)',
    'partner.payments_list(jsonb,integer,integer)', 'partner.payment_get(uuid)', 'partner.report(text,jsonb)',
    'partner.admin_overview(jsonb)', 'partner.admin_adjust(uuid,bigint,text,text,text)',
    'partner.admin_payments_list(jsonb,integer,integer)', 'partner.admin_payment_get(uuid)',
    'partner.admin_record_payment(jsonb,uuid[],text,text)', 'partner.admin_reverse_payment(uuid,text,text,text)',
    'partner.admin_report(text,jsonb)'];
  helpers constant text[] := array['partner.payment_json(uuid,boolean,uuid)', 'partner.registrations_json(uuid[])',
    'partner.report_rows(text,jsonb,uuid,boolean)'];
  -- Each table and the md5 of its policy's expression (contract 5.1).
  tables constant text[] := array[
    'partner.payments=b96ee9c75216d161c59b8a8d3dbb64d3',
    'partner.payment_allocations=07510c40e67e2a69f0a943ad31ef0081',
    'partner.payment_reversals=bb23e07c621b7afb46d3a480e1c6aec2'];
  saved_path text := current_setting('search_path');
  present integer;
  entry text;
  signature text;
  role_name text;
  expected_names text[];
  grantee_names text[];
  owner_oid oid;
begin
  select count(*) into present
    from (select to_regclass(split_part(item, '=', 1))::oid as object_id from unnest(tables) item
          union all select to_regprocedure(item)::oid from unnest(entry_points || helpers) item) objects
   where objects.object_id is not null;
  if present = 0 then
    return;
  end if;
  foreach signature in array entry_points || helpers loop
    if to_regprocedure(signature) is null then
      raise exception 'partner: % is missing (only part of E5 applied?)', signature;
    end if;
  end loop;
  foreach entry in array tables loop
    if to_regclass(split_part(entry, '=', 1)) is null then
      raise exception 'partner: table % is missing (only part of E5 applied?)', split_part(entry, '=', 1);
    end if;
  end loop;
  select coalesce(array_agg(name order by name), '{}'::text[]) into expected_names
    from unnest(granted_roles) name where exists (select 1 from pg_roles where rolname = name);
  foreach signature in array entry_points || helpers loop
    -- Directly: exactly the two runtimes on an entry point, nobody on a helper; never PUBLIC or with grant option.
    select coalesce(array_agg(names.name order by names.name), '{}'::text[]) into grantee_names
      from (select case when acl.grantee = 0 then 'PUBLIC' else acl.grantee::regrole::text end
                   || case when acl.is_grantable then ' with grant option' else '' end as name
              from pg_proc proc, lateral aclexplode(coalesce(proc.proacl, acldefault('f', proc.proowner))) acl
             where proc.oid = to_regprocedure(signature) and acl.privilege_type = 'EXECUTE'
               and acl.grantee <> proc.proowner) names;
    if grantee_names is distinct from (case when signature = any (entry_points) then expected_names
                                            else '{}'::text[] end) then
      raise exception 'partner: EXECUTE on % is held by %, not by % (a runtime-grants.sql without the EARN-1 E5 lines?)',
        signature, grantee_names, case when signature = any (entry_points) then expected_names else '{}'::text[] end;
    end if;
    -- Through membership: no other runtime of the usual list.
    foreach role_name in array runtimes loop
      if exists (select 1 from pg_roles where rolname = role_name)
         and not (signature = any (entry_points) and role_name = any (expected_names))
         and has_function_privilege(role_name, signature, 'EXECUTE') then
        raise exception 'partner: % may execute %, which the EARN-1 E5 lines do not grant it', role_name, signature;
      end if;
    end loop;
  end loop;
  -- The owner: schema partner's, of every table and function.
  select namespace.nspowner into owner_oid from pg_namespace namespace where namespace.nspname = 'partner';
  foreach entry in array tables loop
    if (select relation.relowner from pg_class relation where relation.oid = split_part(entry, '=', 1)::regclass)
       <> owner_oid then
      raise exception 'partner: table % is not owned by schema partner''s owner %', split_part(entry, '=', 1),
        owner_oid::regrole;
    end if;
  end loop;
  foreach signature in array entry_points || helpers loop
    if (select proc.proowner from pg_proc proc where proc.oid = to_regprocedure(signature)) <> owner_oid then
      raise exception 'partner: % is not owned by schema partner''s owner %', signature, owner_oid::regrole;
    end if;
  end loop;
  -- The tables, read under a fixed search_path (a policy's text names its schema only when the schema is not on
  -- the path), which is then put back.
  perform set_config('search_path', 'pg_catalog, pg_temp', true);
  foreach entry in array tables loop
    signature := split_part(entry, '=', 1);
    if not exists (select 1 from pg_class relation
                    where relation.oid = signature::regclass and relation.relrowsecurity
                      and relation.relforcerowsecurity)
       or (select count(*) from pg_policy policy_row where policy_row.polrelid = signature::regclass) <> 1
       or not exists (select 1 from pg_policy policy_row
                       where policy_row.polrelid = signature::regclass and policy_row.polname = 'partner_owner_rows'
                         and policy_row.polpermissive and policy_row.polcmd = '*'
                         and policy_row.polroles = array[0]::oid[]
                         and pg_get_expr(policy_row.polqual, policy_row.polrelid)
                             = pg_get_expr(policy_row.polwithcheck, policy_row.polrelid)
                         and md5(pg_get_expr(policy_row.polqual, policy_row.polrelid)) = split_part(entry, '=', 2)) then
      raise exception 'partner: % lacks row level security enabled and forced, or its one owner policy', signature;
    end if;
    if exists (select 1 from pg_class relation,
                      lateral aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
                where relation.oid = signature::regclass and acl.grantee <> relation.relowner)
       or exists (select 1 from pg_attribute attribute_row
                   where attribute_row.attrelid = signature::regclass and attribute_row.attnum > 0
                     and attribute_row.attacl is not null)
       or exists (select 1 from pg_roles role_row
                   where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                     and not pg_has_role(role_row.oid, owner_oid, 'MEMBER')
                     and (has_table_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
                          or has_any_column_privilege(role_row.oid, signature, 'SELECT,INSERT,UPDATE,REFERENCES'))) then
      raise exception 'partner: a role other than the owner holds a privilege on % (or on one of its columns)', signature;
    end if;
  end loop;
  perform set_config('search_path', saved_path, true);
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
