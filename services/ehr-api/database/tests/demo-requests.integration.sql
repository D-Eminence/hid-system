\set ON_ERROR_STOP on
begin;

insert into auth.accounts(id, subject, email, status)
values
 ('b1000000-0000-4000-8000-000000000001', 'synthetic:demo:admin', 'demo-admin@example.invalid', 'active'),
 ('b1000000-0000-4000-8000-000000000002', 'synthetic:demo:patient', 'demo-patient@example.invalid', 'active');
insert into auth.account_roles(id, account_id, role_code, scope_type, grant_reason)
values ('b2000000-0000-4000-8000-000000000001',
 'b1000000-0000-4000-8000-000000000001', 'platform_admin', 'platform',
 'Synthetic demo administration test');

set local role hid_identity_api_runtime;
select set_config('app.actor_subject', 'system:auth', true);
insert into identity.demo_requests(id, idempotency_key_sha256, contact_name, contact_email, product_code)
values ('b3000000-0000-4000-8000-000000000001', repeat('a', 64),
 'Synthetic demo contact', 'demo-contact@example.invalid', 'api');
-- As identity-api saves the public form: the same key a second time saves nothing and fails nothing. ON CONFLICT must
-- name no column. With one, PostgreSQL asks the read policy of the new row as well, and this role may not read it, so the
-- row is refused.
do $$ declare saved integer; begin
  for attempt in 1..2 loop
    insert into identity.demo_requests(id, idempotency_key_sha256, contact_name, contact_email, product_code)
    values (gen_random_uuid(), repeat('b', 64), 'Synthetic demo contact', 'demo-contact@example.invalid', 'ehr')
    on conflict do nothing;
    get diagnostics saved = row_count;
    if saved <> 2 - attempt then raise exception 'demo request, attempt %: % saved', attempt, saved; end if;
  end loop;
  begin
    insert into identity.demo_requests(id, idempotency_key_sha256, contact_name, contact_email, product_code)
    values (gen_random_uuid(), repeat('c', 64), 'Synthetic demo contact', 'demo-contact@example.invalid', 'ehr')
    on conflict (idempotency_key_sha256) do nothing;
    raise exception 'a named column is not refused any more: the comment above is out of date';
  exception when insufficient_privilege then null;
  end;
end $$;
do $$ begin
  if exists(select 1 from identity.demo_requests
    where id = 'b3000000-0000-4000-8000-000000000001') then
    raise exception 'anonymous intake could read demo contact details';
  end if;
end $$;

select set_config('app.actor_subject', 'synthetic:demo:patient', true);
do $$ begin
  if exists(select 1 from identity.demo_requests
    where id = 'b3000000-0000-4000-8000-000000000001') then
    raise exception 'ordinary account could read demo contact details';
  end if;
end $$;

select set_config('app.actor_subject', 'synthetic:demo:admin', true);
do $$ begin
  if not exists(select 1 from identity.demo_requests
    where id = 'b3000000-0000-4000-8000-000000000001') then
    raise exception 'permitted platform admin could not read demo request';
  end if;
end $$;
-- The administrators' list, page by page, as identity-api reads it: the cursor carries the last request's time to the
-- microsecond and its id, so requests of one same moment, over two pages, are each shown once.
select set_config('app.actor_subject', 'system:auth', true);
insert into identity.demo_requests(id, idempotency_key_sha256, contact_name, contact_email, product_code, created_at)
select ('b4000000-0000-4000-8000-00000000000' || entry)::uuid, repeat(entry::text, 64), 'Synthetic demo contact',
  'demo-contact@example.invalid', 'migrate', timestamptz '2026-11-02 08:00:00.123456+00' + (entry / 4) * interval '1 microsecond'
from generate_series(1, 5) entry;
select set_config('app.actor_subject', 'synthetic:demo:admin', true);
do $$ declare seen uuid[] := '{}'; page record; after_time text; after_id uuid; begin
  for round in 1..4 loop
    select array_agg(shown.id order by shown.created_at desc, shown.id desc) as ids,
      (array_agg(to_char(shown.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') order by shown.created_at, shown.id))[1] as at,
      (array_agg(shown.id order by shown.created_at, shown.id))[1] as id
    into page from (
      select request.id, request.created_at from identity.demo_requests request
      where request.product_code = 'migrate'
        and (after_time::timestamptz is null or (request.created_at, request.id) < (after_time::timestamptz, after_id))
      order by request.created_at desc, request.id desc limit 2) shown;
    exit when page.ids is null;
    seen := seen || page.ids; after_time := page.at; after_id := page.id;
  end loop;
  if seen is distinct from (select array_agg(('b4000000-0000-4000-8000-00000000000' || entry)::uuid order by entry desc)
    from generate_series(1, 5) entry) then
    raise exception 'demo request pages: %', seen;
  end if;
end $$;
update identity.demo_requests set status = 'contacted', row_version = row_version + 1
where id = 'b3000000-0000-4000-8000-000000000001';
insert into identity.demo_request_events
  (request_id, from_status, to_status, reason, actor_account_id, correlation_id)
values ('b3000000-0000-4000-8000-000000000001', 'new', 'contacted',
 'Synthetic contact attempt', 'b1000000-0000-4000-8000-000000000001', 'synthetic-demo-0001');
do $$ begin
  if not exists(select 1 from identity.demo_request_events
    where request_id = 'b3000000-0000-4000-8000-000000000001') then
    raise exception 'demo state event was not readable to platform admin';
  end if;
end $$;

rollback;
