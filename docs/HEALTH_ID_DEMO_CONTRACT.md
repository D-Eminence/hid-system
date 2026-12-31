# Health ID demo request backend contract

The future Health-id frontend can submit its Book Demo form to the Identity API. This backend contract does not change the current Health-id frontend or make Health ID API a public API signup.

## Public intake

`POST /api/v1/commercial/demo-requests` returns HTTP 202 with `{ "accepted": true, "replayed": false }`. Send an `Idempotency-Key` header containing 16–128 URL-safe characters and an allowed `Origin`. The request body is:

```json
{
  "contactName": "Ada Example",
  "contactEmail": "ada@example.org",
  "contactPhone": "+2348000000000",
  "contactRole": "Operations lead",
  "organizationName": "Example Clinic",
  "organizationType": "clinic",
  "productCode": "ehr",
  "message": "We would like a walkthrough.",
  "sourcePage": "/products/ehr",
  "sourceSection": "closing",
  "ctaLabel": "Book demo",
  "turnstileAction": "book-demo",
  "turnstileToken": "widget-token"
}
```

Only `contactName`, `contactEmail`, `productCode`, `turnstileAction`, and `turnstileToken` are required. Product codes are `ehr`, `migrate`, `laboratory`, `pharmacy`, `outreach`, `api`, and `general`. The API product remains a demo interest code. Optional source fields must describe the page and CTA without including query strings, tokens, patient data, or other personal information. The existing Health-id form's `facility`, `role`, `service`, and `notes` map to `organizationName`, `contactRole`, `productCode`, and `message`. Its current free-text `service` needs an explicit product-code mapping during the later frontend integration.

The backend validates the exact origin and a single-use Turnstile `book-demo` action in staging and production. A repeated idempotency key returns `{ "accepted": true, "replayed": true }` without creating another request. Contact details remain in the Identity-owned table; semantic audit records only the selected product and request ID.

### Email to the Health ID team

Owner decision of 31 December 2026: each stored request, a "Book a demo" or an "Earn with Health ID" one (`sourceSection` `referral`), is also emailed at once to `hello@healthidentitydirectory.com`. The visitor does nothing for it. After the insert commits, Identity calls `POST /api/v1/notifications/demo-request` (workload-authenticated, not routed by the gateway, key `demo-request:<requestId>`) with the stored contact fields, `receivedAt` and the delivery plan. notification-api fixes the recipient and refuses a body that names one. The email is plain text with the message quoted, and a reply goes to the visitor (not when the address is one a provider may refuse as a reply address; the email then says so). A repeated idempotency key sends nothing. The answer above never waits for the email and never changes when it fails: Identity logs the correlation ID, outcome and a safe code (`DEMO_REQUEST_EMAIL_FAILED`), and the request stays in the admin list. An older notification-api answers 404 and nothing is sent, so release notification-api first or together with identity-api.

## Platform administration

`GET /api/v1/admin/demo-requests?status=new&productCode=ehr&limit=50` requires `platform.demo.read` and returns `{ "items": [...], "nextCursor": "..." }`, newest first, with contact, organization, source, status, version, and timestamps. `limit` is 1 to 100, 50 if it is left out. `nextCursor` is null on the last page; otherwise send it back as `cursor`, with the same filters, for the page after it. Text that isn't a cursor of this list is refused with 400 `VALIDATION_FAILED` on the field `cursor`. `POST /api/v1/admin/demo-requests/{requestId}/status` requires `platform.demo.manage`, an `If-Match` header containing the current version, and `{ "status": "contacted", "reason": "Reached the requester by email" }`. States are `new`, `contacted`, `qualified`, and `closed`. Successful transitions write immutable state events and semantic audit in the same transaction. There is no public list, edit, or admin signup route.
