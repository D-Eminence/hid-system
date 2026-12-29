-- Run separately as an RDS security administrator after schema migration.
-- Imported legacy history is read-only through current self/consent RLS.
-- Grants are appended below after the runtime group roles exist.
-- This file creates NOLOGIN group roles only. Login-role membership and
-- credentials remain environment-specific infrastructure.

do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'hid_identity_runtime') then
    create role hid_identity_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_ehr_runtime') then
    create role hid_ehr_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_api_runtime') then
    create role hid_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_identity_api_runtime') then
    create role hid_identity_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_ehr_api_runtime') then
    create role hid_ehr_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_ocr_api_runtime') then
    create role hid_ocr_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_audit_writer') then
    create role hid_audit_writer nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_document_scanner') then
    create role hid_document_scanner nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_ocr_runtime') then
    create role hid_ocr_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_ocr_worker') then
    create role hid_ocr_worker nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_lab_runtime') then
    create role hid_lab_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_lab_api_runtime') then
    create role hid_lab_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_pharmacy_runtime') then
    create role hid_pharmacy_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_pharmacy_api_runtime') then
    create role hid_pharmacy_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_outreach_runtime') then
    create role hid_outreach_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_outreach_api_runtime') then
    create role hid_outreach_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_migration_admin') then
    create role hid_migration_admin nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_schema_test_runtime') then
    create role hid_schema_test_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_event_delivery_commands') then
    create role hid_event_delivery_commands nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_event_dispatcher') then
    create role hid_event_dispatcher nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_notification_runtime') then
    create role hid_notification_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_notification_api_runtime') then
    create role hid_notification_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'hid_notification_worker') then
    create role hid_notification_worker nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
  end if;
end
$$;

-- Reassert safety attributes on every run so prior manual role creation cannot
-- silently retain login, ownership-escalation, or RLS-bypass capabilities.
alter role hid_identity_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_ehr_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
alter role hid_identity_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
alter role hid_ehr_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
alter role hid_ocr_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
alter role hid_audit_writer nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_document_scanner nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_ocr_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_ocr_worker nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_lab_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_lab_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
alter role hid_pharmacy_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_pharmacy_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
alter role hid_outreach_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_outreach_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
alter role hid_migration_admin nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_schema_test_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
alter role hid_event_delivery_commands nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_event_dispatcher nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_notification_runtime nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls;
alter role hid_notification_api_runtime nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;
alter role hid_notification_worker nologin nosuperuser nocreatedb nocreaterole inherit nobypassrls;

comment on role hid_identity_runtime is
  'Identity and authentication persistence privileges for an Identity-owned service boundary.';
comment on role hid_ehr_runtime is
  'EHR persistence privileges with no direct Identity table access.';
comment on role hid_api_runtime is
  'Retired modular-monolith aggregate retained as a privilege-free compatibility role.';
comment on role hid_identity_api_runtime is
  'Extracted Identity API aggregate: Identity/authentication persistence plus append-only semantic audit.';
comment on role hid_ehr_api_runtime is
  'Extracted EHR API aggregate: EHR persistence plus append-only semantic audit; no OCR or Identity mutation authority.';
comment on role hid_ocr_api_runtime is
  'Extracted OCR API aggregate: OCR persistence plus append-only semantic audit; no EHR or Identity mutation authority.';
comment on role hid_audit_writer is
  'Append-only semantic audit writer. No audit read, update, or delete privilege.';
comment on role hid_document_scanner is
  'Isolated document scanner command role with no direct table privilege.';
comment on role hid_ocr_runtime is
  'OCR-owned job, extraction, validation, publication, and outbox persistence.';
comment on role hid_ocr_worker is
  'Isolated OCR workload command role with no direct table privilege.';
comment on role hid_lab_runtime is
  'Lab-owned imported evidence persistence with no Identity, EHR, or OCR mutation authority.';
comment on role hid_lab_api_runtime is
  'Extracted Lab API aggregate: Lab persistence plus append-only semantic audit only.';
comment on role hid_pharmacy_runtime is
  'Pharmacy-owned work, dispensing, reversal, imported-evidence, and outbox persistence only.';
comment on role hid_pharmacy_api_runtime is
  'Extracted Pharmacy API aggregate: Pharmacy persistence plus append-only semantic audit only.';
comment on role hid_outreach_runtime is
  'Outreach-owned temporary field-registration, mapping, event, idempotency, and outbox persistence only.';
comment on role hid_outreach_api_runtime is
  'Extracted Outreach API aggregate: Outreach persistence plus append-only semantic audit only.';
comment on role hid_migration_admin is
  'Migration and role-provisioning boundary. Never inherited by an application runtime login.';
comment on role hid_schema_test_runtime is
  'Test-only non-login role for transactional schema and RLS acceptance tests.';
comment on role hid_event_delivery_commands is
  'Technical owner for narrowly scoped security-definer delivery and inbox commands; never granted to a runtime login.';
comment on role hid_event_dispatcher is
  'Transport dispatcher command role with no direct domain or integration table privileges.';
comment on role hid_notification_runtime is
  'Notification-owned protected device registration and PHI-free provider reconciliation persistence.';
comment on role hid_notification_api_runtime is
  'Notification API aggregate with no Identity or clinical persistence authority.';
comment on role hid_notification_worker is
  'Ordinary-notification inbox consumer and notification persistence aggregate.';

-- Reset object grants before reapplying the intended model. This makes the
-- script corrective as well as repeatable if an older grant model was applied.
revoke all privileges on schema platform, auth, identity, ehr, audit, outreach from hid_identity_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, outreach from hid_identity_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, outreach from hid_identity_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, outreach from hid_identity_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, outreach from hid_ehr_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, outreach from hid_ehr_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, outreach from hid_ehr_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, outreach from hid_ehr_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_api_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_api_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_api_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_api_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_identity_api_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_identity_api_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_identity_api_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_identity_api_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_ehr_api_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_ehr_api_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_ehr_api_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_ehr_api_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_ocr_api_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_ocr_api_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_ocr_api_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_ocr_api_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, outreach from hid_audit_writer;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, outreach from hid_audit_writer;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, outreach from hid_audit_writer;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, outreach from hid_audit_writer;

revoke all privileges on schema platform, auth, identity, ehr, audit, outreach from hid_document_scanner;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, outreach from hid_document_scanner;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, outreach from hid_document_scanner;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, outreach from hid_document_scanner;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, outreach from hid_ocr_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, outreach from hid_ocr_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, outreach from hid_ocr_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, outreach from hid_ocr_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, outreach from hid_ocr_worker;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, outreach from hid_ocr_worker;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, outreach from hid_ocr_worker;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, outreach from hid_ocr_worker;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, outreach from hid_lab_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, outreach from hid_lab_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, outreach from hid_lab_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, outreach from hid_lab_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_pharmacy_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_pharmacy_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_pharmacy_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_pharmacy_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_lab_api_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_lab_api_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_lab_api_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_lab_api_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_pharmacy_api_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_pharmacy_api_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_pharmacy_api_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_pharmacy_api_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_outreach_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_outreach_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_outreach_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_outreach_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_outreach_api_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_outreach_api_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_outreach_api_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_outreach_api_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_schema_test_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_schema_test_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_schema_test_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach from hid_schema_test_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration from hid_event_delivery_commands;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration from hid_event_delivery_commands;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration from hid_event_delivery_commands;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration from hid_event_delivery_commands;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration from hid_event_dispatcher;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration from hid_event_dispatcher;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration from hid_event_dispatcher;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration from hid_event_dispatcher;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_api_runtime;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_api_runtime;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_api_runtime;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_api_runtime;

revoke all privileges on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_worker;
revoke all privileges on all tables in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_worker;
revoke all privileges on all sequences in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_worker;
revoke all privileges on all functions in schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification from hid_notification_worker;

revoke all privileges on schema notification from hid_identity_runtime, hid_ehr_runtime,
  hid_api_runtime, hid_identity_api_runtime, hid_ehr_api_runtime, hid_ocr_api_runtime,
  hid_audit_writer, hid_document_scanner, hid_ocr_runtime, hid_ocr_worker,
  hid_lab_runtime, hid_lab_api_runtime, hid_pharmacy_runtime,
  hid_pharmacy_api_runtime, hid_outreach_runtime, hid_outreach_api_runtime,
  hid_event_delivery_commands, hid_event_dispatcher, hid_schema_test_runtime;
revoke all privileges on all tables in schema notification from hid_identity_runtime, hid_ehr_runtime,
  hid_api_runtime, hid_identity_api_runtime, hid_ehr_api_runtime, hid_ocr_api_runtime,
  hid_audit_writer, hid_document_scanner, hid_ocr_runtime, hid_ocr_worker,
  hid_lab_runtime, hid_lab_api_runtime, hid_pharmacy_runtime,
  hid_pharmacy_api_runtime, hid_outreach_runtime, hid_outreach_api_runtime,
  hid_event_delivery_commands, hid_event_dispatcher, hid_schema_test_runtime;
revoke all privileges on all sequences in schema notification from hid_identity_runtime, hid_ehr_runtime,
  hid_api_runtime, hid_identity_api_runtime, hid_ehr_api_runtime, hid_ocr_api_runtime,
  hid_audit_writer, hid_document_scanner, hid_ocr_runtime, hid_ocr_worker,
  hid_lab_runtime, hid_lab_api_runtime, hid_pharmacy_runtime,
  hid_pharmacy_api_runtime, hid_outreach_runtime, hid_outreach_api_runtime,
  hid_event_delivery_commands, hid_event_dispatcher, hid_schema_test_runtime;

revoke all privileges on schema integration from hid_identity_runtime, hid_ehr_runtime,
  hid_api_runtime, hid_identity_api_runtime, hid_ehr_api_runtime, hid_ocr_api_runtime,
  hid_audit_writer, hid_document_scanner, hid_ocr_runtime, hid_ocr_worker,
  hid_lab_runtime, hid_lab_api_runtime, hid_pharmacy_runtime,
  hid_pharmacy_api_runtime, hid_outreach_runtime, hid_outreach_api_runtime,
  hid_schema_test_runtime;
revoke all privileges on all tables in schema integration from hid_identity_runtime, hid_ehr_runtime,
  hid_api_runtime, hid_identity_api_runtime, hid_ehr_api_runtime, hid_ocr_api_runtime,
  hid_audit_writer, hid_document_scanner, hid_ocr_runtime, hid_ocr_worker,
  hid_lab_runtime, hid_lab_api_runtime, hid_pharmacy_runtime,
  hid_pharmacy_api_runtime, hid_outreach_runtime, hid_outreach_api_runtime,
  hid_schema_test_runtime;
revoke all privileges on all sequences in schema integration from hid_identity_runtime, hid_ehr_runtime,
  hid_api_runtime, hid_identity_api_runtime, hid_ehr_api_runtime, hid_ocr_api_runtime,
  hid_audit_writer, hid_document_scanner, hid_ocr_runtime, hid_ocr_worker,
  hid_lab_runtime, hid_lab_api_runtime, hid_pharmacy_runtime,
  hid_pharmacy_api_runtime, hid_outreach_runtime, hid_outreach_api_runtime,
  hid_schema_test_runtime;
revoke all privileges on all functions in schema integration from hid_identity_runtime, hid_ehr_runtime,
  hid_api_runtime, hid_identity_api_runtime, hid_ehr_api_runtime, hid_ocr_api_runtime,
  hid_audit_writer, hid_document_scanner, hid_ocr_runtime, hid_ocr_worker,
  hid_lab_runtime, hid_lab_api_runtime, hid_pharmacy_runtime,
  hid_pharmacy_api_runtime, hid_outreach_runtime, hid_outreach_api_runtime,
  hid_schema_test_runtime;

revoke hid_identity_runtime from hid_ehr_runtime;
revoke hid_ehr_runtime from hid_identity_runtime;
revoke hid_identity_runtime, hid_ehr_runtime, hid_ocr_runtime, hid_audit_writer from hid_api_runtime;
revoke hid_api_runtime from hid_identity_api_runtime, hid_ehr_api_runtime, hid_ocr_api_runtime;
revoke hid_ehr_runtime, hid_ocr_runtime, hid_lab_runtime, hid_pharmacy_runtime,
  hid_outreach_runtime from hid_identity_api_runtime;
grant hid_identity_runtime, hid_audit_writer to hid_identity_api_runtime;
revoke hid_identity_runtime, hid_ocr_runtime, hid_lab_runtime, hid_pharmacy_runtime,
  hid_outreach_runtime from hid_ehr_api_runtime;
grant hid_ehr_runtime, hid_audit_writer to hid_ehr_api_runtime;
revoke hid_identity_runtime, hid_ehr_runtime, hid_lab_runtime, hid_pharmacy_runtime,
  hid_outreach_runtime from hid_ocr_api_runtime;
grant hid_ocr_runtime, hid_audit_writer to hid_ocr_api_runtime;
revoke hid_api_runtime from hid_migration_admin, hid_schema_test_runtime, hid_document_scanner, hid_ocr_worker, hid_lab_runtime, hid_pharmacy_runtime, hid_outreach_runtime;
revoke hid_migration_admin, hid_schema_test_runtime, hid_document_scanner from hid_api_runtime;
revoke hid_identity_runtime, hid_ehr_runtime, hid_lab_runtime, hid_pharmacy_runtime,
  hid_outreach_runtime, hid_audit_writer from hid_schema_test_runtime;
revoke hid_lab_runtime from hid_api_runtime;
revoke hid_identity_runtime, hid_ehr_runtime, hid_ocr_runtime from hid_lab_api_runtime;
grant hid_lab_runtime, hid_audit_writer to hid_lab_api_runtime;
revoke hid_pharmacy_runtime from hid_api_runtime;
revoke hid_identity_runtime, hid_ehr_runtime, hid_ocr_runtime, hid_lab_runtime from hid_pharmacy_api_runtime;
grant hid_pharmacy_runtime, hid_audit_writer to hid_pharmacy_api_runtime;
revoke hid_outreach_runtime from hid_api_runtime;
revoke hid_identity_runtime, hid_ehr_runtime, hid_ocr_runtime, hid_lab_runtime, hid_pharmacy_runtime from hid_outreach_api_runtime;
grant hid_outreach_runtime, hid_audit_writer to hid_outreach_api_runtime;
revoke hid_event_delivery_commands from hid_event_dispatcher;
revoke hid_event_delivery_commands, hid_event_dispatcher from hid_identity_api_runtime,
  hid_ehr_api_runtime, hid_ocr_api_runtime, hid_lab_api_runtime,
  hid_pharmacy_api_runtime, hid_outreach_api_runtime, hid_api_runtime,
  hid_schema_test_runtime;
revoke hid_identity_runtime, hid_ehr_runtime, hid_ocr_runtime, hid_lab_runtime,
  hid_pharmacy_runtime, hid_outreach_runtime, hid_audit_writer,
  hid_event_delivery_commands, hid_event_dispatcher from hid_notification_api_runtime,
  hid_notification_worker;
revoke hid_notification_runtime, hid_notification_api_runtime, hid_notification_worker
  from hid_identity_api_runtime, hid_ehr_api_runtime, hid_ocr_api_runtime,
  hid_lab_api_runtime, hid_pharmacy_api_runtime, hid_outreach_api_runtime,
  hid_api_runtime, hid_migration_admin, hid_schema_test_runtime,
  hid_event_dispatcher, hid_event_delivery_commands;
grant hid_notification_runtime to hid_notification_api_runtime, hid_notification_worker;

-- Identity owns canonical patients, registration, consent, workforce context,
-- and the local authentication persistence used by the current Identity API.
grant usage on schema platform, auth, identity, audit to hid_identity_runtime;
grant select on auth.accounts, auth.roles, auth.permissions,
  auth.role_permissions, auth.account_roles to hid_identity_runtime;
grant select, insert, update on auth.sessions to hid_identity_runtime;
-- A staff member's chosen facility per sign-in (0129, port of main 0089),
-- exactly as 0129 grants it. The Identity runtime records the choice with the
-- presented session locked FOR SHARE (its UPDATE on auth.sessions, above) and
-- reads it for GET /auth/session and POST /auth/refresh; the 0129 guard
-- refuses deletes, so neither DELETE nor TRUNCATE is granted. No other
-- service reads the table. The guard runs as the invoker and reads only
-- auth.sessions, auth.accounts and the workforce tables, which this runtime
-- already reads.
grant select, insert, update on auth.session_facility_selection to hid_identity_runtime;
revoke all on function auth.guard_session_facility_selection_change() from public;
grant select, insert, update, delete on auth.login_attempts to hid_identity_runtime;
grant select, insert, update on auth.otp_challenges, auth.otp_rate_limits to hid_identity_runtime;
-- Recovery start cooldowns (0076): no DELETE; each row is overwritten by the
-- identifier's next start.
grant select, insert, update on auth.otp_start_cooldowns to hid_identity_runtime;
grant insert on auth.session_events to hid_identity_runtime;
grant select on identity.organizations, identity.facilities, identity.staff,
  identity.staff_facility_memberships, identity.purpose_of_use_codes,
  identity.consent_directives, identity.consent_directive_versions,
  identity.access_requests, identity.consent_grants,
  identity.facility_status_events to hid_identity_runtime;
grant select, insert on identity.patients, identity.patient_identifiers to hid_identity_runtime;
-- Assurance transitions are evidence-bound SECURITY DEFINER commands. Revoke
-- legacy broad grants as well as omitting them for a fresh role bootstrap.
revoke select, insert, update, delete on identity.patient_assurance_states from hid_identity_runtime;
grant select, insert, update on identity.registration_cases to hid_identity_runtime;
grant select, insert on identity.registration_case_candidates,
  identity.registration_case_events, identity.outbox_events to hid_identity_runtime;
grant usage, select on all sequences in schema auth, identity to hid_identity_runtime;
grant execute on function platform.current_actor_subject(),
  platform.current_account_id(),
  platform.current_facility_id(),
  platform.current_membership_id(),
  platform.current_correlation_id(),
  platform.current_purpose_of_use(),
  auth.account_id_for_subject(text),
  auth.account_has_active_role(uuid, text),
  auth.account_has_platform_permission(uuid, text),
  identity.admin_platform_overview(),
  auth.membership_has_permission(text, uuid, uuid, text),
  auth.upgrade_legacy_password(uuid, text, bigint, text),
  auth.complete_recovery_otp(uuid, text, text, text),
  identity.has_active_membership(text, uuid, uuid),
  identity.has_active_consent_grant(uuid, text, uuid, uuid, text, text, timestamptz),
  identity.create_access_request(text, text, text, integer),
  identity.activate_break_glass(text, text, integer),
  identity.close_own_consent_grant(uuid, text),
  identity.admin_transition_facility(uuid, bigint, text, text, text, character),
  auth.admin_transition_account(uuid, bigint, text, text, text, character),
  auth.admin_change_platform_role(uuid, bigint, text, text, text, text, character),
  auth.admin_revoke_account_sessions(uuid, text, text, character),
  audit.list_facility_events(integer, bigint),
  audit.list_platform_events(integer, bigint, text, uuid, text, text, text, timestamptz, timestamptz),
  platform.admin_list_controls(),
  platform.admin_set_control(text, boolean, bigint, text)
  to hid_identity_runtime;

-- EHR owns only clinical persistence. Its single Identity capability is the
-- security-definer authorization decision needed by the current transaction
-- boundary; it receives no Identity table or sequence privilege.
grant usage on schema platform, auth, ehr, identity to hid_ehr_runtime;
grant select, insert, update on ehr.encounters, ehr.clinical_notes, ehr.vitals,
  ehr.diagnoses, ehr.prescriptions, ehr.lab_requests, ehr.documents,
  ehr.idempotency_keys to hid_ehr_runtime;
grant select, insert on ehr.ocr_import_provenance to hid_ehr_runtime;
grant select, insert on ehr.clinical_note_revisions,
  ehr.vital_corrections to hid_ehr_runtime;
-- Patient chat derives an index under the same patient-self RLS context.
-- It has no update/delete capability and never gains a bypass role.
grant select, insert on ehr.patient_record_embeddings to hid_ehr_runtime;
grant select on ehr.document_scan_events, ehr.documents_effective,
  ehr.record_versions to hid_ehr_runtime;
grant usage, select on all sequences in schema ehr to hid_ehr_runtime;
grant execute on function platform.current_actor_subject(),
  platform.current_account_id(),
  platform.current_facility_id(),
  platform.current_membership_id(),
  platform.current_correlation_id(),
  platform.current_purpose_of_use(),
  auth.account_id_for_subject(text),
  auth.account_has_active_role(uuid, text),
  identity.has_active_consent_grant(uuid, text, uuid, uuid, text, text, timestamptz),
  ehr.context_allows(uuid, uuid, text),
  -- 0099: the offline audit ingest's (C2) patient check, as 0099 grants it:
  -- EHR only, no other runtime, never PUBLIC (revoked below).
  ehr.offline_audit_patient_allowed(uuid) to hid_ehr_runtime;

-- Append-only audit is isolated from both domain roles. Environment-specific
-- Identity, EHR, or transitional API logins inherit this role separately.
grant usage on schema audit to hid_audit_writer;
grant insert on audit.events to hid_audit_writer;
grant usage, select on all sequences in schema audit to hid_audit_writer;

-- The scanner login receives no direct table access. The isolated workload
-- pool can only invoke the security-definer append command, which revalidates
-- its workload subject and exact object binding.
grant usage on schema ehr to hid_document_scanner;
grant execute on function ehr.append_document_scan_event(
  uuid, text, text, text, text, text, text, text, text, text
) to hid_document_scanner;
-- 0105: the bridge's two read commands (an S3 object to its document, and the
-- reconcile work list), as 0105 grants them: the scanner only, never PUBLIC
-- (revoked below). Each rechecks the scanner role and correlation ID itself.
grant execute on function ehr.resolve_document_scan_target(text, text, text, text),
  ehr.list_documents_awaiting_scan(integer, integer, text) to hid_document_scanner;

grant usage on schema platform, ocr to hid_ocr_runtime;
grant select, insert, update on ocr.jobs to hid_ocr_runtime;
grant select on ocr.job_events to hid_ocr_runtime;
grant select, insert on ocr.extractions, ocr.validations to hid_ocr_runtime;
grant select, insert on ocr.patient_confirmations to hid_ocr_runtime;
grant select, insert, update on ocr.publications to hid_ocr_runtime;
grant select, insert on ocr.outbox_events to hid_ocr_runtime;
grant usage, select on all sequences in schema ocr to hid_ocr_runtime;
grant execute on function platform.current_actor_subject(),
  platform.current_account_id(),
  platform.current_facility_id(),
  platform.current_membership_id(),
  platform.current_correlation_id(),
  platform.current_purpose_of_use() to hid_ocr_runtime;

grant usage on schema ocr to hid_ocr_worker;
grant execute on function ocr.claim_worker_job(text, integer),
  ocr.renew_worker_claim(uuid, uuid, integer),
  ocr.complete_worker_job(uuid, uuid, text, text, text, text, text, jsonb, numeric, jsonb, text),
  ocr.fail_worker_job(uuid, uuid, text, text, boolean, integer, text) to hid_ocr_worker;
-- 0082: the worker reads queue depth and age only through this aggregate
-- command; it still has no table privileges.
grant execute on function ocr.worker_queue_metrics() to hid_ocr_worker;

grant usage on schema platform,identity,lab to hid_lab_runtime;
grant select,insert on lab.imported_evidence,lab.imported_observations,lab.work_items,
  lab.work_item_requested_tests,lab.work_item_events,lab.accessions,lab.specimen_requirements,
  lab.accession_events,lab.specimen_events,lab.specimen_command_idempotency,lab.test_executions,
  lab.execution_events,lab.results,lab.result_revisions,lab.result_events,lab.outbox_events to hid_lab_runtime;
grant select,insert on lab.result_verifications,lab.result_releases,lab.result_invalidations to hid_lab_runtime;
grant select,insert,update on lab.specimens to hid_lab_runtime;
grant update on lab.test_executions,lab.results to hid_lab_runtime;
grant usage,select on all sequences in schema lab to hid_lab_runtime;
grant execute on function platform.current_actor_subject(),platform.current_account_id(),
  platform.current_facility_id(),platform.current_membership_id(),platform.current_correlation_id(),
  platform.current_purpose_of_use(),
  identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamptz),
  lab.context_allows(uuid,uuid,text) to hid_lab_runtime;

grant usage on schema platform, identity, pharmacy to hid_pharmacy_runtime;
grant select, insert on pharmacy.work_items, pharmacy.work_item_events,
  pharmacy.dispensings, pharmacy.dispensing_reversals,
  pharmacy.imported_medication_evidence, pharmacy.outbox_events,
  pharmacy.work_item_acceptances to hid_pharmacy_runtime;
grant usage, select on all sequences in schema pharmacy to hid_pharmacy_runtime;
grant execute on function platform.current_actor_subject(), platform.current_account_id(),
  platform.current_facility_id(), platform.current_membership_id(), platform.current_correlation_id(),
  platform.current_purpose_of_use(),
  identity.has_active_consent_grant(uuid,text,uuid,uuid,text,text,timestamptz),
  pharmacy.context_allows(uuid,uuid,text) to hid_pharmacy_runtime;

grant usage on schema platform, auth, identity, outreach to hid_outreach_runtime;
grant select, insert, update on outreach.registration_cases to hid_outreach_runtime;
grant select, insert, update on outreach.campaigns to hid_outreach_runtime;
grant select, insert, delete on outreach.campaign_members to hid_outreach_runtime;
grant select, insert on outreach.campaign_events to hid_outreach_runtime;
grant select, insert on outreach.patient_mappings, outreach.registration_case_events,
  outreach.command_idempotency, outreach.outbox_events to hid_outreach_runtime;
grant usage, select on all sequences in schema outreach to hid_outreach_runtime;
grant execute on function platform.current_actor_subject(), platform.current_account_id(),
  platform.current_facility_id(), platform.current_membership_id(), platform.current_correlation_id(),
  platform.current_purpose_of_use(),
  auth.membership_has_permission(text, uuid, uuid, text),
  outreach.context_allows(uuid,text),
  outreach.registration_campaign_member(uuid,uuid),
  -- 0121: the registration read policies' once-per-query membership pairs (as registration_campaign_member).
  outreach.session_campaign_pairs() to hid_outreach_runtime;
-- Outreach campaigns (0111): a campaign's members by name, and to its admins
-- who could be added; read by outreach-api alone.
revoke all on function outreach.campaign_staff(uuid) from public;
grant execute on function outreach.campaign_staff(uuid) to hid_outreach_runtime;
-- Outreach RLS policies and its invoker-rights event trigger call
-- platform.current_account_id() as the runtime, and that SQL function calls
-- auth.account_id_for_subject(text), which is revoked from PUBLIC below (0074).
grant execute on function auth.account_id_for_subject(text) to hid_outreach_runtime;

-- Notification persistence contains no message bodies or OTP credentials.
-- Authentication challenges stay exclusively with the Identity runtime.
grant usage on schema notification to hid_notification_runtime;
grant select, insert, update on notification.device_registrations to hid_notification_runtime;
grant select, insert on notification.delivery_attempts to hid_notification_runtime;
grant usage, select on all sequences in schema notification to hid_notification_runtime;

-- Migration mappings are available only to the controlled migration role.
grant usage on schema auth, identity, migration to hid_migration_admin;
grant select, insert, update on migration.runs,
  migration.conflicts, migration.conflict_resolutions,
  migration.entity_reconciliations, migration.legacy_identity_mappings
  to hid_migration_admin;
grant select, insert, update (status, revoked_at, revocation_reason)
  on migration.legacy_nin_crosswalk,
  migration.legacy_nin_crosswalk_attestations to hid_migration_admin;
grant select, insert on migration.patient_contact_lookup_rekeys to hid_migration_admin;
revoke update on migration.source_rows from hid_migration_admin;
grant select, insert on migration.source_rows to hid_migration_admin;
grant update (promoted_at) on migration.source_rows to hid_migration_admin;
grant usage, select on all sequences in schema migration to hid_migration_admin;

-- The dispatcher can execute only lease-bound commands. A separate technical
-- owner has the minimum underlying SELECT/state privileges required by those
-- SECURITY DEFINER commands and is never inherited by a runtime login.
drop policy if exists identity_outbox_event_delivery_read on identity.outbox_events;
create policy identity_outbox_event_delivery_read on identity.outbox_events
  for select to hid_event_delivery_commands using (true);
drop policy if exists ocr_outbox_event_delivery_read on ocr.outbox_events;
create policy ocr_outbox_event_delivery_read on ocr.outbox_events
  for select to hid_event_delivery_commands using (true);
drop policy if exists lab_outbox_event_delivery_read on lab.outbox_events;
create policy lab_outbox_event_delivery_read on lab.outbox_events
  for select to hid_event_delivery_commands using (true);
drop policy if exists pharmacy_outbox_event_delivery_read on pharmacy.outbox_events;
create policy pharmacy_outbox_event_delivery_read on pharmacy.outbox_events
  for select to hid_event_delivery_commands using (true);
drop policy if exists outreach_outbox_event_delivery_read on outreach.outbox_events;
create policy outreach_outbox_event_delivery_read on outreach.outbox_events
  for select to hid_event_delivery_commands using (true);

grant usage on schema identity, ocr, lab, pharmacy, outreach, integration
  to hid_event_delivery_commands;
grant select on identity.outbox_events, ocr.outbox_events, lab.outbox_events,
  pharmacy.outbox_events, outreach.outbox_events to hid_event_delivery_commands;
grant select on integration.outbox_envelopes to hid_event_delivery_commands;
grant select, insert, update on integration.outbox_delivery_state,
  integration.outbox_delivery_attempts, integration.inbox_consumers,
  integration.inbox_messages to hid_event_delivery_commands;
grant usage, select on all sequences in schema integration to hid_event_delivery_commands;

-- Only the private command owner resolves verified recipients. Runtime worker
-- logins retain no direct account/patient access or command-owner membership.
grant execute on function integration.verified_notification_recipient(uuid)
  to hid_event_delivery_commands;
alter function integration.notification_recipient_for_claim(uuid,uuid,uuid)
  owner to hid_event_delivery_commands;

alter function integration.outbox_envelope_sha256(
  text,uuid,text,integer,timestamptz,text,uuid,bigint,text,uuid,uuid,uuid,jsonb
) owner to hid_event_delivery_commands;
alter function integration.claim_outbox_events(text,integer,integer,integer)
  owner to hid_event_delivery_commands;
alter function integration.record_outbox_delivered(text,uuid,uuid,text,text)
  owner to hid_event_delivery_commands;
alter function integration.record_outbox_failure(
  text,uuid,uuid,text,text,text,boolean,timestamptz,integer
) owner to hid_event_delivery_commands;
alter function integration.event_delivery_status()
  owner to hid_event_delivery_commands;
alter function integration.list_terminal_event_failures(integer)
  owner to hid_event_delivery_commands;
alter function integration.assert_inbox_consumer_authorized(text)
  owner to hid_event_delivery_commands;
alter function integration.claim_inbox_message(
  text,uuid,text,text,integer,text,character,text,integer
) owner to hid_event_delivery_commands;
alter function integration.complete_inbox_message(text,uuid,uuid)
  owner to hid_event_delivery_commands;
alter function integration.fail_inbox_message(
  text,uuid,uuid,text,boolean,timestamptz,integer
) owner to hid_event_delivery_commands;

-- The command-owner executes these two private helpers from inside
-- SECURITY DEFINER functions. They remain unavailable to every runtime role.
grant execute on function integration.outbox_envelope_sha256(
  text,uuid,text,integer,timestamptz,text,uuid,bigint,text,uuid,uuid,uuid,jsonb
), integration.assert_inbox_consumer_authorized(text)
  to hid_event_delivery_commands;

grant usage on schema integration to hid_event_dispatcher;
grant execute on function
  integration.claim_outbox_events(text,integer,integer,integer),
  integration.record_outbox_delivered(text,uuid,uuid,text,text),
  integration.record_outbox_failure(text,uuid,uuid,text,text,text,boolean,timestamptz,integer),
  integration.event_delivery_status(),
  integration.list_terminal_event_failures(integer)
  to hid_event_dispatcher;

grant usage on schema integration to hid_notification_worker;
grant execute on function
  integration.claim_inbox_message(text,uuid,text,text,integer,text,character,text,integer),
  integration.complete_inbox_message(text,uuid,uuid),
  integration.fail_inbox_message(text,uuid,uuid,text,boolean,timestamptz,integer),
  integration.notification_recipient_for_claim(uuid,uuid,uuid)
  to hid_notification_worker;

-- The schema test role is intentionally more capable than any runtime role.
-- It is NOLOGIN and is used only inside the rollback-only integration test.
grant usage on schema platform, auth, identity, ehr, audit, ocr, lab, pharmacy, outreach, integration, notification to hid_schema_test_runtime;
grant select, insert, update on auth.accounts, auth.account_roles to hid_schema_test_runtime;
grant select on auth.roles, auth.permissions, auth.role_permissions to hid_schema_test_runtime;
grant select, insert, update on auth.sessions to hid_schema_test_runtime;
grant select, insert, update on auth.otp_challenges, auth.otp_rate_limits to hid_schema_test_runtime;
grant select, insert, update on auth.otp_start_cooldowns to hid_schema_test_runtime;
grant select, insert on auth.admin_command_idempotency to hid_schema_test_runtime;
grant select, insert, update on identity.organizations, identity.facilities,
  identity.staff, identity.staff_facility_memberships, identity.patients,
  identity.patient_identifiers, identity.purpose_of_use_codes,
  identity.access_requests, identity.consent_grants,
  identity.consent_directives, identity.consent_directive_versions,
  identity.registration_cases, identity.registration_case_candidates,
  identity.registration_case_events, identity.outbox_events,
  identity.facility_status_events, identity.patient_assurance_states,
  identity.verification_evidence to hid_schema_test_runtime;
grant select, insert, update on ehr.encounters, ehr.documents to hid_schema_test_runtime;
grant select, insert on ehr.lab_requests to hid_schema_test_runtime;
grant select, insert on ehr.ocr_import_provenance to hid_schema_test_runtime;
grant select on ehr.document_scan_events, ehr.documents_effective,
  ehr.record_versions to hid_schema_test_runtime;
grant select, insert on audit.events to hid_schema_test_runtime;
grant select, insert, update on ocr.jobs to hid_schema_test_runtime;
grant select on ocr.job_events, ocr.outbox_events to hid_schema_test_runtime;
grant select, insert on ocr.extractions, ocr.validations to hid_schema_test_runtime;
grant select, insert on ocr.patient_confirmations to hid_schema_test_runtime;
grant select, insert, update on ocr.publications to hid_schema_test_runtime;
grant select,insert on lab.imported_evidence,lab.imported_observations,lab.work_items,
  lab.work_item_requested_tests,lab.work_item_events,lab.accessions,lab.specimen_requirements,
  lab.accession_events,lab.specimen_events,lab.specimen_command_idempotency,lab.test_executions,
  lab.execution_events,lab.results,lab.result_revisions,lab.result_events,lab.outbox_events to hid_schema_test_runtime;
grant select,insert on lab.result_verifications,lab.result_releases,lab.result_invalidations to hid_schema_test_runtime;
grant select,insert,update on lab.specimens to hid_schema_test_runtime;
grant select, insert on ehr.prescriptions to hid_schema_test_runtime;
grant select, insert on pharmacy.work_items, pharmacy.work_item_events,
  pharmacy.dispensings, pharmacy.dispensing_reversals,
  pharmacy.imported_medication_evidence, pharmacy.outbox_events,
  pharmacy.work_item_acceptances to hid_schema_test_runtime;
grant select, insert, update on outreach.registration_cases to hid_schema_test_runtime;
grant select, insert, update on outreach.campaigns to hid_schema_test_runtime;
grant select, insert, delete on outreach.campaign_members to hid_schema_test_runtime;
grant select, insert on outreach.campaign_events to hid_schema_test_runtime;
grant select, insert on outreach.patient_mappings, outreach.registration_case_events,
  outreach.command_idempotency, outreach.outbox_events to hid_schema_test_runtime;
grant select, insert, update on notification.device_registrations to hid_schema_test_runtime;
-- UPDATE is test-only so the schema suite can prove the immutable-table
-- trigger rejects mutation. Production notification roles remain INSERT-only.
grant select, insert, update on notification.delivery_attempts to hid_schema_test_runtime;
grant update on lab.test_executions,lab.results to hid_schema_test_runtime;
grant usage, select on all sequences in schema auth, identity, ehr, audit, lab, pharmacy, outreach, notification to hid_schema_test_runtime;
grant select on integration.outbox_envelopes to hid_schema_test_runtime;
grant select, insert, update, delete on integration.outbox_delivery_state,
  integration.outbox_delivery_attempts, integration.inbox_consumers,
  integration.inbox_messages to hid_schema_test_runtime;
grant usage, select on all sequences in schema integration to hid_schema_test_runtime;
grant execute on function platform.current_actor_subject(),
  platform.current_account_id(),
  platform.current_facility_id(),
  platform.current_membership_id(),
  platform.current_correlation_id(),
  platform.current_purpose_of_use(),
  auth.account_id_for_subject(text),
  auth.account_has_active_role(uuid, text),
  auth.account_has_platform_permission(uuid, text),
  identity.admin_platform_overview(),
  auth.membership_has_permission(text, uuid, uuid, text),
  auth.upgrade_legacy_password(uuid, text, bigint, text),
  auth.complete_recovery_otp(uuid, text, text, text),
  identity.has_active_membership(text, uuid, uuid),
  identity.has_active_consent_grant(uuid, text, uuid, uuid, text, text, timestamptz),
  identity.create_access_request(text, text, text, integer),
  identity.activate_break_glass(text, text, integer),
  identity.close_own_consent_grant(uuid, text),
  identity.admin_transition_facility(uuid, bigint, text, text, text, character),
  auth.admin_transition_account(uuid, bigint, text, text, text, character),
  auth.admin_change_platform_role(uuid, bigint, text, text, text, text, character),
  auth.admin_revoke_account_sessions(uuid, text, text, character),
  audit.list_facility_events(integer, bigint),
  audit.list_platform_events(integer, bigint, text, uuid, text, text, text, timestamptz, timestamptz),
  platform.admin_list_controls(),
  platform.admin_set_control(text, boolean, bigint, text),
  ehr.context_allows(uuid, uuid, text),
  ocr.claim_next_job(text),
  ocr.record_extraction(uuid, text, text, text, text, text, jsonb, numeric, jsonb, text),
  ocr.fail_job(uuid, text, text, boolean, integer, text),
  ocr.claim_worker_job(text, integer),
  ocr.renew_worker_claim(uuid, uuid, integer),
  ocr.complete_worker_job(uuid, uuid, text, text, text, text, text, jsonb, numeric, jsonb, text),
  ocr.fail_worker_job(uuid, uuid, text, text, boolean, integer, text),
  ehr.append_document_scan_event(uuid, text, text, text, text, text, text, text, text, text),
  lab.context_allows(uuid,uuid,text),
  pharmacy.context_allows(uuid,uuid,text),
  outreach.context_allows(uuid,text),
  outreach.registration_campaign_member(uuid,uuid),
  outreach.session_campaign_pairs(),
  integration.claim_outbox_events(text,integer,integer,integer),
  integration.record_outbox_delivered(text,uuid,uuid,text,text),
  integration.record_outbox_failure(text,uuid,uuid,text,text,text,boolean,timestamptz,integer),
  integration.event_delivery_status(),
  integration.list_terminal_event_failures(integer),
  integration.claim_inbox_message(text,uuid,text,text,integer,text,character,text,integer),
  integration.complete_inbox_message(text,uuid,uuid),
  integration.fail_inbox_message(text,uuid,uuid,text,boolean,timestamptz,integer)
  to hid_schema_test_runtime;

-- These security-definer functions are never executable by PUBLIC. Runtime
-- execute grants above are exact and named.
revoke all on function auth.account_id_for_subject(text),
  auth.account_has_active_role(uuid, text),
  auth.membership_has_permission(text, uuid, uuid, text),
  auth.upgrade_legacy_password(uuid, text, bigint, text),
  auth.complete_recovery_otp(uuid, text, text, text),
  identity.has_active_membership(text, uuid, uuid),
  identity.has_active_consent_grant(uuid, text, uuid, uuid, text, text, timestamptz),
  identity.create_access_request(text, text, text, integer),
  identity.activate_break_glass(text, text, integer),
  identity.close_own_consent_grant(uuid, text),
  audit.list_facility_events(integer, bigint),
  ehr.context_allows(uuid, uuid, text),
  ehr.offline_audit_patient_allowed(uuid),
  ocr.claim_next_job(text),
  ocr.record_extraction(uuid, text, text, text, text, text, jsonb, numeric, jsonb, text),
  ocr.fail_job(uuid, text, text, boolean, integer, text),
  ocr.claim_worker_job(text, integer),
  ocr.renew_worker_claim(uuid, uuid, integer),
  ocr.complete_worker_job(uuid, uuid, text, text, text, text, text, jsonb, numeric, jsonb, text),
  ocr.fail_worker_job(uuid, uuid, text, text, boolean, integer, text),
  ocr.worker_queue_metrics(),
  ehr.append_document_scan_event(uuid, text, text, text, text, text, text, text, text, text),
  lab.context_allows(uuid,uuid,text),
  pharmacy.context_allows(uuid,uuid,text),
  outreach.context_allows(uuid,text)
  from public;

alter default privileges in schema auth revoke all on tables from public;
alter default privileges in schema identity revoke all on tables from public;
alter default privileges in schema ehr revoke all on tables from public;
alter default privileges in schema audit revoke all on tables from public;
alter default privileges in schema auth revoke all on functions from public;
alter default privileges in schema identity revoke all on functions from public;
alter default privileges in schema ehr revoke all on functions from public;
alter default privileges in schema audit revoke all on functions from public;
alter default privileges in schema ocr revoke all on tables from public;
alter default privileges in schema ocr revoke all on functions from public;
alter default privileges in schema lab revoke all on tables from public;
alter default privileges in schema lab revoke all on functions from public;
alter default privileges in schema pharmacy revoke all on tables from public;
alter default privileges in schema pharmacy revoke all on functions from public;
alter default privileges in schema outreach revoke all on tables from public;
alter default privileges in schema outreach revoke all on functions from public;
alter default privileges in schema integration revoke all on tables from public;
alter default privileges in schema integration revoke all on sequences from public;
alter default privileges in schema integration revoke all on functions from public;

-- Patient self-service is an Identity-owned authorization boundary; EHR only
-- evaluates the private context established after that service authorization.
-- Both sides of standard consent remain permission/context checked inside the
-- named functions. Other services and PUBLIC receive no execution authority.
grant execute on function identity.list_my_staff_access_requests(text),
  identity.list_my_access_requests(), identity.approve_access_request(uuid),
  identity.deny_access_request(uuid,text) to hid_identity_runtime;

grant execute on function identity.current_patient_account(text),
  identity.patient_self_profile(text,uuid), identity.authorize_patient_self(text,uuid),
  identity.patient_self_access_history(text,uuid)
  to hid_identity_runtime, hid_schema_test_runtime;
grant execute on function ehr.patient_self_context(uuid) to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function identity.current_patient_account(text),
  identity.patient_self_session(text,uuid), identity.patient_self_profile(text,uuid),
  identity.authorize_patient_self(text,uuid), identity.patient_self_access_history(text,uuid),
  ehr.patient_self_context(uuid) from public;

-- The patient's revocation of a grant they gave (0087, main 0066's
-- revoke_my_consent_grant): bound to the live patient session inside the
-- command; break-glass and workforce grants are refused there. As 0087 grants it.
grant execute on function identity.revoke_my_consent_grant(text,uuid,uuid,text)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function identity.revoke_my_consent_grant(text,uuid,uuid,text) from public;

-- Patient emergency contacts (0084), as that migration grants them. Every
-- patient command resolves the patient through identity.patient_self_session,
-- delivery requires the Identity system context, and the two support commands
-- their platform permission. The audit helper and the trigger function are
-- never granted, no runtime role reads the contact tables, and Identity reads
-- the facility alert phones for the admin facility view.
grant execute on function identity.list_my_emergency_contacts(text,uuid),
  identity.add_my_emergency_contact(text,uuid,uuid,text,text,bytea,text,text,boolean),
  identity.update_my_emergency_contact(text,uuid,uuid,bigint,text,bytea,text,text,boolean),
  identity.deactivate_my_emergency_contact(text,uuid,uuid),
  identity.start_my_emergency_contact_verification(text,uuid,uuid,uuid,text,text,integer,integer),
  identity.record_my_emergency_contact_verification_delivery(text,uuid,uuid,text,text),
  identity.complete_my_emergency_contact_verification(text,uuid,uuid,uuid,text),
  identity.claim_emergency_contact_notifications(text,integer,integer),
  identity.record_emergency_contact_notification_outcome(uuid,text,text,text,text),
  identity.admin_set_facility_alert_phone(uuid,bigint,text,text,text,character),
  identity.admin_opt_out_emergency_contact(text,text,text,text,character)
  to hid_identity_runtime, hid_schema_test_runtime;
grant select on identity.facility_alert_phones to hid_identity_runtime;
revoke all on function identity.audit_emergency_contact_event(text,text,uuid,text,uuid,jsonb),
  identity.on_emergency_access_contact_notification()
  from public;
revoke all on identity.facility_alert_phones from public;
revoke all on identity.patient_emergency_contacts, identity.emergency_contact_verifications,
  identity.emergency_contact_notifications
  from public, hid_identity_runtime, hid_ehr_runtime, hid_api_runtime, hid_identity_api_runtime,
    hid_ehr_api_runtime, hid_notification_runtime, hid_notification_worker;

-- Governed enrollment creates only a pending-reset account for a resolved case.
grant execute on function identity.enroll_registered_patient(uuid, bigint, text, text, text, char)
  to hid_identity_runtime;

-- Supabase cutover commands are security-definer boundaries. The Identity
-- runtime cannot read PIN hashes, attempt windows, or external-identity rows
-- directly; it can only resolve a verified Google subject and invoke the
-- named patient/staff commands.
grant execute on function auth.resolve_google_identity(text),
  identity.set_my_patient_access_pin(text,uuid,text),
  identity.revoke_my_patient_access_pin(text,uuid),
  identity.access_patient_with_pin(text,text,integer),
  identity.legacy_nin_crosswalk_patient(char),
  identity.legacy_nin_crosswalk_ready(),
  identity.patient_contact_lookup_ready(),
  identity.patient_self_nin_eligibility(text,uuid,char),
  identity.bind_my_verified_nin(text,uuid,uuid,char,bytea,text,char,text,bytea,char),
  identity.patient_self_nin_binding_matches(text,uuid,text),
  identity.record_my_nin_verification_evidence(text,uuid,text,text,text,text),
  identity.record_organization_cac_verification_evidence(text,text,text,text)
  to hid_identity_runtime, hid_schema_test_runtime;

grant select, insert on auth.external_identities, identity.patient_access_pins,
  migration.cutover_preservation_holds to hid_migration_admin;
grant usage on schema migration to hid_schema_test_runtime;
grant usage, select on all sequences in schema identity to hid_schema_test_runtime;
grant select, insert, update on identity.patient_access_pins,
  identity.patient_access_pin_actor_limits, identity.patient_access_pin_target_limits
  to hid_schema_test_runtime;
grant select, insert on identity.patient_access_pin_attempts,
  migration.cutover_preservation_holds to hid_schema_test_runtime;

revoke all on function auth.resolve_google_identity(text),
  identity.set_my_patient_access_pin(text,uuid,text),
  identity.revoke_my_patient_access_pin(text,uuid),
  identity.access_patient_with_pin(text,text,integer),
  identity.legacy_nin_crosswalk_patient(char),
  identity.legacy_nin_crosswalk_ready(),
  identity.patient_contact_lookup_ready(),
  identity.patient_self_nin_eligibility(text,uuid,char),
  identity.bind_my_verified_nin(text,uuid,uuid,char,bytea,text,char,text,bytea,char),
  identity.patient_self_nin_binding_matches(text,uuid,text),
  identity.record_my_nin_verification_evidence(text,uuid,text,text,text,text),
  identity.record_organization_cac_verification_evidence(text,text,text,text) from public;

-- Demo intake is insert-only for anonymous callers. RLS limits the same
-- Identity runtime role to permissioned platform-admin reads and transitions.
grant select, insert, update on identity.demo_requests to hid_identity_runtime;
grant select, insert on identity.demo_request_events to hid_identity_runtime;
grant usage, select on sequence identity.demo_request_events_sequence_id_seq to hid_identity_runtime;
grant select, insert, update on identity.demo_requests to hid_schema_test_runtime;
grant select, insert on identity.demo_request_events to hid_schema_test_runtime;
grant usage, select on sequence identity.demo_request_events_sequence_id_seq to hid_schema_test_runtime;

-- Pricing is read and changed only through the exact Identity-owned functions.
-- No application runtime receives direct table or event-log privileges.
grant execute on function platform.public_list_commercial_prices(),
  platform.admin_list_commercial_products(), platform.admin_list_commercial_prices(),
  platform.admin_set_commercial_product(text, bigint, text, text, text, text, char),
  platform.admin_set_commercial_price(text, text, bigint, text, bigint, text, text, text, boolean, text, text, char)
  to hid_identity_runtime, hid_schema_test_runtime;
grant select on platform.commercial_products, platform.commercial_prices,
  platform.commercial_catalog_events to hid_schema_test_runtime;

-- Runtime provider decisions and admin commands have narrow function grants.
-- Notification API receives no direct database access or provider table grant.
grant execute on function platform.integration_runtime_provider(text,text),
  platform.integration_runtime_route(text),
  platform.admin_list_integration_providers(),
  platform.admin_list_integration_routes(),
  platform.admin_list_integration_events(text,integer),
  platform.admin_set_integration_provider(text,bigint,boolean,jsonb,text,text,text,char),
  platform.admin_set_integration_route(text,bigint,text,text,text,text,text,char),
  platform.admin_integration_test_replay(text,char),
  platform.admin_record_integration_test(text,bigint,text,text,text,char),
  platform.consume_qoreid_quota(text,uuid,uuid,char,char),
  platform.consume_public_application_quota(char),
  platform.prune_verification_quotas()
  to hid_identity_runtime, hid_schema_test_runtime;
grant select on platform.integration_providers, platform.integration_provider_capabilities,
  platform.integration_capability_routes, platform.integration_events to hid_schema_test_runtime;

-- Public organization intake and platform review use narrow commands. The
-- Identity runtime cannot directly mutate canonical organizations or roles.
grant execute on function identity.submit_organization_application(text,text,text,text,text),
  identity.admin_list_organization_applications(text),
  identity.admin_get_organization_application(uuid),
  identity.admin_record_organization_cac_result(uuid,bigint,text,text,text,text,text,text,text,text,text),
  identity.begin_organization_profile_completion(text,text,text,uuid,char),
  identity.invalidate_organization_profile_completion_challenge(uuid),
  identity.verify_organization_profile_completion_challenge(uuid,char,char),
  identity.current_organization_profile_completion(char),
  identity.complete_organization_profile(char,bigint,text,text,text,text,text),
  identity.current_organization_cac_binding_matches(text,text,text,text,text,text,text),
  identity.admin_approve_organization_application(uuid,bigint,uuid,uuid,text),
  identity.admin_reject_organization_application(uuid,bigint,text)
  to hid_identity_runtime, hid_schema_test_runtime;

-- Accountless provider self-enrollment (0086, main 0061-0063), as that
-- migration grants it. The runtime activates only through the wrapper that
-- returns the login email in the same transaction, after the activation
-- pre-check that charges the session's attempt budget; the underlying
-- activation command and the lapse helper stay owner-only. The emailed code
-- is sent through the self-service command that stores the requested
-- administrator details and limits codes per recipient, and two read-only
-- commands answer what the password step shows before the account exists and
-- whether start's code went out. The CAC lookup is
-- charged through the network, application and platform-day quota command,
-- never the account-scoped `application_cac` path, and no runtime holds a
-- privilege on its counter tables. Support's list, review and release of
-- activated self-service facilities, and its list and rejection of open
-- self-service applications and its waiver of a rejection's or release's
-- 7-day refusal, are platform administration commands for the Identity
-- runtime only. 0056's code sending (begin_organization_profile_completion,
-- above) serves governed applications only since 0086; its logic is the
-- owner-only issue_organization_profile_completion_code, which the
-- self-service command calls for self-service applications.
grant execute on function identity.submit_self_service_organization_application(text,text,text,text,text,char),
  identity.public_get_organization_application(text,text,text),
  identity.public_record_organization_cac_result(uuid,bigint,text,text,text,text,text,text,text,text),
  identity.begin_self_service_provider_enrollment(text,text,text,uuid,char,text,text),
  identity.prepare_self_service_provider_activation(char),
  identity.current_self_service_provider_enrollment(char),
  identity.self_service_provider_code_state(text,text,text),
  identity.activate_self_service_provider_enrollment(char,text),
  identity.withdraw_self_service_provider_enrollment(char),
  platform.consume_self_service_cac_quota(uuid,char,integer)
  to hid_identity_runtime, hid_schema_test_runtime;
grant execute on function identity.admin_list_self_service_facilities(text),
  identity.admin_review_self_service_facility(uuid,bigint,text,text,text,text,text),
  identity.admin_release_self_service_facility(uuid,bigint,text,boolean),
  identity.admin_list_open_self_service_applications(text),
  identity.admin_reject_self_service_application(uuid,bigint,text,boolean),
  identity.admin_waive_self_service_refusals(text,text,text)
  to hid_identity_runtime;
revoke all on function identity.activate_self_service_organization_application(char,text),
  identity.lapse_stale_self_service_organization_application(text,text,text),
  identity.issue_organization_profile_completion_code(text,text,text,uuid,char,text)
  from public;
revoke all on platform.self_service_cac_quota_counters,
  platform.self_service_cac_platform_quota_counters from public;

-- Full access after support's review and facility staff invitations (0086
-- section 5, P4b), as that migration grants them. The facility
-- administrator's and staff's commands, the invitee's commands (accountless
-- and signed in) and the self-recorded licence go to the Identity runtime and
-- the schema test runtime; the staff context's review-state read and
-- support's commands (the facility's staff, the administrator's role,
-- probation's end, the invitation lookup and the review with its role and
-- evidence) to the Identity runtime alone. The section's helpers, vocabulary,
-- trigger functions and tables (attestation texts, invitations, sends,
-- licence attestations) are granted to no role.
grant execute on function identity.record_self_service_administrator_licence(text,text),
  identity.list_facility_staff(),
  identity.list_facility_staff_invitations(),
  identity.facility_staff_management_state(),
  identity.create_staff_invitation(uuid,uuid,text,text,text,text,text,text,text,char,char,char,text),
  identity.record_staff_invitation_delivery(uuid,text),
  identity.resend_staff_invitation(uuid,bigint,uuid,char,char,text),
  identity.revoke_staff_invitation(uuid,bigint),
  identity.end_facility_staff_membership(uuid,bigint,text),
  identity.change_facility_staff_role(uuid,bigint,text,text,text,text,text),
  identity.open_staff_invitation(uuid,char,text,char,char),
  identity.prepare_staff_invitation_acceptance(char),
  identity.accept_staff_invitation_with_password(char,text),
  identity.preview_staff_invitation_for_account(uuid,char,char),
  identity.accept_staff_invitation_for_account(uuid,char,char)
  to hid_identity_runtime, hid_schema_test_runtime;
grant execute on function identity.organization_self_service_state(uuid),
  identity.admin_list_facility_staff(uuid),
  identity.admin_set_self_service_administrator_role(uuid,bigint,text,text,text,text,text),
  identity.admin_end_self_service_probation(uuid,bigint,text),
  identity.admin_find_staff_invitations(text)
  to hid_identity_runtime;
revoke all on identity.staff_attestation_texts, identity.staff_invitations,
  identity.staff_invitation_sends, identity.staff_licence_attestations from public;

-- Cross-facility lab requests and prescriptions (0086 section 6, P4c), as
-- that migration grants them (its section 7). The EHR's commands (send,
-- withdraw, the order row's routes and summaries, the patient's list and
-- Stop, the attestation text) go to the EHR runtime; the Lab's and the
-- Pharmacy's (lists, read, accept, decline, the resource check, the cards)
-- and the strict work-item policies' functions, which their queries
-- evaluate, to theirs; the directory and support's find, summary, close and
-- destination setting to the Identity runtime. The schema test runtime gets
-- every command but support's (its rollback-only suites insert work items
-- under the new policies). The section's helpers, trigger functions and
-- tables (routes, events, acceptance attempts, attestation texts, result and
-- dispensing reports, destination settings) are granted to no role.
grant execute on function ehr.send_order_route(uuid,text,uuid,uuid,uuid,bigint,uuid,text,text,char),
  ehr.withdraw_order_route(uuid,text,uuid,bigint,text),
  ehr.list_order_routes_for_order(text,uuid,uuid),
  ehr.order_route_summaries(text,uuid,uuid[]),
  ehr.patient_list_order_routes(),
  ehr.patient_stop_order_route(uuid,bigint),
  ehr.order_route_attestation_text(text)
  to hid_ehr_runtime, hid_schema_test_runtime;
grant execute on function lab.list_order_routes(text,text),
  lab.get_order_route(uuid),
  lab.accept_order_route(uuid,bigint,text,text,text,char,text),
  lab.decline_order_route(uuid,bigint,text),
  lab.order_route_access_for(text,uuid,text),
  lab.order_route_cards(uuid[]),
  lab.work_item_allows(uuid,uuid,uuid,text)
  to hid_lab_runtime, hid_schema_test_runtime;
grant execute on function pharmacy.list_order_routes(text,text),
  pharmacy.get_order_route(uuid),
  pharmacy.accept_order_route(uuid,bigint,text,text,text,text,char,text),
  pharmacy.decline_order_route(uuid,bigint,text),
  pharmacy.order_route_access_for(text,uuid,text),
  pharmacy.order_route_cards(uuid[]),
  pharmacy.work_item_allows(uuid,uuid,uuid,text)
  to hid_pharmacy_runtime, hid_schema_test_runtime;
grant execute on function identity.search_order_destinations(text,text)
  to hid_identity_runtime, hid_schema_test_runtime;
grant execute on function identity.admin_order_route_summary(uuid),
  identity.admin_find_order_routes(text,text),
  identity.admin_close_order_route(uuid,bigint,text),
  identity.admin_set_order_route_destination(uuid,boolean,text)
  to hid_identity_runtime;
revoke all on ehr.order_routes, ehr.order_route_events, ehr.order_route_accept_attempts,
  ehr.order_route_attestation_texts, lab.order_route_result_reports, pharmacy.order_route_dispensing_reports,
  identity.order_route_destination_settings from public;
-- The patient's inbox (0037): revoked from PUBLIC there and, until 0086
-- section 7, granted to no role on this branch, so Identity's GET
-- /api/v1/identity/me/notifications and POST .../:notificationId/read failed
-- with 42501 as its runtime. A port of main's grant
-- (eb9b1ca:services/ehr-api/database/runtime-grants.sql:1664-1665, which also
-- names hid_schema_test_runtime; 0086 grants the Identity runtime alone, as
-- SPEC-FINAL 8.14 says); the order-route notices reach patients only here.
grant execute on function identity.list_my_notification_inbox(integer),
  identity.mark_my_notification_read(uuid)
  to hid_identity_runtime;

-- The receiving facility's wrong-patient report (0088, item 3), as that
-- migration grants it (its section 5): the Lab and Pharmacy commands and
-- their recreated route cards (0088 drops and creates the cards with two more
-- columns, so the grants above are given again) to their runtimes; support's
-- list and review to the Identity runtime alone; the ordering facility's
-- Overview read (C28) to the EHR runtime; all but support's also to the
-- schema test runtime. The shared command, the report table's guard and the
-- report table are granted to no role.
grant execute on function lab.report_wrong_patient_order_route(uuid,bigint,text,text,text,char),
  lab.order_route_cards(uuid[])
  to hid_lab_runtime, hid_schema_test_runtime;
grant execute on function pharmacy.report_wrong_patient_order_route(uuid,bigint,text,text,text,char),
  pharmacy.order_route_cards(uuid[])
  to hid_pharmacy_runtime, hid_schema_test_runtime;
grant execute on function identity.admin_list_wrong_patient_reports(text,uuid),
  identity.admin_review_wrong_patient_report(uuid,bigint,text[],text,boolean)
  to hid_identity_runtime;
grant execute on function ehr.list_sent_wrong_patient_order_routes()
  to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function ehr.report_wrong_patient_order_route(text,uuid,bigint,text,text,text,char),
  ehr.guard_order_route_wrong_patient_report(),
  ehr.receiving_order_route_cards(text,uuid[]),
  lab.report_wrong_patient_order_route(uuid,bigint,text,text,text,char),
  lab.order_route_cards(uuid[]),
  pharmacy.report_wrong_patient_order_route(uuid,bigint,text,text,text,char),
  pharmacy.order_route_cards(uuid[]),
  identity.admin_list_wrong_patient_reports(text,uuid),
  identity.admin_review_wrong_patient_report(uuid,bigint,text[],text,boolean),
  ehr.list_sent_wrong_patient_order_routes()
  from public;
revoke all on ehr.order_route_wrong_patient_reports from public;

-- Whether this facility receives, whether orders wait or are held here, and
-- support's find with when access ends (0089, item 4), as that migration
-- grants them (its section 5): the Lab and Pharmacy wrappers to their
-- runtimes and the schema test runtime; support's find (0089 drops and
-- creates it with two more columns, so the grant above is given again) to
-- the Identity runtime alone. The two shared helpers are granted to no role.
grant execute on function lab.order_route_receives_here(),
  lab.order_routes_here()
  to hid_lab_runtime, hid_schema_test_runtime;
grant execute on function pharmacy.order_route_receives_here(),
  pharmacy.order_routes_here()
  to hid_pharmacy_runtime, hid_schema_test_runtime;
grant execute on function identity.admin_find_order_routes(text,text)
  to hid_identity_runtime;
revoke all on function ehr.order_route_receives_here(text),
  ehr.order_routes_here(text),
  lab.order_route_receives_here(),
  lab.order_routes_here(),
  pharmacy.order_route_receives_here(),
  pharmacy.order_routes_here(),
  identity.admin_find_order_routes(text,text)
  from public;

-- The late correction of an order accepted for the wrong person (0090, D17),
-- as that migration grants it (its section 9): the Lab and Pharmacy late
-- command and lookup to their runtimes and the schema test runtime; the
-- patient's list (0090 drops and creates it with three more columns, so the
-- grant above is given again) to the EHR runtime and the schema test
-- runtime; support's reports list and find (both dropped and created with
-- more columns) to the Identity runtime alone. The capability table, the two
-- helpers and the shared command and lookup are granted to no role.
grant execute on function lab.correct_wrong_patient_order_route(uuid,bigint,text,text,date,text,text,char),
  lab.find_correctable_order_routes(text)
  to hid_lab_runtime, hid_schema_test_runtime;
grant execute on function pharmacy.correct_wrong_patient_order_route(uuid,bigint,text,text,date,text,text,char),
  pharmacy.find_correctable_order_routes(text)
  to hid_pharmacy_runtime, hid_schema_test_runtime;
grant execute on function ehr.patient_list_order_routes()
  to hid_ehr_runtime, hid_schema_test_runtime;
grant execute on function identity.admin_list_wrong_patient_reports(text,uuid),
  identity.admin_find_order_routes(text,text)
  to hid_identity_runtime;
revoke all on function ehr.order_route_correctable_until(ehr.order_routes),
  ehr.order_route_correction_state(ehr.order_routes),
  ehr.correct_wrong_patient_order_route(text,uuid,bigint,text,text,date,text,text,char),
  ehr.find_correctable_order_routes(text,text),
  lab.correct_wrong_patient_order_route(uuid,bigint,text,text,date,text,text,char),
  lab.find_correctable_order_routes(text),
  pharmacy.correct_wrong_patient_order_route(uuid,bigint,text,text,date,text,text,char),
  pharmacy.find_correctable_order_routes(text),
  ehr.patient_list_order_routes(),
  identity.admin_list_wrong_patient_reports(text,uuid),
  identity.admin_find_order_routes(text,text)
  from public;
revoke all on ehr.order_route_correction_capabilities from public;

-- "We can't complete this order" (0091, D18), as that migration grants it
-- (its section 6): the Lab and Pharmacy wrappers to their runtimes and the
-- schema test runtime; support's counts of a facility's endings to the
-- Identity runtime alone. The endings table, its guard and the shared
-- command are granted to no role; the order summary keeps its ACL.
grant execute on function lab.cannot_complete_order_route(uuid,bigint,text,boolean,text,char)
  to hid_lab_runtime, hid_schema_test_runtime;
grant execute on function pharmacy.cannot_complete_order_route(uuid,bigint,text,text,char)
  to hid_pharmacy_runtime, hid_schema_test_runtime;
grant execute on function identity.admin_order_route_not_completed(uuid)
  to hid_identity_runtime;
revoke all on function ehr.cannot_complete_order_route(text,uuid,bigint,text,boolean,text,char),
  ehr.guard_order_route_unable_ending(),
  lab.cannot_complete_order_route(uuid,bigint,text,boolean,text,char),
  pharmacy.cannot_complete_order_route(uuid,bigint,text,text,char),
  identity.admin_order_route_not_completed(uuid)
  from public;
revoke all on ehr.order_route_unable_endings from public;

-- Public patient enrollment persists only encrypted pending evidence. Its
-- activation command performs the canonical account/patient writes atomically.
grant select, insert, update, delete on identity.public_patient_enrollments,
  identity.public_patient_enrollment_otps,
  identity.public_patient_enrollment_rates to hid_identity_runtime, hid_schema_test_runtime;
grant select on identity.patient_authoritative_profiles to hid_schema_test_runtime;
grant execute on function identity.public_patient_nin_already_bound(char),
  identity.public_patient_enrollment_ready(),
  identity.public_patient_contact_already_bound(text,char),
  identity.prune_expired_public_patient_enrollments(),
  identity.activate_public_patient_enrollment(uuid,char,text,text,text,text,char)
  to hid_identity_runtime, hid_schema_test_runtime;

-- Sign-up without a NIN (0092): its start and activation commands, and the
-- date of birth QoreID matched, recorded in the NIN binding's transaction.
grant execute on function identity.start_public_patient_signup(uuid,char,char,text,char,char,bytea,bytea,char,text),
  identity.activate_public_patient_signup(uuid,char,text,text,text,text,char),
  identity.record_my_verified_nin_date_of_birth(text,uuid,uuid,date)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function identity.start_public_patient_signup(uuid,char,char,text,char,char,bytea,bytea,char,text),
  identity.activate_public_patient_signup(uuid,char,text,text,text,text,char),
  identity.record_my_verified_nin_date_of_birth(text,uuid,uuid,date) from public;

-- Patient parity with hid-1.0 (0093), as that migration grants it (its
-- section 10): the patient lookup by Health ID, phone or account (sign-in,
-- recovery, reset emails), Google's patient email check and automatic link,
-- the security notices, the unread count and the access log, to the Identity
-- runtime and the schema test runtime. The two bodies 0093 replaces
-- (identity.activate_public_patient_signup, identity.close_own_consent_grant)
-- keep their grants above.
grant execute on function auth.find_patient_account(text,text),
  auth.patient_email_registered(text,char),
  auth.link_google_identity_by_verified_email(text,text,char),
  auth.record_account_security_notice(uuid,text),
  identity.count_my_unread_notifications(text,uuid),
  identity.patient_self_access_log(text,uuid,integer,timestamptz,bigint)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function auth.find_patient_account(text,text),
  auth.patient_email_registered(text,char),
  auth.link_google_identity_by_verified_email(text,text,char),
  auth.record_account_security_notice(uuid,text),
  identity.count_my_unread_notifications(text,uuid),
  identity.patient_self_access_log(text,uuid,integer,timestamptz,bigint) from public;

-- Patient parity with hid-1.0, the profile (0094), as that migration grants
-- it (its section 9): the patient's own contact, contact-change, profile
-- details and photo commands to the Identity runtime and the schema test
-- runtime; the patient's health-information command and SELECT on the table
-- (forced RLS: the patient-self or consented clinician read) to the EHR
-- runtime and the schema test runtime. The three Identity tables of 0094
-- get no grant (only these commands read and write them). The two functions
-- 0094 replaces (identity.patient_contact_lookup_ready and
-- auth.link_google_identity_to_patient_account) keep their grants above.
grant execute on function identity.patient_self_contact(text,uuid),
  identity.my_contact_change_credentials(text,uuid),
  identity.start_my_email_change(text,uuid,uuid,text,char,bytea,text,char,text,integer,integer,integer),
  identity.read_my_pending_email_change(text,uuid,uuid),
  identity.record_my_contact_change_delivery(text,uuid,uuid,text,text),
  identity.complete_my_email_change(text,uuid,uuid,char,text),
  identity.change_my_phone(text,uuid,uuid,char,char[],bytea,text,boolean),
  identity.read_my_profile_details(text,uuid),
  identity.save_my_profile_details(text,uuid,bigint,text,text),
  identity.set_my_profile_photo(text,uuid,bytea,text,char,integer,integer,integer,text),
  identity.read_my_profile_photo(text,uuid),
  identity.remove_my_profile_photo(text,uuid)
  to hid_identity_runtime, hid_schema_test_runtime;
grant select on ehr.patient_reported_health_profiles to hid_ehr_runtime, hid_schema_test_runtime;
grant execute on function ehr.save_my_reported_health_profile(bigint,text,text,text,text,text,text)
  to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function identity.patient_self_contact(text,uuid),
  identity.my_contact_change_credentials(text,uuid),
  identity.start_my_email_change(text,uuid,uuid,text,char,bytea,text,char,text,integer,integer,integer),
  identity.read_my_pending_email_change(text,uuid,uuid),
  identity.record_my_contact_change_delivery(text,uuid,uuid,text,text),
  identity.complete_my_email_change(text,uuid,uuid,char,text),
  identity.change_my_phone(text,uuid,uuid,char,char[],bytea,text,boolean),
  identity.read_my_profile_details(text,uuid),
  identity.save_my_profile_details(text,uuid,bigint,text,text),
  identity.set_my_profile_photo(text,uuid,bytea,text,char,integer,integer,integer,text),
  identity.read_my_profile_photo(text,uuid),
  identity.remove_my_profile_photo(text,uuid),
  ehr.save_my_reported_health_profile(bigint,text,text,text,text,text,text) from public;

-- Patient sharing (0095), as that migration grants them: the patient's
-- search, share and invitation commands, the staff "shared with you",
-- invitation list and accept, the invitation sweep and the records-opened
-- notice, claim and outcome to the Identity runtime and the schema test
-- runtime. Nothing to the EHR runtime; no grant on the three 0095 tables
-- (only these SECURITY DEFINER commands touch them); the internal helpers
-- (eligibility, role, staff actor, share writer, expiry, audit, the guard
-- trigger) are granted to no role. The replaced access history keeps its ACL.
grant execute on function identity.search_share_providers(text,uuid,text),
  identity.create_my_consent_share(text,uuid,uuid,text,text,text,text),
  identity.list_my_share_invitations(text,uuid),
  identity.create_my_share_invitation(text,uuid,text,text,text,text,text,text),
  identity.record_my_share_invitation_delivery(text,uuid,uuid,text,text,text),
  identity.cancel_my_share_invitation(text,uuid,uuid),
  identity.confirm_my_share_invitation(text,uuid,uuid),
  identity.list_shared_with_me(),
  identity.list_share_invitations_for_me(),
  identity.accept_share_invitation(uuid),
  identity.expire_share_invitations(integer),
  identity.note_record_access(uuid),
  identity.claim_record_access_alerts(text,integer,integer),
  identity.record_record_access_alert_outcome(uuid,text,text,text,text)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function identity.share_audit(text,text,uuid,uuid,uuid,uuid,text,text,text,uuid,text,jsonb),
  identity.share_provider_eligible(uuid),
  identity.share_provider_role(uuid),
  identity.share_staff_actor(),
  identity.write_patient_share(uuid,uuid,text,uuid,text,text,text,uuid,text,text),
  identity.close_expired_share_invitations(uuid,integer),
  identity.guard_share_invitation_mutation(),
  identity.search_share_providers(text,uuid,text),
  identity.create_my_consent_share(text,uuid,uuid,text,text,text,text),
  identity.list_my_share_invitations(text,uuid),
  identity.create_my_share_invitation(text,uuid,text,text,text,text,text,text),
  identity.record_my_share_invitation_delivery(text,uuid,uuid,text,text,text),
  identity.cancel_my_share_invitation(text,uuid,uuid),
  identity.confirm_my_share_invitation(text,uuid,uuid),
  identity.list_shared_with_me(),
  identity.list_share_invitations_for_me(),
  identity.accept_share_invitation(uuid),
  identity.expire_share_invitations(integer),
  identity.note_record_access(uuid),
  identity.claim_record_access_alerts(text,integer,integer),
  identity.record_record_access_alert_outcome(uuid,text,text,text,text) from public;

-- Delete my account (0096, main 0064), as that migration grants them: the
-- patient's status, request, confirm and cancel, the system finalizer and the
-- deletion emails' claim and outcome to the Identity runtime and the schema
-- test runtime. Nothing to the EHR runtime; no grant on the five 0096 tables
-- (only these SECURITY DEFINER commands touch them); the due check, the
-- retention evaluation, the completion, the audit helper and the two trigger
-- functions are granted to no role. The replaced current_patient_account and
-- patient_self_session keep their ACLs.
grant execute on function identity.my_account_deletion_status(text,uuid),
  identity.request_my_account_deletion(text,uuid,text),
  identity.confirm_my_account_deletion(text,uuid,uuid,text,text),
  identity.cancel_my_account_deletion(text,uuid,uuid),
  identity.finalize_due_patient_account_deletions(integer),
  identity.claim_account_deletion_notices(text,integer,integer),
  identity.record_account_deletion_notice_outcome(uuid,text,text,text,text)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function auth.protect_deleted_account(),
  platform.guard_legal_hold_mutation(),
  identity.patient_account_deletion_due(uuid),
  identity.account_deletion_audit(text,text,uuid,uuid,text,text,text,uuid,jsonb),
  platform.evaluate_patient_account_deletion(uuid,uuid),
  identity.complete_patient_account_deletion(uuid,text),
  identity.my_account_deletion_status(text,uuid),
  identity.request_my_account_deletion(text,uuid,text),
  identity.confirm_my_account_deletion(text,uuid,uuid,text,text),
  identity.cancel_my_account_deletion(text,uuid,uuid),
  identity.finalize_due_patient_account_deletions(integer),
  identity.claim_account_deletion_notices(text,integer,integer),
  identity.record_account_deletion_notice_outcome(uuid,text,text,text,text) from public;

-- Patient web push (0097, B6): the patient's subscribe, unsubscribe and list, and the sweeper's claim, outcome and
-- prune, to the Identity runtime and the schema test runtime. Nothing to the EHR or Notification runtimes; no grant
-- on notification.web_push_subscriptions (only these SECURITY DEFINER commands touch it); the audit, remove and
-- liveness helpers and the two trigger functions are granted to no role.
grant execute on function identity.subscribe_my_web_push(text,uuid,uuid,text,bytea,text,text,text),
  identity.unsubscribe_my_web_push(text,uuid,text),
  identity.list_my_web_push_subscriptions(text,uuid),
  identity.claim_web_push_deliveries(text,integer,integer,text),
  identity.record_web_push_outcome(uuid,text,text,integer,text),
  identity.prune_web_push_subscriptions(integer)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function identity.web_push_audit(text,text,uuid,uuid,text,text,uuid,jsonb),
  identity.web_push_remove(uuid,text,text,text,uuid),
  identity.web_push_sign_in_live(uuid,uuid,uuid,boolean),
  notification.remove_web_push_for_deleted_account(),
  notification.guard_web_push_subscription_mutation(),
  identity.subscribe_my_web_push(text,uuid,uuid,text,bytea,text,text,text),
  identity.unsubscribe_my_web_push(text,uuid,text),
  identity.list_my_web_push_subscriptions(text,uuid),
  identity.claim_web_push_deliveries(text,integer,integer,text),
  identity.record_web_push_outcome(uuid,text,text,integer,text),
  identity.prune_web_push_subscriptions(integer) from public;

-- Sealed demo tenant (0098): identity.patients' registration read calls the two member helpers as the reader, the
-- admin lists read them and the application marker, and Identity asks the emergency-contact check, so those four go
-- to the Identity runtime and the schema test runtime. Nothing to the EHR, Lab, Pharmacy or Notification runtimes; no
-- grant on identity.sealed_demo_members; the other helpers, the install and the seven trigger functions are granted
-- to no role.
grant execute on function identity.sealed_demo_ids(text),
  identity.sealed_demo_facility(uuid),
  identity.sealed_demo_application(uuid),
  identity.sealed_demo_contact_allowed(text,uuid,text,text,character)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function identity.sealed_demo_ids(text),
  identity.sealed_demo_facility(uuid),
  identity.sealed_demo_patient(uuid),
  identity.sealed_demo_account(uuid),
  identity.sealed_demo_recipient(text),
  identity.sealed_demo_application(uuid),
  identity.sealed_demo_contact_allowed(text,uuid,text,text,character),
  identity.sealed_demo_install(),
  identity.consent_grants_sealed_demo(),
  identity.staff_memberships_sealed_demo(),
  identity.account_roles_sealed_demo(),
  identity.patient_share_invitations_sealed_demo(),
  identity.patient_contact_changes_sealed_demo(),
  identity.qoreid_quota_counters_sealed_demo(),
  identity.patient_emergency_contacts_sealed_demo() from public;

-- Pharmacy acceptance source check (0100): pharmacy.validate_work_item, the
-- SECURITY DEFINER trigger function 0100 replaces (owner and ACL kept), is
-- granted to no role; a trigger needs no EXECUTE to fire.
revoke all on function pharmacy.validate_work_item() from public;

-- Pharmacy dispensing source check (0101): pharmacy.validate_dispensing, the
-- SECURITY DEFINER trigger function 0101 replaces (owner and ACL kept), is
-- granted to no role; a trigger needs no EXECUTE to fire.
revoke all on function pharmacy.validate_dispensing() from public;

-- Sealed demo story (0102): the seed and its two helpers are the applier's
-- alone and granted to no role; nothing new is called by a service.
revoke all on function identity.demo_story_context(text,uuid,uuid,text),
  identity.demo_story_lab_result(uuid,uuid,uuid,text,text,text,text,text,text),
  identity.demo_story_install(text) from public;

-- Platform organization applications (0103): 0103 replaces the bodies of
-- identity.organization_application_admin_account (owner only; the commands
-- below call it as its owner) and of the CAC-result, approve and reject
-- commands, which keep the Identity grants above. No grant changes.
revoke all on function identity.organization_application_admin_account(text) from public;

-- Records processing (0104): the patient's request list, recreated with its
-- purpose column, keeps the same signature and its grant to the Identity
-- runtime above. The access-request trigger function is granted to no role.
-- has_active_consent_grant keeps its grants above (0104 replaces its body);
-- the cover it calls (owner decision 34(1)) is read by Identity alone, to name
-- the direct-care grant that covered a records-processing check.
revoke all on function identity.access_requests_records_processing() from public;
revoke all on function identity.records_processing_direct_care_cover(uuid,text,uuid,uuid,text,timestamptz) from public;
grant execute on function identity.records_processing_direct_care_cover(uuid,text,uuid,uuid,text,timestamptz)
  to hid_identity_runtime;
-- Support chat Health ID check (0109): which given Health IDs are issued,
-- read by Identity's support route alone, for the support-api workload.
revoke all on function identity.support_health_id_matches(text[]) from public;
grant execute on function identity.support_health_id_matches(text[]) to hid_identity_runtime;
-- Document scanning (0105): the scanner's resolve and work-list commands are
-- granted to hid_document_scanner above and to no other role.
revoke all on function ehr.resolve_document_scan_target(text, text, text, text),
  ehr.list_documents_awaiting_scan(integer, integer, text) from public;

-- OCR page allowance (0107; 0106 before it changes no grant): the three
-- tables are granted to no runtime role (row-level security forced, the
-- owner's policy only); the OCR worker reads, records and pauses through its
-- three commands, claims through the fair claim and records AI usage; the OCR
-- API (hid_ocr_runtime, inherited by hid_ocr_api_runtime) and the Identity API
-- admin console read a facility's allowance and monthly usage; only the
-- Identity API sets a limit (platform super admin only, checked in the
-- command). The shared reckoning ocr.facility_page_allowance_state and the
-- replaced trigger function ocr.validate_job_write are granted to no role.
-- 0107 makes the same grants.
grant usage on schema ocr to hid_ocr_worker, hid_ocr_runtime, hid_identity_runtime;
grant execute on function ocr.worker_page_allowance(uuid,uuid),
  ocr.record_worker_pages(uuid,uuid,integer,text),
  ocr.pause_worker_job_for_allowance(uuid,uuid,text),
  ocr.claim_worker_job_fair(text,integer,integer),
  ocr.record_worker_ai_usage(uuid,uuid,text,integer,bigint,bigint,bigint,bigint,text) to hid_ocr_worker;
grant execute on function ocr.facility_page_allowance(uuid), ocr.facility_ocr_usage(uuid,date)
  to hid_ocr_runtime, hid_identity_runtime;
grant execute on function ocr.set_facility_page_limit(uuid,integer,text) to hid_identity_runtime;
revoke all on function ocr.facility_page_allowance_state(uuid),
  ocr.worker_page_allowance(uuid,uuid),
  ocr.record_worker_pages(uuid,uuid,integer,text),
  ocr.pause_worker_job_for_allowance(uuid,uuid,text),
  ocr.facility_page_allowance(uuid),
  ocr.set_facility_page_limit(uuid,integer,text),
  ocr.claim_worker_job_fair(text,integer,integer),
  ocr.record_worker_ai_usage(uuid,uuid,text,integer,bigint,bigint,bigint,bigint,text),
  ocr.facility_ocr_usage(uuid,date) from public;
revoke all on ocr.facility_page_limits, ocr.page_usage, ocr.ai_usage from public;
-- Outreach campaign registration (0110): outreach.validate_registration_
-- campaign_write, the SECURITY DEFINER trigger function 0110 replaces (owner
-- and ACL kept), is granted to no role; a trigger needs no EXECUTE to fire.
-- No grant changes: the Outreach runtime still has no UPDATE on
-- outreach.campaign_members, so it can neither update nor lock a membership.
revoke all on function outreach.validate_registration_campaign_write() from public;
-- Outreach organisers (0115), as that migration grants them: the public
-- sign-up, the signed-in "Start an outreach group", outreach invitations and
-- support's organiser commands to the Identity runtime; the consent rows, the
-- organiser status and the support/retention run check (which the outreach
-- policies call as the querying role) to the Outreach runtime. Everything
-- else 0115 adds is owner-only.
revoke all on function
  identity.outreach_organiser_terms_version(), identity.outreach_group_name_allowed(text),
  identity.outreach_text_valid(text,integer,integer), identity.outreach_email_valid(text),
  outreach.privileged_run_active(text), outreach.begin_privileged_run(text), outreach.end_privileged_run(),
  outreach.organiser_tenant_state(uuid), outreach.organiser_status(),
  identity.outreach_signup_context(), identity.outreach_email_registered(text),
  identity.outreach_patient_login(text),
  identity.start_outreach_organiser_signup(uuid,char,text,text,text,text,text,char,bytea,text,char,char),
  identity.resend_outreach_organiser_signup_code(uuid,char,char),
  identity.verify_outreach_organiser_email(uuid,char,char),
  identity.activate_outreach_organiser(uuid,char,text,text),
  identity.activate_outreach_organiser_for_account(text,text,text,text,char,bytea,text),
  identity.create_outreach_invitation(uuid,text,text,char), identity.revoke_outreach_invitation(uuid),
  identity.record_outreach_invitation_delivery(uuid,text),
  identity.list_outreach_team(), identity.preview_outreach_invitation(uuid,char),
  identity.accept_outreach_invitation_with_password(uuid,char,text),
  identity.accept_outreach_invitation_for_account(uuid,char),
  identity.admin_list_outreach_organisers(text),
  identity.admin_suspend_outreach_organiser(uuid,bigint,text),
  identity.admin_close_outreach_campaign(uuid,bigint,text),
  identity.admin_appoint_outreach_campaign_admin(uuid,uuid,text),
  identity.enforce_outreach_tenant_roles(), outreach.enforce_organiser_tenant_rules(),
  outreach.validate_registration_consent(), outreach.require_registration_consent(),
  identity.create_outreach_group(uuid,uuid,text,text,text,char,bytea,text,text,text,uuid,boolean),
  identity.outreach_organiser_actor(), identity.outreach_invitation_for_link(uuid,char),
  identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text),
  identity.outreach_support_actor(boolean), identity.outreach_support_audit(uuid,uuid,uuid,text,text,text,text,jsonb)
  from public;
revoke all on identity.outreach_organisations, identity.outreach_organiser_signups, identity.outreach_invitations,
  outreach.privileged_runs, outreach.registration_consents from public;
grant execute on function
  identity.start_outreach_organiser_signup(uuid,char,text,text,text,text,text,char,bytea,text,char,char),
  identity.resend_outreach_organiser_signup_code(uuid,char,char),
  identity.verify_outreach_organiser_email(uuid,char,char),
  identity.activate_outreach_organiser(uuid,char,text,text),
  identity.activate_outreach_organiser_for_account(text,text,text,text,char,bytea,text),
  identity.create_outreach_invitation(uuid,text,text,char), identity.revoke_outreach_invitation(uuid),
  identity.record_outreach_invitation_delivery(uuid,text),
  identity.list_outreach_team(), identity.preview_outreach_invitation(uuid,char),
  identity.accept_outreach_invitation_with_password(uuid,char,text),
  identity.accept_outreach_invitation_for_account(uuid,char),
  identity.admin_list_outreach_organisers(text),
  identity.admin_suspend_outreach_organiser(uuid,bigint,text),
  identity.admin_close_outreach_campaign(uuid,bigint,text),
  identity.admin_appoint_outreach_campaign_admin(uuid,uuid,text)
  to hid_identity_runtime;
grant select, insert on outreach.registration_consents to hid_outreach_runtime;
grant execute on function outreach.privileged_run_active(text), outreach.organiser_status() to hid_outreach_runtime;
grant execute on function outreach.privileged_run_active(text) to hid_schema_test_runtime;
-- Outreach retention (0116): the sweeper, and support's search and redaction on
-- request, to the Identity runtime only, never the Outreach runtime.
revoke all on function outreach.stamp_campaign_closed_at(), outreach.registration_retain_until(outreach.campaigns),
  outreach.guard_command_idempotency_mutation(), outreach.redact_registration_case(uuid,text,text,uuid),
  identity.sweep_expired_outreach_registrations(integer), identity.admin_redact_outreach_registration(uuid,text),
  identity.admin_find_outreach_registrations(uuid,text,text), outreach.registration_phone_key(text)
  from public;
revoke all on outreach.registration_redactions from public;
grant execute on function identity.sweep_expired_outreach_registrations(integer),
  identity.admin_redact_outreach_registration(uuid,text), identity.admin_find_outreach_registrations(uuid,text,text)
  to hid_identity_runtime;

-- OCR source deletion after 7 days (0112): the OCR worker lists the
-- documents due, counts them (due, and overdue), claims each one
-- (source_deleting) before deleting every S3 version of its source, then
-- purges the document's OCR content. The shared reckoning
-- ocr.source_deletion_due and the three replaced trigger functions are
-- granted to no role. 0112 makes the same grants.
grant usage on schema ocr to hid_ocr_worker;
grant execute on function ocr.list_worker_source_deletions(integer),
  ocr.worker_source_deletion_backlog(),
  ocr.claim_worker_source_deletion(uuid,text),
  ocr.purge_worker_source_document(uuid,integer,text) to hid_ocr_worker;
revoke all on function ocr.source_deletion_due(uuid),
  ocr.list_worker_source_deletions(integer),
  ocr.worker_source_deletion_backlog(),
  ocr.claim_worker_source_deletion(uuid,text),
  ocr.purge_worker_source_document(uuid,integer,text) from public;
-- Records processing, draft publication (0113, owner decision of 2026-11-11):
-- the dedicated records-processing write grant check is called by the OCR API
-- (hid_ocr_runtime, inherited by hid_ocr_api_runtime; it needs USAGE on the
-- identity schema for that one function, and no identity table privilege)
-- and the EHR API; the "Imported paper records" encounter is found or created
-- by the EHR API alone (SECURITY INVOKER, under its row-level security). The
-- patient-self policy on ehr.encounters calls the signed-note test, so the
-- two roles that read encounters (as for ehr.patient_self_context above) may
-- execute it. The flag, draft-guard and publication-basis trigger functions
-- are granted to no role. 0113 makes the same grants.
grant usage on schema identity to hid_ocr_runtime;
grant execute on function identity.records_processing_write_grant(uuid,text,uuid,uuid)
  to hid_ocr_runtime, hid_ehr_runtime;
grant execute on function ehr.imported_paper_records_encounter(uuid) to hid_ehr_runtime;
grant execute on function ehr.imported_paper_records_signed(uuid,uuid,uuid) to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function identity.records_processing_write_grant(uuid,text,uuid,uuid),
  ehr.imported_paper_records_encounter(uuid), ehr.encounters_imported_paper_records_fixed(),
  ehr.imported_paper_records_signed(uuid,uuid,uuid), ehr.records_processing_draft_guard(),
  ocr.publications_basis_fixed() from public;

-- Google onboarding capabilities are accountless and only the Identity API
-- may use their narrow commands. Runtime roles never read provider subjects.
grant execute on function auth.create_google_onboarding_capability(uuid,char,text),
  auth.google_onboarding_capability_status(uuid,char),
  auth.bind_google_onboarding_capability(uuid,char,uuid,char),
  auth.google_onboarding_enrollment_requirement(uuid,char),
  auth.consume_google_onboarding_capability(uuid,char,uuid,uuid),
  auth.link_google_identity_to_patient_account(uuid,text)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function auth.create_google_onboarding_capability(uuid,char,text),
  auth.google_onboarding_capability_status(uuid,char),
  auth.bind_google_onboarding_capability(uuid,char,uuid,char),
  auth.google_onboarding_enrollment_requirement(uuid,char),
  auth.consume_google_onboarding_capability(uuid,char,uuid,uuid),
  auth.link_google_identity_to_patient_account(uuid,text)
  from public;

grant select on ehr.imported_medical_records, ehr.imported_medical_record_versions,
  ehr.imported_medical_record_files to hid_ehr_runtime, hid_schema_test_runtime;
grant execute on function ehr.imported_record_read_context(uuid)
  to hid_ehr_runtime, hid_schema_test_runtime;

grant select on ehr.imported_patient_health_profiles, ehr.imported_attachment_bindings,
  ehr.imported_attachment_scan_events to hid_ehr_runtime, hid_schema_test_runtime;
grant execute on function identity.list_my_imported_notifications(integer,integer),
  identity.mark_my_imported_notification_read(uuid), platform.admin_imported_customer_configuration()
  to hid_identity_runtime, hid_schema_test_runtime;
-- Saved chat text is accessible only through EHR's patient self context.
grant select, insert, update on ehr.patient_chat_state to hid_ehr_runtime;
grant select, insert, delete on ehr.patient_chat_messages to hid_ehr_runtime;
grant select,insert,delete on ehr.patient_evidence_chunks to hid_ehr_runtime;
grant select,insert,update on ehr.patient_attachment_extractions to hid_ehr_runtime;
grant select,insert,update on ehr.patient_document_extractions to hid_ehr_runtime;
grant usage on schema ehr to hid_lab_runtime;
grant execute on function ehr.patient_self_context(uuid),lab.patient_self_context(uuid) to hid_lab_runtime;
grant execute on function lab.patient_self_context(uuid) to hid_schema_test_runtime;

-- Staff conversation storage is isolated from patient-self chat.
grant execute on function ehr.staff_chat_context(uuid,uuid,uuid,uuid) to hid_ehr_runtime;
grant select,insert,update on ehr.staff_chat_state to hid_ehr_runtime;
grant select,insert,delete on ehr.staff_chat_messages,ehr.staff_evidence_chunks to hid_ehr_runtime;
grant select,insert,update on ehr.staff_attachment_extractions,ehr.staff_document_extractions to hid_ehr_runtime;

-- Sign-up fields (0114), as that migration grants them: the states list, the
-- desk's case contact (forced RLS: the case's facility, written by the desk
-- member who created the case) and the facility-held patient contact (forced
-- RLS: the case's facility, staff with identity.registration.write or
-- .approve, a copy of the case's own contact), select and insert only (their
-- only change is the owner's erasure),
-- facility sign-up's 11-argument code command and the facility
-- administrator's profile read and save, to the Identity runtime and the
-- schema test runtime. identity.facility_profiles and the helpers
-- (department codes, the JSON reader, the guards, the activation copy
-- trigger) are granted to no role. 0086's 7-argument code command keeps its
-- grant above.
grant select on identity.nigeria_states to hid_identity_runtime, hid_schema_test_runtime;
grant select, insert on identity.registration_case_contacts to hid_identity_runtime, hid_schema_test_runtime;
grant select, insert on identity.patient_facility_contacts to hid_identity_runtime, hid_schema_test_runtime;
grant execute on function
  identity.begin_self_service_provider_enrollment(text,text,text,uuid,char,text,text,jsonb,text,bytea,text),
  identity.read_facility_profile(),
  identity.set_facility_profile(bigint,jsonb,text,char)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function identity.facility_department_codes(),
  identity.facility_departments_valid(text[]),
  identity.facility_profile_editable_fields(),
  identity.facility_profile_from_json(jsonb),
  identity.facility_profile_json(identity.facility_profiles),
  identity.guard_facility_profile_mutation(),
  identity.guard_facility_contact_erasure(),
  identity.assert_facility_contact_eraser(),
  identity.erase_patient_facility_contacts(uuid, text),
  identity.erase_registration_case_contact(uuid, text),
  identity.erase_facility_contacts_on_account_deletion(),
  identity.copy_signup_profile_to_facility(),
  identity.begin_self_service_provider_enrollment(text,text,text,uuid,char,text,text,jsonb,text,bytea,text),
  identity.read_facility_profile(),
  identity.set_facility_profile(bigint,jsonb,text,char) from public;
revoke all on identity.facility_profiles, identity.nigeria_states, identity.registration_case_contacts,
  identity.patient_facility_contacts from public;

-- Outreach screening (0118), as that migration grants it: the Outreach
-- runtime reads, records and updates a registration's screening (no delete:
-- only a retention or support redaction deletes it, as the owner). The
-- validation and redaction trigger functions are granted to no role.
grant select, insert, update on outreach.registration_screenings to hid_outreach_runtime;
revoke all on outreach.registration_screenings from public;
revoke all on function outreach.validate_registration_screening(), outreach.registration_case_area_guard(),
  outreach.registration_case_screening_redact() from public;

-- Allergies a facility records and allergy-warning acknowledgements (0117),
-- as that migration grants them (its section 4). Forced RLS on both tables;
-- no DELETE (rows are never deleted).
grant select, insert, update on ehr.recorded_allergies to hid_ehr_runtime, hid_schema_test_runtime;
grant select, insert on ehr.prescription_allergy_acknowledgements to hid_ehr_runtime, hid_schema_test_runtime;

-- Assisted Health ID at an outreach (0119), as that migration grants it: the
-- Identity runtime's registration read, code start, delivery failure, open
-- code and confirmation; the Outreach runtime's read of the Health IDs created
-- for registrations it can see. The two tables, the eligibility check and the
-- immutability trigger are granted to no role.
grant execute on function identity.outreach_health_id_registration(uuid),
  identity.outreach_health_id_start(uuid,uuid,text,char,bytea,char,text,char,text,integer,integer),
  identity.outreach_health_id_delivery_failed(uuid), identity.outreach_health_id_open_challenge(uuid),
  identity.outreach_health_id_confirm(uuid,uuid,char,text,text)
  to hid_identity_runtime, hid_schema_test_runtime;
grant execute on function identity.outreach_registration_health_ids_for(uuid[])
  to hid_outreach_runtime, hid_schema_test_runtime;
revoke all on identity.outreach_health_id_challenges, identity.outreach_registration_health_ids from public;
revoke all on function identity.outreach_registration_health_ids_immutable(), identity.outreach_health_id_eligible(uuid),
  identity.outreach_health_id_scrub_challenges(integer), identity.outreach_health_id_redacted_case()
  from public;

-- Health IDs created at outreach with no contact (0120), as that migration
-- grants them: the Identity runtime's creation and counts; the Outreach
-- runtime's read (replaced by 0120 to add created_via). The claim codes and
-- the claim scrub (function and redaction trigger) are granted to no role.
grant execute on function identity.outreach_health_id_create_unclaimed(uuid,text,bytea,char,text,char,text,text),
  identity.outreach_health_id_counts()
  to hid_identity_runtime, hid_schema_test_runtime;
grant execute on function identity.outreach_registration_health_ids_for(uuid[])
  to hid_outreach_runtime, hid_schema_test_runtime;
revoke all on identity.outreach_health_id_claims from public;
revoke all on function identity.outreach_health_id_scrub_claims(integer),
  identity.outreach_health_id_claim_redacted_case() from public;

-- Sealed QA tenant (0123): identity.patients' registration read calls the two QA member helpers as the reader, so
-- those two go to the Identity runtime and the schema test runtime (the emergency-contact check Identity asks is
-- 0098's, already granted above). Nothing to the EHR, Lab, Pharmacy or Notification runtimes; no grant on
-- identity.sealed_qa_members; the other helpers, the install, the demo patient logins' move and the trigger
-- functions are granted to no role.
grant execute on function identity.sealed_qa_ids(text),
  identity.sealed_qa_facility(uuid)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function identity.sealed_qa_ids(text),
  identity.sealed_qa_facility(uuid),
  identity.sealed_qa_patient(uuid),
  identity.sealed_qa_account(uuid),
  identity.sealed_qa_recipient(text),
  identity.sealed_qa_install(),
  identity.sealed_qa_members_not_demo(),
  identity.demo_members_never_qa(),
  identity.consent_grants_sealed_qa(),
  identity.staff_memberships_sealed_qa(),
  identity.account_roles_sealed_qa(),
  identity.patient_share_invitations_sealed_qa(),
  identity.patient_contact_changes_sealed_qa(),
  identity.qoreid_quota_counters_sealed_qa(),
  identity.patient_emergency_contacts_sealed_qa(),
  identity.outreach_organisations_sealed_qa(),
  identity.outreach_invitations_sealed_qa(),
  identity.demo_patient_logins_move() from public;

-- Patient details on this facility's own lab and pharmacy work (0124), as
-- that migration grants them (its section 2): the Lab reader to the Lab
-- runtime and the Pharmacy reader to the Pharmacy runtime, each also to the
-- schema test runtime; nothing to the EHR, Identity, OCR, Outreach or
-- Notification runtimes, and no table privilege to anyone (both read
-- identity.patients as its owner).
grant execute on function lab.work_item_patient_cards(uuid[]) to hid_lab_runtime, hid_schema_test_runtime;
grant execute on function pharmacy.work_item_patient_cards(uuid[]) to hid_pharmacy_runtime, hid_schema_test_runtime;
revoke all on function lab.work_item_patient_cards(uuid[]), pharmacy.work_item_patient_cards(uuid[]) from public;

-- Prescription strength, form, duration, quantity and priority for the
-- pharmacy (0125), as that migration grants them (its section 2): the
-- Pharmacy reader to the Pharmacy runtime and the schema test runtime;
-- nothing to the EHR, Lab, Identity, OCR, Outreach or Notification runtimes
-- (it reads pharmacy.work_items and ehr.record_versions as its owner). The
-- seven new ehr.prescriptions columns need no grant: the EHR runtime's
-- privileges on that table above are table-wide.
grant execute on function pharmacy.work_item_prescription_details(uuid[]) to hid_pharmacy_runtime, hid_schema_test_runtime;
revoke all on function pharmacy.work_item_prescription_details(uuid[]) from public;

-- The kinds and active products of an organisation for the staff sign-in gate (0126, owner decisions Q90 and Q91):
-- the Identity runtime's staff context reads them once per membership, as it reads
-- identity.organization_self_service_state. To the Identity runtime alone; nothing to any other runtime; no grant on
-- the application, product or organisation tables.
grant execute on function identity.organization_staff_kinds(uuid) to hid_identity_runtime;
revoke all on function identity.organization_staff_kinds(uuid) from public;

-- Single sign-on on auth., the product side (0127, hid-system#142's 0102,
-- ADR-070), exactly as 0127 grants it. The Identity runtime records a sign-in's single sign-on
-- provenance with the sign-in, and reads it for back-channel logout and the
-- patient recent-sign-in check; the 0127 guard admits only the root session
-- of a staff or patient sign-in of the client's kind and refuses any change,
-- so neither UPDATE nor DELETE is granted. It records spent sign-in
-- transactions and logout tokens, by digest, and removes those past their
-- acceptance. No other service reads either table. The guard runs as the
-- invoker and reads only auth.sessions, which this runtime already reads.
grant select, insert on auth.session_single_sign_on to hid_identity_runtime;
grant select, insert, delete on auth.sso_spent_tokens to hid_identity_runtime;
revoke all on function auth.guard_session_single_sign_on_change() from public;

-- Registration at the front desk without a NIN (0130, ID-2, owner Q106 of
-- 18 November 2026), exactly as 0130 grants it: the desk command and the
-- approver command to the Identity runtime alone. No runtime role has any
-- privilege on identity.no_nin_case_writes or
-- identity.desk_registration_phone_lookups (both are written and read only by
-- the two commands as their owner), and no new table privilege is granted.
grant execute on function identity.register_patient_without_nin(uuid, text, text, date, text, text, text, bytea, bytea, text, text, text, text, text),
  identity.review_patient_without_nin(uuid, bigint, text, uuid, text, text, text, text) to hid_identity_runtime;
revoke all on function identity.register_patient_without_nin(uuid, text, text, date, text, text, text, bytea, bytea, text, text, text, text, text),
  identity.review_patient_without_nin(uuid, bigint, text, uuid, text, text, text, text),
  identity.forget_desk_registration_phone_lookup() from public;
revoke all on identity.no_nin_case_writes, identity.desk_registration_phone_lookups from public;

-- Opening this facility's own patient without a PIN (0131, ID-4, owner Q101
-- of 18 November 2026), exactly as 0131 grants it: the command to the
-- Identity runtime alone. identity.own_facility_basis is the command's (and
-- a later search's) helper and is granted to no runtime role.
grant execute on function identity.open_own_facility_patient(text, uuid) to hid_identity_runtime;
revoke all on function identity.open_own_facility_patient(text, uuid), identity.own_facility_basis(uuid, uuid) from public;

-- Staff patient search (0132, ID-3a and ID-3b, owner decisions of 18
-- November 2026), exactly as 0132 grants it: the search and the matchRef
-- resolver to the Identity runtime alone. No runtime role has any privilege
-- on identity.patient_search_refs (only the two functions read and write it,
-- as its owner).
grant execute on function identity.staff_patient_search(text, text, text, date, text, text[], text, text),
  identity.resolve_patient_search_ref(text, text),
  identity.activate_break_glass_by_match_ref(text, text, integer) to hid_identity_runtime;
revoke all on function identity.staff_patient_search(text, text, text, date, text, text[], text, text),
  identity.resolve_patient_search_ref(text, text),
  identity.activate_break_glass_by_match_ref(text, text, integer) from public;
revoke all on identity.patient_search_refs from public;

-- The waiting list (0135, EHR-C7, owner decisions of 18 November 2026),
-- exactly as 0135 grants it: check-in, the list and the stage and assignee
-- change to the EHR runtime alone. No runtime role has any privilege on
-- ehr.visit_queue (only these functions read and write it, as its owner),
-- and the card helper is executed by no role.
grant execute on function ehr.visit_queue_check_in(text, uuid),
  ehr.visit_queue_list(boolean),
  ehr.visit_queue_update(uuid, bigint, text, smallint, boolean, uuid, boolean) to hid_ehr_runtime;
revoke all on function ehr.visit_queue_check_in(text, uuid),
  ehr.visit_queue_list(boolean),
  ehr.visit_queue_update(uuid, bigint, text, smallint, boolean, uuid, boolean),
  ehr.visit_queue_cards(uuid[], uuid, uuid, uuid) from public;
revoke all on ehr.visit_queue from public;

-- QoreID NIN checks asked once per NIN (0137, Q109), exactly as 0137 grants
-- them: the Identity runtime begins a check (the stored answer, a wait, a hold
-- or the lease to ask QoreID), records its outcome as the lease holder, keeps a
-- stored record it used at least 30 days from that use (Q115), and its
-- patient lifecycle sweeper erases expired rows and the answers for a NIN whose
-- patient's login was deleted; also the schema test runtime. Nothing to any
-- other runtime; no grant on identity.qoreid_nin_checks or on the erasure test,
-- which the commands call as their owner.
grant execute on function identity.begin_qoreid_nin_check(char, char, boolean, text, uuid, integer),
  identity.finish_qoreid_nin_check(char, uuid, text, char, boolean, bytea, text, integer),
  identity.keep_qoreid_nin_record(char, text),
  identity.prune_qoreid_nin_checks(integer) to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function identity.begin_qoreid_nin_check(char, char, boolean, text, uuid, integer),
  identity.finish_qoreid_nin_check(char, uuid, text, char, boolean, bytea, text, integer),
  identity.keep_qoreid_nin_record(char, text),
  identity.prune_qoreid_nin_checks(integer), identity.qoreid_nin_check_erased(char),
  identity.qoreid_nin_record_used(char, text) from public;
revoke all on identity.qoreid_nin_checks from public;

-- This facility's own pharmacy and lab work (0133, ORD-2, owner decisions of
-- 18 and 19 November 2026), exactly as 0133 grants it: the send, its staffed
-- test and the withdrawal to the EHR runtime; the session's half of the
-- own-work test to the Lab and Pharmacy runtimes, and each kind's row's half
-- to that kind's runtime only (the own-work policies of the work items and
-- their chain call them, with the querying role's privileges, as 0086's
-- context_allows): identity.pharmacy_work_patient_allows to the Pharmacy
-- runtime, identity.lab_work_patient_allows to the Lab runtime; the own-work
-- access check and the list's states to their runtimes, and the withdrawn
-- items reader (D14) to the Pharmacy runtime; each also to the schema test
-- runtime. The helpers identity.facility_work_member_allows and
-- pharmacy.own_work_source_prescription, and the trigger functions
-- ehr.own_pharmacy_send_withdrawn_on_change (the withdrawal),
-- pharmacy.claim_prescription_work_item,
-- pharmacy.claim_prescription_dispensing and pharmacy.refuse_claim_key_change
-- (D14's claims and their key) and identity.list_own_work_patient (D15's
-- list), are executed by no role: the
-- functions and the triggers that call them run them as their owner. No role
-- has any privilege on pharmacy.own_prescription_sends,
-- pharmacy.prescription_item_claims or identity.own_work_patients.
grant execute on function ehr.send_prescription_to_own_pharmacy(uuid, bigint),
  ehr.withdraw_own_pharmacy_send(uuid), ehr.own_pharmacy_staffed() to hid_ehr_runtime, hid_schema_test_runtime;
grant execute on function identity.facility_work_session_membership(text),
  identity.pharmacy_work_patient_allows(uuid, uuid, uuid, text),
  pharmacy.own_work_access_for(text, uuid, text),
  pharmacy.own_work_item_states(uuid[]),
  pharmacy.own_withdrawn_work_items() to hid_pharmacy_runtime, hid_schema_test_runtime;
grant execute on function identity.facility_work_session_membership(text),
  identity.lab_work_patient_allows(uuid, uuid, uuid, text),
  lab.own_work_access_for(text, uuid, text),
  lab.own_work_item_bases(uuid[]) to hid_lab_runtime, hid_schema_test_runtime;
revoke all on function identity.facility_work_member_allows(text, uuid, uuid, text),
  identity.facility_work_session_membership(text),
  identity.pharmacy_work_patient_allows(uuid, uuid, uuid, text),
  identity.lab_work_patient_allows(uuid, uuid, uuid, text),
  pharmacy.own_work_source_prescription(uuid, uuid, uuid),
  ehr.send_prescription_to_own_pharmacy(uuid, bigint),
  ehr.withdraw_own_pharmacy_send(uuid),
  pharmacy.own_work_access_for(text, uuid, text),
  pharmacy.own_work_item_states(uuid[]),
  pharmacy.own_withdrawn_work_items(),
  lab.own_work_access_for(text, uuid, text),
  lab.own_work_item_bases(uuid[]),
  ehr.own_pharmacy_send_withdrawn_on_change(),
  ehr.own_pharmacy_staffed(),
  pharmacy.claim_prescription_work_item(),
  pharmacy.claim_prescription_dispensing(),
  pharmacy.refuse_claim_key_change(),
  identity.list_own_work_patient() from public;
revoke all on pharmacy.own_prescription_sends, pharmacy.prescription_item_claims, identity.own_work_patients from public;

-- The sealed QA tenant's pharmacist and lab scientist at QA Hospital (0134):
-- its install is the owner's alone.
revoke all on function identity.sealed_qa_hospital_work_staff_install() from public;

-- A NIN verified later and linked at this facility's desk (0138, ID-6),
-- exactly as 0138 grants: the precheck and the link to the Identity and
-- schema test runtimes, no other; no grant on identity.patient_nin_links.
grant execute on function identity.patient_nin_link_precheck(uuid, char, text, char),
  identity.link_patient_nin(uuid, uuid, char, bytea, text, char, text, boolean, text, char)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function identity.patient_nin_link_precheck(uuid, char, text, char),
  identity.link_patient_nin(uuid, uuid, char, bytea, text, char, text, boolean, text, char) from public;
revoke all on identity.patient_nin_links from public;

-- Adding or removing one staff role (0139, SX-4, owner decision Q129 A),
-- exactly as 0139 grants them: the administrator's and support's commands
-- and the two licence reads, to the Identity runtime alone. The helpers they
-- call run only inside them, as their owner.
grant execute on function
  identity.add_facility_staff_role(uuid,bigint,text,text,text,text,text,text,character),
  identity.remove_facility_staff_role(uuid,bigint,text,text),
  identity.admin_add_facility_staff_role(uuid,uuid,bigint,text,text,text,text,text,text,character),
  identity.admin_remove_facility_staff_role(uuid,uuid,bigint,text,text,text,character),
  identity.list_facility_staff_licences(),
  identity.admin_list_facility_staff_licences(uuid) to hid_identity_runtime;
revoke all on function
  identity.add_facility_staff_role(uuid,bigint,text,text,text,text,text,text,character),
  identity.remove_facility_staff_role(uuid,bigint,text,text),
  identity.admin_add_facility_staff_role(uuid,uuid,bigint,text,text,text,text,text,text,character),
  identity.admin_remove_facility_staff_role(uuid,uuid,bigint,text,text,text,character),
  identity.list_facility_staff_licences(),
  identity.admin_list_facility_staff_licences(uuid),
  identity.staff_role_change_roles(uuid),
  identity.staff_role_change_member(uuid,uuid,uuid,boolean),
  identity.staff_role_change_apply(identity.staff_facility_memberships,bigint,text,text,text,text,text,text,uuid,uuid,text),
  identity.staff_role_licences(uuid) from public;

-- The open patient a staff sign-in keeps across a reload (0140, SX-8),
-- exactly as 0140 grants: the Identity runtime only.
grant select, insert, update, delete on auth.session_open_patient to hid_identity_runtime;
revoke all on function auth.guard_session_open_patient_change() from public;
revoke all on function auth.session_open_patient_target_exists(uuid) from public;
grant execute on function auth.session_open_patient_target_exists(uuid) to hid_identity_runtime;

-- Consultation drafts (0141, EHR-C6, owner decision Q126 A), exactly as 0141
-- grants them: the table under its author-only policies (no DELETE: discard
-- is ehr.discard_consultation_draft), the author check the policies call,
-- the author's list, the sweeper, discard and the on-demand expiry, to the
-- EHR runtime alone. The table's owner policies are the owner's; no runtime
-- role is a member of the owner. The session helper and the legal-hold check
-- are run only by 0141's own functions (the hold check is platform.legal_holds'
-- owner's, with EXECUTE for 0141's owner alone).
grant select, insert, update on ehr.consultation_drafts to hid_ehr_runtime;
revoke delete on ehr.consultation_drafts from hid_ehr_runtime;
grant execute on function ehr.list_my_consultation_drafts(), ehr.sweep_consultation_drafts(integer),
  ehr.is_consultation_draft_author(uuid, uuid, uuid), ehr.discard_consultation_draft(uuid, uuid),
  ehr.expire_my_consultation_draft(uuid, uuid) to hid_ehr_runtime;
revoke all on ehr.consultation_drafts from public;
revoke all on function ehr.list_my_consultation_drafts(), ehr.sweep_consultation_drafts(integer),
  ehr.is_consultation_draft_author(uuid, uuid, uuid), ehr.guard_consultation_draft(),
  ehr.discard_consultation_draft(uuid, uuid), ehr.expire_my_consultation_draft(uuid, uuid),
  ehr.consultation_draft_session(), ehr.consultation_draft_held(uuid, uuid) from public;

-- "Ordered by me" (0143, MY-1), exactly as 0143 grants it: the list to the EHR
-- runtime alone. The order tables' counting policies are the owner's; no
-- runtime role is a member of the owner.
grant execute on function ehr.list_my_orders(text[], boolean, date, timestamptz, text, uuid, integer) to hid_ehr_runtime;
revoke all on function ehr.list_my_orders(text[], boolean, date, timestamptz, text, uuid, integer) from public;
-- Its counting marker: the table is the owner's only; the marker check is run
-- by every role that reads the order tables (their policies call it).
revoke all on ehr.my_orders_scans from public;
grant execute on function ehr.my_orders_scan_open() to public;

-- Unknown patient records (0145, ID-7), exactly as 0145 grants them: the
-- six commands and reads and the record kind to the Identity runtime, the waiting list's record
-- kinds to the EHR runtime; the record table, its cancel-check marker table
-- and the helpers are the owner's. The cancel check's marker test is run by
-- every role that reads the clinical tables (their policies call it).
grant execute on function
  identity.create_unknown_patient(uuid, text, text, integer, text, bytea, text, text, text),
  identity.list_unknown_patients(text, integer, timestamp with time zone, uuid),
  identity.read_unknown_patient(uuid),
  identity.identify_unknown_patient(uuid, bigint, text, text, date, text, text, bytea, bytea, text, text, text),
  identity.decide_unknown_patient(uuid, text, bigint, text, text, text),
  identity.review_unknown_patient(uuid), identity.patient_record_kind(uuid) to hid_identity_runtime;
grant execute on function ehr.visit_queue_record_kinds(uuid[]) to hid_ehr_runtime;
grant execute on function ehr.unknown_patient_cancel_scan_open() to public;
revoke all on identity.unknown_patients, ehr.unknown_patient_cancel_scans from public;
revoke all on function
  identity.create_unknown_patient(uuid, text, text, integer, text, bytea, text, text, text),
  identity.list_unknown_patients(text, integer, timestamp with time zone, uuid),
  identity.read_unknown_patient(uuid),
  identity.identify_unknown_patient(uuid, bigint, text, text, date, text, text, bytea, bytea, text, text, text),
  identity.decide_unknown_patient(uuid, text, bigint, text, text, text),
  identity.review_unknown_patient(uuid), identity.patient_record_kind(uuid),
  ehr.visit_queue_record_kinds(uuid[]),
  identity.unknown_patient_actor(text),
  identity.unknown_patient_audit(text, uuid, uuid, uuid, uuid, text, text, text, uuid, text, jsonb),
  identity.unknown_patient_cards(uuid[]), identity.unknown_patient_missing_reason(uuid, uuid),
  identity.refuse_nin_for_unknown_patient(), identity.refuse_login_for_unknown_patient(),
  identity.refuse_registration_for_unknown_patient() from public;

-- A pharmacist accepts a prescription before dispensing (0144, ORD-4, owner
-- decision Q125 B of 19 November 2026), exactly as 0144 grants it: SELECT and
-- INSERT on pharmacy.work_item_acceptances to the Pharmacy runtime and the
-- schema test runtime, with the other Pharmacy tables above (as
-- pharmacy.dispensings; no UPDATE or DELETE: its rows are never changed);
-- the steps reader (0133 D10's states, whether the item was sent
-- automatically, and its pharmacist's acceptance) to the same two. The
-- acceptance's insert trigger function, pharmacy.validate_work_item_acceptance,
-- is executed by no role: its trigger runs it as its owner (the owner of
-- pharmacy.validate_dispensing, the role 0133 D5's ehr.prescriptions policies
-- name). The replaced pharmacy.validate_work_item_event keeps its ACL.
grant execute on function pharmacy.own_work_item_steps(uuid[]) to hid_pharmacy_runtime, hid_schema_test_runtime;
revoke all on function pharmacy.own_work_item_steps(uuid[]), pharmacy.validate_work_item_acceptance() from public;
revoke all on pharmacy.work_item_acceptances from public;

-- A change after dispensing reaches the pharmacy (0148, Q132 A: owner
-- decision Q132 A of 19 November 2026, coordinator decision 1 of 20 November
-- 2026), exactly as 0148 grants it: the reader of the changes recorded after
-- a work item's first dispensing,
-- pharmacy.work_item_changes_after_dispensing (the latest shown change, its
-- time and the number of shown changes, for the items the session may read),
-- to the Pharmacy runtime and the schema test runtime. The trigger function
-- pharmacy.prescription_change_after_dispensing is executed by no role: the
-- trigger prescriptions_pharmacy_change_after_dispensing on ehr.prescriptions
-- runs it as its owner (the owner of pharmacy.validate_dispensing). No role
-- holds any privilege on pharmacy.prescription_changes_after_dispensing (it is
-- in none of the table grants above): only those two owner-run functions
-- write and read it, as 0133's sends and claims.
grant execute on function pharmacy.work_item_changes_after_dispensing(uuid[]) to hid_pharmacy_runtime, hid_schema_test_runtime;
revoke all on function pharmacy.work_item_changes_after_dispensing(uuid[]), pharmacy.prescription_change_after_dispensing() from public;
revoke all on pharmacy.prescription_changes_after_dispensing from public;

-- The national medicine and lab-test lists (0149, ORD-7 of the Akos EHR
-- plan, first slice; design note on hid-system#258, 23 November 2026, and
-- Rahman's reviews), exactly as 0149 grants and revokes them: the two
-- searches and the status to the EHR runtime and the schema test runtime;
-- no privilege for any runtime on the four tables (the versions, the two
-- lists and the retired ids), the query helper, the versions' guard or the
-- two lists' insert trigger functions (fixed ids and sealed versions), which
-- their triggers run as the inserting role, the tables' owner.
grant execute on function ehr.search_catalog_medicines(text, integer, text, text),
  ehr.search_catalog_lab_tests(text, integer),
  ehr.catalog_status() to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function ehr.search_catalog_medicines(text, integer, text, text),
  ehr.search_catalog_lab_tests(text, integer),
  ehr.catalog_status(),
  ehr.catalog_search_query(text),
  ehr.catalog_versions_guard(),
  ehr.catalog_medicine_id_fixed(),
  ehr.catalog_lab_test_id_fixed() from public;
revoke all on ehr.catalog_versions, ehr.catalog_medicines, ehr.catalog_lab_tests, ehr.catalog_retired_codes
  from public;

-- The ICD-11 diagnosis search (0152, ORD-9 of the Akos EHR plan, first
-- slice; design note on hid-system#258, 23 November 2026), exactly as 0152
-- grants and revokes it: the search to the EHR runtime and the schema test
-- runtime; no privilege for any runtime on the diagnosis list or on its
-- insert trigger function (sealed releases), which its trigger runs as the
-- inserting role, the table's owner. The catalogue status keeps 0149's
-- grants.
grant execute on function ehr.search_catalog_diagnoses(text, integer) to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function ehr.search_catalog_diagnoses(text, integer), ehr.catalog_diagnosis_not_sealed() from public;
revoke all on ehr.catalog_diagnoses from public;

-- Recent diagnoses (0153, ORD-9 of the Akos EHR plan, second slice, first
-- part; sizing note on hid-system#258, 23 November 2026), exactly as 0153
-- grants them: the record and the read to the EHR runtime and the schema
-- test runtime; no privilege on the table for any runtime (row-level
-- security on, no policy: only the two functions, as its owner, use it).
grant execute on function ehr.record_recent_diagnosis(text, text, text), ehr.recent_diagnoses(integer)
  to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function ehr.record_recent_diagnosis(text, text, text), ehr.recent_diagnoses(integer) from public;
revoke all on ehr.clinician_recent_diagnoses from public;

-- Prescription refills (0154, ORD-12: owner decision Q131 A of 19 November
-- 2026; the clinical owner's answers to Rahman's review on hid-system#258,
-- 23 November 2026), exactly as 0154 grants it: the reader of an own work
-- item's refills, pharmacy.work_item_refills (refills allowed, fills
-- recorded, whether a refill is open and why not, for the own items the
-- session may read), and the reader of the own items whose refill is open
-- now, pharmacy.open_refill_work_items (their ids, for the work list), to
-- the Pharmacy runtime and the schema test runtime; nothing to the EHR, Lab,
-- Identity, OCR, Outreach or Notification runtimes (they read
-- pharmacy.work_items, ehr.prescriptions and pharmacy.dispensings as their
-- owner, the owner of pharmacy.validate_dispensing). The two new columns
-- (ehr.prescriptions.refills_allowed, pharmacy.dispensings.fill_number) need
-- no grant: the table privileges above are table-wide.
-- The replaced pharmacy.validate_dispensing and
-- pharmacy.claim_prescription_dispensing keep their ACLs (executed by no
-- role).
grant execute on function pharmacy.work_item_refills(uuid[]), pharmacy.open_refill_work_items()
  to hid_pharmacy_runtime, hid_schema_test_runtime;
revoke all on function pharmacy.work_item_refills(uuid[]), pharmacy.open_refill_work_items() from public;
-- The refills' last day (0154 R8, the clinical owner's decision D9 of 24
-- November 2026), ehr.prescription_refills_end_on: to the two runtimes that
-- may write ehr.prescriptions (the EHR runtime and the schema test runtime),
-- because PostgreSQL runs the expression of the open refills' index
-- (ehr.prescriptions_refills_facility_idx) as the role that inserts or
-- updates a prescription with refills; nothing to PUBLIC. The refill scan
-- marker (0154 R9, decision D8), as 0143's: the table pharmacy.refill_scans
-- is the owner's only; its test pharmacy.refill_scan_open() is run by every
-- role that reads ehr.prescriptions (the policy prescriptions_scan_refills
-- calls it), so PUBLIC may execute it.
grant execute on function ehr.prescription_refills_end_on(timestamptz, smallint, integer, text, date)
  to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function ehr.prescription_refills_end_on(timestamptz, smallint, integer, text, date) from public;
revoke all on pharmacy.refill_scans from public;
grant execute on function pharmacy.refill_scan_open() to public;

-- Appointments (0155, APPT-1 of Release D; built at the recommended options
-- Q-APPT-1 A, Q-APPT-2 A, Q-APPT-5 A and Q-APPT-6 A, not yet answered by the
-- owner), exactly as 0155 grants and revokes them: booking, the day list, one
-- appointment, one patient's list, reschedule, cancel, no-show, check-in,
-- bookable staff, the clinics and the default length to the EHR runtime only.
-- No privilege for any runtime on ehr.appointment_settings,
-- ehr.appointment_clinics, ehr.appointments or ehr.appointment_events (only
-- these functions read and write them, as their owner), and none on the card,
-- caller, audit and idempotency helpers or the history's immutability trigger.
grant execute on function
  ehr.appointment_book(text, uuid, text, uuid, uuid, timestamptz, integer, text, text, text, text),
  ehr.appointment_list(date, uuid, uuid, text[], integer, timestamptz, timestamptz, uuid),
  ehr.appointment_read(uuid),
  ehr.appointment_patient_list(uuid),
  ehr.appointment_reschedule(uuid, bigint, timestamptz, integer, uuid, boolean, text, text, text),
  ehr.appointment_cancel(uuid, bigint, text, text, text),
  ehr.appointment_mark_no_show(uuid, bigint, text, text),
  ehr.appointment_check_in(uuid, bigint, boolean, text, text, text),
  ehr.appointment_bookable_staff(),
  ehr.appointment_clinic_list(boolean),
  ehr.appointment_clinic_save(uuid, bigint, text, text, integer, boolean, boolean, text, text),
  ehr.appointment_settings_read(),
  ehr.appointment_settings_save(bigint, integer, text, text) to hid_ehr_runtime;
revoke all on function
  ehr.appointment_book(text, uuid, text, uuid, uuid, timestamptz, integer, text, text, text, text),
  ehr.appointment_list(date, uuid, uuid, text[], integer, timestamptz, timestamptz, uuid),
  ehr.appointment_read(uuid),
  ehr.appointment_patient_list(uuid),
  ehr.appointment_reschedule(uuid, bigint, timestamptz, integer, uuid, boolean, text, text, text),
  ehr.appointment_cancel(uuid, bigint, text, text, text),
  ehr.appointment_mark_no_show(uuid, bigint, text, text),
  ehr.appointment_check_in(uuid, bigint, boolean, text, text, text),
  ehr.appointment_bookable_staff(),
  ehr.appointment_clinic_list(boolean),
  ehr.appointment_clinic_save(uuid, bigint, text, text, integer, boolean, boolean, text, text),
  ehr.appointment_settings_read(),
  ehr.appointment_settings_save(bigint, integer, text, text),
  ehr.appointment_cards(uuid[], uuid, uuid, uuid),
  ehr.appointment_caller(text[], text[]),
  ehr.appointment_audit(text, uuid, uuid, uuid, uuid, text, text, uuid, text, text, text, text, jsonb),
  ehr.appointment_idempotency(uuid, text, text),
  ehr.appointment_events_immutable() from public;
revoke all on ehr.appointment_settings, ehr.appointment_clinics, ehr.appointments, ehr.appointment_events from public;
-- The history's identity sequence (sequence_no): 0155 grants nothing on it and
-- only the history's owner uses it, but the schema-wide grants above (USAGE and
-- SELECT on all sequences in schema ehr, to hid_ehr_runtime and to
-- hid_schema_test_runtime) would give both its last_value, a platform-wide
-- count of appointment events, and nextval. Taken back here, after them.
revoke all on sequence ehr.appointment_events_sequence_no_seq from hid_ehr_runtime, hid_schema_test_runtime;

-- Appointment notices, reminders, the portal list and the call list (0156,
-- APPT-1 of Release D; built at the recommended options Q-APPT-3 A and
-- Q-APPT-7 A, not yet answered by the owner), exactly as 0156 grants and
-- revokes them: the reminder sweep and the patient's own list to the EHR
-- runtime; the call list and the email and SMS senders' claim and record to
-- the Identity runtime (only Identity holds the contact key and sends mail).
-- No privilege for any runtime on ehr.appointment_email_outbox or
-- ehr.appointment_sms_outbox, and none on the notice helper or its trigger.
grant execute on function
  ehr.appointment_send_reminders(integer),
  ehr.appointment_my_list(uuid, text, integer, timestamptz, uuid) to hid_ehr_runtime;
grant execute on function
  identity.appointment_call_list(date, uuid, uuid),
  identity.appointment_sms_claim(text, integer),
  identity.appointment_sms_record(uuid, text, text, text),
  identity.appointment_email_claim(text, integer, integer),
  identity.appointment_email_record(uuid, text, text, text) to hid_identity_runtime;
revoke all on function
  ehr.appointment_send_reminders(integer),
  ehr.appointment_my_list(uuid, text, integer, timestamptz, uuid),
  identity.appointment_call_list(date, uuid, uuid),
  identity.appointment_sms_claim(text, integer),
  identity.appointment_sms_record(uuid, text, text, text),
  identity.appointment_email_claim(text, integer, integer),
  identity.appointment_email_record(uuid, text, text, text),
  ehr.appointment_notice(uuid, text, timestamptz),
  ehr.appointment_events_notify() from public;
revoke all on ehr.appointment_email_outbox, ehr.appointment_sms_outbox from public;

-- Patient billing release 1 with pharmacy point-of-care stock (BILL-1,
-- 0157-0162), exactly as those files grant and revoke them: the commercial
-- schema's command and read functions (SECURITY DEFINER; each checks the
-- member's code at the session facility) to the EHR runtime and the schema
-- test runtime; the work items' bills to the Lab and Pharmacy runtimes; the
-- stock and counter-sale functions to the Pharmacy runtime. No runtime holds
-- any privilege on a commercial table or on the pharmacy stock tables, the
-- helpers or the hook functions of 0162, which their triggers run as their
-- owner.
grant usage on schema commercial to hid_ehr_runtime, hid_pharmacy_runtime, hid_lab_runtime, hid_schema_test_runtime;
grant execute on function commercial.billing_switched_on(boolean),
  commercial.audit_refusal(text, text, text, uuid, text), commercial.settings_get(),
  commercial.settings_put(jsonb, bigint, boolean, boolean, text, text),
  commercial.catalogue_list(text, text, boolean, integer), commercial.catalogue_create(jsonb, text, text),
  commercial.catalogue_update(uuid, jsonb, bigint, text, text), commercial.catalogue_unpriced_codes(),
  commercial.bill_list(text, text, text, date, integer), commercial.bill_summary(date), commercial.bill_get(uuid),
  commercial.bill_create(jsonb, text, text), commercial.bill_line_add(uuid, jsonb, bigint, text, text),
  commercial.bill_line_cancel(uuid, uuid, text, bigint, text, text), commercial.bill_void(uuid, text, bigint, text, text),
  commercial.bill_defer(uuid, text, text, text, text), commercial.bill_attach_patient(uuid, text, text, text),
  commercial.hmo_cover_cancel(uuid, uuid, text, bigint, text, text), commercial.outstanding(integer, integer),
  commercial.hmo_receivables(uuid, integer), commercial.work_item_bills(text, uuid[]),
  commercial.day_current(uuid), commercial.day_open(uuid, bigint, text, text),
  commercial.day_close(uuid, bigint, text, bigint, text, text), commercial.day_list(date, boolean),
  commercial.payment_record(uuid, jsonb, bigint, text, text), commercial.payment_confirm(uuid, uuid, bigint, text, text),
  commercial.payment_void(uuid, uuid, text, bigint, uuid, text, text), commercial.receipt(uuid, uuid),
  commercial.payment_record_online(uuid, bigint, text) to hid_ehr_runtime, hid_schema_test_runtime;
grant execute on function commercial.work_item_bills(text, uuid[]) to hid_pharmacy_runtime, hid_lab_runtime;
grant execute on function commercial.billing_switched_on(boolean), commercial.audit_refusal(text, text, text, uuid, text)
  to hid_pharmacy_runtime;
grant execute on function pharmacy.stock_list(text, text, integer),
  pharmacy.stock_settings_put(uuid, text, integer, bigint, text, text), pharmacy.stock_receive(jsonb, text, text),
  pharmacy.stock_adjust(jsonb, text, text), pharmacy.stock_movement_list(uuid, integer),
  pharmacy.counter_sale_create(jsonb, text, text), pharmacy.sale_hand_over(uuid, bigint, text, text),
  pharmacy.stock_for_codes(jsonb) to hid_pharmacy_runtime, hid_schema_test_runtime;

-- The emergency department board (0163, ED-1 of Release D; built at the
-- recommended options Q-ED-1 A, Q-ED-3 A, Q-ED-4 A, Q-ED-5 A, Q-ED-6 A and
-- Q-ED-7 A, not yet answered by the owner), exactly as 0163 grants and revokes
-- them: arrival, the board, one record, triage, move, the visit link, the
-- disposition, leave, cancel, the waiting list's helper and the waiting
-- list's update while the board is switched off to the EHR runtime only. No privilege for any runtime on ehr.ed_attendances,
-- ehr.ed_attendance_events or the history's sequence (only these functions
-- read and write them, as their owner), and none on the card, caller, audit and idempotency helpers, the
-- history's immutability trigger or the waiting-list close mirror. 0164 (who
-- holds the four codes) adds no grant.
grant execute on function
  ehr.ed_arrive(text, uuid, text, timestamptz, smallint, text, text, text),
  ehr.ed_board(boolean),
  ehr.ed_read(uuid),
  ehr.ed_triage(uuid, bigint, smallint, text, boolean, text, text),
  ehr.ed_move(uuid, bigint, text, uuid, boolean, text, text),
  ehr.ed_link_visit(uuid, bigint, uuid, text, text),
  ehr.ed_record_disposition(uuid, bigint, text, text, uuid, text, text, text, text),
  ehr.ed_leave(uuid, bigint, text, text),
  ehr.ed_cancel(uuid, bigint, text, text, text),
  ehr.visit_queue_ed_attendances(uuid[]),
  ehr.visit_queue_ed_board_off_update(uuid, bigint, text, smallint, boolean, uuid, boolean) to hid_ehr_runtime;
revoke all on function
  ehr.ed_arrive(text, uuid, text, timestamptz, smallint, text, text, text),
  ehr.ed_board(boolean),
  ehr.ed_read(uuid),
  ehr.ed_triage(uuid, bigint, smallint, text, boolean, text, text),
  ehr.ed_move(uuid, bigint, text, uuid, boolean, text, text),
  ehr.ed_link_visit(uuid, bigint, uuid, text, text),
  ehr.ed_record_disposition(uuid, bigint, text, text, uuid, text, text, text, text),
  ehr.ed_leave(uuid, bigint, text, text),
  ehr.ed_cancel(uuid, bigint, text, text, text),
  ehr.visit_queue_ed_attendances(uuid[]),
  ehr.visit_queue_ed_board_off_update(uuid, bigint, text, smallint, boolean, uuid, boolean),
  ehr.ed_cards(uuid[], uuid, uuid, uuid, boolean),
  ehr.ed_caller(text, text[]),
  ehr.ed_audit(text, uuid, uuid, uuid, uuid, text, text, uuid, text, text, text, text, jsonb),
  ehr.ed_idempotency(uuid, text, text),
  ehr.ed_attendance_events_immutable(),
  ehr.visit_queue_ed_close_mirror(),
  ehr.visit_queue_ed_guard() from public;
revoke all on ehr.ed_attendances, ehr.ed_attendance_events from public;
-- The history's identity sequence (sequence_no): 0163 grants nothing on it and
-- only the history's owner uses it, but the schema-wide grants above (USAGE and
-- SELECT on all sequences in schema ehr, to hid_ehr_runtime and to
-- hid_schema_test_runtime) would give both its last_value, a platform-wide
-- count of ED history events, and nextval. Taken back here, after them.
revoke all on sequence ehr.ed_attendance_events_sequence_no_seq from public, hid_ehr_runtime, hid_schema_test_runtime;

-- A facility's own medicines and lab tests (0165, ORD-7 of the Akos EHR plan,
-- third slice; design note on hid-system#258, 26 November 2026), exactly as
-- 0165 grants them: SELECT, INSERT and UPDATE on the facility items to the
-- EHR runtime and no DELETE (row-level security, forced, ties each row to the
-- session's facility, account and membership); the write check its insert
-- and update policies call, ehr.facility_item_write_allowed(), to the EHR
-- runtime alone (a policy wrapper); the facility search to the EHR runtime
-- and the schema test runtime. The guard is executed by no role: its trigger
-- runs it as the writing role. The catalogue status keeps 0149's grants.
grant select, insert, update on ehr.catalog_facility_items to hid_ehr_runtime;
grant execute on function ehr.facility_item_write_allowed() to hid_ehr_runtime;
grant execute on function ehr.search_catalog_facility_items(text, text, integer)
  to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function ehr.facility_item_write_allowed(), ehr.search_catalog_facility_items(text, text, integer),
  ehr.catalog_facility_item_guard() from public;
revoke all on ehr.catalog_facility_items from public;

-- Lab tests and diagnoses by name only (0166, ORD-7 F3 and ORD-9 of the Akos
-- EHR plan; design note on hid-system#258, 26 November 2026), exactly as
-- 0166 grants them: whether an ICD-11 code is in the active release, for
-- codeStatus, to the EHR runtime and the schema test runtime. The recent
-- read (0153's, replaced by 0166 with the same columns) keeps 0153's grants
-- above. No table privilege changes.
grant execute on function ehr.catalog_diagnosis_listed(text, text) to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function ehr.catalog_diagnosis_listed(text, text) from public;

-- Notices to the ordering doctor (0168, ORD-11: owner decision Q128 A of 19
-- November 2026; the clinical owner's design note on hid-system#258, 26
-- November 2026), exactly as 0168 grants them: the summary, the list, mark
-- read, Seen and the sweep to the EHR runtime only. No runtime has a
-- privilege on the notices, the gaps or the switch (the owner's only), on the
-- five trigger functions and their two helpers (the triggers run them as
-- their owner) or on the session check; the hold test is platform.legal_holds'
-- owner's, with EXECUTE for 0168's owner alone.
grant execute on function ehr.order_notice_summary(),
  ehr.list_order_notices(text, integer, timestamptz, uuid, integer), ehr.mark_order_notices_read(uuid[], bigint[]),
  ehr.mark_order_notice_seen(uuid), ehr.sweep_order_notices(integer)
  to hid_ehr_runtime;
revoke all on function ehr.order_notice_summary(), ehr.list_order_notices(text, integer, timestamptz, uuid, integer),
  ehr.mark_order_notices_read(uuid[], bigint[]), ehr.mark_order_notice_seen(uuid), ehr.sweep_order_notices(integer),
  ehr.order_notice_session(), ehr.order_notice_gap(text, uuid, text, text, text, text),
  ehr.order_notice_write(text, uuid, uuid, uuid, text, text, uuid, uuid, bigint, uuid, uuid, uuid),
  ehr.order_notice_from_release(), ehr.order_notice_from_invalidation(), ehr.order_notice_from_report(),
  ehr.order_notice_from_dispensing(), ehr.order_notice_from_reversal(), ehr.order_notice_held(uuid, uuid, uuid)
  from public;
revoke all on ehr.order_notices, ehr.order_notice_gaps, ehr.order_notice_switch from public;

-- Several tests in one lab request (0169, ORD-6 of the Akos EHR plan; design
-- note on hid-system#258, 27 November 2026, comment 7214746190), exactly as
-- 0169 grants and revokes them: no role holds EXECUTE on the group guard
-- ehr.lab_request_group_fixed() but its owner (the owner of ehr.lab_requests);
-- its trigger lab_requests_group_fixed runs it as the updating role, without
-- an EXECUTE check. The new request_group_id columns of ehr.lab_requests and
-- lab.work_items are covered by those tables' grants above; no table
-- privilege changes. The replaced lab.validate_work_item() keeps its ACL
-- (0018's, with PostgreSQL's built-in PUBLIC EXECUTE, which 0017's revoke
-- ran too early to take away; its trigger runs it as its owner).
revoke all on function ehr.lab_request_group_fixed() from public;

-- Outreach sensitive test results (0171; owner decision of 17 December 2026
-- and the DPO's approval), exactly as 0171 grants them: the Outreach runtime
-- reads, records and updates a registration's sensitive results (no delete:
-- only a retention or support redaction deletes them, as the owner) and reads
-- which tests are on at a facility (all seven but those the owner switched
-- off there). No runtime has a privilege on the per-facility OFF list (the
-- owner's only), or on the validation, redaction or stamp trigger functions.
grant select, insert, update on outreach.registration_sensitive_tests to hid_outreach_runtime;
grant execute on function outreach.sensitive_tests_enabled(uuid) to hid_outreach_runtime;
revoke all on outreach.registration_sensitive_tests, outreach.sensitive_test_settings from public;
revoke all on function outreach.validate_registration_sensitive_tests(),
  outreach.registration_case_sensitive_tests_redact(), outreach.sensitive_test_settings_stamp(),
  outreach.sensitive_tests_enabled(uuid) from public;

-- The super admin's dashboard counts (0172; monitoring
-- plan of 3 December 2026), as that migration grants them: the Identity
-- runtime's activity counts per day, failed messages by code and the
-- People, Care activity and Migrate totals. Counts only; each refuses unless
-- the session account holds platform.dashboard.read.
grant execute on function identity.admin_activity_counts(integer), identity.admin_message_failures(integer),
  identity.admin_activity_summary(integer)
  to hid_identity_runtime, hid_schema_test_runtime;
revoke all on function identity.admin_activity_counts(integer), identity.admin_message_failures(integer),
  identity.admin_activity_summary(integer) from public;

-- Changing your own password while signed in and editing your own name
-- (0173, SX-6; design note on hid-system#258, 26 November 2026, and the
-- owner's decision of 7 December 2026), exactly as 0173 grants them: the
-- password change, the name edit and the own profile version to the Identity
-- runtime alone. The name rule auth.staff_person_name_acceptable and the
-- record name identity.staff_record_name are executed by no role (the name
-- edit and the readers 0173 replaces run them as their owner). The six
-- readers keep the grants given above. No role has any privilege on
-- auth.staff_name_changes or auth.password_change_requests (row-level
-- security on, no policy: only the three functions, as their owner, use
-- them).
grant execute on function
  auth.change_own_password(uuid, uuid, text, text, text, uuid, uuid, text, timestamptz, inet, text),
  auth.change_own_display_name(text, bigint, text, uuid, inet, text),
  auth.own_profile_version() to hid_identity_runtime;
revoke all on function
  auth.change_own_password(uuid, uuid, text, text, text, uuid, uuid, text, timestamptz, inet, text),
  auth.change_own_display_name(text, bigint, text, uuid, inet, text),
  auth.own_profile_version(),
  auth.staff_person_name_acceptable(text),
  identity.staff_record_name(text, text) from public;
revoke all on auth.staff_name_changes, auth.password_change_requests from public;

-- Merge requests and the review list (0174, ID-8a; owner decision Q127 A of
-- 19 November 2026; design note on hid-system#258, 27 November 2026), exactly
-- as 0174 grants them: the request, the list, the read, the refusal and the
-- cancel to the Identity runtime alone (as 0145 grants Identity's unknown
-- patient commands); no privilege for any runtime on identity.patient_merges
-- (row-level security on, no policy: only those five functions, as its
-- owner, use it) or on the six helpers they run as the owner. ID-8b (0175)
-- adds the approve and undo grants when it is built.
grant execute on function identity.request_patient_merge(uuid, text, text, text, text),
  identity.list_patient_merges(text, text, integer, timestamp with time zone, uuid),
  identity.read_patient_merge(uuid),
  identity.refuse_patient_merge(uuid, bigint, text, text, text),
  identity.cancel_patient_merge(uuid, bigint, text, text) to hid_identity_runtime;
revoke all on function identity.request_patient_merge(uuid, text, text, text, text),
  identity.list_patient_merges(text, text, integer, timestamp with time zone, uuid),
  identity.read_patient_merge(uuid),
  identity.refuse_patient_merge(uuid, bigint, text, text, text),
  identity.cancel_patient_merge(uuid, bigint, text, text),
  identity.patient_merge_actor(),
  identity.patient_merge_audit(record, text, text, uuid, uuid, text, jsonb),
  identity.patient_merge_source_state(uuid, uuid),
  identity.patient_merge_target(text, uuid, uuid, uuid),
  identity.patient_merge_items(uuid[], uuid),
  identity.patient_merge_refusal(text, text, uuid, uuid, uuid) from public;
revoke all on identity.patient_merges from public;

-- Merge by link (0175, ID-8b; owner's decision of 1 December 2026, "link
-- with Ola's condition"; design note on hid-system#258, 1 December 2026),
-- exactly as 0175 grants them: the chart's records,
-- identity.patient_record_ids (the patient and its live merged sources when
-- the session may read the patient), to the EHR, Lab, Pharmacy and Identity
-- runtimes and the schema test runtime; approve and undo to the Identity
-- runtime alone; nothing to PUBLIC. The two owner readers
-- (identity.record_merge_source_held, owned by platform.legal_holds' owner,
-- and identity.record_merge_target_deletion_pending, owned by
-- identity.patient_account_deletion_requests' owner) are executed by 0175's
-- functions' owner alone, which 0175 grants; no runtime holds them. The
-- replaced consent gate, 0145's three unknown-record functions, 0138's
-- access log and 0133's two own-work tests (identity.lab_work_patient_allows
-- and identity.pharmacy_work_patient_allows, which 0175 replaces for Q10 A)
-- keep their grants above, and so do 0168's ehr.list_order_notices and
-- ehr.mark_order_notice_seen, which 0175 makes again with one more column
-- (L10) and their EXECUTE as before. Its two marker policies (lab.work_items,
-- ehr.record_versions) grant nothing.
grant execute on function identity.patient_record_ids(uuid)
  to hid_ehr_runtime, hid_lab_runtime, hid_pharmacy_runtime, hid_identity_runtime, hid_schema_test_runtime;
grant execute on function identity.approve_patient_merge(uuid, bigint, text, text),
  identity.undo_patient_merge(uuid, bigint, text, text, text) to hid_identity_runtime;
revoke all on function identity.patient_record_ids(uuid),
  identity.approve_patient_merge(uuid, bigint, text, text),
  identity.undo_patient_merge(uuid, bigint, text, text, text),
  identity.record_merge_source_held(uuid),
  identity.record_merge_target_deletion_pending(uuid) from public;

-- One-person lab check (0179, owner decision 33.3; the clinical owner's
-- design note on hid-system#258, 27 November 2026, porting #387's 0111),
-- exactly as 0179 grants it: the facility administrator's switch and its
-- read run as the Identity runtime, the Lab API's one-boolean read as the
-- Lab runtime; nothing to any other runtime or to PUBLIC. The two new
-- tables (identity.facility_lab_check_settings,
-- identity.facility_lab_check_current) are granted to no role: only these
-- owner functions and the governance trigger read or write them.
-- lab.validate_result_governance keeps its ACL; hid_lab_runtime's INSERT on
-- lab.result_verifications (above) covers the new self_check column.
revoke all on identity.facility_lab_check_settings, identity.facility_lab_check_current from public;
revoke all on function identity.set_facility_one_person_lab(boolean,text),
  identity.facility_one_person_lab_state(), lab.one_person_lab_enabled() from public;
grant execute on function identity.set_facility_one_person_lab(boolean,text),
  identity.facility_one_person_lab_state() to hid_identity_runtime;
grant execute on function lab.one_person_lab_enabled() to hid_lab_runtime;
-- The sealed demo's switch at Demo Laboratory (0179) is the owner's alone.
revoke all on function identity.demo_one_person_lab_install() from public;

-- Lab result discussions, "Discussed with the patient" (0180, a port of #177's
-- 0107; the clinical owner's design note on hid-system#258, 27 November
-- 2026), exactly as 0180 grants them: the patient gate the Lab API's patient
-- query calls with its page's result ids, and the clinician's record,
-- withdraw and list (paged) commands, to the
-- Lab runtime and the schema test runtime only, never PUBLIC. Each command
-- checks lab.result.discuss (or lab.result.released.read to list) and the
-- patient's direct-care grant itself. The visit check, the target and link
-- helpers and the trigger function of a merge's undo are the owner's alone;
-- the event table is granted to no role (the commands and that function
-- write it as its owner). 0180's removal before 0166's undo (its header)
-- takes these lines out before the next role bootstrap.
grant execute on function lab.patient_self_result_gates(uuid, uuid[], uuid[]),
  lab.record_result_discussion(uuid, uuid, bigint, text, text),
  lab.withdraw_result_discussion(uuid, uuid, bigint, text, text, text, text),
  lab.list_result_discussions(uuid, uuid, integer) to hid_lab_runtime, hid_schema_test_runtime;
revoke all on function lab.patient_self_result_gates(uuid, uuid[], uuid[]),
  lab.record_result_discussion(uuid, uuid, bigint, text, text),
  lab.withdraw_result_discussion(uuid, uuid, bigint, text, text, text, text),
  lab.list_result_discussions(uuid, uuid, integer), lab.result_visit_finished(uuid, uuid, uuid),
  lab.result_discussion_target(uuid, uuid), lab.result_discussion_link_check(uuid, uuid),
  lab.withdraw_marks_on_merge_undo() from public;
revoke all on lab.result_discussion_events from public;

-- The payer of a bill (0183, billing 2c: owner answer 1 of 4 December 2026,
-- hid-system#258), exactly as 0183 grants and revokes them: setting a bill's
-- payer (POST /commercial/bills/:billId/payer) to the EHR runtime and the
-- schema test runtime, as every other bill command; no runtime executes the
-- helper commercial.bill_payer_put, which the payer command and bill_create
-- run as their owner. The replaced bill_json and bill_create keep their
-- grants above; no table privilege changes (the new columns of
-- commercial.bills are its owner's alone, as the table is).
grant execute on function commercial.bill_payer_set(uuid, jsonb, bigint, text, text)
  to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function commercial.bill_payer_set(uuid, jsonb, bigint, text, text),
  commercial.bill_payer_put(uuid, jsonb, uuid, boolean) from public;

-- Records patients add themselves (0185), as that migration grants it (its
-- section 4): SELECT on ehr.patient_entries (forced RLS: active entries in a
-- patient-self or consented clinician read) and the patient's add and
-- withdraw commands to the EHR runtime and the schema test runtime; no write
-- grant on the table. The one-way guard is granted to no role (a trigger
-- needs no EXECUTE to fire). The chunk tables keep their grants above.
grant select on ehr.patient_entries to hid_ehr_runtime, hid_schema_test_runtime;
grant execute on function ehr.create_my_patient_entry(text,text,text,date,text,text,text),
  ehr.withdraw_my_patient_entry(uuid) to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function ehr.create_my_patient_entry(text,text,text,date,text,text,text),
  ehr.withdraw_my_patient_entry(uuid), ehr.patient_entries_guard() from public;

-- Card links (0186), as that migration grants them (its section 6): the
-- patient's, the receiver's and the sweeper's commands to the Identity
-- runtime and the schema test runtime; the card-share read context (the
-- eleven read policies' test, which the reader must be able to run), the
-- question the two note policies ask about the note's visit and the
-- receiver's records context to the EHR runtime and the schema test runtime.
-- No grant on the five tables; the helpers, guards, the deletion trigger's
-- function and the owner's own command that undoes a stop are granted to no
-- role.
grant execute on function
  identity.create_my_card_share(text,uuid,uuid,text,text,bytea,text,text,text,text,text,text,text),
  identity.list_my_card_shares(text,uuid), identity.end_my_card_share(text,uuid,uuid),
  identity.record_my_card_share_delivery(text,uuid,uuid,text,text,text),
  identity.issue_card_share_code(text,uuid,text,text,text,text), identity.record_card_share_code_delivery(uuid,text),
  identity.verify_card_share_code(text,text,text,uuid,text,text), identity.card_share_view(uuid,text),
  identity.end_card_share_view(uuid,text), identity.stop_card_share_emails(uuid,text),
  identity.close_expired_card_shares(integer), identity.claim_card_share_emails(text,integer,integer),
  identity.record_card_share_email_outcome(uuid,text,text,text,text)
  to hid_identity_runtime, hid_schema_test_runtime;
grant execute on function ehr.card_share_read_context(uuid,text), ehr.card_share_view_context(),
  ehr.note_visit_entered_in_error(uuid,uuid,uuid)
  to hid_ehr_runtime, hid_schema_test_runtime;
revoke all on function
  identity.guard_card_share_mutation(), identity.guard_card_share_code_mutation(),
  identity.guard_card_share_view_mutation(), identity.guard_card_share_block_mutation(),
  identity.card_share_audit(text,text,uuid,uuid,text,text,uuid,jsonb), identity.card_share_patient_state(uuid),
  identity.end_card_share_row(uuid,text), identity.close_card_share_if_due(identity.card_shares),
  identity.card_share_item(identity.card_shares), identity.card_share_card(identity.card_shares,identity.card_share_views),
  identity.queue_card_share_patient_email(identity.card_shares,text), identity.require_card_share_system(),
  identity.card_share_email_arrived(uuid,text,uuid,jsonb), identity.card_share_patient_recipient(uuid,text),
  identity.remove_card_share_address_block(text),
  identity.create_my_card_share(text,uuid,uuid,text,text,bytea,text,text,text,text,text,text,text),
  identity.list_my_card_shares(text,uuid), identity.end_my_card_share(text,uuid,uuid),
  identity.record_my_card_share_delivery(text,uuid,uuid,text,text,text),
  identity.issue_card_share_code(text,uuid,text,text,text,text), identity.record_card_share_code_delivery(uuid,text),
  identity.verify_card_share_code(text,text,text,uuid,text,text), identity.card_share_view(uuid,text),
  identity.end_card_share_view(uuid,text), identity.stop_card_share_emails(uuid,text),
  identity.close_expired_card_shares(integer), identity.claim_card_share_emails(text,integer,integer),
  identity.record_card_share_email_outcome(uuid,text,text,text,text),
  ehr.card_share_read_context(uuid,text), ehr.card_share_view_context(),
  ehr.note_visit_entered_in_error(uuid,uuid,uuid),
  identity.close_card_shares_for_deleted_account() from public;

-- Photos and files on the records patients add (0187), as that migration
-- grants it (its section 5): SELECT on the files, their scan events and the
-- effective view (forced RLS: a readable record's confirmed files, and the
-- patient's own) and the patient's intent and confirm commands to the EHR
-- runtime and the schema test runtime; SELECT, INSERT and UPDATE on the
-- chat's extractions to the EHR runtime, as 0069 grants
-- ehr.patient_document_extractions; the scanner's resolve, work-list and
-- append commands to hid_document_scanner alone; no write grant on the files
-- or the scan events. The one-way guard is granted to no role.
grant select on ehr.patient_entry_documents, ehr.patient_entry_document_scan_events,
  ehr.patient_entry_documents_effective to hid_ehr_runtime, hid_schema_test_runtime;
grant execute on function ehr.create_my_patient_entry_document_intent(uuid,text,text,bigint,text,text,text,text,text),
  ehr.complete_my_patient_entry_document(uuid,uuid,text,bigint,text) to hid_ehr_runtime, hid_schema_test_runtime;
grant select, insert, update on ehr.patient_entry_document_extractions to hid_ehr_runtime;
grant execute on function ehr.resolve_patient_entry_document_scan_target(text,text,text,text),
  ehr.list_patient_entry_documents_awaiting_scan(integer,integer,text),
  ehr.append_patient_entry_document_scan_event(uuid,text,text,text,text,text,text,text,text,text)
  to hid_document_scanner;
revoke all on function ehr.create_my_patient_entry_document_intent(uuid,text,text,bigint,text,text,text,text,text),
  ehr.complete_my_patient_entry_document(uuid,uuid,text,bigint,text),
  ehr.resolve_patient_entry_document_scan_target(text,text,text,text),
  ehr.list_patient_entry_documents_awaiting_scan(integer,integer,text),
  ehr.append_patient_entry_document_scan_event(uuid,text,text,text,text,text,text,text,text,text),
  ehr.patient_entry_documents_guard() from public;
