# HID Interface Contract

## Imported medical history (2026-10-03)

Patient self/emergency record summaries add `importedRecords`; staff may read
`GET /api/v1/ehr/patients/:patientId/imported-records` with fresh read consent,
selected membership/facility and `ehr.note.read`. Migration 0062 also adds
preserved health profiles, authorized attachment-download routes, recipient-owned
historical notifications and guarded configuration reads. The current contract
is [CUSTOMER_DATA_COMPLETION.md](CUSTOMER_DATA_COMPLETION.md). Original DTOs and preservation are specified
in [IMPORTED_MEDICAL_HISTORY.md](IMPORTED_MEDICAL_HISTORY.md).

## Current browser and notification boundary

Production browsers call relative `/api/v1/*` URLs on their own approved app
hostname. The app-specific Cloudflare Worker proxies only that versioned
namespace to the fixed AWS origin and never accepts an upstream from browser
input. Cookie sessions are host-only; browser token storage is prohibited.

Authentication OTP commands are purpose-bound and use three stages: start
returns a generic challenge, verify accepts exactly six digits and returns an
opaque one-time completion credential, and complete consumes that credential.
Identity calls Notification API directly over workload authentication; these
credentials never use the ordinary-notification event path. Ordinary domain
events remain minimum-necessary versioned envelopes delivered through outbox,
Event Dispatcher, EventBridge/SQS, Notification Worker, and Novu.

### Patient sessions and self service

`POST /api/v1/auth/patient/login` accepts an email, a Health ID or a phone
number (in the field `email`; see "Patient parity with hid-1.0" below) with the
password and the `patient-login` Turnstile action. It binds a separate patient session to the existing canonical
Identity patient; its actor has no staff roles, facility memberships or platform
permissions. Existing session, refresh and logout routes retain that binding,
host-only Secure/HttpOnly cookies, Origin/CSRF checks and refresh-family reuse
revocation. The server rechecks account eligibility, token version, session and
patient mapping on use.

Session lifetimes (owner decision of 2026-10-28): a patient session lasts 7
days idle and 30 days at most (`AUTH_PATIENT_REFRESH_TTL_SECONDS`, default
604800, 900-604800; `AUTH_PATIENT_ABSOLUTE_TTL_SECONDS`, default 2592000,
3600-2592000). Each refresh renews the idle expiry to the earlier of now plus 7
days and the family's absolute expiry. Staff and platform sessions keep 8 hours
idle and 24 hours at most (`AUTH_REFRESH_TTL_SECONDS`,
`AUTH_ABSOLUTE_TTL_SECONDS`); the access token lasts 15 minutes for both. The
refresh and CSRF cookies expire with the idle expiry. An idle lifetime
configured above its absolute one is capped at it. Sessions issued before this
release keep the absolute expiry stored with them.

Suspended account (owner decision of 2026-10-28): when the password is right
but the account is suspended, blocked or disabled (`auth.accounts.status`
`disabled` or `locked`, or `disabled_until` in the future), patient sign-in
answers `403 ACCOUNT_SUSPENDED` with the detail "This account is suspended.
Contact support@healthidentitydirectory.com." A wrong password, an unknown
email or Health ID, a locked-out principal (5 failures in 15 minutes) and every
other refusal still answer the one `401` "Invalid credentials". The suspended
answer is recorded as a denied sign-in on that account; it neither counts
towards nor clears the lockout, and no hash is upgraded. The 403 is for
patient accounts only: an account that has, or ever had, a platform or
facility role, a staff record or a facility membership (a clinician or platform
administrator, even when its roles are revoked) answers the uniform `401`
"Invalid credentials" on the patient route too, whatever its state, so the
patient route never confirms a workforce password; so does a patient account
that is also a workforce account. Staff sign-in (`POST /api/v1/auth/login`)
is unchanged. Since 0093 the same holds by Health ID and by phone for patients
migrated from hid-1.0 (their bans were migrated as `disabled_until`), and
Google sign-in answers a suspended patient the same `403 ACCOUNT_SUSPENDED`
(below).

### Patient parity with hid-1.0 (0093; owner decisions of 2026-10-28)

Identity's runtime reads `identity.patients` through RLS that shows system:auth
public-enrollment patients only, so the lookups below go through 0093's
SECURITY DEFINER functions and find patients migrated from hid-1.0 as well
(their Health ID sign-in failed before).

**Sign-in and reset with a phone number.** `POST /api/v1/auth/patient/login`
keeps its body field `email`, and `POST /api/v1/auth/otp/start` its field
`identifier`; each takes an email, a Health ID (`HID-` and 6-32 Health ID
characters, any case) or a phone number. A phone is `+` and 7-15 digits
(E.164, any country) or a Nigerian local number, `0` and 10 digits, read as
`+234`; spaces, dots, dashes and brackets anywhere are ignored, and a trunk
`0` typed after `+234` is dropped (`+2340803...` is `+234803...`). Anything
else fails validation (400 `VALIDATION_FAILED`), as a malformed email does.
The phone is looked up by its contact lookup HMAC (`identity.patients.phone_lookup_hmac`,
the same key for sign-up, NIN-route and migrated patients), for an active
patient whose account is not deleted. A Nigerian number is looked up in both
its forms, `+234803...` and `+2340803...`, because hid-1.0 stored a phone as
typed and a patient who typed the trunk `0` after `+234` was migrated with it.
A phone that matches no account, or more than one (across both forms too),
gets the same answer as a wrong email: the dummy hashes are verified and
sign-in answers 401 "Invalid credentials"; the recovery start answers its
usual 202 and sends nothing. Sign-in's lockout (5 failures in 15 minutes) and
the recovery start's cooldown are keyed by the E.164 number, so `0803...` and
`+234803...` share one. Production sends no SMS: a reset started with a phone
sends the code to the account's verified email (`email_verified_at` set) only;
an account without a verified email gets nothing and the answer stays the same.
A reset started with an email or a Health ID is unchanged. Without
`CONTACT_LOOKUP_HMAC_KEY_B64`, a phone sign-in or reset answers 503
`CONTACT_LOOKUP_UNAVAILABLE`. Suspension (above) applies by phone too.

**International phones at sign-up.** `POST /api/v1/identity/patient-enrollments/signup`
takes `phone` as E.164 of any country (`+` and 7-15 digits) or a Nigerian
local number (stored as `+234...`); a refused phone answers 400
`VALIDATION_FAILED` on `phone` with "Enter your phone number with its country
code, like +44 7700 900123, or a Nigerian number like 08012345678." The
activation command admits the same (0093 replaced 0092's `+234`-only rule).

**Google sign-in for a registered patient.** `POST /api/v1/auth/oidc/exchange`
with intent `sign_in` and `patient-login`: a Google identity already linked
signs in as before. When none is linked and Google's token says
`email_verified: true`, and that email is the verified email
(`auth.accounts.email`, `email_verified_at` set) of exactly one active patient
account (migrated hid-1.0 patients included), the Google account is linked to
it (`auth.external_identities`, source `hid-google-verified-email-link`, audit
`auth.google.auto-link`, inbox `SECURITY_GOOGLE_LINKED`) and the patient is
signed in exactly as a linked Google sign-in is (session, cookies,
`x-csrf-token`, `auth.google.login` audit). Otherwise:

| Case | Answer |
| --- | --- |
| No patient account has the email | `404 GOOGLE_NOT_REGISTERED` "This Google account is not registered on Health ID. Use Sign Up first." |
| Two or more patients have it (one account's email, another patient's contact email), the one account's email is not verified or is another, the account is pending a reset, it already has another Google link, or this Google subject is linked to another account | `409 GOOGLE_LINK_REQUIRED` "Sign in with your password, then link Google from Settings." |
| The patient is suspended (also when this Google subject is linked to a suspended patient) | `403 ACCOUNT_SUSPENDED`, B1's detail |
| No verified email, a workforce account (never linked), or anything else | `401 GOOGLE_SIGN_IN_DENIED`, as before |

Each refusal is recorded as a failed sign-in with its code as the reason. Staff
Google sign-in is unchanged. With intent `enroll` (the sign-up page's Google
button), a verified email a patient account already uses (account email or
patient contact email) answers `409 GOOGLE_ACCOUNT_EXISTS` "You already have a
Health ID. Sign in with Google instead." and starts no sign-up; another
account's email still answers 409 `GOOGLE_EXISTING_ACCOUNT_LINK_REQUIRED`, and
a Google identity already linked still signs in. Accepted risk (owner's rule):
Google's `email_verified` for a non-Gmail address means Google verified it
once. There is no unlink route; support removes a link.

**Inbox notices.** Written into the existing inbox
(`GET /api/v1/identity/me/notifications`), each in the transaction of its event:

| Code | `resourceType` | `resourceId` | `metadata` | When |
| --- | --- | --- | --- | --- |
| `SECURITY_PASSWORD_RESET_REQUESTED` | `account` | null | `{}` | A recovery start that created a challenge for the patient's account, at most once an hour |
| `SECURITY_PASSWORD_CHANGED` | `account` | null | `{}` | A completed recovery |
| `SECURITY_GOOGLE_LINKED` | `account` | null | `{}` | A Google link, from Settings or automatic |
| `CONSENT_GRANT_ENDED_BY_CLINICIAN` | `consent-grant` | the grant | `{ "facilityName" }` only | A clinician ends their own access before it expires (`identity.close_own_consent_grant`); never on a replay, never after expiry, never the clinician's reason |

Security notices carry no PHI and no secret, are written only for an account's
active patient (never a staff-only or deleted account), never fail the sign-in,
reset or link they belong to, and are written once per event.

**Unread count.**

```text
GET /api/v1/identity/me/notifications/unread-count
```

Patient session only. `200 { "unread": number }`: unread inbox items plus
unread imported hid-1.0 notifications, at most 1000. Not audited when it
succeeds (the portal polls it); a staff session answers 403
`PATIENT_SESSION_REQUIRED`, a revoked or ended session 403
`PATIENT_ACCESS_DENIED`.

**Access log.**

```text
GET /api/v1/identity/me/access-log?limit=<1..100, default 50>&before=<opaque cursor>
```

Patient session only. `200 { "events": [ { "id", "at", "action", "actorKind",
"actorName", "facilityName" } ], "nextBefore": string | null }`, newest
first: `id` is a string, `at` an ISO time (milliseconds, `Z`), `action` one of
`viewed`, `changed`, `access_granted`, `access_ended`, `emergency_access`,
`actorKind` one of `clinician`, `facility`, `patient`, `support`, `system`,
`actorName` the clinician's name or null, `facilityName` or null. It is read
from the patient's own successful audit events that record a clinician (or a
facility's system) reading or changing the record (EHR, Lab and Pharmacy
reads, lists and writes, document downloads and OCR source reads, OCR reads,
routed orders sent and withdrawn, and read, accepted, marked cannot complete
or wrong patient, or corrected by the receiving laboratory or pharmacy, work
items accepted, a lookup by Health ID), the patient's approval of an
access request and a clinician's use of the Access PIN (`access_granted`), a
clinician closing their access and the patient revoking it (`access_ended`)
and break-glass (`emergency_access`). Refused and failed attempts, request
interceptor rows, authorization checks, replays, the patient's own reads and
imported hid-1.0 rows are not shown; nothing about other patients and no
record contents, resource ids, reasons, addresses or user agents. Consecutive
views (or changes) by one person at one facility less than 10 minutes apart are
one entry at the latest time. `nextBefore` is the cursor for the next page
(`before`); null at the end. A page reads at most 2000 audit rows, so a page
can hold fewer entries than `limit` while `nextBefore` is still set. Each read
is audited as `identity.patient.self.access-log`. 400
`INVALID_ACCESS_LOG_LIMIT`, 400 `INVALID_ACCESS_LOG_CURSOR`, 403
`PATIENT_SESSION_REQUIRED` (staff), 403 `PATIENT_ACCESS_DENIED` (session no
longer live).

An Identity image before 0093's release does not serve the two GET routes
(404), answers phone sign-in and reset with 400 `VALIDATION_FAILED`, and keeps
its Google refusals; the website treats a 404 as not available yet.

### Patient profile parity with hid-1.0 (0094; owner decisions of 2026-10-28)

Patient sessions only on every Identity route below (`@PatientOnly`: a staff
session answers 403 `PATIENT_SESSION_REQUIRED`; a revoked or ended session 403
`PATIENT_ACCESS_DENIED`); every write is a cookie write with Origin and
`x-csrf-token`, as the other patient writes. Every success writes its own
audit row in its transaction, with no contact, code, photo or health value in
it; the interceptor records refusals.

**`GET /api/v1/identity/me` gains four keys** (and `emailVerified`, for the
profile's "email verified" item): `"email": string | null` (the account's
email, the one sign-in and recovery use), `"emailVerified": boolean`,
`"phone": string | null` (E.164; the website masks it), `"phoneVerified":
boolean` and `"hasPhoto": boolean`. The phone is null when there is none and
also for a phone migrated from hid-1.0 until the patient changes it (it is
encrypted with the migration's key, which Identity does not hold; phone
sign-in still finds it). A phone is verified only while it is the NIN route's
verified contact; a sign-up's declared phone and a changed phone are not
(production sends no SMS). Every other key is unchanged.

**Hospital and HMO.**

```text
GET /api/v1/identity/me/profile-details
PUT /api/v1/identity/me/profile-details   { "hospitalCurrentlyUsing": string | null, "hmoName": string | null, "expectedVersion": number }
```

Both answer `{ "hospitalCurrentlyUsing": string | null, "hmoName": string |
null, "rowVersion": number }`. Before the first save `rowVersion` is 0 and the
hospital is the one the patient declared at sign-up, if any; the first save
sends `expectedVersion: 0`. Values are trimmed (blank is null), at most 120
characters, no control characters (400 `PROFILE_DETAILS_INVALID` on the
field); a stale version answers 409 `VERSION_CONFLICT`. Free text, as
hid-1.0; the website offers the sign-up hospital picker. The read is audited
as `identity.patient.self.profile-details`, a save as
`identity.patient.profile-details.update`.

**Photo.**

```text
PUT    /api/v1/identity/me/photo   { "mediaType": "image/jpeg" | "image/png", "data": "<base64>" }   -> { "hasPhoto": true }
GET    /api/v1/identity/me/photo   -> the image bytes
DELETE /api/v1/identity/me/photo   -> { "hasPhoto": false }
```

The browser crops and re-encodes to a JPEG of at most 256 x 256 (the largest of
256, 224, 192, 160 and 128 px, best quality first, whose JSON body is at most
8,000 bytes) and drops all metadata; the
server checks again: strict base64 of at most 300 KB decoded (the route
admits a body of about 410 KB; every other Identity route keeps 256 KB), the
type proved by the magic bytes (JPEG `FF D8 FF` ... `FF D9`; PNG signature,
`IHDR` first, `IEND` last), so nothing may follow the image, the frame size
read from the JPEG start-of-frame or PNG `IHDR`, 1 to 1024 pixels a side, and
no Exif, XMP, IPTC or PNG text chunk. Anything else answers 400 `PHOTO_INVALID`.
At the production edge the request body must stay under 8,192 bytes: the
regional WAF in front of the API (AWS managed rule group
`AWSManagedRulesCommonRuleSet`, rule `SizeRestrictions_BODY`, on the public
ALB) answers 403 to a larger body before the gateway or Identity sees it. So
in practice the base64 JSON body carries a JPEG of at most about 6 KB (6,100
bytes); the website keeps the body under that limit. Identity's own limits
above are unchanged (they are what a request that reaches Identity meets).
It is stored encrypted in the database (AES-256-GCM with
`NIN_ENCRYPTION_KEY_B64`, bound to the patient and the image's sha256; no new
AWS infrastructure). `GET` answers the bytes with `Content-Type` the stored
type, `Content-Disposition: inline`, `Cache-Control: private, no-store` and
`X-Content-Type-Options: nosniff`, or 404 `PHOTO_NOT_FOUND`; it is not
audited when it succeeds (the header shows it on every page). `DELETE`
answers `{ "hasPhoto": false }` whether or not one was saved. Clinicians do
not see the photo. Without the encryption key a save or read answers 503
`PROFILE_PROTECTION_UNAVAILABLE`.

**Changing the email or the phone.**

```text
POST /api/v1/identity/me/contact-changes   { "channel": "email", "email": string, "currentPassword": string }
  -> { "changeId", "maskedContact", "expiresInSeconds", "resendAfterSeconds" }
POST /api/v1/identity/me/contact-changes/{changeId}/verify   { "code": "123456" }   -> { "email": string }
POST /api/v1/identity/me/contact-changes   { "channel": "phone", "phone": string, "currentPassword": string }
  -> { "phone": string, "phoneVerified": false }
```

Both channels need the current password (bcrypt for an account migrated from
hid-1.0, else argon2id): a wrong one answers 403 `PASSWORD_INCORRECT`. Every
attempt is counted, under the account's budget lock and before the hash is
checked (a right password gives its count back), so at most four passwords
are checked in 15 minutes however many requests arrive at once; the next
attempt answers 429 `CONTACT_CHANGE_RATE_LIMITED` and blocks contact changes
for 15 minutes. For 24 hours after an OTP account recovery both channels,
and the verify step, answer 403 `PATIENT_RECENT_RECOVERY_HOLD` before the
password is checked (as emergency contacts, access approvals and the Access
PIN: REC-NOTIFY), so whoever recovered the account with a code cannot also
move its email or phone. An account without a password (Google only)
answers 409 `PASSWORD_REQUIRED` "Set a password first to change your contact
details." A contact another account, patient or staff record holds answers
409 `CONTACT_UNAVAILABLE` "That email address or phone number can't be
used." with no further detail; the refused attempt counts toward the limits
and is audited as denied. A malformed or mixed body answers 400
`CONTACT_INVALID` (or `VALIDATION_FAILED`).

- Email: a patient account that is also a staff login (a platform role, a
  staff record or a facility membership: its email is the staff sign-in too)
  answers 409 `CONTACT_CHANGE_STAFF_ACCOUNT` "This account is also used to
  sign in as facility staff, so its email can't be changed here. Contact
  Health ID support to change it.", at the start and at verify. The new
  address (normalized to lower case) must differ from the account's verified
  address (400 `CONTACT_UNCHANGED` "That is already the email address on your
  account."). The account's own address while it is not verified
  (`emailVerified: false`) is accepted and goes through the same code step: on
  success it becomes verified and nothing else changes (no Google link,
  recovery code or session ends, and no notice is sent, since the previous
  address is the same one). A 6-digit code goes to the NEW address ("Confirm
  your new Health ID email address", hid-1.0's design, naming neither the
  patient nor the Health ID, since the address is not yet proved to be theirs;
  an older notification-api gets the generic `EMAIL_VERIFY` code instead); it
  expires after `OTP_EXPIRY_SECONDS` (300), allows `OTP_MAX_ATTEMPTS` (5)
  tries, and a new start is refused for `OTP_RESEND_COOLDOWN_SECONDS` (60) and
  after five in an hour (429 `CONTACT_CHANGE_RATE_LIMITED`); a new start
  replaces the open one. A code that cannot be delivered answers 422
  `CONTACT_CODE_UNDELIVERABLE`. `maskedContact` is the address as
  `n•••@example.com`. Verify: a wrong, used or expired code answers 400
  `OTP_INVALID_OR_EXPIRED` (the attempt is counted first; the fifth wrong one
  ends the change); an address taken meanwhile answers 409
  `CONTACT_UNAVAILABLE`. On success the account's email becomes the new
  address, verified, and so does the patient's contact email: sign-in,
  recovery, Google's automatic link and Novu's emails use it from then on, and
  the old address is free. Whoever holds the old mailbox keeps nothing it gave
  them: a Google account linked automatically because Google verified the old
  address no longer signs in (a Google account the patient linked or signed up
  with stays linked; the patient can link the unlinked one again from
  Settings, with the password, and it is then an explicit link, announced as
  `SECURITY_GOOGLE_LINKED`; another account still cannot link it), open
  recovery codes (password reset and hid-1.0 recovery) no longer complete, and
  the account's other sessions end (the caller's session and its refreshes go
  on). The OLD address gets "Your Health ID email was changed" (best-effort,
  after the answer), with the new one masked from letters, digits, "." and "-"
  only (any other character as "•", an international domain in punycode), so
  that no spelling of the new address can stop the notice.
- Phone: E.164 of any country or a Nigerian `0` and 10 digits (as sign-up;
  400 `CONTACT_INVALID` otherwise). It takes effect at once: phone sign-in
  and reset use the new number, the old one stops working, and the answer
  says `phoneVerified: false`. The number the profile already shows answers
  400 `CONTACT_UNCHANGED` "That is already the phone number on your account."
  and nothing is sent; a stored number the profile cannot show (one migrated
  from hid-1.0, under the migration's key) entered again is written again
  under Identity's key, as a change (announced, `phoneVerified: false`), so
  GET me shows it from then on. A number another patient holds, in either of
  a Nigerian number's stored forms, answers 409; five changes an hour at most
  (429). The account's verified email gets "Your Health ID phone number was
  changed" (best-effort), with the new number masked; an account without a
  verified email gets nothing.

A phone change ends no session and no recovery code. Audit:
`identity.patient.contact-change.start` (success, or denied for an
unavailable address), `.delivery` (failure: a code that could not be
delivered ended the change), `.verify` (refused codes, denied) and
`.complete` (resource type `patient-contact-change`, details
`{ channel, result }`, and for a completed email change the counts
`otherSessionsRevoked`, `recoveryCodesInvalidated`, `googleLinksRevoked`, or
`addressUnchanged: true` when the account's own address was verified),
and `auth.google.auto-link.revoke` (resource type `account`) when a Google
link ended; never an address, a number or a code.

**The patient's health information (EHR).**

```text
GET /api/v1/ehr/me/health-profile
PUT /api/v1/ehr/me/health-profile   { "bloodGroup", "genotype", "allergies", "currentMedications", "chronicConditions", "medicalNotes", "expectedVersion" }
```

Patient session (Identity authorizes it, as `GET /ehr/me/records`), facility
optional. Both answer `{ "bloodGroup": "A+" | "A-" | "B+" | "B-" | "AB+" |
"AB-" | "O+" | "O-" | null, "genotype": "AA" | "AS" | "AC" | "SS" | "SC" |
"CC" | null, "allergies", "currentMedications", "chronicConditions",
"medicalNotes": string | null, "rowVersion": number, "updatedAt": ISO | null }`.
Nothing saved is all null, `rowVersion` 0, `updatedAt` null; the website then
starts the form from the imported hid-1.0 profile (`importedHealthProfile` of
`GET /ehr/me/records`) and saves it as the patient's. Text is trimmed (blank
is null; CRLF is a newline), at most 1000 characters, no control character
but the newline (400 `HEALTH_PROFILE_INVALID`); another list value fails
validation (400 `VALIDATION_FAILED`); a stale `expectedVersion` answers 409
`VERSION_CONFLICT`. As for the photo, the request body must stay under 8,192
bytes at the production edge (the WAF answers 403 to a larger one before EHR
sees it): four 1000-character texts fit when they are plain ASCII, but text
with many accented or non-Latin characters (two or more bytes each in UTF-8)
can pass the limit, so the website keeps the body under it. Stored apart from
clinician records and from the imported profile; audited as
`ehr.patient.self.health-profile.read` and `.update` (the fields set, never
their values).

```text
GET /api/v1/ehr/patients/{patientId}/reported-health-profile
```

A clinician with `ehr.note.read` and `X-Facility-ID`/`X-Purpose-Of-Use`,
authorized and audited exactly as the chart's other reads
(`ClinicalRepository.run`, `read_records`; database RLS checks the same grant
again): `200` with the six fields and `updatedAt` (no `rowVersion`; all null
when the patient entered nothing), 403 `CONSENT_REQUIRED` without current
access. The read is audited as `ehr.record.read` on resource type
`patient-reported-health-profile`, which the patient's access log shows as a
view. The website labels it "Reported by the patient".

An Identity or EHR image before 0094's release answers these routes 404 and
`GET /identity/me` without the new keys; the website hides each section then.

### Patient sharing (0095, B4; owner decisions of 2026-10-28)

Patient routes are `@PatientOnly` (a staff session answers 403
`PATIENT_SESSION_REQUIRED`); every POST is a cookie write with Origin and
`x-csrf-token`. Staff routes need a staff session, `X-Facility-ID`,
`X-Purpose-Of-Use: direct-care` and `identity.consent.write`. Errors are
problem+json with `code` and a patient-written `detail`; unknown fields answer
400 `VALIDATION_FAILED`. Every request body is under 1 KB. While
`PATIENT_SHARES_ENABLED` is `false` (code default `true`; production sets no
key) every route below answers 404, as an Identity before 0095 does.

- `POST /api/v1/identity/me/share-providers/search` `{ query }` (3-80
  characters): 200 `{ items: [{ membershipId, clinicianName, role:
  'doctor'|'clinician'|'nurse', facilityName, organizationName, newOnHealthId
  }] }`, at most 10, never an email, phone, licence or account id; 400
  `SHARE_SEARCH_QUERY_INVALID`; 429 `SHARE_SEARCH_LIMITED` (30 an hour per
  account); 503 `SHARE_UNAVAILABLE`.
- `POST /api/v1/identity/me/shares` with `Idempotency-Key`: `{ membershipId,
  level: 'view_only'|'clinical_review'|'clinical_collaboration', duration:
  '24h'|'7d'|'30d'|'until_revoked' }`: 201 `{ consentGrantId, membershipId,
  scope, level, duration, startsAt, expiresAt, clinicianName, facilityName,
  replacedConsentGrantId, replayed: false }` (200 with `replayed: true` for a
  replay); 403 `PATIENT_RECENT_AUTH_REQUIRED` (sign-in older than 10 minutes),
  `PATIENT_RECENT_RECOVERY_HOLD`; 404 `SHARE_PROVIDER_UNAVAILABLE`; 409
  `IDEMPOTENCY_KEY_REUSED`; 429 `SHARE_CREATE_LIMITED` (20 a day). The
  clinician is emailed (`share-received`, no patient name or Health ID). A
  share is ended with `POST /identity/me/consent-grants/:grantId/revoke`.
- `GET /api/v1/identity/me/access-history`: each item gains `shareLevel`,
  `shareDuration` and `clinicianName`, null unless the grant came from a share
  or a confirmed invitation.
- `GET /api/v1/identity/me/share-invitations` (the website's served probe): 200
  `{ items: ShareInvitation[], limits: { maxOpen: 20, maxNewPerDay: 5,
  remainingToday } }`, open invitations and those ended in 30 days, newest
  first, at most 50; `ShareInvitation` = `{ invitationId, reference,
  inviteeEmail, inviteeName, level, duration, status:
  'pending'|'accepted'|'confirmed'|'cancelled'|'expired', createdAt, expiresAt,
  acceptedAt, deliveryOutcome: 'pending'|'sent'|'not_confirmed', offer: {
  clinicianName, role, facilityName, organizationName, newOnHealthId } | null
  (accepted only), consentGrantId (confirmed only) }`.
- `POST /api/v1/identity/me/share-invitations` with `Idempotency-Key`: `{
  email, name?, level, duration }`: 201 `{ invitationId, reference, status:
  'pending', expiresAt, deliveryOutcome: 'sent'|'not_confirmed', replayed }`,
  the same whether or not the address is registered (200 for a replay); 400
  `SHARE_INVITATION_EMAIL_INVALID`; 403 `PATIENT_RECENT_RECOVERY_HOLD`; 409
  `SHARE_INVITATION_ALREADY_OPEN`, `SHARE_INVITATION_TOO_MANY_OPEN` (20 open),
  `IDEMPOTENCY_KEY_REUSED`; 429 `SHARE_INVITATION_LIMITED` (5 a day). Past 3
  emails a day to one address the invitation is created and no email is sent
  (`not_confirmed`).
- `POST /api/v1/identity/me/share-invitations/:invitationId/cancel`: 200 `{
  invitationId, status: 'cancelled', replayed }`; 404
  `SHARE_INVITATION_NOT_FOUND`; 409 `SHARE_INVITATION_NOT_CANCELLABLE`.
- `POST /api/v1/identity/me/share-invitations/:invitationId/confirm`: 201 `{
  invitationId, status: 'confirmed', consentGrantId, scope, level, duration,
  startsAt, expiresAt, clinicianName, facilityName, replacedConsentGrantId,
  replayed }` (200 on a repeat); 403 as `shares`; 404
  `SHARE_INVITATION_NOT_FOUND`; 409 `SHARE_INVITATION_NOT_ACCEPTED`,
  `SHARE_PROVIDER_UNAVAILABLE`.
- Staff `GET /api/v1/identity/shared-with-me`: 200 `{ items: [{
  consentGrantId, patientId, hid, fullName, level, duration, scope, startsAt,
  expiresAt }] }`, the active shares to the caller's membership, at most 100.
- Staff `GET /api/v1/identity/share-invitations`: 200 `{ eligible, items: [{
  invitationId, reference, inviteeName, level, duration, createdAt, expiresAt
  }] }`, the pending invitations to the caller's verified sign-in email; no
  patient identity.
- Staff `POST /api/v1/identity/share-invitations/:invitationId/accept`: 200 `{
  invitationId, status: 'accepted', acceptedAt, replayed }`; 404
  `SHARE_INVITATION_NOT_FOUND`; 403 `SHARE_PROVIDER_NOT_ELIGIBLE`; 409
  `SHARE_INVITATION_NOT_PENDING`. The patient gets `SHARE_INVITATION_ACCEPTED`.

"Your records were opened": after every allowed staff authorization that
carries a non-emergency grant (`service/patients/:id/record-read-authorization`,
`authorization/check`, `service/authorization/check`, `patient-lookup`; never
`service/authorization/precheck` or `consent-status`), Identity notes the access once per patient, facility and Africa/Lagos day (at
most 10 a day), after the answer and never failing it: the inbox item
`RECORDS_OPENED` (resource `record-access`, metadata `facilityName`,
`accessKind` standard, share or pin) and, for a verified email with
notifications on, the email `record-access-alert` naming nothing but the time
(`RECORD_ACCESS_EMAIL_ENABLED`, default `true`). Other inbox codes:
`SHARE_INVITATION_ACCEPTED` (`facilityName`) and `SHARE_INVITATION_EXPIRED`
(resource `share-invitation`). notification-api gains `POST
notifications/patient-share-invitation`, `share-received` and
`record-access-alert` (fixed fields only; an older notification-api's 404 is a
definitive non-send).

### Delete my account (0096, B5; main 0064, owner decisions of 2026-10-28)

Patient routes, `@PatientOnly` and `@AuditFailuresOnly` (the SECURITY DEFINER
commands audit each success); every POST is a cookie write with Origin and
`x-csrf-token`; bodies are under 200 bytes. While `ACCOUNT_DELETION_ENABLED` is
`false` (code default `true`; production sets no key) every route below answers
404, as an Identity before 0096 does, and deletions already scheduled still
complete. Deletion closes the login only: the patient, the NIN binding,
clinical, consent and access, audit, authentication and notification records
are all kept.

- `GET /api/v1/identity/me/account-deletion` (the website's served probe): 200
  `{ waitingPeriodSeconds, confirmationTtlSeconds, request: null | { requestId,
  state: 'awaiting_confirmation'|'pending'|'blocked'|'cancelled'|'completed'|
  'expired'|'superseded', requestedAt, confirmationExpiresAt, scheduledFor,
  blockedReasonCode: 'LEGAL_HOLD'|'RETENTION_POLICY_UNAVAILABLE'|
  'WORKFORCE_ACCOUNT'|null, cancelledAt, cancellable } }`; 403
  `PATIENT_ACCESS_DENIED`.
- `POST /api/v1/identity/me/account-deletion` (no body): 201 `{ requestId,
  confirmationToken (43-character base64url, single use; only its SHA-256 is
  stored), confirmationExpiresAt (10 minutes), waitingPeriodSeconds }`; 403
  `PATIENT_RECENT_AUTH_REQUIRED` (sign-in older than 10 minutes),
  `PATIENT_RECENT_RECOVERY_HOLD` (24 hours after an OTP recovery),
  `PATIENT_SESSION_REQUIRED`; 409 `ACCOUNT_DELETION_ALREADY_PENDING`; 429
  `ACCOUNT_DELETION_RATE_LIMITED` (the sixth in a day); 503
  `ACCOUNT_DELETION_UNAVAILABLE`.
- `POST /api/v1/identity/me/account-deletion/confirm` `{ requestId (uuid v4),
  confirmationToken, confirmation }` (`DELETE MY ACCOUNT`, any case and
  spacing): 200 `{ requestId, state: 'pending'|'blocked'|'completed',
  scheduledFor, blockedReasonCode }`; 403
  `ACCOUNT_DELETION_CONFIRMATION_INVALID` (wrong token or phrase, or already
  used; the fifth failure expires the request),
  `ACCOUNT_DELETION_CONFIRMATION_EXPIRED`, `PATIENT_RECENT_AUTH_REQUIRED`; 400
  `INVALID_ACCOUNT_DELETION_COMMAND`; 503.
- `POST /api/v1/identity/me/account-deletion/cancel` `{ requestId }`: 200 `{
  requestId, state: 'cancelled', replayed }`; 404 `ACCOUNT_DELETION_NOT_FOUND`;
  409 `ACCOUNT_DELETION_NOT_CANCELLABLE` (completed, blocked, expired or due);
  503.

The login stops working at `scheduledFor` (14 days after confirmation); the
sweeper completes the deletion within a minute: sessions, federated links, the
access PIN, patient-granted access (approvals, PIN grants and 0095's shares;
break-glass is untouched), pending access requests and notification devices are
closed, emergency contacts deactivated, open share invitations cancelled, a
pending contact change invalidated and pending records-opened emails
suppressed. Inbox codes (resource `account-deletion`, the request id):
`ACCOUNT_DELETION_SCHEDULED` (`scheduledFor`), `ACCOUNT_DELETION_CANCELLED`
(`{}`), `ACCOUNT_DELETION_BLOCKED` (`reasonCode`). Emails, durable and sent by
the sweeper to the account's verified email: notification-api `POST
notifications/account-deletion` `{ channel: 'email', recipient, kind:
'scheduled'|'cancelled'|'completed', scheduledFor (scheduled only), plan? }`,
keyed `account-deletion:<requestId>:<kind>`; no name, Health ID or record.

### Phone and computer notifications (0097, B6; owner decisions of 2026-10-28)

Standard Web Push (RFC 8030) with VAPID (RFC 8292) and no payload: the service
worker shows the fixed "Health ID / You have a new notification." and opens
Notifications. Patient routes under `identity/me/web-push`, `@PatientOnly` and
`@AuditFailuresOnly` (the SECURITY DEFINER commands audit each success); the
PUT and the POST are cookie writes with Origin and `x-csrf-token`. While push is
not configured (Identity needs a valid `WEB_PUSH_VAPID_PUBLIC_KEY` and
`WEB_PUSH_SUBJECT`; production sets neither until the owner creates the key
pair) every route below answers a plain 404, a malformed body too, as an
Identity before 0097 does: a middleware answers it before authentication, the
Origin and CSRF checks and the ValidationPipe, so a request without a session
gets the same 404 with no token check, control read or audit row; the website
hides the section. Problems: 403 `PATIENT_SESSION_REQUIRED` (a non-patient session,
or the database's 42501: no live patient session), 503 `WEB_PUSH_UNAVAILABLE`
(any other database error, never its message).

- R1 `GET /api/v1/identity/me/web-push`: 200 `{ applicationServerKey (87
  base64url), keyId (16 hex: SHA-256 of the key's 65 bytes), limit: 10,
  subscriptions: [{ id, endpointDigest (64 hex), pushService:
  'fcm'|'mozilla'|'apple'|'windows', thisSignIn, keyCurrent, createdAt, boundAt,
  lastDeliveredAt | null }] }`, the account's active subscriptions, most
  recently bound first; never an endpoint, ciphertext, key, session or family id.
- R2 `PUT /api/v1/identity/me/web-push/subscription` `{ endpoint, expirationTime
  (null or a number, ignored), keys: { p256dh, auth }, keyId }` (at most about
  2.3 KB): 200 `{ id, created, endpointDigest, pushService }`; `created: false`
  when the endpoint was already this account's (now bound to this sign-in, same
  id). Checked in this order: the body (400 `VALIDATION_FAILED`), the keys (65
  bytes beginning 0x04 and 16 bytes, with or without padding; never stored; 400
  `WEB_PUSH_SUBSCRIPTION_INVALID`), the endpoint (rule E: at most 2048
  characters, its WHATWG serialization exactly itself, https, no user info,
  port, `#` (an empty fragment too) or empty query (a bare `?`), else 400
  `WEB_PUSH_SUBSCRIPTION_INVALID`; a host that is an IP
  literal or not exactly `fcm.googleapis.com`, `updates.push.services.mozilla.com`,
  `web.push.apple.com` / `*.push.apple.com` or `*.notify.windows.com`: 400
  `WEB_PUSH_SERVICE_UNSUPPORTED`), the key id (409 `WEB_PUSH_KEY_CHANGED`: reload
  R1 and subscribe again), 30 an hour per account (429 `WEB_PUSH_RATE_LIMITED`),
  the contact key (503). The endpoint is stored AES-256-GCM encrypted (the
  emergency contacts' key, associated data
  `identity:web-push-subscription:<id>:endpoint`) and as its SHA-256. One
  subscription per sign-in (a new endpoint replaces the sign-in's old one), at
  most 10 per patient (the least recently bound is removed), an endpoint on one
  account only (another account's subscription of the same browser is removed).
- R3 `POST /api/v1/identity/me/web-push/subscription/remove` `{ endpoint }` (an
  https URL of at most 2048 characters whose serialization is itself; no
  allowlist): 200 `{ removed: true|false }`, idempotent, never rate limited; 400
  `WEB_PUSH_SUBSCRIPTION_INVALID`.

A subscription belongs to the sign-in (the session family) that turned it on and
is pushed to only while that sign-in is live: not revoked, idle-expired or past
its absolute end, the current token version, the account active and not
deletion-due, the patient active (a temporary suspension pauses pushes and keeps
the subscription). Signing out turns notifications off on that device: the
website removes the subscription first, and the sweeper erases any subscription
whose sign-in has ended (`session_ended`, or `account_closed`). Account deletion
erases them in its completion. Every new unread inbox item makes the sweeper
send at most one push per subscription per 2 minutes; retries after 1, 2, 4, 8
and 16 minutes (a Retry-After up to an hour is honoured), the sixth failure
gives up that round; a 404 or 410 from the push service removes the
subscription; any other refusal waits an hour and the third in a row removes it.

- N1 (notification-api, not routed by the gateway) `POST
  /api/v1/notifications/web-push` `{ endpoint, vapidKeyId }`, workload
  authentication and `Idempotency-Key: web-push:<subscriptionId>:<claimedThrough
  epoch ms>` as the other routes: 202 `{ requestId, outcome:
  'accepted'|'gone'|'retry'|'rejected', pushStatus: number|null,
  retryAfterSeconds: number|null, safeCode: string|null }`; 404
  `WEB_PUSH_NOT_CONFIGURED` while its public key, private key
  (`WEB_PUSH_VAPID_PRIVATE_KEY`, held by notification-api only) and subject are
  not all valid and matching (Identity retries; it never removes a subscription
  for this); 400 `WEB_PUSH_ENDPOINT_NOT_ALLOWED` (rule E); 409
  `WEB_PUSH_KEY_MISMATCH`. The push: `POST <endpoint>` with `TTL: 14400`,
  `Urgency: normal`, `Topic: hid-inbox`, `Authorization: vapid t=<ES256 JWT: aud
  the endpoint's origin, exp 12 hours, sub the subject>, k=<public key>`, an empty
  body, no Content-Type, Content-Encoding or Crypto-Key, redirects never followed,
  timed out after the lower of `NOTIFICATION_PROVIDER_TIMEOUT_MS` and 5 seconds
  (inside Identity's 8-second wait for N1). 2xx accepted; 404/410 gone; 429 and 5xx retry; 3xx and other 4xx rejected;
  timeouts and transport errors retry. Logs the push service, status and outcome
  only.

`GET /api/v1/identity/me` returns the authenticated patient's profile and HID.
`GET /api/v1/identity/me/access-history` returns at most 50 safe grant summaries;
grant status does not assert notification delivery. Access-history items
include `breakGlass` and `patientRevocable`, both booleans and never both true;
the limit of 50 keeps the grants the patient can revoke before any others, and
the items are listed newest first.
`POST /api/v1/identity/me/consent-grants/:grantId/revoke` (`{ "reason" }`, 3 to
500 characters) revokes a grant the patient gave (patient-approved or
PIN-derived) and answers `200 { consentGrantId, status: "revoked", revokedAt,
replayed }`; a repeat, or a grant already revoked otherwise, answers
`replayed: true`. Break-glass and workforce grants, and an expired grant,
answer `409 CONSENT_COMMAND_CONFLICT`; another patient's or an unknown grant
`404 CONSENT_RESOURCE_NOT_FOUND`; a session that is no longer live `403
CONSENT_COMMAND_DENIED`; a short reason `400`; a staff session `403
PATIENT_SESSION_REQUIRED`. Revoking needs no recent sign-in and is never held
after an account recovery. `GET /api/v1/ehr/me/records`
returns at most 50 completed encounters and 50 current signed/amended note
revisions, after fresh Identity authorization through the EHR workload caller.
These routes accept no browser-selected patient identity. Patient record access
is read-only and owning-service disclosure/audit is atomic. The internal
`GET /api/v1/identity/service/patient-self-authorization` requires both the
current patient session and the exact authenticated EHR workload caller.

`POST /api/v1/identity/me/verification/nin` is a separate patient-session
command for QoreID evidence verification and progressive NIN binding. Its body
is `{ "nin": "<11-digit-NIN>", "dateOfBirth"?: "YYYY-MM-DD" }`; it returns only
a normalized provider/result state, optional opaque provider reference, and
timestamp. `dateOfBirth` is required when the profile has none (a patient who
signed up without a NIN, 0092; 400 `VALIDATION_FAILED` on `dateOfBirth` if
missing or invalid); the NIN record must then carry that date and the
profile's first and last name in either order (else 409
`PATIENT_NIN_DETAILS_MISMATCH`), and on success the record's date of birth is
stored on the profile. A profile with a date of birth keeps using it; a stated
date that differs is refused 409 `PATIENT_NIN_DETAILS_MISMATCH` before any
lookup. It accepts no other identity attributes and never creates a patient.
It is on unless `QOREID_PATIENT_SELF_NIN_BINDING_ENABLED=false` (owner decision
of 2026-10-27) and needs QoreID enabled; it does not expose provider
credentials or tokens. `GET /api/v1/identity/me` answers `ninVerified`
(a verified, unrevoked NIN identifier is bound).

QoreID is asked once per NIN (0137, Q109; docs/QOREID_VERIFICATION_CONTRACT.md,
"One QoreID check per NIN"): this route, `POST
/api/v1/identity/patient-enrollments` and the registration desk reuse a stored
answer. A check of a NIN another request is checking answers 409
`NIN_CHECK_IN_PROGRESS` ("We are still checking this NIN. Please wait a minute,
then try again."); a NIN held after a check QoreID may have charged without an
answer HID could keep answers 409 `NIN_CHECK_HELD` ("We could not finish
checking this NIN. Please try again in 5 minutes." or "... in 6 hours.");
both carry `retryAfterSeconds` and make no QoreID call and no evidence row. A
caller whose wait ends before QoreID answers gets 504 `QOREID_TIMEOUT` ("The NIN
check is taking longer than usual. Please wait a minute, then try again."): the
check goes on and its answer is kept for the retry. 503 `NIN_CHECK_UNAVAILABLE`
means nothing was sent. A client shows the message and offers to try again
after `retryAfterSeconds`; it never retries on its own.

A NIN QoreID has no record of (owner Q117) gets one answer on this route,
`POST /api/v1/identity/patient-enrollments` and the registration desk (`POST
/api/v1/identity/nin/resolve`, section Q108), with one exception on this route
(below): 422 `NIN_NOT_VERIFIED`, "This NIN could not be verified. Check the
number and try again." It is QoreID's `404` ("not found") on any of the three,
fresh or reused from 0137's store (which keeps it 24 hours for every path),
and, on sign-up and the desk, which ask with the NIN alone, QoreID's "no
record" (fresh or reused). It replaces the 502 `QOREID_PROVIDER_REJECTED` the
three answered for QoreID's `404`; sign-up already answered its "no record"
422 `NIN_NOT_VERIFIED`, now with this text, and the desk answered it 422
`NIN_VERIFICATION_FAILED`. QoreID's "incomplete" (its check is not finished;
0137 keeps it 5 minutes) gets the same 422 and sentence on sign-up and the
desk. That is the implementer's choice, to be confirmed by the owner: before
Q117 sign-up answered it 422 `NIN_NOT_VERIFIED` with the old text ("The NIN
could not be verified") and the desk 422 `NIN_VERIFICATION_FAILED`; this route
answers it 200 `state: "incomplete"`, as before. A 4xx `detail` reaches the
client as written, so a client shows this sentence.
This route's answer to QoreID's "not verified" for the profile's name and date
of birth is unchanged (200 `state: "not_verified"`, or 409
`PATIENT_NIN_DETAILS_MISMATCH` for a profile without a date of birth), as is
the desk's "does not match" (422 `NIN_VERIFICATION_FAILED`, its own text).
The exception: until #276 changes it, a check on this route that reuses a "no
record" a sign-up or the desk stored for the NIN (asked with the NIN alone;
kept 24 hours, an "incomplete" 5 minutes) answers it as it answers its own
(200 `state: "not_verified"` or `"incomplete"`, or 409
`PATIENT_NIN_DETAILS_MISMATCH`), not 422 `NIN_NOT_VERIFIED` (section Q108,
"What #276 settled, and what is left for it"). This route records
the same evidence for a `404` as before (`provider_error`,
`unexpected_response`). Other QoreID refusals keep their answers (an
account-level 4xx: 502 `QOREID_PROVIDER_REJECTED`; an answer HID cannot use:
502 `QOREID_PROVIDER_RESPONSE_INVALID`).

How long 0137 keeps a NIN's record (owner Q115, for someone not on a Health
ID): 90 days from the first check, and each later use (the desk, sign-up or
this route) keeps it at least 30 days from that use; it ends at whichever is
later. The 90 days are for a first check that matched: a record whose first
check did not match (this route's, or the desk's) is kept 24 hours, until a
later use (section Q108). As built at #276's adf5e14a, 0137 holds this as
one rule, `identity.qoreid_nin_record_used` (granted to no role): the
record's end becomes the later of itself and now plus 30 days, never
shorter, for a live record under the caller's key version of a NIN not
erased, its answer, completeness and source unchanged. `begin` applies it to
every stored record it answers, on every path, whether or not the caller's
details then match the record, so a sign-up's, this route's and the desk's
uses each count, and none of them makes a keep call of its own.
`identity.keep_qoreid_nin_record(lookup, key version)`
(`NinCheckOnce.keepRecord`) applies the same rule to a use made without a
check; no path calls it.

`GET /api/v1/ehr/patients/:patientId/emergency-records` requires current workforce
permissions, emergency purpose and a freshly checked break-glass grant authorizing
the `read_records` action for the exact facility and patient. With 0117 it also answers `allergies` (recorded and
patient-reported, labelled by source; see section 44, "Allergies and the allergy check at prescribing"). Activation requires a reason, expires
within the configured 5–240 minute bounds, permits at most ten new activations
per account per hour, and atomically emits `EmergencyAccessActivated.v1` for
notification and review. Idempotent replay does not extend expiry. Expiry,
revocation and failed authorization/audit prevent further disclosure.
Identity's activation (`POST /api/v1/identity/break-glass`, the patient named by
`hid` or, since 0132, by an emergency search card's `matchRef`) also requires the
platform `break_glass_enabled` control, checked inside the activation
transaction before the command: while it is off, activation answers
`423 BREAK_GLASS_DISABLED` ("Emergency access is currently disabled by the
platform administrator") and writes no grant, and while the control cannot be
read, `503 PLATFORM_CONTROL_UNAVAILABLE`. It also requires an active
`emergency` purpose of use, which 0085 seeds; without it (an operator
deactivated the code) activation also answers `423 BREAK_GLASS_DISABLED`
("Emergency access is not enabled on this platform"), where it answered
`400 INVALID_CONSENT_COMMAND`. Other refusals are unchanged: a session
without `identity.consent.write` and `identity.break-glass.write`
`403 PERMISSION_DENIED`, before either check; a membership or context the
command refuses `403 CONSENT_COMMAND_DENIED`; an invalid duration or reason
`400 INVALID_CONSENT_COMMAND`; an unknown HID
`404 CONSENT_RESOURCE_NOT_FOUND`; the hourly limit
`429 EMERGENCY_RATE_LIMITED`; and a state conflict
`409 CONSENT_COMMAND_CONFLICT`.

Recovery completion atomically consumes the account/token-bound OTP credential,
sets an Argon2 password and revokes sessions. Disabled, stale, expired and replayed
credentials fail closed. Completion returns to login rather than opening a session.

## 1. Purpose

This document defines communication rules between HID clients and services.

Service implementations may evolve internally, but public contracts must remain explicit and versioned.

## 2. API Version

Current API version:

```text
/api/v1
```

Breaking future interfaces should use a new API version.

Do not silently break v1 clients.

## 3. API Entry

External clients use the approved API-only Gateway/BFF through the fixed
Cloudflare-to-AWS origin path.

Clients include:

* Next.js web
* React/Vite applications
* future mobile applications
* approved external integrations

## 4. General Rules

APIs must:

* validate requests
* authenticate protected requests
* authorize protected operations
* enforce facility context
* produce correlation IDs
* audit sensitive operations
* use consistent errors
* avoid unnecessary sensitive data
* remain mobile-friendly
* support idempotency for applicable writes

## 5. Recommended Headers

Use as applicable:

```text
Authorization
Content-Type
Idempotency-Key
If-Match
X-Correlation-ID
X-CSRF-Token
X-Facility-ID
X-Purpose-Of-Use
```

Do not expose secrets or raw sensitive identifiers through headers unnecessarily.

## 6. Problem Details

Use a consistent machine-readable error structure.

Conceptual fields:

```json
{
  "type": "problem-uri",
  "title": "Readable title",
  "status": 400,
  "detail": "Safe detail",
  "instance": "request-instance",
  "correlationId": "uuid",
  "code": "MACHINE_CODE"
}
```

Do not leak:

* secrets
* database details
* stack traces
* NIN
* access tokens
* protected clinical information

## 7. Health Endpoints

Every service should provide:

```text
GET /api/v1/health/live
GET /api/v1/health/ready
```

`live` confirms process health.

`ready` confirms required dependencies are ready.

### Extracted Identity boundary

The gateway preserves public `/api/v1/auth/*`, `/api/v1/identity/*`, and
`/api/v1/audit/*` URLs while routing them to `services/identity-api` on port
3001. EHR no longer hosts those routes.

Internal consumers use `packages/api-client` rather than direct database access
or scattered fetch calls. Every sensitive internal call carries two independent
forms of evidence:

```text
propagated user Authorization/cookie + facility/purpose/correlation
approved service workload identity + exact caller name
```

Identity validates both. Cookie mutation validation also propagates the exact
Origin and CSRF header/cookie evidence. Production workload evidence is an
issuer/JWKS-validated, audience-bound, unexpired JWT with an exact configured
caller subject; local per-caller secrets are development-only.

Internal actor/session validation uses `GET /api/v1/auth/service-session`, or
`POST` for cookie mutation revalidation. Patient decisions use
`POST /api/v1/identity/service/authorization/check`. A service that must refuse
before it opens anything prechecks a records read with `POST
/api/v1/identity/service/authorization/precheck` (body `{ patientId, scope:
'read_records', purpose }`; 400 `PRECHECK_READ_ONLY` for any other scope): the
same answer without `consentGrantId` or `expiresAt`, and without the check's
side effects (no "Your records were opened" note, no
`identity.authorization.check` row; Identity records only a neutral
`identity.authorization.precheck` row, which the patient's access history does
not list). The service still calls `service/authorization/check` before it
opens the record. An Identity without the route answers 404, and the caller
goes on without the precheck. These return API DTOs,
never database rows. Problem Details status/code, correlation, bounded timeout,
and safe JSON request bodies are preserved by the typed client.

## 8. Identity Resolution

HID lookup uses the existing versioned Identity resolution interface. Sensitive
NIN resolution uses the active body-based contract:

```text
POST /api/v1/identity/nin/resolve
```

Supported resolution inputs:

* HID
* NIN

For sensitive NIN lookup, prefer a body-based protected request when query-string exposure would create logging or browser-history risk.

### QoreID self and organization verification

This is distinct from governed NIN resolution above. The browser sends the
11-digit NIN (and, only for a profile without a date of birth, `dateOfBirth`);
the server adds required first/last name and DOB claims from the
authenticated patient's canonical profile to QoreID's request. HID never
returns the NIN or provider demographics. Extra browser body fields are rejected.

```text
POST /api/v1/identity/me/verification/nin
POST /api/v1/identity/organizations/verification/cac/hospital
POST /api/v1/identity/organizations/verification/cac/laboratory
POST /api/v1/identity/organizations/verification/cac/pharmacy
```

The first route requires an active patient session. The CAC routes require the
active facility plus `organization.manage` and accept exactly `{ "regNumber":
"RC1234" }` (or `BN`/`IT`). The server derives the existing organization from
the membership rather than accepting an organization ID. All routes return a
safe HID result state (`verified`, `not_verified`, `incomplete`) or static
Problem Details; raw QoreID payloads, NIN/CAC inputs, OAuth tokens, and
diagnostic text are excluded. Full configuration and activation controls are in
[QoreID verification contract](QOREID_VERIFICATION_CONTRACT.md).

### Patient enrollment activation signs the patient in

```text
POST /api/v1/identity/patient-enrollments/activate
```

Owner decision of 2026-10-28, for the sign-up without a NIN and the NIN route
alike. Body `{ password }` (12-256), with the `hid_enrollment` cookie, an
approved Origin and no session (else 409 `PATIENT_ENROLLMENT_REQUIRES_SIGN_OUT`
or `GOOGLE_ONBOARDING_REQUIRES_SIGN_OUT`). It answers
`200 { stage: "active", hidCode, signedIn }`:

- A first activation then signs the new patient in exactly as a successful
  `POST /api/v1/auth/patient/login` does with the new Health ID and this
  password: the same patient session (7 days idle, 30 days at most), the three
  session cookies (`hid_access`, `hid_access_refresh`, `hid_access_csrf`), the
  `x-csrf-token` header, the `auth.login` audit event and the session's
  device facts (address and hashed user agent). `signedIn: true`.
- A replay (the enrollment was already active, within the 15 minutes the
  enrollment cookie still shows the Health ID) verified no password, so it
  signs nobody in: `signedIn: false`, no cookie. Only the browser holding the
  enrollment cookie, and only its first activation, gets a session; once it
  holds the session, a further activation answers 409
  `PATIENT_ENROLLMENT_REQUIRES_SIGN_OUT`.
- If the session cannot be created (for example the audit write fails), the
  activation still succeeds with `signedIn: false` and no cookie; the patient
  signs in as before.

The enrollment cookie is kept and the Google onboarding cookie is cleared, as
before. A browser that reads `signedIn` as missing or `false` shows the Health
ID and asks the patient to sign in.

A first activation also sends "Your Health ID is ready" (below) to the contact
the enrollment verified when it is an email address. It is sent after the
answer and never holds it up or fails it.

### Patient emails (owner decision of 2026-10-28)

Identity sends these emails through notification-api, which renders them in
hid-1.0's design (its layout, colours and wording, with "HID" spelt "Health
ID"), as a text part and an HTML part (SES multipart/alternative; Brevo
`textContent` and `htmlContent`). Each is best-effort: a failed or refused send
never fails the sign-up or the reset, and Identity logs only the correlation
id, the outcome and a safe code. None carries a password, a NIN, a link or a
code in a URL or subject.

| Email | When | notification-api route (workload-authenticated, `Idempotency-Key`) |
| --- | --- | --- |
| "Your Health ID is ready": greets the patient by first name and shows the Health ID | A first activation, to the verified email (key `patient-welcome:<patientId>`) | `POST /api/v1/notifications/patient-welcome` `{ channel: "email", recipient, firstName?, healthId, plan }` |
| "Your Health ID password reset code": greets the patient by first name, names their Health ID, shows the code and its expiry in minutes | `POST /api/v1/auth/otp/start` with `PASSWORD_RESET` for a patient account with an email, patients migrated from hid-1.0 included since 0093 (key `otp:<challengeId>`). Staff and admin resets have their own email since Q89 (section 53); legacy recovery and SMS keep the generic code message | `POST /api/v1/notifications/password-reset-code` `{ channel: "email", recipient, code, firstName?, healthId, expiresInMinutes (1-60), plan }` |
| "Your Health ID password was updated": names the Health ID when known (migrated hid-1.0 patients too, since 0093) and Health ID support's address | After `POST /api/v1/auth/otp/complete` completes, to the account's email (key `password-updated:<challengeId>`); an account without an email gets nothing | `POST /api/v1/notifications/password-updated` `{ channel: "email", recipient, firstName?, healthId?, plan }` |

All three routes take email only and refuse unknown fields (400). `firstName`
is letters, marks, apostrophes, spaces, dots and hyphens (at most 120);
`healthId` is `HID-` and 6-32 Health ID characters. A notification-api that
does not serve `password-reset-code` yet answers 404 having sent nothing;
Identity then sends the code once through `POST /api/v1/notifications/otp`
under the same key. Any other answer is final, so a code is never sent twice.
The start still answers every identifier alike and does not wait for any
delivery.

### Patient sign-up without NIN

Owner decision of 2026-10-27 (as hid-1.0): no NIN at sign-up.

```text
POST /api/v1/identity/patient-enrollments/signup
```

Public, with the NIN start's origin, Turnstile (`patient-enrollment`),
signed-out and `Idempotency-Key` rules. Body: `firstName`, `lastName` (1-80),
`email` (<=254), `phone` (E.164 of any country, or a Nigerian `0XXXXXXXXXX`
stored as `+234...`; since 0093, see above),
`gender` (`male`, `female`, `intersex`, `other`, `unknown`), optional
`hospitalCurrentlyUsing` (<=120), `termsAccepted: true`, `turnstileToken`,
`turnstileAction`. It stores the declared profile in a pending enrollment
without a NIN (0092), sets the `hid_enrollment` cookie and sends a
`SIGNUP_VERIFY` code to the email at once; it answers the enrollment progress
(`stage: verify_contact`, `contactChannel: email`, `maskedContact`,
`challengeId`, `expiresInSeconds`, `resendAfterSeconds`, `expiresAt`). Refusals:
400 `VALIDATION_FAILED`; 409 `PATIENT_EMAIL_ALREADY_REGISTERED`, 409
`PATIENT_PHONE_ALREADY_REGISTERED`, 409 `IDEMPOTENCY_KEY_REUSED`; Turnstile
as the NIN start, with its own per-network limit (`PATIENT_SIGNUP_NETWORK_MAX`,
`docs/QOREID_VERIFICATION_CONTRACT.md`). The NIN start and the code requests
answer 429 `ENROLLMENT_RATE_LIMITED` when a limit is spent; a NIN start adds
`limit: "day"` and `retryAfterSeconds` when the address has used its starts for
the day (every accepted start counts, whether or not it leads to a paid check),
and sign-up without a NIN stays open. `POST .../contact` resends only to the declared
email (else 400 `ENROLLMENT_CONTACT_MISMATCH`); `POST .../contact/verify` is
unchanged for the browser, and `POST .../activate` is described below, for both
routes. `GET .../availability`
answers `{ open, signup: true, ninStart }`: `open` is the sign-up's, independent
of QoreID and the NIN keys; `ninStart` is the NIN-first start's.

### HID Resolution

Input:

* HID

Return only authorized patient identity information required by the caller.

### Registration Capabilities

`GET /api/v1/identity/registration-capabilities` requires authenticated workforce
access, `X-Facility-Id`, and `identity.registration.write`. Staging returns:

```json
{"nin":{"enabled":false,"state":"deferred"},"newPatientRegistrationRequiresNin":true}
```

With `NIN_PROVIDER_MODE=deferred`, NIN resolve returns HTTP 503 with code
`NIN_PROVIDER_DEFERRED` before identifier lookup or a provider call. No NIN keys
or QoreID credentials are required for startup. Existing case review and enrollment
retain their identity-evidence, authorization and audit requirements. Reviewed
synthetic staging accounts exercise recovery, sign-in and care access independently
of new NIN registration; see [staging patient journeys](STAGING_PATIENT_JOURNEYS.md).

### NIN Resolution

Flow:

1. validate format
2. verify through NIN provider abstraction when required
3. use a keyed lookup HMAC to search verified bindings
4. search deterministic demographic candidates when no binding exists
5. create or replay an idempotent registration case
6. audit lookup and case creation atomically
7. return only the case state and an authorized canonical patient reference when already resolved

Do not unnecessarily return raw NIN.
Do not persist an unkeyed digest of raw NIN in idempotency records.

### Registration Cases

```text
GET  /api/v1/identity/registration-cases/:caseId
POST /api/v1/identity/registration-cases/:caseId/approve-new
POST /api/v1/identity/registration-cases/:caseId/link-existing
POST /api/v1/identity/registration-cases/:caseId/enroll
```

`resolve`, `approve-new`, and `link-existing` require `Idempotency-Key`.
Review commands require `expectedVersion` and fail with a version conflict when
the case changed. Replaying the same key and canonical request returns the
existing terminal result; reusing a key with a different request returns a
conflict.

Case states currently include:

```text
pending_new_identity_approval
review_required
resolved_existing_identity
linked_existing
approved_new_identity
rejected
cancelled
```

`resolved_existing_identity` means the verified NIN was already bound and no
identity mutation occurred. `linked_existing` requires explicit review of a
stored candidate. `approved_new_identity` is the only transition that may issue
a new canonical UUID and HID.

Enrollment requires `identity.registration.approve`, the current facility,
`Idempotency-Key`, `expectedVersion`, reason, `healthcare-operations` purpose and
a normalized email address. Only a resolved, currently verified canonical NIN
binding can enroll an unmapped patient. The command creates a separate
`pending_reset` auth account and immutable enrollment evidence; it does not link
an existing account merely because an email matches. Governed NIN assurance is
preserved when the existing OTP flow verifies contact ownership and sets the
password. The case response supplies only bounded authorized review candidates.
Real NIN verification still requires a configured provider; deterministic mode
is test-only, is rejected in staging, and unavailable/deferred modes cannot issue
verified evidence.

### Outreach registration boundary

```text
GET  /api/v1/outreach/registration-cases
GET  /api/v1/outreach/registration-cases/:caseId
POST /api/v1/outreach/registration-cases
POST /api/v1/outreach/registration-cases/:caseId/link-existing
```

All requests require authenticated Identity user context, an authorized exact
`X-Facility-ID`, `X-Purpose-Of-Use: direct-care`, and a correlation ID. Cookie
requests also require the same-origin `Origin` and CSRF token. Writes require a
stable `Idempotency-Key`. Creation accepts a UUID-v4 local command ID and only a
`tmp_<uuid-v4>` temporary patient reference; it always returns
`identity_resolution_pending` initially.

`link-existing` requires a canonical Identity patient UUID, a reason, and the
exact expected Outreach row version. Outreach calls the Identity authorization
boundary with separate `outreach-api` workload evidence before opening the
mutation transaction. Stale versions return 412; a reused idempotency key with
different content returns 409; Identity/dependency failure never returns
success. There is no Outreach create-patient, HID, NIN, encounter,
screening, document, OCR, or EHR-ingestion endpoint in this slice. Campaigns
are served under the same prefix (`/campaigns`), and only a campaign's own
admins manage one (section 40, 0111).

## 9. Patient Identifier Contract

Conceptual identifier:

```text
id
patient_id
type
protected value
verified
registration_case_id for NIN
created_at
```

Rules:

* HID remains canonical application identifier.
* NIN is secondary.
* verified NIN is unique.
* NIN is never patient primary key.

## 10. Authorization Contract

Services requiring access to patient data must obtain approved authorization context.

Authorization should include:

* actor
* active facility
* patient
* purpose
* permission
* consent or break-glass evidence where required
* expiration when applicable

Do not authorize based only on UI-selected roles.

## 11. EHR

EHR endpoints operate on canonical Identity patient IDs.

Representative resources:

```text
/api/v1/ehr/patients/:patientId/encounters
/api/v1/ehr/patients/:patientId/encounters/:encounterId/clinical-notes
/api/v1/ehr/patients/:patientId/encounters/:encounterId/vitals
/api/v1/ehr/patients/:patientId/encounters/:encounterId/diagnoses
/api/v1/ehr/patients/:patientId/encounters/:encounterId/prescriptions
/api/v1/ehr/patients/:patientId/encounters/:encounterId/prescriptions/:prescriptionId/pharmacy-work-item
```

All writes require:

* verified actor
* facility context
* authorization
* validation
* audit
* appropriate concurrency protection

## 12. Lab

EHR communicates with Lab through Lab APIs.

Representative operations:

```text
POST /api/v1/lab/requests
GET  /api/v1/lab/requests/:requestId
PATCH /api/v1/lab/requests/:requestId
POST /api/v1/lab/imports
GET  /api/v1/lab/imports?patientId=<uuid>[&cursor=<importId>][&limit=1..50]
GET  /api/v1/lab/imports/:importId
```

`POST /api/v1/lab/imports` is an idempotent Lab-owned command for imported
external evidence. It requires the canonical Identity patient UUID, importing
facility context, an authorized source document, one or more bounded imported
observations, `Idempotency-Key`, and `X-Purpose-Of-Use: direct-care`. It never
represents native HID accessioning, specimen handling, execution, QC, or Lab
verification. OCR LAB publication invokes the same Lab service contract with
the exact document, job, extraction, validation/version, publication, patient,
facility, reviewer, and publishing actor references.

`GET /api/v1/lab/imports?patientId=<uuid>` lists one patient's imported Lab
evidence at the requesting facility, newest received first, each with its
observations in order, so OCR-published paper results reach the chart. It
needs `lab.import.read` and `X-Purpose-Of-Use`, and the same canonical
`read_records` decision as `GET /api/v1/lab/imports/:importId` (taken before
any query; a refusal is `403 LAB_IMPORT_ACCESS_DENIED` with no rows and no
read audit). The 0017 row-level security policies apply as well. The page is
`{ records, nextCursor }`: `limit` defaults to 20 and is at most 50;
`nextCursor` is the last import id, sent back as `cursor`. Each record carries
`externalLabName`, `collectedAt`, `reportedAt`, `receivedAt` and the source
document and OCR job, extraction, validation (and version) and publication
ids. One audit row per page (`lab.import.list`) records ids and counts only.
`patientId` is the Identity UUID; a Health ID is never accepted in this URL.

Exact contract should be documented through OpenAPI.

Lab results may notify consuming services through events.

## 13. Pharmacy

EHR communicates with Pharmacy through Pharmacy APIs.

Implemented operations:

```text
POST /api/v1/pharmacy/work-items/accept-ehr-prescription  # internal EHR caller
GET  /api/v1/pharmacy/work-items
GET  /api/v1/pharmacy/work-items/:workItemId
POST /api/v1/pharmacy/work-items/:workItemId/dispensings
GET  /api/v1/pharmacy/dispensings/:dispensingId
POST /api/v1/pharmacy/dispensings/:dispensingId/reversals
POST /api/v1/pharmacy/imports/from-ocr                  # internal OCR caller
POST /api/v1/pharmacy/imports/from-ocr/batch            # internal OCR caller, 2-50 medicines
GET  /api/v1/pharmacy/imports?patientId=<uuid>[&limit=1-100][&cursor=<id>]
GET  /api/v1/pharmacy/imports/:importId
```

EHR's public handoff command requires the prescription ID, current expected row
version, reason, and `Idempotency-Key`. EHR locks and verifies the current
`active` prescription before sending its exact canonical patient, same-facility
source ID/version, encounter, medication/dose/route/frequency/instructions,
prescriber, and timestamp snapshot. Pharmacy reauthorizes the actor and
patient, enforces same-facility processing, and returns an `accepted` work item.
That result never means `dispensed`.

Dispensing is a separate Pharmacy command requiring an accepted work item,
expected work-item version, positive quantity/unit, reason, pharmacist
permission, non-break-glass write authorization, and idempotency. This slice
allows one full dispensing per work item; partial fills and refills are not
modeled. Reversal requires the exact dispensing version and appends a preserved
relationship rather than updating or deleting the original event.

The OCR import command accepts only the exact reviewed document/job/extraction/
validation/version/publication provenance and bounded medication text. Its
response is always `IMPORTED_MEDICATION_EVIDENCE` with activity status
`unknown`; no request can supply `active`, `dispensed`, stock, or administration
state. No direct EHR- or OCR-to-Pharmacy database access exists.

The batch command takes the same provenance once plus `medications`, 2 to 50
entries of the same bounded text (`medicationText`, `strengthText`, `doseText`,
`frequencyText`, `historicalContext`), and stores each entry as its own record
in one SERIALIZABLE transaction: every record is written, or none is. It has
the same guards as the single route (`InternalCaller('ocr-api')`,
`pharmacy.import.write`, `write_records` with view-only shares and break-glass
refused). Entries are never merged. Each record gets the idempotency key
`<Idempotency-Key>:mNN` (NN = 01-50 in array order; the batch key may be at most
120 characters) and a per-medicine `publicationId`: the UUID version 5 of
`<publicationId>:NN` in a fixed namespace (`batchPublicationId` in
pharmacy.service.ts). For batch records, `publicationId` is therefore not the
OCR publication id; `validationId`, one-to-one with the OCR publication, links
every record of the batch. A replay with the same body answers the stored
records; a partial or different replay, or a publication already stored through
the single route, answers 409 `IDEMPOTENCY_CONFLICT`. The answer is
`{ id, count, items }`, where `items` are the records in array order and `id`
is the first.

`GET /api/v1/pharmacy/imports?patientId=` answers one patient's imported
medication records at the request's facility (single and batch alike), newest
first (`created_at`, then `id`), as `{ items, nextCursor }`: each item is the
same projection as `GET imports/:importId`, OCR provenance ids included
(`sourceDocumentId`, `ocrJobId`, `extractionId`, `validationId`,
`validationVersion`, `publicationId`). `limit` is 1-100 (default 50);
`nextCursor` is the last record's id when more may follow, else `null`, and is
passed back as `cursor` (a cursor that is not one of this patient's records
here answers an empty page). It has the guards of `GET imports/:importId`:
browser route, `pharmacy.import.read`, Identity `read_records` for that patient
at that facility under `X-Purpose-Of-Use` (break-glass may read), checked
before any read, so a refusal reads and audits nothing; row-level security
(`pharmacy_imports_read`) applies as well. One audit row
`pharmacy.import.list` names the patient, with the returned ids and count only.
Any other query parameter, `healthId` among them, is refused 400.

## 14. OCR

The gateway owns `/api/v1/ocr/*` and routes it to the independently runnable
OCR API on port 3005. Port 3002 is EHR-only and must not expose these routes.
The EHR browser UI consumes the shared typed OCR contracts/client without
changing public URLs.

Current durable job endpoints:

```text
POST /api/v1/ocr/jobs
GET  /api/v1/ocr/jobs?documentId=:documentId
GET  /api/v1/ocr/jobs/:jobId
POST /api/v1/ocr/jobs/:jobId/retry
GET  /api/v1/ocr/jobs/:jobId/extractions
POST /api/v1/ocr/jobs/:jobId/validation
POST /api/v1/ocr/jobs/:jobId/validations
GET  /api/v1/ocr/jobs/:jobId/validations
POST /api/v1/ocr/jobs/:jobId/patient-confirmation
POST /api/v1/ocr/validations/:validationId/publications
GET  /api/v1/ocr/validations/:validationId/publications
GET  /api/v1/ocr/quality/summary?from=YYYY-MM-DD&to=YYYY-MM-DD
```

The document-scoped job lookup returns the latest authorized job as
`{ job: OcrJob | null }`. The EHR review client also uses
`GET /api/v1/ehr/documents?patientId=:patientId&encounterId=:encounterId` to
list safe document metadata in the active patient and encounter boundary.
Both reads re-authorize canonical patient access on the server; document
storage keys and provider credentials are never returned. Source preview uses
the existing authorized short-lived document download command.

Job creation accepts:

* an authorized registered document identifier
* a provider-neutral provider selector
* an optional already-known canonical Identity patient UUID
* `Idempotency-Key`

The server resolves the private immutable object reference and requires an
exact current clean-scan binding. A repeated key with the same canonical
request returns the existing job; a different request conflicts. Reads,
retries, and validation reauthorize against the source document's canonical
patient and exact actor facility.

OCR resolves that evidence through the internal typed EHR contract rather than
EHR SQL:

```text
GET  /api/v1/ehr/internal/ocr/documents/:documentId/source
POST /api/v1/ehr/internal/ocr/patients/:patientId/clinical-notes
```

These routes require propagated human authentication plus an independent exact
`ocr-api` workload identity. The source read returns only the document,
patient, facility, object-version, SHA-256, status, and scan status required by
OCR. The clinical-note command requires `ocr-publication:<publicationId>`
idempotency and preserves the existing immutable provenance contract. They are
not browser endpoints.

Return only governed job/extraction fields including:

```text
job identifier
extracted text
structured fields
confidence scores
processing status
```

OCR output is provisional.

No clinical record may be created solely from this response.

## 15. OCR Validation

Provide an explicit validation workflow.

Validation operation:

```text
POST /api/v1/ocr/jobs/:jobId/validation
```

Exact design may evolve.

Required invariant:

Human confirmation precedes clinical persistence.

Validation appends a corrected candidate referencing the immutable source
extraction. It does not publish to EHR, Lab, Pharmacy, or Identity.

Validation records an explicit `validated` or `rejected` disposition, confirmed
target domain, HID-owned candidate type, accepted/rejected fields, corrections,
reviewer, reason, and provenance. It requires `Idempotency-Key` and an expected
OCR job version. The singular validation route remains a compatible alias.

Several medicines from one paper (`PHARMACY`): `acceptedFields.medications` is a
list of 1 to 50 entries in reading order, each `{ itemId?, page, medicationText,
strengthText?, doseText?, frequencyText?, historicalContext }`; `page` is an
integer 1-10000 and `historicalContext` (the as-written text and page) is
required. `itemId` is the reading item id (`it-` and 16 hex characters, unique
in the review) when the entry was taken from a reading item; it must then be a
`medicine` item read on that `page` of the reviewed extraction, or validation
answers 400 `OCR_MEDICATION_NOT_READ`. An entry the reviewer typed from the
page has no `itemId` (AI reading off, which is the default, declined, failed,
or missed that medicine); its `page` must be a page of the reviewed extraction,
or validation answers 400 `OCR_MEDICATION_PAGE_NOT_FOUND`. Read and typed
entries may be mixed. Every entry stays its own record, even when identical. The
legacy shape (the five text fields at the top of `acceptedFields`) is unchanged;
sending both shapes, an empty list or more than 50 answers 400
`OCR_INVALID_MEDICATION_EVIDENCE` and stores nothing. One medicine in either
shape publishes through `POST /api/v1/pharmacy/imports/from-ocr` exactly as
before; two or more publish through one call to `.../from-ocr/batch`, all or
none, and the publication's `targetResourceId` is the first record (the audit
`ocr.publication.succeed` lists every id and the count). `itemId` and `page`
stay in the stored review and are not sent to Pharmacy.

Dates on paper lab results (`LAB`): the reviewer sends the text as written as
`collectedAtAsWritten`, `reportedAtAsWritten` and, per observation,
`reportedAtAsWritten` (1-120 characters), optionally with `page` and `itemId`
per observation. The text is always kept in the stored review. Lab receives a
real date only when the text is unambiguous: the whole text is day/month/year
with `/`, `-` or `.` (day first, as used in Nigeria), day month-name year, or
month-name day year (an ordinal suffix and a comma are allowed), or an ISO date
(optionally with a time `THH:mm`, `THH:mm:ss` or `THH:mm:ss.fff`, with or
without a zone, as Lab's ISO 8601 check accepts; the time must be real);
the year has 4 digits and is 1900 or later; the day exists on the calendar; and
it is not later than today in Lagos (for publication, the day the review was
stored). Forms other than ISO become midnight UTC of that day; ISO passes
unchanged. Anything else (2-digit year, month and year only, a range, extra
words) sends no date and is not an error. A legacy `reportedAt`/`collectedAt`
that is not ISO is read as text written on paper by the same rule. An ISO value
sent together with as-written text must be the same day, else 400
`OCR_LAB_DATE_CONFLICT`; when it carries a time it is sent instead of midnight.
A legacy ISO `reportedAt`/`collectedAt` (with or without a time or zone) passes
unchanged, and one that is not a real day and time answers 400
`OCR_INVALID_LAB_EVIDENCE`. Order of the top-level dates (Lab's
`reported_at >= collected_at`): days are compared first (a value with a zone by
its day in Lagos, otherwise the day written; a value without a zone is read as
UTC, as the database reads it); a report day before the collection day answers
400 `OCR_LAB_DATE_ORDER`. On the same day, when one side names a day only (a
converted paper date or an ISO day without a time) and would fall before the
other side's time, that day-only date is not sent (its as-written text stays in
the stored review) rather than refusing or inventing a time; two times in the
wrong order answer 400 `OCR_LAB_DATE_ORDER`. The as-written keys, `page` and
`itemId` are never sent to Lab.

Review outcome (phase 1, measurement only; no migration). Every validation,
validated or rejected, stores `provenance.reviewOutcome` in
`ocr.validations` (beside `source` and `extractionId`) and the same object in
the `details.reviewOutcome` of its `ocr.validation.accept` /
`ocr.validation.reject` audit event. It compares the reviewed extraction's
reading (`structured_payload` items and `provenance.reading`) with what the
reviewer kept, as counts and codes only: schema `hid.ocr.review-outcome/v1`,
`promptVersion`, `processingContract`, `readingStatus`, `linkage`
(`item_ids` | `estimated` | `none`), `estimated`, `totals`, `buckets` (per item
kind x decision x AI confidence x hard page x `readBy`, each with check-reason
code counts and field-change class counts) and `reviewer` (counts of the
optional signals below). Decisions: `kept_unchanged`, `kept_changed`,
`removed`, `added_by_reviewer` (entries linked by `itemId`, or typed),
`unlinked` (whole text saved without item links: an EHR note, the legacy
single medicine, a list with no `itemId`; the summary is then `estimated` and
carries `estimate.foundInSavedText` / `notFoundInSavedText` / `notChecked`
instead of per-item decisions; at most 300 items are checked, within a fixed
allowance of 1,000,000 word comparisons and 2,000,000 edit-distance cells, the
rest are `notChecked`), `not_in_target` and
`rejected_with_document`. When nothing was read of the kept kinds, typed
entries are `added_by_reviewer` and `linkage` is `none`. "Changed" uses the
OCR accuracy kit's normalisers (name, strength, frequency for medicines; name,
value, unit and date for lab results), so spacing, case and spellings such as
"5 mg"/"5mg" or "bd"/"twice daily" are not changes. It never holds a name,
value, text, item id or reviewer identifier. It is kept to 16,384 bytes
serialised: past that every bucket's check-reason counts are emptied and
`checkReasonsDropped: true` is added, and if it is still larger the stored value
is `{ schema, error: 'summary_too_large' }`. Computing it never blocks a save:
on any failure the stored value is `{ schema, error: 'summary_failed' }`.

Optional review signals on the validation body (all optional; existing clients
are unaffected): `reviewConfirmed` (boolean), `missedItems` (integer 0-200),
`removedItems` (up to 200 `{ itemId, removalReason? }`, the reason optional:
`not_on_paper` | `duplicate` | `not_needed` | `unreadable` | `other_patient`),
`rejectionReasonCode` (only with `rejected`, else 400
`OCR_REJECTION_REASON_NOT_ALLOWED`: `wrong_patient`, `wrong_document`,
`unreadable`, `duplicate_document`, `pages_missing`, `reading_unusable`,
`not_clinical`, `other`), and on any `corrections[]` entry `itemId`, `fields`
(1-9 distinct of `name`, `strength`, `dose`, `frequency`, `route`, `duration`,
`date`, `value`, `unit`) and `changeReason` (`misread` | `clinical_update`).
They enter the review outcome as counts only. When sent they join the request
digest (the same `Idempotency-Key` with different signals answers 409
`IDEMPOTENCY_CONFLICT`); when absent the digest is exactly as before. None is
ever required from staff (owner decision Q43): every one, and every reason, may
be left out. Each extraction on `GET /api/v1/ocr/jobs/:jobId/extractions`
carries `reviewLearning: true` on a server that accepts them; a client sends
them only when it sees it (an older server answers them 400).

`GET /api/v1/ocr/quality/summary` (staff actors only: a platform
administrator, holding platform permissions `platform.admin.access` and
`platform.operations.read`, or the manager of the facility named by
`X-Facility-ID`, whose membership at that facility holds `workforce.manage`, at
a facility not awaiting Health ID support's review; a manager's permission at
another facility never counts; anyone else, including the administrator of a
self-signed-up facility still awaiting review, 403 `PERMISSION_DENIED`). Every
answer carries `available`. No staff monitoring: for a manager, each review is
read with its reviewer keyed by a fresh random per-request key (SHA-256 in the
database; unlinkable to a person or across requests, never returned or
logged). Fewer than 3 distinct reviewers in the (widened) range answers `{
schema, from, to, scope, available: false, reason: 'too_few_reviewers' }` with
no counts; otherwise any group to which fewer than 3 distinct reviewers
contributed is suppressed like a small group (the rule counts distinct
reviewers; it does not weigh how much each did). A manager's range also ends at
the last finished ISO week (the answer's `to`; asking only about the current
week answers `too_few_reviewers`), so a group shown never changes later, and
when more than 50,000 reviews match, the last, cut-off week is left out.
Platform administrators get every group over the minimum size, current week
included. When figures are returned (`available:
true`) the route sums stored review outcomes by ISO
week, facility, item kind and prompt version (`itemGroups`) and by ISO week,
facility and prompt version (`reviewGroups`) for `from`..`to` (UTC days,
inclusive, default the last 28 days, at most 92; else 400
`OCR_QUALITY_RANGE_INVALID`), widened to whole ISO weeks (Monday to Sunday;
the answer's `from`/`to` are the widened days) so two ranges a day apart cannot
be subtracted. A group with fewer than 20 items (reviews, for a review group) is
returned as `{ ...keys, suppressed: true }` with no counts. Inside a group that
is shown, reason, check-reason and field-class counts under 5 are left out and
counted in `smallCellsHidden` (a hidden count can still be worked out from the
group's totals; the hidden code cannot). `summaryFailed` counts both
`summary_failed` and `summary_too_large`; an outcome stored with
`checkReasonsDropped` adds no check-reason counts.
There are no per-reviewer figures. The read is audited as
`ocr.quality.summary.read` with the range, the reader kind
(`platform_admin` or `facility_manager`), `available` and counts only. Row-level security
limits it to the facility named by `X-Facility-ID` (`scope: 'bound_facility'`);
a cross-facility read needs a database change that is not part of this phase.

Patient confirmation is a separate idempotent command bound to the canonical
Identity patient already governing the source document. The server rechecks
write authorization and rejects break-glass, facility mismatch, wrong-patient,
and stale job versions.

Publication requires `Idempotency-Key`, `direct-care`, an explicit validation
ID/version, and the latest confirmation ID. It needs the publisher's own
direct-care `write_records` grant on the patient for every target (section
39), or the patient's dedicated records-processing grant, which publishes any
reading (a Lab, medicine or document-only one as a draft note titled by kind)
as a draft into the patient's "Imported paper
records" encounter (section 42, 0113): a caller with neither who can read the
job answers 403 `OCR_PUBLISH_NEEDS_DIRECT_CARE`; one who cannot read the job
answers 404 `OCR_JOB_NOT_FOUND`. An EHR reading's `encounterId` is optional
since 0113: without one, the note goes to the imported paper records. Current operations are EHR
`create_imported_clinical_note`, Lab `create_imported_lab_evidence`, Pharmacy
`create_imported_medication_evidence`, and `retain_validated_document` for
`DOCUMENT_ONLY`. EHR creates a draft imported
note with immutable source provenance. Lab creates explicitly imported external
evidence through its owning command and exact OCR provenance. Pharmacy creates
historical medication evidence through its owning command and exact provenance;
it cannot create Pharmacy work or dispensing.

The OCR API uses typed shared clients for Identity, EHR, Lab, and Pharmacy.
User credentials, facility, purpose, correlation, CSRF/origin evidence where
applicable, and idempotency are propagated separately from workload identity.
Calls are bounded; idempotent publication calls retry only transient transport
or 502/503/504 failures. OCR never reports `published` until the owning service
returns its durable resource reference.

## 16. Storage

Uploads should use controlled storage flows.

Never return permanent public healthcare document URLs.

Use:

* authorized upload intent
* signed upload
* completion confirmation
* authorized download
* short-lived signed access where appropriate

## 17. Event Contracts

Events must contain:

* event ID
* event type
* event version
* occurred timestamp
* correlation ID
* producer
* domain identifiers required by consumer
* safe metadata

Potential events:

```text
OCRCompleted
EncounterCreated
LabResultAvailable
PrescriptionIssued
ConsentUpdated
OutreachCompleted
```

Consumers must be idempotent.

Events must not expose unnecessary sensitive information.

The implemented external contract is `ng.hid.event-envelope` schema version 1
with stable `id`, registered `type` and `version`, RFC-3339 `occurredAt`,
`producer`, aggregate type/ID/version, correlation and optional causation IDs,
nullable facility/patient context IDs, and a producer-registered PHI-minimal
payload. The complete JSON shape and active type inventory are authoritative in
`EVENT_DELIVERY_ARCHITECTURE.md`.

EventBridge acceptance is at-least-once transport delivery, not consumer
completion. A publish/mark crash can redeliver the same ID. Consumers must
deduplicate by their own name plus stable event ID and atomically commit their
business effect with the durable inbox processed marker. Unsupported event
versions are not guessed or coerced; they become terminal delivery evidence.

### Native Lab accession and specimen API

`GET /api/v1/lab/work-items`, `POST /api/v1/lab/work-items/{id}/accession`,
`GET /api/v1/lab/accessions/{id}`, and specimen `collect`, `receive`, and
`reject` subcommands form the minimum native operations contract. Mutations
require active facility context, direct-care purpose, Lab permission,
canonical-patient non-break-glass authorization, idempotency, and expected
versions. Receipt records custody only; it creates no execution, QC, or result.

### Work list order (Lab and Pharmacy)

`GET /api/v1/lab/work-items` and `GET /api/v1/pharmacy/work-items` answer at
most 200 items: open work first, oldest first, then done work, newest first.
Lab work is open while any test it asks for has no released result at its
current version (or that result is marked entered in error); a work item with
no requested test is open. Pharmacy work is open while it has no dispensing;
a reversed dispensing counts as done, because a reversed fill still counts and
the item cannot be dispensed again, unless a refill is open (ORD-12: while
pharmacy-api's `PRESCRIPTION_REFILLS_ENABLED` is on, an own item with a refill
open is open work too, after the items waiting for their first fill; one row
per item whatever its fills; see "ORD-12. Prescription refills"). Earlier backends answered the 200 oldest items
the member could read whatever their state, so a busy facility stopped seeing
new work. The open-first order changed no field of the answer and no audit row.

How far back the lists reach (owner decision Q123 A). Both lists answer open
work of any age, and done work received (`acceptedAt`) on or after `since`:
the Lagos calendar day (Africa/Lagos, UTC+1, no daylight saving) 90 days
before today, from 00:00 Lagos time (23:00 UTC the evening before). The
backend works the day out from its clock and the database turns it into that
midnight, so the session's time zone plays no part. The window applies before
the 200 cap and the order above, so older done work no longer fills the list;
the cap, the order and the audit rows are unchanged. The answer carries
`since` (`"YYYY-MM-DD"`) beside `items`, so a screen can say how far back it
shows. There is no way to ask either list for older done work: a done item
stays readable by its id (`GET /api/v1/lab/work-items/{id}`,
`GET /api/v1/pharmacy/work-items/{id}`). A pharmacy item withdrawn on a change
(ORD-2) counts as done work, so it too leaves the list 90 days after it was
received. The day an item was received decides, not the day its work was
finished: an item received before `since` leaves the list as soon as it is
done (dispensed, its last result released, or withdrawn), and done work is
ordered by the day it was received, so in a facility with more than 200 items
in reach a done item received long ago may already be past the cap. Earlier
backends send no `since` and apply no window, so clients treat `since` as
optional.

Each Lab work-list item also carries `openWork` (boolean): true while the work
item is open by the rule above, false once every test it asks for has a
released, current result not marked entered in error. It is the value the
list is ordered by, so a client can show finished work as done. Earlier
backends do not send it, so clients treat it as optional. Pharmacy sends no
such field: its items already carry `dispensing` (null while open; a reversed
dispensing counts as done), which is the same rule.

Known limit of the Lab list (no schema change in this step). Every row the
list reads from a Lab table pays its own row-level security check, mostly the
member's consent check, over a millisecond each. The list reads each Lab
table once: about 5 checks per work item at the laboratory plus 2 per row
answered (the oldest-200 list read 3 per work item). Measured on PostgreSQL 16
on a shared 2.1 GHz Xeon as the restricted Lab login with lab-api's 15-second
statement limit: 1,041-1,050 work items 8.8-12.1 s, 1,541 work items 11.1 s,
2,041 work items over the limit (the oldest-200 list: 4.7-5.7 s, 6.2 s and
8.6 s). So a laboratory with more than roughly 1,800 to 2,000 work items gets
an error instead of the list, and fewer on a slower database server. The
90-day window (Q123 A) does not lift this ceiling: whether an older item is
still open is worked out as for any other, so every work item is still read
(1,052 work items, the same database, alternating: 9.4-10.1 s without the
window, 9.4-9.7 s with it). Raising
that ceiling needs a migration (for example one row of open or done state per
work item, kept by the database), which is a separate owner decision.
`services/ehr-api/scripts/lab-work-list-runtime-checks.mjs` (run by
`test-patient-evidence-runtime.mjs`) checks 1,052 work items within the
limit and counts the checks, and checks the window with a fixed day: open
work older than it stays, done work 1 ms before its Lagos midnight is left
out, done work at that midnight is listed, and the rows are the same under
the session time zone `Pacific/Kiritimati` (UTC+14).

### Clinical information on Lab work items

Each same-facility Lab work item carries `clinicalIndication` (string or
null): the clinical information on the version of the EHR lab request that Lab
accepted (`sourceEhrOrderVersion`), stored as `clinical_indication` on
`lab.work_items`. It is null when that version had none. Lab keeps the version
it accepted: if the doctor later changes the request's clinical information,
the EHR is told `already_accepted` and Lab still sends the earlier text. A
client therefore shows it as the text sent with the request, not as the
request's current text. Both work-item reads send it: each item of
`GET /api/v1/lab/work-items` and `GET /api/v1/lab/work-items/{id}`. It is read
in the same statement and under the same row-level security as the rest of
the row, so only a member who may already read the work item gets it, and it
adds no audit row (the single read's `lab.work-item.read` row is unchanged).
A work item from another facility's order route never carries it: that
route's detail gives the same text as `clinicalInformation`, and only while
the route allows a read. The answer to `accept-ehr-order` is unchanged.
Earlier backends do not send it, so clients treat it as optional. No
migration.

### Lab request group on Lab work items (ORD-6, 0169)

Each of this facility's own Lab work items carries `requestGroupId` (UUID
or null): the group of the EHR lab request it was accepted from, which
0169's `lab.validate_work_item` copies from the EHR row into
`lab.work_items.request_group_id`. It is null for a request ordered on its
own. lab-api takes no group from its caller (`accept-ehr-order` is
unchanged and refuses the field) and names none in its insert; it only
reads the column. Every own work item answer sends it: each item of
`GET /api/v1/lab/work-items`, `GET /api/v1/lab/work-items/{id}`, and the
answer to `accept-ehr-order` (a replay too). It is read in the same
statement and under the same row-level security as the rest of the row,
and adds no audit row. A work item from another facility's order route
never carries it (0169 stores none there). The lab board may show a
patient's tests of one group on one card. This image selects the column,
so it needs 0169 applied. Earlier backends do not send it, so clients
treat it as optional.

### Lab results: check, release and correction

Checking a result (`POST /api/v1/lab/results/{resultId}/verify`) needs
someone other than the person who entered that version; the database keeps
the rule. When the person who entered it tries, Lab answers
`409 LAB_RESULT_VERIFIER_NOT_INDEPENDENT` with the detail "You entered this
result, so someone else at your lab must check it." Earlier backends
answered `500`. A check of a version marked entered in error is refused by
the same database rule and still answers `500`.

Each result revision Lab answers also carries `enteredByYou` (boolean): true
when the member asking entered that version. That is every revision in the
execution reads (`GET .../executions/{id}`, `GET .../specimens/{id}/executions`),
a result's history, the answers to entering, correcting, checking and
releasing a result, and the released views. Lab works it out from the
version's author and the session, and never answers anyone's account id. A
client can use it to offer no check to the person who entered the version.
Earlier backends do not send it, so clients treat it as optional.

The `reason` of a check, a release (`POST .../results/{resultId}/release`)
and a correction (`POST .../executions/{executionId}/results/{resultId}/corrections`)
needs at least 3 characters, not counting spaces at either end, and at most
500: what Lab keeps. A shorter one is refused `400 VALIDATION_FAILED` with
the field error `reason must be at least 3 characters`; earlier backends
passed it to the database and answered `500`.

The released view of a result also carries `correctionPending` (boolean).
That is each result of
`GET /api/v1/lab/ehr-orders/{sourceEhrOrderId}/released-results`, which the
clinician who placed the order reads, and `GET .../results/{resultId}/history`
for a reader without `lab.execution.read`. It is true while a newer version
of that released result waits to be checked and released: a correction or
amendment entered after the release, checked or not, and not marked entered
in error. Lab answers nothing else of that version (no value, reason or
version number), and the read's audit row still names only the versions
returned. Earlier backends do not send it, so clients treat it as optional.

### Record chat: where each source came from

Each source in a record chat answer (`POST /api/v1/ehr/me/chat`,
`POST /api/v1/ehr/patients/:patientId/chat`) and each source read
(`GET …/chat/sources/:kind/:sourceId`) carries `origin` and `originLabel`.
The server sets them from the record itself, never the model:

| `origin` | Source kinds | `originLabel` (patient / staff) |
|---|---|---|
| `patient` | imported history recorded as patient provided, imported health profile | "You added this" / "Added by the patient" |
| `health_worker` | notes, encounters, diagnoses, prescriptions, investigations, vitals, released lab results, imported history recorded as provider authored | "Recorded by a health worker" |
| `scanned_paper` | readable documents and imported files, and a clinical note imported from a scanned record | "From a scanned paper record" |
| `health_id_profile` | the Health ID profile | "Your Health ID profile" / "The patient's Health ID profile" |

The model is given the label and told to say where each fact came from. Both
fields are optional to clients: answers saved before this change have neither.
The origin is outside each source's content and hash, so saved conversations
and stored vectors stay current.

### Record chat: time and length limits

Staff questions ("summarise this patient's history") need longer answers than
a patient's, so the two have their own limits:

| | Patient (`/ehr/me/chat`) | Staff (`/ehr/patients/:patientId/chat`) |
|---|---|---|
| Output tokens per Claude call | 1200 | 2000 |
| Time per Claude call | `AI_REQUEST_TIMEOUT_MS` (20 s by default) | 40 s |
| Whole turn | 60 s | 48 s |
| Gateway read timeout | 45 s | 50 s |
| Gateway rate limit (per address) | `hid_chat`, 6 a minute, burst 2 | `hid_staff_chat`, 20 a minute, burst 5 |
| Answer length | 3800 characters, then the server's lines | 4000 characters; the model is asked for under 3000 |

The model's raw text may be up to 8000 characters when it answers in JSON
blocks (field names and quotes add length) and 4000 otherwise; the answer
limits above still apply to the answer it becomes. The staff chat location is
nested in the gateway's `^~ /api/v1/ehr/` location, because that location
stops nginx from looking at regex locations outside it. Its history and source
routes stay on the ordinary EHR proxy. A failed turn is still a 503: ehr-api
answers `PATIENT_CHAT_UNAVAILABLE`, which reaches the browser as ehr-api wrote
it (the gateway passes ehr-api's own 503s through: "What the website gets",
under Q108). Only when ehr-api is down or past the gateway's read timeout does
the browser get the gateway's own `503 UPSTREAM_UNAVAILABLE`. ehr-api logs only
the category (for example `timeout`, `model_answer_cut_off`,
`model_request_failed` with the provider's status), the audience and the correlation ID, never the question, record text,
the model's words or an error message.

## 18. API Documentation

Public and internal service APIs should maintain OpenAPI documentation.

Contract changes must update:

* OpenAPI
* this file
* ADRs where architecture changes

### Lab execution and governed-result API

Lab exposes specimen execution create/list, execution read/complete, result
entry, result correction, exact-version verification, separate release, and
released-history reads under `/api/v1/lab`. Execution requires the expected
received specimen version and exact accepted requested-test reference. Entry
and correction append `manual`, initially `unverified` revisions; entry never
means verified or released. Verification and release are distinct idempotent
commands with separate permissions, reasons, and expected result versions.
Release requires prior verification of the exact version. A post-release
correction appends a new unverified version and preserves released history;
ordinary released-result readers receive 404 until at least one release exists.

### Extracted Lab transport

Public Lab routes remain `/api/v1/lab/*` through the gateway. Internal EHR order acceptance uses `POST /api/v1/lab/work-items/accept-ehr-order`; governed OCR publication uses `POST /api/v1/lab/imports/from-ocr`. Both preserve bearer or Identity session-cookie user evidence, facility, purpose, correlation ID, and idempotency key and additionally require authenticated internal-caller identity. Cookie mutations also preserve the Cookie header, Origin, and CSRF header so Identity can revalidate the unsafe request through `POST /api/v1/auth/service-session`. User and workload credentials remain separate. Local development uses one process-generated ephemeral credential. Production requires a rotating asymmetric JWT from an injected token file, exact issuer/JWKS/audience validation, and distinct configured EHR/OCR subjects; local-secret mode is rejected.

### Extracted Pharmacy transport

Public Pharmacy reads and pharmacist commands remain
`/api/v1/pharmacy/*` through the gateway. EHR prescription acceptance and OCR
medication import use internal-only routes with exact caller metadata. The
shared Pharmacy client propagates bearer or Identity session-cookie user
evidence, facility, purpose, correlation ID and idempotency key. Cookie
mutations preserve Cookie, Origin, and CSRF for Identity revalidation through
the POST service-session route. The client applies a 10-second timeout and at
most one retry for an idempotent network/502/503/504 failure, parses Problem
Details, and obtains a fresh workload credential for each attempt. A separate
workload header is mandatory. Production rejects shared-secret mode and
requires rotating Pharmacy-audience JWT files plus exact EHR/OCR subject
verification. The Lab client follows the same bounded retry and per-attempt
credential-refresh policy.

## 19. Platform Administration API

The gateway sends `/api/v1/admin/*` to Identity. All routes require the normal
Identity user credential and an explicit backend `platform.*` capability.
Platform roles are not clinical roles and cannot satisfy EHR, Lab, Pharmacy,
OCR, or Outreach permissions.

Read endpoints:

```text
GET /api/v1/admin/session
GET /api/v1/admin/overview
GET /api/v1/admin/facilities?page=&pageSize=&status=&query=
GET /api/v1/admin/facilities/:facilityId
GET /api/v1/admin/principals?query=&page=&pageSize=&status=
POST /api/v1/admin/principals/search   {query, page?, pageSize?, status?}
GET /api/v1/admin/identity/reviews?page=&pageSize=&status=
GET /api/v1/admin/audit/events?limit=&beforeSequenceId=&actor=&facilityId=&action=&correlationId=&outcome=&from=&to=
GET /api/v1/admin/operations/services
GET /api/v1/admin/operations/events
GET /api/v1/admin/operations/health          (platform.dashboard.read; OPS-1)
GET /api/v1/admin/overview/activity?days=    (platform.dashboard.read; OPS-1)
GET /api/v1/admin/operations/security-findings (platform.dashboard.read; OPS-2)
```

Principal search requires at least two characters. `POST principals/search`
answers `200` with the same page as `GET principals`; it keeps the search term
(a name or an email address) out of URLs and request-line access logs, and is
the form browsers use. Facility, principal, and
review page sizes are bounded to 100; audit pages are bounded to 200 and use a
descending sequence cursor. Raw NIN, password material, tokens, event payloads,
patient audit identifiers, and free-form audit details are absent.

Command endpoints:

```text
POST /api/v1/admin/facilities/:facilityId/status
POST /api/v1/admin/principals/:accountId/status
POST /api/v1/admin/principals/:accountId/platform-roles
POST /api/v1/admin/principals/:accountId/sessions/revoke
```

Every command requires `Idempotency-Key` and a reason of 8–500 characters.
Versioned commands also require `If-Match: "<positive-version>"`. Exact
replays return `replayed: true`; a reused key with a different digest returns
409, stale versions return 409, missing `If-Match` returns 428, and last-admin
protection returns 409. Cookie mutations keep the existing exact Origin and
CSRF contract. Problem Details and correlation IDs remain the only error
surface.

Operations aggregation forwards `X-Correlation-ID`, uses a 250–5000 ms
configured bound (1500 ms default), reports each dependency independently,
and whitelists terminal failure fields. No arbitrary retry command exists.

## 20. Browser gateway and application contract

The local one-origin gateway serves Web at `/` and proxies EHR, Lab, Pharmacy,
Migrate, Outreach, and Admin at `/ehr/`, `/lab/`, `/pharmacy/`, `/migrate/`,
`/outreach/`, and `/admin/`. In production Migrate is the standalone root
application at `https://migrate.healthidentitydirectory.com/`; legacy
`/migrate/*` and `/ocr/*` paths redirect to root-equivalent Migrate paths.
These UI prefixes are distinct from API ownership:
`/api/v1/pharmacy/*` remains Pharmacy API-owned and `/api/v1/ocr/*` remains OCR
API-owned. Browser applications call only gateway API paths with Identity
cookies/CSRF, exact facility and purpose context, correlation, and idempotency
where the owning command requires it. No browser calls an internal host/port.

Pharmacy reads only existing work items/evidence and sends acceptance,
dispensing, and reversal commands through the typed Pharmacy client. A UI state
becomes `dispensed` or `reversed` only from a successful authoritative response;
the exact expected server version is preserved. Migrate uses the typed
OCR client for job/document reads, job create/retry, and lifecycle state. It
does not receive a generic clinical write, provider-success, or patient-create
interface. Clinical review/publication authority remains governed in context.

All workers are path-scoped and exclude `/api/`. Outreach offline storage is
encrypted IndexedDB with stable command idempotency and reconnect
reauthorization. Other apps are offline-aware but have no persisted mutation
outbox in this checkpoint. No frontend may expose a database connection,
workload credential, broad mutation endpoint, raw PHI telemetry, or untrusted
HTML execution surface.

Frontend telemetry accepts only enumerated product event names and primitive
allowlisted properties. Safe correlation IDs may accompany sanitized technical
errors; request/response bodies, URLs, headers, identity/clinical content, and
OCR extraction text are never part of the browser telemetry contract.

## 21. Orders between facilities: an order accepted for the wrong person

A laboratory or pharmacy that accepted an order from another facility can
report that the person it accepted it for was not the order's patient
(migration 0088; owner decisions of 2026-10-26, recorded in
`MAIN_TO_NOVU_PORT.md`). In one transaction its access ends, every result it
released on the order is marked entered in error, a dispensing it recorded is
reversed, support gets a report, and the patient gets an inbox notice
(`ORDER_ROUTE_WRONG_PATIENT`, metadata `{routeId, kind, orderingFacilityName,
receivingFacilityName}`; no email). The order cannot be received again: the
clinician writes a new one.

```text
POST /api/v1/lab/order-routes/:routeId/wrong-patient        # lab.order-route.receive
POST /api/v1/pharmacy/order-routes/:routeId/wrong-patient   # pharmacy.order-route.receive
```

Facility context, `X-Purpose-Of-Use: direct-care` and `Idempotency-Key` are
required. The body is `{ expectedVersion, reason, note }`: `reason` is one of
`wrong_order_chosen`, `someone_elses_details`, `suspected_misuse`, `other`;
`note` is 8-500 characters once trimmed and reaches Health ID support only
(never an audit row, a log line, the ordering facility or the patient). Any
member who may receive that kind of order may report; when something must be
withdrawn the member also needs `lab.result.entered-in-error` or
`pharmacy.dispensing.reverse`. It is allowed while the receiver may still work
on the order (30 days after acceptance, or 14 days after the first return, 45
at most) and not once anyone else ended it. `200` answers
`{ route: { id, version, effectiveState, endedKind: 'wrong_patient' },
resultsVoided, resultReportsMarked, dispensingReversed, replayed }`; the same
member, key and request answer the stored report with `replayed: true`.

| Status | Code | When |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | the body (an unknown reason, a note outside 8-500, an unknown field) |
| 400 | `ORDER_ROUTE_INVALID` | a note shorter than 8 once trimmed, or the command's own input check |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | no or malformed key |
| 403 | `PERMISSION_DENIED` | not a receiving member under direct care |
| 403 | `ORDER_ROUTE_CORRECTION_PERMISSION_REQUIRED` | something must be withdrawn; problem member `permission` names the missing one |
| 404 | `ORDER_ROUTE_NOT_FOUND` | not addressed to this facility, or another kind |
| 409 | `ORDER_ROUTE_NOT_ACCEPTED` | not accepted (decline it instead) |
| 409 | `ORDER_ROUTE_ALREADY_ENDED` | ended by anyone, or past the window; checked before the version |
| 409 | `IDEMPOTENCY_KEY_REUSED` | the key with another request, also when that request is on another route at the same moment |
| 409 | `ORDER_ROUTE_CHANGED_CONCURRENTLY` | a concurrent route write or a deadlock (this command only) |
| 412 | `VERSION_CONFLICT` | something was returned or changed since the version was read |
| 423 | `CROSS_FACILITY_ORDERS_UNAVAILABLE` | `cross_facility_route_access_enabled` off |
| 503 | `ORDER_ROUTE_UNAVAILABLE` | anything else |

The Lab and Pharmacy work lists' `orderRoute` card gains `version` (a number)
and `endedKind` (null while the route is live). After a report the work item
leaves the list for members without the patient's consent; any write on it
answers 409 `ORDER_ROUTE_CLOSED`, and a Lab release under consent is refused.

`PharmacyWorkItem` in `@hid/api-client` makes `sourceEhrPrescriptionId` and
`sourceEncounterId` optional: pharmacy-api sends them only on this facility's
own items and leaves both out on an item from another facility's order route
(PRIV P4.3). It gains the optional `orderRoute` card
(`PharmacyWorkItemOrderRoute`), present only when pharmacy-api could read the
route. Before this the client answered 502 for a list or read holding a
route-backed item. pharmacy-api's answer is unchanged.

Support (Identity, `@FacilityOptional`, platform transactions):

```text
GET  /api/v1/admin/wrong-patient-reports?status=unreviewed|recent&facilityId=   # platform.facility.read
POST /api/v1/admin/wrong-patient-reports/:reportId/review                       # platform.facility.manage, If-Match
```

The list answers `{ items }` (at most 200): `unreviewed` flagged first, then
oldest first; `recent` the last 90 days, newest first; `facilityId` the
reporting (receiving) facility, 404 `ADMIN_FACILITY_NOT_FOUND` when unknown.
Each item carries the report, both facilities, who reported and who accepted
(names, `sameMember`, `acceptedWith`), the reason and note, what was
withdrawn, who recorded the work, `flags` (`something_came_back`,
`reporter_recorded_work`, `suspected_misuse`, `other_reason_nothing_recorded`),
the 30-day counts per facility and per accepting member, and `review`. It
carries no patient and no order content. The admin Overview tile counts the
`unreviewed` list. The review takes `{ actions, note, removeNote? }`: one or
more of `ordering_facility_told`, `facility_contacted`,
`staff_access_changed`, `facility_suspended`, `referred_to_dpo`, or exactly
`["no_further_action"]`, and a note of 8-500; `removeNote` replaces the
reporter's note with "Removed by Health ID support at review." It answers
`{ reportId, version, reviewedAt, actions, noteRemoved }`; refusals are 400
`WRONG_PATIENT_REVIEW_INVALID`, 404 `WRONG_PATIENT_REPORT_NOT_FOUND`, 409
`WRONG_PATIENT_REPORT_ALREADY_REVIEWED` (once only, checked before the
version), 409 `VERSION_CONFLICT`, 428 `IF_MATCH_REQUIRED`. The command writes
the platform audit row `admin.wrong-patient-report.review`.

The ordering facility (EHR):

```text
GET /api/v1/ehr/order-routes/wrong-patient   # ehr.order-route.send, facility, direct-care only
```

The Overview card lists the orders sent from the session's facility that
ended this way in the last 30 days: `{ windowDays: 30, items, others: { count,
references } }`. A member sees an order in full (`routeId`, `reference`,
`kind`, `receivingFacility { id, name }`, `patient { name }`, `endedAt`,
`resultsWithdrawn`, `dispensingReversed`, `link { patientId, encounterId,
kind, orderId }`) only if they sent it, whether or not they may still open
the patient's record (at most 50, newest first); every colleague's such order
of the facility counts in `others` with its reference only (at most 100
references; the count is complete). A member's own order is never in
`others`. The read is audited in its transaction: one
`ehr.order-route.wrong-patient-overview` row (no patient, details `{ itemCount,
otherCount }`) and one `ehr.order-route.wrong-patient-overview.item` row per
order shown in full, naming its patient. The order's route views (`GET
…/order-routes`), the order lists' `orderRoute`, the patient's
`GET /api/v1/ehr/me/order-routes` and support's lookup answer `endedKind:
'wrong_patient'` unchanged in shape; the views list each withdrawn result as
an `entered_in_error` report, without a value, beside its `released` row.

This backend also says that it serves the report, so the website's guidance
can wait for it (D15: the website ships first and stays dormant). The EHR's
lab-request and prescription lists (`GET …/encounters/:encounterId/lab-requests`
and `…/prescriptions`) and support's lookup (`GET /api/v1/admin/order-routes`
and `POST /api/v1/admin/order-routes/search`) answer `wrongPatientReports:
true` beside their items; an earlier backend sends no such field. Only then
does the website ask the ordering clinician, in its change warning, and
support, in its Close form, to have the laboratory or pharmacy end an order it
accepted for the wrong person first. The Lab and Pharmacy work lists say the
same through `orderRoute.version`, which only this backend sends.

## 22. Orders between facilities: whether a facility receives, when support's Close acts, and what a facility is as a destination

Migration 0089 (item 4; owner decisions of 2026-10-26, recorded in
`MAIN_TO_NOVU_PORT.md`) adds three read-only facts to answers that already
exist. No route, status code or audit row is added. An earlier backend sends
none of the new fields, so a client reads each only when it is present and of
the right type.

The Lab and Pharmacy work lists and Incoming:

```text
GET  /api/v1/lab/work-items                GET  /api/v1/pharmacy/work-items
GET  /api/v1/lab/order-routes              GET  /api/v1/pharmacy/order-routes
POST /api/v1/lab/order-routes/search       POST /api/v1/pharmacy/order-routes/search
```

answer two more fields beside `items`, `crossFacilityOrders` and
`crossFacilityWork`:

- `receives` (boolean): whether clinicians at other facilities can send this
  facility lab requests (prescriptions) now. That is: an active, verified
  facility whose sign-up support reviewed or approved, with an active
  laboratory (pharmacy) product, listed for orders, with a member who may
  receive them. It reads no switch, so it stays true while orders between
  facilities are off.
- `routesHere` (`{ waiting: boolean, held: boolean }`): `waiting` says an
  order of that kind was sent to this facility and is not yet past its
  respond-by (what Incoming lists). It can be accepted only while `receives`
  is true and orders between facilities are on; it can be declined until its
  respond-by either way. `held` says one it accepted (accepted, completed, or
  cancelled with its reads kept) may still be read here. Both stay true at a
  facility that support unlisted, or whose product is suspended, so it still
  sees and can decline what was sent and is told when its accepted work is
  paused.

Both are about the session's own facility (the request names none), carry no
patient, count or reference, and are answered only to a member holding
`lab.order-route.receive` (`pharmacy.order-route.receive`). A member without
it, and an earlier backend, get neither field; a failure to read them leaves
them out and the list still answers. While
`cross_facility_route_access_enabled` is off, Incoming answers 423 as before,
without them; the work list still carries them.

```json
{ "items": [], "receives": true, "routesHere": { "waiting": true, "held": false },
  "crossFacilityOrders": true, "crossFacilityWork": true }
```

Support's lookup (`GET /api/v1/admin/order-routes?reference=` and
`POST /api/v1/admin/order-routes/search`, `platform.principal.read`): each
item gains `accessEndsAt` (ISO-8601, when the receiving facility's read
access ends; `null` before acceptance) and `closable` (whether
`POST /api/v1/admin/order-routes/:routeId/close` would act now, by the
database's clock). A live order that is not closable is a completed one
whose access has ended, or that someone ended. Clients trust `closable` as
answered and use no clock of their own. Close may still answer 409
`ORDER_ROUTE_ALREADY_CLOSED` when access ends between the lookup and the
close. An earlier backend, or a schema without 0089, sends neither field.

```json
{ "items": [{ "routeId": "…", "reference": "3F2A9C1B", "kind": "lab_request", "version": 4,
  "effectiveState": "completed", "…": "…", "acceptedAt": "2026-10-01T09:00:00.000Z", "endedAt": null,
  "endedKind": null, "accessEndsAt": "2026-10-19T11:12:00.000Z", "closable": false }],
  "wrongPatientReports": true }
```

Support's facility summary
(`GET /api/v1/admin/facilities/:facilityId/order-route-summary`,
`platform.facility.read`) gains `destination` after `listed`, which keeps its
four keys:

- `receivingTypes`: the sorted subset of `laboratory` and `pharmacy` of the
  facility's active products whose source application is approved. It is
  `[]` for a hospital, clinic or other facility, a suspended product and a
  released sign-up.
- `review`: `pending`, `reviewed` or `released` (the self sign-up's review),
  `governed` (approved by support without a self sign-up) or `legacy`.

No verification method is answered. Listing can change whether clinicians
find the facility only when `receivingTypes` is not empty and `review` is
`pending`, `reviewed` or `governed`; the console offers the listing form only
then. The summary is the database's own, which Identity passes through as it
is, so `destination` is answered as soon as 0089 is applied, by an earlier
Identity image too; a schema before 0089 answers without it.

```json
{ "facilityId": "…", "listed": { "value": true, "byDefault": true, "reason": null, "setAt": null },
  "destination": { "receivingTypes": ["laboratory"], "review": "governed" },
  "receivedAcceptedLifetime": 0, "receivedPatientsLifetime": 0, "counterparts": [] }
```

## 23. Orders between facilities: correcting an order accepted for the wrong person after it ended

A laboratory or pharmacy that finds out, after an order ended or its window
lapsed, that it accepted the order for someone who was not its patient can
still withdraw what it recorded on it, until 180 days after it accepted the
order (migration 0090, D17; owner decisions of 2026-10-26, recorded in
`MAIN_TO_NOVU_PORT.md`). In one transaction every result it recorded on the
order is marked entered in error (or its dispensing reversed) exactly as §21
does; an order whose time had only run out ends `wrong_patient` now, and an
order that had ended another way keeps that ending; support gets a report
flagged `late_correction`; the patient gets an inbox notice
(`ORDER_ROUTE_WRONG_PATIENT` when the order ended now,
`ORDER_ROUTE_WRONG_PATIENT_CORRECTED` when it had ended before; metadata
`{routeId, kind, orderingFacilityName, receivingFacilityName}`; no email).
The receiver's access to the patient's records is never reopened. What the
ordering facility recorded from the value (a note, a diagnosis, a
prescription) stays until it amends it.

```text
POST /api/v1/lab/order-routes/correctable                               # lab.order-route.receive
POST /api/v1/pharmacy/order-routes/correctable                          # pharmacy.order-route.receive
POST /api/v1/lab/order-routes/:routeId/wrong-patient-correction        # lab.order-route.receive
POST /api/v1/pharmacy/order-routes/:routeId/wrong-patient-correction   # pharmacy.order-route.receive
```

Facility context and `X-Purpose-Of-Use: direct-care` are required on all four.

**Find an order by its reference.** The body is `{ reference }` (a string of
1-16 characters; a POST, so the reference, which with a date of birth names an
order at acceptance, is in no request line). The service trims and
upper-cases it; it must then be 8 hex characters (400 `ORDER_ROUTE_INVALID`).
`200` answers at most 5 orders this facility accepted with that reference,
newest acceptance first, and `lateCorrection: true`:

```json
{ "items": [ { "id": "…", "reference": "3F2A9C1B", "kind": "lab_request", "version": 9,
    "effectiveState": "completed", "orderingFacilityName": "…", "acceptedAt": "…", "completedAt": "… | null",
    "endedAt": "… | null", "endedKind": "support | … | null", "returned": true,
    "correction": "open | correctable | reported | receiver_released | too_late", "correctableUntil": "…",
    "wrongPatient": { "reportedAt": "…", "late": true } | null,
    "details": { "what": "Full blood count", "acceptedBy": "…",
                 "acceptedWith": "health_id | date_of_birth_with_reference | date_of_birth",
                 "returned": [ { "at": "…", "withdrawn": false } ] } | null } ],
  "lateCorrection": true }
```

`correction` is `open` while item 3's report (§21) still applies (the
website then offers that form with this `id` and `version`), `correctable`
when only this correction applies, `reported` once the order has a report (in
or after its window), `receiver_released` once the receiving facility's
organization was released from Health ID (the order ended
`receiving_released`, or ended another way before the release; no member can
act on it any more, so in practice only support's lookup below ever shows it),
`too_late` from `correctableUntil` (180 days after acceptance; for `too_late`
already past). `details`, the facility's own facts
about the order (the test or medicine, who here accepted it and how identity
was checked, what went back and when, at most 20), is present only while the
order is `open` or `correctable`. No patient, orderer, work item or value is
ever answered. A reference no order accepted here carries answers `200
{ "items": [], "lateCorrection": true }`, never 404. Each lookup writes one
audit row (`lab.order-route.correctable` / `pharmacy.order-route.correctable`,
no patient, details `{ found, states, routeIds }`, never the reference);
Lab's interceptor writes `api.lab.order-route.correctable.request`.

| Status | Code | When |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | the body (no reference, not a string, longer than 16, an unknown field) |
| 400 | `ORDER_ROUTE_INVALID` | not 8 hex characters once trimmed and upper-cased |
| 403 | `PERMISSION_DENIED` | not a receiving member under direct care |
| 423 | `CROSS_FACILITY_ORDERS_UNAVAILABLE` | `cross_facility_route_access_enabled` off |
| 503 | `ORDER_ROUTE_UNAVAILABLE` | anything else |

Lab and Pharmacy never answer `ORDER_ROUTE_LOOKUP_INVALID` (the code of support's lookup).

**Correct it.** `Idempotency-Key` is required. The body, every field
required, unknown fields refused:

```json
{ "expectedVersion": 9,
  "reason": "wrong_order_chosen | someone_elses_details | suspected_misuse | other",
  "discoveredBy": "patient | ordering_facility | own_check | support | other",
  "discoveredOn": "2026-10-20",
  "note": "8 to 500 characters once trimmed, for Health ID support" }
```

`discoveredOn` is the day the facility found out: a calendar date, not after
today and not before the day it accepted the order (Africa/Lagos). The note
reaches support's list only (never an audit row, a log line, the ordering
facility or the patient). The request digest is
`requestDigest('lab.order-route.wrong-patient-correction', { routeId,
expectedVersion, reason, discoveredBy, discoveredOn, note: note.trim() })`
(`pharmacy.…` for the pharmacy). Any member who may receive that kind of order
may correct; when something must be withdrawn the member also needs
`lab.result.entered-in-error` or `pharmacy.dispensing.reverse`. At most 5
late corrections per member and 20 per facility in any 24 hours, exact;
support cannot lift the limit. `200` answers:

```json
{ "route": { "id": "…", "version": 11, "effectiveState": "completed | cancelled", "endedKind": "wrong_patient | support | …" },
  "late": true, "endedKindBefore": "support | null", "resultsVoided": 1, "resultReportsMarked": 1,
  "dispensingReversed": false, "correctableUntil": "…", "replayed": false }
```

`endedKindBefore` is how the order had ended before the correction (null when
its time had only run out; it then ends `wrong_patient` now). The same member,
key and request answer the stored report with `replayed: true`. The service
writes its own row (`lab.order-route.wrong-patient-correction` /
`pharmacy.order-route.wrong-patient-correction`, with the patient from the
command, details `{routeId, kind, reportId, stateBefore, endedKindBefore,
state, reasonCode, discoveredBy, discoveredOn, resultsVoided,
dispensingReversed, replayed, late: true}`, never the note); Lab's interceptor
writes `api.lab.order-route.wrong-patient-correction.request` without a body.

| Status | Code | When |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | the body: an unknown reason or `discoveredBy`, a date not in the form `YYYY-MM-DD`, a note outside 8-500 as sent, a missing or unknown field |
| 400 | `ORDER_ROUTE_INVALID` | a note under 8 once trimmed; `discoveredOn` not a calendar date, in the future, or before the order was accepted; the command's own input check |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | no or malformed key |
| 403 | `PERMISSION_DENIED` | not a receiving member under direct care; also an order whose receiving organization was released (the command's `ORDER_ROUTE_RECEIVER_RELEASED`, which such a member never reaches) |
| 403 | `ORDER_ROUTE_CORRECTION_PERMISSION_REQUIRED` | something must be withdrawn; problem member `permission` names the missing one |
| 404 | `ORDER_ROUTE_NOT_FOUND` | not addressed to this facility, or another kind |
| 409 | `ORDER_ROUTE_NOT_ACCEPTED` | never accepted here |
| 409 | `ORDER_ROUTE_STILL_OPEN` | still open: use §21's report |
| 409 | `ORDER_ROUTE_ALREADY_REPORTED` | reported already, in or after the window (also when a concurrent report won) |
| 409 | `ORDER_ROUTE_CORRECTION_TOO_LATE` | past `correctableUntil` |
| 409 | `IDEMPOTENCY_KEY_REUSED` | the key with another request, or a key first used for §21's report |
| 409 | `ORDER_ROUTE_CHANGED_CONCURRENTLY` | a concurrent release, reversal or order change, or a deadlock (this command only) |
| 412 | `VERSION_CONFLICT` | correctable, but the order's version moved since it was read; checked after the state |
| 423 | `CROSS_FACILITY_ORDERS_UNAVAILABLE` | `cross_facility_route_access_enabled` off |
| 429 | `ORDER_ROUTE_CORRECTION_LIMIT` | 5 by this member or 20 at this facility in the last 24 hours; problem member `retryAfter` (ISO-8601 UTC, milliseconds) is the earliest time another is possible |
| 503 | `ORDER_ROUTE_UNAVAILABLE` | anything else, including the command's refusal of a caller whose transaction is not READ COMMITTED (`25000 ORDER_ROUTE_CORRECTION_READ_COMMITTED_REQUIRED`: the limits are exact only there; the services always call it so) |

After a correction (in or after the window), nothing more can be written or
released on the order's work item, even under the patient's consent (409
`ORDER_ROUTE_CLOSED`; a Lab release is refused).

**What the other services answer (fields only; no new route).** Each new
field is sent only by a backend with 0090; a client reads it only when it is
present and of the right type.

- EHR: the order's route views (`GET …/order-routes`), the lab-request and
  prescription lists' and reads' `orderRoute`, and the patient's
  `GET /api/v1/ehr/me/order-routes` items gain `wrongPatient: { reportedAt,
  late } | null` (the receiver's report, in or after the window) and
  `correctableUntil: string | null` (set while the order is `open` or
  `correctable`; never once the receiving organization was released). The lab-request and prescription lists add
  `lateCorrection: true` beside `wrongPatientReports: true`. The Overview card
  (`GET /api/v1/ehr/order-routes/wrong-patient`) lists the reports of the last
  30 days whatever the order's ending; its items gain `reportedAt`, `late` and
  `endedKindBefore` (a late report on an order that had ended another way
  keeps that ending in `endedAt`), and the answer adds `lateCorrection: true`.
- Lab and Pharmacy: the work lists add `lateCorrection: true` for a member
  holding the kind's receive permission (nothing to anyone else).
- Identity, support's lookup (`GET /api/v1/admin/order-routes`, `POST
  /api/v1/admin/order-routes/search`): each item gains `correction`
  (`not_accepted | open | correctable | reported | receiver_released |
  too_late`), `correctableUntil` (null for `not_accepted`, `reported` and
  `receiver_released`; already past for `too_late`) and `wrongPatient: { reportedAt, late } | null`; the answer adds
  `lateCorrection: true`.
- Identity, support's reports list (`GET /api/v1/admin/wrong-patient-reports`):
  each item gains `late`, `endedKindBefore`, `discoveredBy`, `discoveredOn`
  (`YYYY-MM-DD`), `reporterLateReportsLast30Days`, `orderingSenderActive` and
  `requiredActions` (what the review requires: `referred_to_dpo`, then
  `ordering_facility_told`); `flags` may also hold `late_correction`,
  `patient_prompted` and `patient_reported_before`; the answer adds
  `lateCorrection: true`.
- Identity, the review (`POST /api/v1/admin/wrong-patient-reports/:reportId/review`):
  a late report where something had gone back, or a "suspected misuse" one,
  cannot be marked reviewed without `referred_to_dpo`; where something had
  gone back and the ordering facility is still on Health ID, also without
  `ordering_facility_told`. Refused 400
  `WRONG_PATIENT_REVIEW_REFERRAL_REQUIRED`, problem member `required` (the
  missing actions, comma-separated, `referred_to_dpo` first). Every other
  refusal is unchanged.

```json
{ "type": "https://healthidentitydirectory.com/problems/wrong-patient-review-referral-required",
  "title": "BAD_REQUEST", "status": 400, "detail": "…", "instance": "urn:hid:request:…", "correlationId": "…",
  "code": "WRONG_PATIENT_REVIEW_REFERRAL_REQUIRED", "required": "referred_to_dpo,ordering_facility_told" }
```

`lateCorrection: true` on any of these answers, a `correctableUntil` key on
any route, or any answer from the lookup tells the website that this backend
serves the correction (D17-11: the website ships first and stays dormant). An
earlier backend sends none of them, and its Lab and Pharmacy answer the two
new routes 404.

## 24. Orders between facilities: an order the laboratory or pharmacy accepted but can't complete

A laboratory or pharmacy that accepted an order from another facility and then
cannot do it (the test is not offered after all, something has run out or is
out of service, the sample can't be used, the patient chose not to go ahead or
left) ends it itself with one fixed reason (migration 0091, hid-system 0091 on
`staging-novu-ci-20261005`, D18; owner decisions of 2026-10-27, recorded in
`MAIN_TO_NOVU_PORT.md`). In one transaction the order ends (`cancelled`, ended
kind `receiving_unable`); the facility can record nothing more on it; it keeps
reading it for up to 7 days (never past the order's 30-day work window) only
if it had opened an accession on a lab request,
otherwise not at all from that moment (no one, support included, can shorten
the 7 days); the reason and what it had recorded are kept for the ordering
facility and support; both facilities get a system audit row
(`ehr.order-route.not-completed`); and the patient gets an inbox notice
`ORDER_ROUTE_NOT_COMPLETED` (metadata `{routeId, kind, orderingFacilityName,
receivingFacilityName}`; no reason; no email; nothing for a patient without an
active account). Nothing is withdrawn: on an accepted order nothing has gone
back to the ordering facility or the patient.

```text
POST /api/v1/lab/order-routes/:routeId/cannot-complete        # lab.order-route.receive
POST /api/v1/pharmacy/order-routes/:routeId/cannot-complete   # pharmacy.order-route.receive
```

Facility context, `X-Purpose-Of-Use: direct-care` and `Idempotency-Key` are
required. Any member who may receive that kind of order may use it (D18-10).
It applies only to an order this facility accepted, inside its 30-day work
window, not ended, not reported as accepted for the wrong person, with nothing
returned yet (D18-1); a lab request with a checked (verified, not invalidated)
result waiting to be released is refused until that result is released, or
corrected if it is wrong (a correction makes a new, unverified version; no Lab
route marks a single result entered in error) (D18-15). The body, unknown fields
refused, no free text (D18-6):

```json
{ "expectedVersion": 2, "reason": "supplies_unavailable", "confirmedPatient": true, "criticalValueTold": true }
```

- `reason`, by kind (D18-5; the database's command and its endings table hold
  the same lists, as does `services/ehr-api/test/fixtures/order-route-cannot-complete-reasons.sql`):
  - Lab: `test_not_offered`, `supplies_unavailable`, `equipment_unavailable`,
    `sample_unusable`, `sample_not_obtained`, `cannot_meet_priority`,
    `patient_declined`, `patient_did_not_return`, `other`;
  - Pharmacy: `out_of_stock`, `medicine_unavailable`, `needs_prescriber_review`,
    `controlled_requirements`, `cannot_meet_priority`, `patient_declined`,
    `patient_did_not_return`, `other`.
- `confirmedPatient` must be `true`: the member states that the person it
  accepted the order for was the order's patient (for a prescription, or was
  collecting it for them). Someone who was not uses §21's report or §23's
  correction instead.
- `criticalValueTold` (Lab only; the Pharmacy refuses it as an unknown field):
  `true` states that the ordering facility was phoned about a possibly
  critical value recorded on the order (a current, not invalidated result
  version the laboratory flagged `critical_candidate`); required only when
  there is one; absent, `false` or `null` reads as not told.
- The request digest is `requestDigest('lab.order-route.cannot-complete',
  { routeId, expectedVersion, reason, criticalValueTold })` with
  `criticalValueTold` as `true` or `false` (Pharmacy
  `requestDigest('pharmacy.order-route.cannot-complete', { routeId,
  expectedVersion, reason })`). The same member, facility, key and request
  answer `replayed: true` with the order as it is now and the first ending's
  reason and counts; a resubmission with `criticalValueTold: true` after
  `ORDER_ROUTE_CRITICAL_VALUE_NOT_TOLD` is a new request with a new key.

`200` answers:

```json
{ "route": { "id": "…", "version": 3, "effectiveState": "cancelled", "endedKind": "receiving_unable" },
  "reason": "supplies_unavailable", "readUntil": "2026-11-03T10:15:00.000Z",
  "specimensCollected": 1, "resultsRecorded": 1, "criticalCandidates": 1, "replayed": false }
```

`version` is a number. `readUntil` is when the facility's reading ends: 7 days
after the ending, or the end of the order's 30-day window if that comes first,
when it had opened an accession; else the ending's moment (always for a
prescription). The counts are what the laboratory had recorded
(specimens collected and still held, that is collected or received, never a
rejected one; results in any state; possibly critical current values; 0 for a
pharmacy). Never the patient, the ending's id or anything clinical.
The service writes its own row in the same transaction
(`lab.order-route.cannot-complete` / `pharmacy.order-route.cannot-complete`,
with the patient from the command, details `{routeId, kind, endingId, state,
reasonCode, specimensCollected, resultsRecorded, criticalCandidates,
criticalValueTold, confirmedPatient, replayed}`); Lab's interceptor writes
`api.lab.order-route.cannot-complete.request` without a body (pharmacy-api has
no interceptor).

| Status | Code | When |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | the body: a reason not of this service's list (the other kind's included), a version not an integer of at least 1, `confirmedPatient` not `true`, `criticalValueTold` not a boolean (Lab) or present at all (Pharmacy), an unknown field |
| 400 | `ORDER_ROUTE_INVALID` | the command's own input check (a key or digest that reached it malformed) |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | no or malformed key |
| 403 | `PERMISSION_DENIED` | not a receiving member under direct care; a released receiving organization |
| 404 | `ORDER_ROUTE_NOT_FOUND` | not addressed to this facility, or another kind |
| 409 | `ORDER_ROUTE_NOT_ACCEPTED` | never accepted (sent, declined, withdrawn, expired): decline it instead |
| 409 | `ORDER_ROUTE_ALREADY_ENDED` | ended any way (also a concurrent ending that won, or another key on an order this command ended), reported as accepted for the wrong person, or its work window lapsed |
| 409 | `ORDER_ROUTE_ALREADY_RETURNED` | completed: a result or the dispensing went back |
| 409 | `ORDER_ROUTE_RESULT_READY` | Lab: a checked result waits to be released (answered before a stale version, whatever `criticalValueTold` says) |
| 409 | `ORDER_ROUTE_CRITICAL_VALUE_NOT_TOLD` | Lab: a possibly critical value is recorded and `criticalValueTold` is not `true` (checked before the limits, so a member or facility at its limit is still asked about it) |
| 409 | `IDEMPOTENCY_KEY_REUSED` | the key with another request, another order or the other kind |
| 409 | `ORDER_ROUTE_CHANGED_CONCURRENTLY` | a serialization failure or deadlock (this command only) |
| 412 | `VERSION_CONFLICT` | still open, but the order's version moved since it was read; checked after the state |
| 423 | `CROSS_FACILITY_ORDERS_UNAVAILABLE` | `cross_facility_route_access_enabled` off |
| 429 | `ORDER_ROUTE_CANNOT_COMPLETE_LIMIT` | 20 endings by this staff member's account (at every facility it belongs to, not only this one) or 50 at this facility in the last 24 hours (D18-7, exact, never lifted); problem member `retryAfter` (ISO-8601 UTC, milliseconds, the later of the two when both are reached) is the earliest time another is possible. Past the limit the facility asks the ordering facility to cancel the order or Health ID support to close it, after phoning the ordering facility about any result recorded on it: either ending ends the facility's reading at once and shows the ordering facility no word of a result |
| 503 | `ORDER_ROUTE_UNAVAILABLE` | anything else, including the command's refusal of a caller whose transaction is not READ COMMITTED (`25000 ORDER_ROUTE_CANNOT_COMPLETE_READ_COMMITTED_REQUIRED`; the services always call it so) and a schema without 0091 |

After the ending nothing more can be written, verified, released or
dispensed on the order's work item, even under the patient's consent: a
dispensing answers 409 `ORDER_ROUTE_CLOSED`; a Lab write answers 409
`ORDER_ROUTE_CLOSED` under the patient's consent and 404 (the execution or
result is not found for writing) while only the order lets the laboratory read
it, as after §21's report. Results the laboratory recorded and never released
stay in its own records only. §21's report then answers
`ORDER_ROUTE_ALREADY_ENDED`; §23's lookup lists the order `correctable` and
§23's correction corrects it (also after the facility's reading ended), so an
ending of this kind never closes the way to a wrong-patient report. Support's
Close answers `ORDER_ROUTE_ALREADY_CLOSED`. The same order can never be sent
again (`ORDER_ROUTE_ORDER_IN_WORK`, D18-9); the clinician writes a new order.
A prescription does not go back to the ordering hospital's own pharmacy
either: "Send to pharmacy" answers the `routed` row, and an item that
pharmacy held was withdrawn when the prescription was sent (ORD-2, owner's
Q121 A).

**What the other services answer (fields only; no new route).** Each is sent
only by a backend with 0091; a client reads it only when it is present and of
the right type.

- Lab and Pharmacy: the work lists (`GET /api/v1/{lab,pharmacy}/work-items`)
  add `cannotComplete: true` (after `lateCorrection`) for a member holding the
  kind's receive permission, nothing to anyone else. A row ended this way
  shows `endedKind: 'receiving_unable'` with `access: 'read'` while the
  facility's reading lasts; after it only the patient's consent shows it.
- EHR: the order summary (`orderRoute` on the lab-request and prescription
  lists and reads, the order's route views) gains `notCompleted: { reason,
  sampleTaken, resultRecorded } | null`: an object only for an order ended
  `receiving_unable` that has no wrong-patient report (once one exists the
  earlier reason is not about the patient, and `wrongPatient` and
  `correctableUntil` follow §23); `sampleTaken` (a specimen was collected and not rejected) and
  `resultRecorded` (a result was recorded there and not released) are
  booleans for a lab request and `null` for a prescription. The patient's
  `GET /api/v1/ehr/me/order-routes` is unchanged (the order reads `cancelled`,
  `receiving_unable`, with §23's `correctableUntil`); the Overview is unchanged
  (D18-8: no card).
- Identity, support's facility summary
  (`GET /api/v1/admin/facilities/:facilityId/order-route-summary`): the answer
  adds, after its earlier keys, `notCompleted` and `cannotComplete: true`,
  read in the same read-only transaction in a savepoint and both left out on
  any failure (D18-11; counted at the receiving facility over the last 30
  days):

  ```json
  { "notCompleted": { "last30Days": 4, "soonAfterAcceptance": 1, "afterSevenDays": 1, "laterReportedWrongPatient": 1,
      "byReason": { "supplies_unavailable": 2, "other": 1, "out_of_stock": 1 } },
    "cannotComplete": true }
  ```

  `soonAfterAcceptance` counts endings within 60 minutes of acceptance with no
  accession, `afterSevenDays` those 7 days or more after acceptance,
  `laterReportedWrongPatient` those whose order then got a wrong-patient
  report; `byReason` holds only the reasons that occur. Counts only. There is
  no list across facilities.
- Identity, support's lookup (`GET /api/v1/admin/order-routes`,
  `POST /api/v1/admin/order-routes/search`): the answer adds
  `cannotComplete: true`; an order ended this way is found as any other
  (`cancelled`, `receiving_unable`, `closable: false`, §23's `correction`).
- Identity, support's reports list (`GET /api/v1/admin/wrong-patient-reports`):
  unchanged. A report made after such an ending is a late report (D18-12):
  `late: true`, `endedKindBefore: 'receiving_unable'`, the flag
  `late_correction`, so it is listed among the flagged reports, first; it is
  reviewed like any late report where nothing came back (no DPO referral is
  required unless it is a "suspected misuse" one).

`cannotComplete: true` on any of these answers tells the website that this
backend serves the ending (D18-13: the website ships first and stays
dormant). An earlier backend sends none of these fields, and its Lab and
Pharmacy answer the new route 404.

## 25. Offline-first support (ehr-api, code-only; offline contract §2.10)

Four routes under `/api/v1/ehr/offline`, built for the offline-first staff
client (contract: D-Eminence/health `offline/base`, `docs/OFFLINE-CONTRACT.md`
§2.10, paths and headers in `packages/offline/src/contracts.ts`). No migration,
no grant change, no change to how a clinical write is authorized.

Common to C1, C2 and C4: a staff session (cookie or bearer; a patient session
answers 403 `PATIENT_SCOPE_DENIED`, none 401), `X-Facility-ID` at a facility the
actor works at, `X-Purpose-Of-Use: direct-care` (else 400
`PURPOSE_OF_USE_REQUIRED`), `X-CSRF-Token` on POST as on every browser write,
and either `ehr.encounter.read` or `ehr.document.write` (`@RequireAnyPermission`;
neither answers 403 `PERMISSION_DENIED`). Every answer is `private, no-store`
and every error is problem+json. None of them is gated on current consent; C2's patient check (A10) asks only whether a qualifying grant once existed.

**C0. `GET /api/v1/ehr/offline/ping`** (public, not audited). 200
`{"service":"ehr-api","serverTime":"2026-10-29T10:42:00.123Z"}`.

**C1. `POST /api/v1/ehr/offline/receipts/lookup`** `{"keys":["off1.…"]}`, 1 to
50 keys of the Idempotency-Key format (repeats looked up once). 200:

```json
{ "receipts": [ { "key": "off1.…", "operation": "encounter.create", "state": "completed",
                  "resourceType": "encounter", "resourceId": "uuid", "responseStatus": 201,
                  "createdAt": "…", "completedAt": "…" } ],
  "unknown": ["off1.…"] }
```

Reads `ehr.idempotency_keys` in the caller's transaction context; its owner-only
RLS (and the query's own predicates) limit rows to the caller's account,
membership and facility, so another account's key, or the caller's key at
another facility, is `unknown`. `state` is `processing`, `completed` or
`failed`; `resourceType`, `resourceId` and `completedAt` are null unless
completed. No patient id or clinical content. 400 `INVALID_KEYS` for any other
body. Audit: `ehr.offline.receipts.lookup` with `{requested, found}`.

**C2. `POST /api/v1/ehr/offline/audit-events`** `{"vaultId":"uuid","events":[…]}`,
1 to 20 events, each with a UUID `eventId` (otherwise 400 `VALIDATION_FAILED`).
Each event is checked on its own; 200
`{"accepted":[…],"duplicate":[…],"rejected":[{"eventId":"…","code":"…"}]}`.

| `action` | `patientId` | `section` |
|---|---|---|
| `ehr.record.read` | required | `consent`, `encounters`, `encounter`, `clinical-notes`, `vitals`, `diagnoses`, `prescriptions`, `lab-requests`, `documents`, `note-revisions`, `vital-corrections`, `reported-health`, `lab-results`, `summary` |
| `ehr.offline.unlock` | none | none |
| `ehr.offline.wipe` | none | the reason: `sign-out`, `failed-unlocks`, `lease`, `membership`, `kill-switch`, `account` |
| `ehr.offline.command.discarded` | required | none or a chart section; `details` is exactly `{op, reason, bodySha256, capturedAt}` |

Rejections: `INVALID_ACTION` (not in the table), `PATIENT_NOT_FOUND` (the
caller may not record reads of that patient, or the patient does not exist:
the same answer for both), `INVALID_EVENT` (anything else: unknown field,
`details` on any action but a discard, `seq` outside 1..2147483647, an `occurredAt`, `grantExpiresAt` or discard
`capturedAt` that is not a real calendar instant (31 September, hour 24),
bad `clock`, `resourceId`, section or patient presence).

**Patient check (contract A10).** An event that names a patient is written
only if `ehr.offline_audit_patient_allowed(patientId)` answers true: a consent
grant for that patient to the caller's account, membership and facility,
scope `read_records` or `write_records`, not break-glass, not held for
migration, already started, whatever its status or expiry now (a read synced
late still counts). The function comes with a later migration. Until it is
installed, or if the runtime may not execute it, a request with any patient
event answers **503 `OFFLINE_AUDIT_UNAVAILABLE`** and writes nothing; the
device keeps its events and sends them again. A request with only session
events (`ehr.offline.unlock`, `ehr.offline.wipe`) never calls it and is
accepted as before. The patient foreign key stays as a backstop. Each event is one `audit.events` row under its own
savepoint: `event_id` = `eventId`; `occurred_at` = `occurredAt` clamped into
[database now − 26 h, database now]; actor, membership, organization and
facility from the session; `resource_type` `offline-chart-section` (patient
events) or `offline-session`; `outcome` `success`, `purpose_of_use`
`direct-care`, `provenance` `application`; `source_system` `health-id-offline`,
`source_event_id` `<vaultId>:<seq>`; `details`
`{offline:true, vaultId, seq, section, clock, deviceOccurredAt, clamped, grantExpiresAt}`
(plus the four discard fields). A repeated `event_id` writes nothing and is
`duplicate`. The statement is `insert … on conflict do nothing` without a
conflict target: naming `(event_id)` needs SELECT on `audit.events`, which
`hid_audit_writer` does not have; `event_id` is the only unique key a caller
supplies, so the effect is the same.

**C4. `POST /api/v1/ehr/offline/escrow-key`** `{"vaultId":"uuid","keyVersion":null}`.
200 `{"keyVersion":1,"key":"<base64url of 32 bytes>","algorithm":"HKDF-SHA256"}`,
the key being HKDF-SHA256(ikm = secret of that version, salt =
`hid-offline-escrow/v1`, info = `accountId|membershipId|facilityId|vaultId`,
lower-case UUIDs, 32 bytes). `keyVersion` null or absent gives the highest
version. 503 `OFFLINE_ESCROW_UNAVAILABLE` unless `OFFLINE_ESCROW_ENABLED=true`
(it is not set anywhere yet; the Terraform wiring is held by the owner); 404
`OFFLINE_ESCROW_VERSION_UNKNOWN`; 429 `OFFLINE_ESCROW_RATE_LIMITED` past 30 per
account per hour (counted per running task, like the patient chat admission
limit); 400 `VALIDATION_FAILED` for another body. `OFFLINE_ESCROW_KEYS` is
`{"<version>":"<base64url of 32 bytes>"}`; with escrow enabled, a missing or
malformed value stops the service at start-up. Audit:
`ehr.offline.escrow-key.issue` with `{vaultId, keyVersion}` (never the key, no
patient).

**C3. Offline replay headers.** Any route that builds its request context
(`requireRequestContext`) reads, all optional:

| Header | Valid value |
|---|---|
| `X-HID-Offline-Command` | `off1.<uuid>` |
| `X-HID-Captured-At` | ISO-8601 UTC, `…Z`, up to milliseconds |
| `X-HID-Clock` | `anchored`, `wall` or `suspect` |

An invalid header is ignored and none ever refuses a request. Valid values go
to `DataAccessContext.offline`, and the clinical write audit
(`ClinicalRepository.record`) and the document audit
(`DocumentService.auditEvent`) add
`details.offline = {commandId, capturedAt, clock, capturedClamped}` (null for a
header that was missing or invalid; a capture time that is not a real calendar
instant is invalid). A capture time outside [now − 24 h, now + 5 min] is
recorded clamped into that window with `capturedClamped: true`, and the header
as sent is kept as `deviceCapturedAt` (held and reviewed commands arrive more
than 24 h after capture).

**`operation` per keyed route of the offline registry (§2.8).** C1 finds a
command only if its route stores the key in `ehr.idempotency_keys`; for the
others it answers `unknown`, and the client re-reads instead.

| Registry op | Route | `operation` in `ehr.idempotency_keys` |
|---|---|---|
| `ehr.encounter.create` | POST `E` | `encounter.create` (`encounters.service.ts`) |
| `ehr.note.create` | POST `E/{eid}/clinical-notes` | `clinical-note.create` (`clinical-notes.service.ts`) |
| `ehr.vital.create` | POST `E/{eid}/vitals` | `vital.create` (`vitals.service.ts`) |
| `ehr.diagnosis.create` | POST `E/{eid}/diagnoses` | `diagnosis.create` (`diagnoses.service.ts`) |
| `ehr.prescription.create` | POST `E/{eid}/prescriptions` | `prescription.create` (`prescriptions.service.ts`) |
| `ehr.lab-request.create` | POST `E/{eid}/lab-requests` | `lab-request.create` (`lab-requests.service.ts`) |
| `ehr.note.revise` | POST `E/{eid}/clinical-notes/{nid}/revisions` | `clinical-note-revision.create` (`clinical-notes.service.ts`) |
| `ehr.vital.correct` | POST `E/{eid}/vitals/{vid}/corrections` | `vital-correction.create` (`vitals.service.ts`) |
| `ehr.document.upload` (upload intent) | POST `/api/v1/ehr/documents/upload-intents` | `document.upload-intent` (`document.service.ts`); `…/complete` takes no key |
| `ehr.prescription.to-pharmacy` | POST `E/{eid}/prescriptions/{id}/pharmacy-work-item` | **none**: the key is passed to Pharmacy (`acceptEhrPrescription`), which keeps its own idempotency |
| `ehr.lab-request.to-lab` | POST `E/{eid}/lab-requests/{id}/lab-work-item` | **none**: the key is checked and not used; Lab is called with `ehr-order:<requestId>:<rowVersion>` |
| not in the registry (ORD-6, 0169: no offline group create) | POST `E/{eid}/lab-request-groups` | `lab-request-group.create` for the whole call (result `lab-request-group`, the group's id), and `lab-request-group.test.1` to `.20`, one per test (result `lab-request`, the request's id) (`lab-requests.service.ts`); C1 lists every one of these rows under the one key |
| `ehr.encounter.update`, `ehr.note.update`, `ehr.diagnosis.update` | PATCH | **none**: the PATCH routes take no key (A1 not built) |
| `identity.grant.close` | POST `/api/v1/identity/consent-grants/{gid}/close` | not an EHR route |

`E` is `/api/v1/ehr/patients/{patientId}/encounters`.

**Document upload completion is idempotent (offline contract A8.6).**
`POST /api/v1/ehr/documents/{id}/complete` on a document whose upload is
already complete (status `uploaded`, or `available` or `rejected` after the
scan, with its object bound) answers 201 with the document as it is now: no
write, no second `ehr.document.upload.complete` event, and storage is not
read again. While nothing has changed since the first call, the body is the
same as the first answer; after the scan, `status` and `scanStatus` show the
scan result. The checks before answering are unchanged: the caller must be the
account that created the upload intent, at the document's facility (anyone else
gets 404), with write access to the patient (403 otherwise). A document entered
in error still answers 409, with code `INVALID_DOCUMENT_TRANSITION` (not the
generic `CONFLICT`, which the offline client retries). The offline client treats a document as applied
only on its own `/complete` 2xx.

## 26. The sealed demo tenant (0098)

Migration 0098 (`0098_sealed_demo_tenant.sql`, owner decision of 2026-10-29
"Sealed demo, yes") keeps a demo tenant beside the real ones in production so
that testers sign in and use every portal without creating accounts. It is
sealed in the database: a facility and a patient are linked (a consent grant, an
order route, a share, an accepted invitation) only when both belong to the demo
tenant or neither does, and so are an account and a facility (a staff
membership). The marker is the owner-only table `identity.sealed_demo_members`
(row-level security enabled but not forced, so the owner's helpers always read
it and fail closed if they lose access; no update, delete or TRUNCATE). No
existing API field changes for real tenants, and every answer below is one a
real tenant already gets for an unknown or ineligible value.

The tenant (seeded only on Amazon RDS, i.e. production; CI and rehearsals get the
seal without the seed): Demo Hospital (`DEMO-HOSPITAL`), Demo Laboratory
(`DEMO-LABORATORY`), Demo Pharmacy (`DEMO-PHARMACY`) and Demo Outreach
(`DEMO-OUTREACH`), verified and active; one staff login,
`operations@healthidentitydirectory.com` ("Demo Operations"), with a membership
at each (doctor, lab, pharmacist, nurse) and `org_admin` at each, chosen after
sign-in as for any member of several facilities; two patient logins,
`patientdemo1@healthidentitydirectory.com` (`HID-ZDEMAAA2`) and
`patientdemo2@healthidentitydirectory.com` (`HID-ZDEMAAA3`) (0098 seeded them at
`patient1@` and `patient2@`; 0123 moved them, address only, so that those two
are the QA patients' logins, section 52); eight
fictional patients without a login or any contact detail (`HID-ZDEMBBB2` to
`HID-ZDEMBBB9`). Patient One and Patient Two each share their record with the
demo login at Demo Hospital (doctor) and at Demo Outreach (nurse): the seed
writes the consent grant and share row that the patient's own Share action
writes, with `identity.write_patient_share`'s values (clinical collaboration
until revoked, 365 days of direct-care write access, granted by the patient
and revocable in the patient portal), so they read like any share in the
patient's access history and the staff login's shared-with-me list; these
four shares are the only grants seeded, a revoked one is never restored, and
none is written beside a share the patient already holds or to a membership
the patient could not choose. The audit says who wrote them: no audit row
names a patient (or anyone) as its actor. Each share has one row of the
migration's own (`actor_type` `system`, `provenance` `migration`,
`source_system` `hid-sealed-demo`, `action` `identity.sealed-demo.seed-share`,
correlation id `0098-sealed-demo-install`, the grant as its resource, the
patient and the facility as its subject), and the install one more
(`identity.sealed-demo.install`, the same actor, provenance, source system and
correlation id, counts only): five rows. The four share rows appear in Demo
Hospital's and Demo Outreach's facility audit lists and all five in the
platform's audit list; a patient's access log leaves migration rows out. The
three accounts are seeded `pending_reset`
without a password, their email verified: the owner sets each password with
Forgot password (`POST /api/v1/auth/otp/start|verify|complete`, unchanged; a
patient may start with the email or the Health ID).

The seed refuses (55000 `SEALED_DEMO_ADDRESS_TAKEN`, nothing written, the
release stops) while any of the three addresses belongs to an account that is
not deleted or to a staff record, or is named by an open organization
application (its first administrator, `pending_verification` or
`ready_for_review`) or by a pending staff invitation that has not expired:
seeding the account would break that application's approval or that
invitation's acceptance. It also refuses a Health ID, facility code, slug,
CAC or fixed id held by a real row, and never attaches demo access to an
existing account. The read-only query in the migration's header (including
`open_applications` and `pending_invitations`) is run on production before
signing. A share the seed would write to a membership the patient could not
choose in the share directory is refused too (55000
`SEALED_DEMO_SHARE_INELIGIBLE`, nothing written).

Before testers start, the owner sets the three passwords once, at least 24
hours before patient approvals, new shares, the PIN, emergency contacts or
invitations are tested: Identity holds those patient actions for 24 hours after
any OTP recovery of the account (live rule). The logins are shared by every
tester: testers never use Forgot password on them (each recovery restarts that
patient's 24-hour hold), and five wrong passwords in 15 minutes lock a shared
login for 15 minutes for everyone (live rule).

What testers can do, from the first day: at Demo Hospital (doctor) or Demo
Outreach (nurse), open Patient One's or Patient Two's chart through the seeded
share and write in it (visits, notes, vitals, lab requests and prescriptions,
outreach links, documents; Migrate's document upload and lab and pharmacy
imports); send orders from Demo Hospital to Demo Laboratory or Demo Pharmacy
for Patient One or Two and accept, return results or dispense with the same
login at those facilities. Break-glass (emergency purpose) on any demo patient
opens a read-only emergency summary, never a write; the eight fictional
patients can only be looked up and break-glassed, and their charts are empty.
After the 24-hour hold, the patients approve requests, share, set a PIN and add
emergency contacts and invitees (each one of the three demo addresses below). To
test accepting a patient's invitation, the patient invites
`operations@healthidentitydirectory.com` (the staff login's own address), which
accepts it at Demo Hospital or Demo Outreach; an invitation to
`patientdemo1@healthidentitydirectory.com` or `patientdemo2@healthidentitydirectory.com`
is delivered to that mailbox but can never be accepted (acceptance needs a staff
login whose own verified address it is). Migrate's OCR
job creation (`POST /api/v1/ocr/jobs`) needs a records-processing
(`healthcare-operations`) grant for the patient. 0098 seeds none and widens
nothing; once 0104 is applied the demo login asks for one at Demo Hospital and
Patient One or Patient Two approves it in the portal, as any patient does
(section 32). Upload and publication run under the seeded direct-care shares.
The fictional patients born in 2012 and 2020 are refused as under 18. The
owner can check production's purposes with `select code, active from
identity.purpose_of_use_codes order by 1;`.

Answers across the boundary (a demo actor and a real patient or facility, or a
real actor and a demo one):

- Identity's Health ID lookups (`lookupExactHid`, `lookupPatientId`, and Lab's
  and Pharmacy's through them): not found (404), as an unknown Health ID; the
  registration read policy of `identity.patients` shows demo patients only at a
  demo facility and real ones only at a real one.
- Access request (`identity.create_access_request`) and break-glass
  (`identity.activate_break_glass`): `P0002 Patient is not available`, as an
  unknown Health ID; nothing is written and no inbox item, outbox event or alert
  is created. Access PIN (`identity.access_patient_with_pin`): `verified: false`,
  as an unknown Health ID (the PIN is not read; the actor's window counts it).
- Orders between facilities: the directory (`identity.search_order_destinations`)
  lists facilities on the sender's side only; sending to the other side answers
  `ORDER_ROUTE_DESTINATION_INELIGIBLE` (409) with nothing written.
- Share directory (`identity.search_share_providers`): clinicians on the
  patient's side only. A share to a membership on the other side is refused
  with nothing written (the database's 42501 `SEALED_DEMO_BOUNDARY`, which
  Identity answers as any 42501 there, 403 `PATIENT_SESSION_REQUIRED`);
  accepting a patient's invitation from the other side answers 403
  `SHARE_PERMISSION_DENIED` and the invitation stays pending.
- A demo patient may invite, add as an emergency contact or change their email to
  the owner's three demo mailboxes only, an exact allowlist (any case, trimmed;
  no pattern and no plus-address): `operations@healthidentitydirectory.com`,
  `patientdemo1@healthidentitydirectory.com` and
  `patientdemo2@healthidentitydirectory.com`, the demo logins' own addresses
  (`patient1@` and `patient2@` until 0123, which made them QA addresses).
  Otherwise: invitation 400 `SHARE_INVITATION_EMAIL_INVALID`; email change 409
  `CONTACT_UNAVAILABLE` (nothing recorded, no code sent; each allowlisted address
  already belongs to a demo login, so a demo patient's email change never
  completes and the patient keeps its address); emergency
  contact `POST /api/v1/identity/me/emergency-contacts` 400
  `EMERGENCY_CONTACT_DESTINATION_NOT_ALLOWED` ("A demo account can only add the
  demo mailboxes."), checked after the recovery hold and before anything is
  written or sent. The database checks the contact too, as far as it can see
  (trigger `patient_emergency_contacts_sealed_demo`): Identity asks
  `identity.sealed_demo_contact_allowed(subject, session, channel,
  destination, destination HMAC)`, which for a demo patient, an allowed
  mailbox and a well-formed HMAC (64 lowercase hex characters) records the
  HMAC it was given for the rest of the transaction; the trigger refuses a
  demo patient's SMS contact, and an email contact whose
  HMAC the check did not record in that transaction (an Identity image before
  0098 never asks the check, so it answers 403 with nothing added or sent).
  The database holds only the contact's HMAC and ciphertext, so it cannot
  tell whether either belongs to the checked address, and any session can set
  `hid.sealed_demo_contact_hmac` itself: that the destination is one of the
  three demo mailboxes rests on Identity (`EmergencyContactService.add`
  computes the HMAC from the same normalized address it checks and
  encrypts). Removing a contact is never refused. A
  demo patient never holds a phone: a phone change answers 400
  `PROFILE_REQUEST_INVALID`, so no SMS is ever due for one.
- QoreID: a demo account consumes no quota (`QOREID_QUOTA_PERMISSION_DENIED`, the
  existing refusal), so it never causes a QoreID call (a demo patient's NIN
  check, a demo administrator's CAC check).
- Demo facilities send no staff invitations (`STAFF_MANAGEMENT_NOT_AVAILABLE`, as
  any governed facility); the demo login never joins a real facility and no
  real account a demo one (42501 `SEALED_DEMO_MEMBERSHIP_REFUSED`); a demo
  account never holds a platform role (42501 `SEALED_DEMO_PLATFORM_ROLE_REFUSED`).

Platform administration: `GET /api/v1/admin/overview` counts real tenants only
(patients, facilities, memberships and pending reviews of the demo tenant are
left out). Every admin list that shows the demo tenant marks it with `demo:
boolean` (true for the demo tenant's rows, false otherwise; an Identity before
0098 sends no `demo` field):

- `GET /api/v1/admin/facilities` items and `GET
  /api/v1/admin/facilities/:facilityId` (the four demo facilities);
- `GET /api/v1/admin/principals` and `POST /api/v1/admin/principals/search`
  items (the three demo accounts), and a last `demo` column (`true` or `false`)
  in `GET /api/v1/admin/principals/export`;
- `GET /api/v1/admin/identity/reviews` items (a review at a demo facility);
- `GET /api/v1/admin/audit/events` items (an event at a demo facility or by a
  demo login);
- `GET /api/v1/admin/order-routes` and `POST /api/v1/admin/order-routes/search`
  items, and `GET /api/v1/admin/wrong-patient-reports` items (between demo
  facilities), each read in the request's own transaction;
- `GET /api/v1/admin/organization-applications` items (the approved Demo
  Laboratory and Demo Pharmacy applications), through
  `identity.sealed_demo_application`.

Within the demo tenant everything else works as for a real tenant: consent
rules, audit, the PIN, break-glass, requests and approvals, orders from Demo
Hospital to Demo Laboratory or Demo Pharmacy and their acceptance, results and
dispensing, document upload and imports, outreach. Notifications go only to the
owner's three demo mailboxes (the demo logins' own addresses, which are the
allowlist above; for emergency contacts as Identity enforces it, see above) and
the testers' own devices.

Off switch and removal. To switch the demo off (if the seal is ever found
wanting, or testing ends), a platform administrator disables the three demo
accounts and revokes their sessions in the admin console (`POST
/api/v1/admin/principals/:accountId/status` with `disabled`, `POST
/api/v1/admin/principals/:accountId/sessions/revoke`) and suspends Demo
Hospital, Demo Laboratory, Demo Pharmacy and Demo Outreach (`POST
/api/v1/admin/facilities/:facilityId/status` with `suspended`); nothing in 0098
stands in the way, and the rows stay sealed (the triggers, the policy and the
replaced bodies' clauses stay in force). Removing the demo needs a new reviewed
migration that drops the triggers `sealed_demo_members_immutable` and
`sealed_demo_members_no_truncate` before deleting the demo rows and their member
rows. 0098 has no down migration, and rolling back the service images leaves the
seed and the seal in place.

## 27. Offline audit: the patient check (0099)

Migration 0099 (`0099_offline_audit_patient_allowed.sql`, OFFLINE-CONTRACT.md
amendment A10 item 1, after the review of hid-system#131; signed by D-Eminence
on 2026-10-30) adds one database function for the EHR API's offline audit ingest
(C2). It changes no table, policy, trigger or existing function and no API
field. The EHR API's C2 (from #131, live since 2026-10-30) looks for this
function on every request that names a patient and calls it once it exists.

`ehr.offline_audit_patient_allowed(requested_patient_id uuid) returns boolean`
answers, for the request context the EHR API sets on every request
(`app.actor_subject`, `app.membership_id`, `app.facility_id`), whether that
account, membership and facility ever held a consent grant for the patient
that:

- has scope `read_records` or `write_records`;
- is not break-glass (owner decision D5: break-glass records are never written
  to a device; the scope and the `break_glass` flag are both checked, since a
  legacy row may carry one without the other);
- is not held by the cutover (`migration_hold_reason` is null);
- has started (`starts_at <= now()`).

It ignores the grant's `status`, `revoked_at` and `expires_at` on purpose: a
read made offline while the grant was open may sync after the grant expired,
was revoked by the patient or was closed by the clinician, and its audit event
must still be accepted (the ingest is never gated on current consent).
Everything else answers false: another membership of the same account, another
facility, another account, a patient with no qualifying grant, a patient that
does not exist, a null argument, a disabled or deleted account, a request
without context. C2 answers a missing and an unrelated patient alike,
`rejected: PATIENT_NOT_FOUND`. Until 0099 is applied, C2 answers 503
`OFFLINE_AUDIT_UNAVAILABLE` to any request containing a patient event and
writes nothing; session events (unlock, wipe) never ask the check.

The function is SQL, STABLE and SECURITY DEFINER with `search_path =
pg_catalog, pg_temp`, owned by `ehr.context_allows`'s owner, so it reads
`identity.consent_grants` as the existing consent gate does. EXECUTE is granted
to `hid_ehr_runtime` only (the ehr-api login inherits it), in the migration
and in `runtime-grants.sql`; never to PUBLIC, the Identity runtime or any other
runtime. The EHR runtime gains no privilege on any Identity table. The answer
is only true or false about the caller's own grants (rows that
`consent_grants_actor_read` already shows that account, membership and
facility). The sealed demo (0098) needs nothing: grants never cross its
boundary, so a demo session answers true only for demo patients and a real one
only for real patients. Creating the function takes ACCESS SHARE on
`identity.consent_grants` until commit (the body's validation) and no other
lock on an application table.

The suite is `services/ehr-api/test/database/offline-audit-patient-allowed.integration.sql`.
0099 has no down migration; an EHR API image from before #131 never calls the
function, and #131's image answers 503 without it.

## 28. Pharmacy acceptance checks its EHR prescription (0100)

Migration 0100 (`0100_pharmacy_prescription_source_check.sql`, owner decision
of 2026-11-01 by D-Eminence, "Fix it now"; unsigned until the owner signs the
declaration) makes the database refuse a same-facility Pharmacy work item that
is not exactly the EHR prescription it names. It changes no table, column,
policy, grant or API field; it replaces `pharmacy.validate_work_item()` (the
BEFORE INSERT trigger function on `pharmacy.work_items`) from its 0086
definition with only the same-facility branch changed. The order-route branch
(work items accepted from another facility's route) and the checks 0077 and
0086 put after it are byte for byte as they were.

Before 0100, `POST /api/v1/pharmacy/work-items/accept-ehr-prescription`
(internal EHR caller) inserted a dispensable work item from the fields the
caller sent, and the database checked only the session, facility, actor,
`source_status = 'active'` (which the caller sends) and that the prescription
had no live route. Since 0100 the trigger reads the `ehr.prescriptions` row
named by `sourceEhrPrescriptionId` FOR SHARE (held until the acceptance
commits) and refuses, with SQLSTATE 23514 and one of these messages, which
pharmacy-api answers as follows (the code is the message; the EHR API passes
status, code and detail on to the website unchanged):

| Database message | pharmacy-api | When |
| --- | --- | --- |
| `PRESCRIPTION_SOURCE_NOT_FOUND` | 404 | No such prescription, or one this session may not read and write (another facility's; no write consent for its patient). |
| `PRESCRIPTION_SOURCE_NOT_ACTIVE` | 409 | The prescription is draft, on hold, completed, cancelled or entered in error. |
| `PRESCRIPTION_SOURCE_VERSION_MISMATCH` | 409 | Its `row_version` is not `sourceEhrPrescriptionVersion`: it changed since it was read; reload it and send it again. |
| `PRESCRIPTION_SOURCE_MISMATCH` | 422 | Any of these differs: patient, facility (= ordering facility), encounter, medication code system, code and display, dose quantity and unit, route, frequency, instructions, start and end dates, prescriber (`created_by`), prescribed at (`created_at`). |
| `PRESCRIPTION_ROUTED` (P4c, unchanged) | 409 | The prescription has a live route to another facility. |

They are checked in that order (existence, status, version, fields), then
0077's session checks and the routed check as before. The comparison follows
what the only writer carries: the EHR API's hand-off
(`PrescriptionsService.acceptForPharmacy`) reads the row with node-postgres and
sends it as JSON; pharmacy-api's DTO trims texts. So a text matches as stored
or with what JavaScript's `String.prototype.trim()` removes cut from the stored
text (the 25 characters it removes, listed in the migration); the dose matches
by numeric value (the row's `1.5000` arrives as the number `1.5`); prescribed
at matches `created_at` or `created_at` cut to the millisecond (a JavaScript
Date keeps milliseconds); ids and dates exactly; null only null. Dates: from
this release the EHR API sends `startsOn` and `endsOn` as calendar dates
(`YYYY-MM-DD`, the local year, month and day of the Date node-postgres makes
of a date column, which are the stored date whatever `TZ` the process runs
in; `src/ehr/shared/calendar-date.ts`, tested under Africa/Lagos, UTC,
Europe/London, America/New_York, Asia/Kolkata, Pacific/Kiritimati and
Pacific/Pago_Pago). An older EHR API image sends that Date itself (local
midnight as an ISO string), which matches only while the process runs in UTC,
as it does today (its image and the Terraform task definitions set no `TZ`);
east of UTC it would send the day before and the acceptance would be refused
as a mismatch. pharmacy-api accepts both forms (`IsDateString`).

The website never sends these fields: both "Send to Pharmacy" actions (the
classic clinical record, `staff/routes/Clinical.tsx`, and the blue order page,
`ehr-blue/clinical/consult/orders/OrderPage.tsx`) call
`staffApi.acceptPrescription`, which posts only `{ expectedRowVersion, reason }`
to the EHR API's `.../prescriptions/:id/pharmacy-work-item`; the Pharmacy work
lists (classic Operations and the blue Pharmacy department) only list and
dispense. A legitimate acceptance therefore always matches, and the only new
refusals a user can meet are a prescription changed or stopped between the EHR
API's check and Pharmacy's insert (`VERSION_MISMATCH`, `NOT_ACTIVE`), which the
website shows with the problem's detail until it maps the two codes to its
existing "changed since it was loaded" and "no longer active" texts.

Row-level security: the trigger is SECURITY DEFINER and reads as its owner.
On production that owner does not bypass row-level security and
`ehr.prescriptions` forces it, so the read and the FOR SHARE lock are allowed
only where the session's consent allows reading and writing that patient's
records at this facility (`ehr.context_allows`), exactly where the work item's
own insert policy allows the insert. A session that is not a member with
consent there is therefore refused `PRESCRIPTION_SOURCE_NOT_FOUND` before
0077's session checks; under an owner that bypasses row-level security those
checks answer first.

Locks: the acceptance holds the prescription FOR SHARE until it commits. A
second reader or an order route's foreign key check proceeds; the EHR's own
change of that prescription (FOR UPDATE, UPDATE) and the route send (FOR NO
KEY UPDATE) wait for the acceptance, so the EHR cannot change or cancel the
prescription under it. An acceptance that reaches a prescription being changed
waits, then fails with 40001 (SERIALIZABLE), which pharmacy-api retries; the
retry answers `PRESCRIPTION_SOURCE_VERSION_MISMATCH`. Every EHR writer already
locks the prescription before the routes, so the order prescription, then
routes, adds no deadlock.

The lock does not by itself stop a route send to another facility that
overlaps the acceptance. The send (`ehr.send_order_route`) only locks the
prescription FOR NO KEY UPDATE and inserts the route, it does not update the
prescription row; so an acceptance that waited for it gets its FOR SHARE lock
without a serialization error, and its `PRESCRIPTION_ROUTED` check reads
`ehr.order_routes` with the snapshot it took before the send committed. From
this release the EHR API runs the send SERIALIZABLE
(`OrderRoutesService.send`, `ClinicalRepository.run`'s transaction options,
and `DatabaseService.withTransaction` running a SERIALIZABLE transaction that
PostgreSQL cancels with 40001 or 40P01 again, up to 12 times, as pharmacy-api
does); the send reads the Pharmacy work items, so PostgreSQL's serializable
checks cancel the overlapping acceptance with 40001, and pharmacy-api's retry
answers `PRESCRIPTION_ROUTED` (proved with two sessions: the route committed
after the acceptance's snapshot, and the send holding the prescription while
the acceptance waited). With an older EHR API image that sends READ COMMITTED,
such an overlap leaves a live route and a same-facility work item; only the
one-work-item-per-prescription key then stops the receiving pharmacy from
accepting it too, so nothing is dispensed twice. The send's own limits (per
sender, per facility pair, open per destination: an advisory lock, then a
count of `ehr.order_routes`) stay exact under SERIALIZABLE: two sends that
overlap are cancelled and retried, and the retry counts the one that
committed (proved with two sessions). Only while the older image's READ
COMMITTED send overlaps a new SERIALIZABLE one during the rollout can the
new one's count miss the older one's route, so a daily limit can be passed
by one in that window. The send's statements are unchanged. Run with every
transaction SERIALIZABLE, the order route suites that send, receive and
withdraw (send, receive, privileges, wrong-patient, wrong-patient overview)
and the three Pharmacy suites pass; the others stop only at the late
correction and "can't complete" commands, which refuse anything but READ
COMMITTED by design and stay READ COMMITTED, or at a lock check that counts
SERIALIZABLE's own predicate locks.

Existing work items are not touched (the trigger fires on INSERT only, and
work items are insert-only). `audit-existing-work-items.sql`, kept beside the
branch for the owner (not shipped), counts the existing same-facility work
items that 0100 would have refused, by reason (judged against the version
they name and the version that was current when they were accepted), and
those whose prescription changed or stopped after acceptance, before or after
they were dispensed (§29), without returning any patient data.

The suite is `services/ehr-api/test/database/pharmacy-prescription-source.integration.sql`;
`pharmacy-session-guards.integration.sql` and `database/tests/schema.integration.sql`
now name real prescriptions in their acceptances. 0100 has no down migration;
applying 0086's text of `pharmacy.validate_work_item()` restores the old
behaviour. Today's pharmacy-api image sends the same INSERT and keeps working:
a legitimate acceptance passes, and the four new refusals reach it as 23514
errors it answers 500 until the new image maps them.

## 29. Pharmacy dispensing checks its EHR prescription (0101)

Migration 0101 (`0101_pharmacy_dispensing_source_check.sql`, the review of
0100 under the same owner decision of 2026-11-01, "Fix it now"; main 0080's
dispensing half; unsigned until the owner signs the declaration) makes the
database refuse to dispense a same-facility Pharmacy work item once its EHR
prescription is no longer what Pharmacy accepted. It changes no table,
column, policy, grant or API field; it replaces `pharmacy.validate_dispensing()`
(the BEFORE INSERT trigger function on `pharmacy.dispensings`) from its 0086
definition with one declaration and one block added after its existing checks.
The order-route branch (`ORDER_ROUTE_CLOSED`) and 0077's actor and work-item
check are byte for byte as they were and still answer first.

0100's FOR SHARE lock ends when the acceptance commits. Before 0101 the EHR
could then cancel the prescription, put it on hold, complete it, mark it
entered in error, or change its instructions, frequency or dates, and the
same-facility work item stayed dispensable (work items are insert-only and
nothing updated them). Since 0101, for a work item with no order route, the
trigger reads the `ehr.prescriptions` row the work item names FOR SHARE (held
until the dispensing commits) and refuses with SQLSTATE 23514 and the message
`PRESCRIPTION_SOURCE_NOT_DISPENSABLE` when the row is missing, or its patient,
facility or encounter is not the work item's, or its status is not `active`,
or its `row_version` is not the version Pharmacy accepted
(`source_ehr_prescription_version`). The version is the EHR's row version,
raised by every change of the row, and 0100 made the work item equal to that
version, so no field needs comparing again.

`POST .../pharmacy/work-items/:id/dispensings` answers that message 409
`PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` ("This prescription can no longer be
dispensed here"), the code it already answers for a route-backed work item
whose prescription changed; the website already handles it (it marks the work
"Not dispensable"). Only that message is mapped for same-facility work: the
validator's other 23514 refusals (0077's) pass on unchanged, and a
serialization failure goes to pharmacy-api's retry. Since 0133 the database
also raises that message, with DETAIL `sent_elsewhere`, for an own item
whose prescription was sent to another pharmacy; the new pharmacy-api then
answers its own detail and `withdrawnReason` (ORD-2).

Owner decision this carries (as on `main`): once its prescription has changed
or stopped, a same-facility work item can be neither dispensed nor accepted
again (one work item of this facility's own per prescription, and since 0133
also one route-backed item; a second acceptance is answered 409),
so the prescriber writes a new prescription. A prescription put on hold and
resumed is a new version, and its work item stays undispensable too. A
dispensing recorded while the prescription was active can still be reversed
after it is cancelled: `pharmacy.validate_dispensing_reversal()` is unchanged.

Row-level security: as in §28, the read is the function owner's, so on
production only a prescription the session may read and write is found;
pharmacy-api's dispensing already requires write consent for a same-facility
work item, and any other session is refused by 0077's check first.

Locks: a dispensing holds the prescription FOR SHARE until it commits; another
reader proceeds, and the EHR's change (FOR UPDATE, UPDATE) and the route send
(FOR NO KEY UPDATE) wait for it. A dispensing that reaches a prescription being
changed, or that the EHR changed after the dispensing's snapshot, fails with
40001 (SERIALIZABLE); pharmacy-api's retry is then refused
`PRESCRIPTION_SOURCE_NOT_DISPENSABLE`. A route-backed dispensing takes no new
lock.

The suite is `services/ehr-api/test/database/pharmacy-dispensing-source.integration.sql`;
`pharmacy-session-guards.integration.sql` now creates the prescriptions its
work items name. 0101 has no down migration; applying 0086's text of
`pharmacy.validate_dispensing()` restores the old behaviour. Today's
pharmacy-api image sends the same INSERT and keeps working: a dispensing of a
work item whose prescription is still active at the accepted version passes,
and the new refusal reaches it as a 23514 error it answers 500 until the new
image maps it.

`audit-existing-work-items.sql` (beside the branch for the owner, not shipped)
counts, besides §28's reasons, the same-facility work items not yet dispensed
whose prescription is now not active or at another version (what 0101 will
hold back), those dispensed whose prescription has since changed, and those
dispensed after a newer version of their prescription was recorded (what 0101
now refuses), with no patient data.

## 30. The sealed demo story (0102)

Migration 0102 (`0102_sealed_demo_story.sql`, owner request of 2026-11-02 in
chat: "i need the access pin and emergency to work in demo account now and fill
both patient and ehr with the informaton you filled in the demo video";
unsigned until the owner signs) fills the sealed demo tenant of section 26 with
the demo video's made-up story. It changes no table, column, policy, trigger or
existing function and no API field. It adds three functions, owned by the
applier and granted to no role (revoked from PUBLIC here and in
`runtime-grants.sql`): `identity.demo_story_install(text)` (the seed,
SECURITY DEFINER), `identity.demo_story_context(text,uuid,uuid,text)`
and `identity.demo_story_lab_result(...)`. No service calls them. The
seed runs on Amazon RDS only, as 0098's install does; every other database gets
the functions only.

What the screens show after the seed (every row demo, written once):

- Names: Patient One is Adaeze Okafor (female, born 1991-03-04, Lagos,
  Nigeria), Patient Two Chinedu Okafor (male, 1990-07-02, Lagos, Nigeria);
  Patients Three to Ten are Abubakar Bello, Halima Yusuf, Emeka Nwosu, Ngozi
  Eze, Musa Ibrahim, Funke Adebayo, Ifeanyi Okeke and Zainab Lawal. The patient
  logins' display names follow; the staff login is Dr Tunde Bello. Health IDs
  are unchanged.
- Profiles: the hospital and HMO (Sample Teaching Hospital, Sample HMO) and the
  health information (Adaeze: O+, AA, "Penicillin — rash", ferrous sulphate,
  iron deficiency anaemia; Chinedu: A+, AS), where the patient saved none.
  Adaeze's completion card counts 8 of 12; the photo and an emergency contact
  are added by the owner in the app (10 of 12); a phone (0098 G5) and a
  verified NIN (0098 G6) cannot be held by a demo patient.
- The access PIN: both patient logins hold the owner's PIN (the bcrypt hash
  `identity.set_my_patient_access_pin` would store, cost 12), unless the
  patient already has a PIN row. `identity.access_patient_with_pin` at Demo
  Hospital (the demo login's doctor membership, direct care) answers
  `verified: true` for it.
- EHR at Demo Hospital: Adaeze's completed visit six weeks before the apply
  (vitals, a consultation note and a patient summary, diagnoses Z88.0 and
  D50.9, ferrous sulphate) and today's visit in progress (triage vitals, the
  signed consultation note, B54 malaria, artemether-lumefantrine and
  paracetamol, a malaria rapid test and a full blood count); Chinedu checked in
  today (triage vitals, a malaria rapid test and paracetamol).
- Orders: all six sent from Demo Hospital with `ehr.send_order_route` and
  accepted with `lab.accept_order_route` / `pharmacy.accept_order_route`.
  Adaeze's two tests have their results entered at Demo Laboratory and are not
  checked or released: `lab.validate_result_governance` requires a second
  person for the check and the demo has one staff login. Her two prescriptions
  are dispensed at Demo Pharmacy (6 and 18 tablets), which completes those
  routes. Chinedu's test waits for his sample at Demo Laboratory and his
  paracetamol waits at Demo Pharmacy.
- Demo Outreach: "Ajegunle health week" (active) and "Makoko school screening"
  (planned), and four field registrations awaiting resolution, without phone
  numbers and not linked to the campaign: the campaign check
  (`outreach.validate_registration_campaign_write`, 0045) reads the member row
  FOR SHARE, which forced row-level security refuses an owner without
  BYPASSRLS (`outreach.campaign_members` has no UPDATE policy). The same check
  runs for outreach-api, so a live registration into a campaign may meet the
  same refusal; 0102 reports it and changes nothing. 0110 fixes it (§38); the demo
  registrations stay unlinked.

Nothing is sent: the order commands' inbox notices are marked read in the same
transaction (no web push is due), the services' outbox rows for results and
dispensings are not written, and no identity outbox row or delivery attempt is
made. The accept commands queue `LabWorkItemCreated` and
`PharmacyWorkItemCreated` integration events, as for every order; no
notification workflow reads them. The audit has one row of the migration's own
per row written (actor system, provenance `migration`, source system
`hid-sealed-demo`, correlation id `0102-sealed-demo-story`) and a story row
with counts; no audit row names a patient or clinician. The order commands add
their own system rows (received, accepted, dispensing returned).

The seed refuses with 55000 and writes nothing while the three demo logins are
not all active (`SEALED_DEMO_STORY_LOGINS_NOT_READY`), while
`cross_facility_orders_enabled` or `cross_facility_route_access_enabled` is off
(`SEALED_DEMO_STORY_ORDERS_OFF`), when a 0098 share at Demo Hospital was
revoked (`SEALED_DEMO_STORY_SHARE_MISSING`) or a target is not the demo's
(`SEALED_DEMO_STORY_NOT_DEMO`); a PIN hash that is not bcrypt cost 12 is 22023
`SEALED_DEMO_STORY_PIN_HASH_INVALID`. Before any order command runs it also
asks what those commands would refuse on live data, so the release never stops
inside them: `SEALED_DEMO_STORY_ROLE_MISSING` (a demo membership inactive, a
send or receive permission gone, or the staff record without a name),
`SEALED_DEMO_STORY_DESTINATION_OFF` (Demo Laboratory or Demo Pharmacy not
eligible to receive, for example unlisted by support, or Demo Hospital not
active and verified), `SEALED_DEMO_STORY_PATIENT_RESTRICTED` (Adaeze or
Chinedu not active, without a Health ID, or with a deny directive naming Demo
Laboratory or Demo Pharmacy) and `SEALED_DEMO_STORY_ORDER_LIMIT` (the six sends
would pass a daily send limit, a destination is full of open orders, or a demo
receiving membership has used its daily wrong-patient tries). The Health IDs
and the attestation texts the commands are given are read from the database.
The owner's read-only pre-signing query in the file's header asks the same
and must answer rds 1, active_logins 3, orders_on, roles_ok, destinations_on,
patients_open and limits_ok true, hospital_shares 2, pins 0 and story 0. A
second call changes nothing.

Emergency needs nothing from 0102: the demo login break-glasses any demo
patient at Demo Hospital or Demo Outreach (emergency purpose, a reason) for a
read-only emergency view, while `break_glass_enabled` is on, the `emergency`
purpose is active, and the login has made fewer than 10 activations in the
past hour (one count for every tester sharing the login).

The suite is `services/ehr-api/test/database/sealed-demo-story.integration.sql`.
0102 has no down migration; 0098's off switch still applies.

## 31. Platform administrators review organization applications (0103)

Owner request of 2026-11-01 (D-Eminence, "fix the two dashboard errors now"):
the admin Overview showed "Organization applications: Your account does not
have permission" for the platform super admin. 0103 is unsigned until the
owner signs its declaration.

Routes (unchanged): `GET /api/v1/admin/organization-applications`
(`platform.identity-review.read`), `POST .../:applicationId/verify-cac`
(`platform.facility.manage`), `POST .../:applicationId/approve`
(`platform.facility.manage`, `platform.principal.manage`,
`platform.role.manage`) and `POST .../:applicationId/reject`
(`platform.facility.manage`). The Identity API runs each in a platform
transaction, which sends no facility and no membership for an administrator
who has none.

Who may act:

- A platform-scoped call (no facility and no membership in the request
  context, and the account holds `platform.admin.access`) is authorized by the
  route's platform permission alone. Before 0103 it also needed an active
  facility membership, which a platform administrator does not have, so every
  route answered 403.
- A call that names a facility or a membership keeps exactly the old check:
  an active membership of that facility, plus the platform permission.
- Everyone still needs an active account, a correlation id, the purpose
  `healthcare-operations` and the route's platform permission. No permission
  is granted to anyone. The identity reviewer role can list but not check,
  approve or reject (it lacks `platform.facility.manage`).

Audit rows written by the database for a platform-scoped call:

| Action | Outcome |
| --- | --- |
| `admin.organization-application.cac-verify` | `success` when verified; `denied` for not verified or incomplete; `failure` otherwise |
| `admin.organization-application.approve` | `success` |
| `admin.organization-application.reject` | `denied` |

They are `actor_type = 'platform'` with facility, membership, organization and
patient empty (0064's platform rules); approve's `details.organizationId`
names the new or reused organization. A facility-scoped call still writes the
old `staff` rows (`identity.organization.application.*`, with its facility,
membership and, for approve, organization). The Identity API's own failure
rows (`api.admin.organization-application*`) are unchanged.

Responses, request bodies, `If-Match` versions and error mapping are
unchanged. 0103 has no down migration; applying the previous bodies (0046,
0056) restores the old behaviour. The suite is
`services/ehr-api/test/database/platform-organization-applications.integration.sql`.

## 32. Records processing: the purpose OCR runs under (0104)

Stage 1 of records processing (owner decisions of D-Eminence in chat,
2026-10-31, numbered 0104 by the owner's decision 33(6) of 2026-11-03; 0104's
declaration is unsigned until the owner signs): a staff
member asks the patient for access to turn the patient's paper records into the
digital record at the facility with OCR, and the patient approves or denies it
as any access request. The purpose of use is `healthcare-operations`, shown to
patients as "Records processing". The OCR API's create, validate, confirm and
retry already require it, and Identity's access-request route already admits
it. Migration 0104 (`0104_records_processing_purpose.sql`) seeds it active,
refuses requests the facility could not use, and lists each patient request's
purpose. Since the owner's decision 34(1) of 2026-11-03 ("the first access
request or the Access PIN also covers bringing in paper records for 24 hours,
said clearly to the patient; under-18s still refused; the patient can still say
no") the patient's approval of a direct-care request, or the Access PIN, also
covers records processing for 24 hours (below). It seeds no grant and changes
no row-level security policy; ocr-api and the role map are unchanged (a
records officer role is Stage 2). Publishing into the chart stays direct care.

- The code: `('healthcare-operations', 'Records processing', active, 'hid')`,
  inserted ON CONFLICT DO NOTHING, as 0085 seeds `emergency` (a row already
  there, active or not, is kept). Its `active` flag is the kill switch (below).
- How a grant comes to exist: the staff member asks with the existing request
  (below), the patient approves it (approval needs no change: 0072 copies the
  purpose onto the grant), and the grant is honoured for that purpose only, for
  that one membership, facility and patient, for at most 24 hours. No grant is
  seeded, and a records-processing grant never satisfies direct care. The other
  way is the cover of decision 34(1), below: a direct-care grant from the
  patient's approval or the Access PIN. A patient share never covers it.

The request is today's staff access request with the purpose header:

```
POST /api/v1/identity/access-requests
X-Purpose-Of-Use: healthcare-operations
{ "hid": "HID-...", "scope": "write_records", "durationMinutes": 1440,
  "reason": "Turn paper records into the digital record at <facility> (OCR)" }
```

`write_records` is what OCR's validate, confirm and retry need (and it covers
create's read); 1440 minutes (24 hours) is the most a request may last (the DTO
and the table's CHECK). The answer is today's 201, `purpose:
"healthcare-operations"`; a pending request of the same scope and purpose is
answered again with `existingRequest: true` and is not checked again.

The trigger `access_requests_records_processing` (BEFORE INSERT on
`identity.access_requests`, rows with this purpose that are not break-glass)
refuses, in this order:

| Status | Code | When | Database |
|---|---|---|---|
| 403 | `RECORDS_PROCESSING_NOT_ALLOWED` | the actor (`app.actor_subject`) does not hold the requesting membership live and active, or that membership's roles lack `ocr.job.write` at the facility (doctors, clinicians, nurses and laboratory staff hold it; pharmacists and receptionists, who may ask for direct care, do not) | 42501 `RECORDS_PROCESSING_NOT_ALLOWED` |
| 400 | `INVALID_CONSENT_COMMAND` | a scope other than `read_records` or `write_records`, or a duration outside 5 to 1440 minutes; `create_access_request` and the DTO refuse both first, so only a direct insert reaches the trigger's | 22023 `RECORDS_PROCESSING_REQUEST_INVALID` |
| 422 | `RECORDS_PROCESSING_MINOR` | the patient is under 18 on today's date in Africa/Lagos (18 from the 18th birthday; born 29 February, from 1 March in a year without one), has a date of birth in the future, or has no date of birth on record (`identity.patients.dob` null); refused until a guardian approval exists | 42501 `RECORDS_PROCESSING_MINOR` |

The permission is checked first, so a caller who may not ask learns nothing
about the patient's age. Each refusal reaches Identity as the error of
`identity.create_access_request` with that SQLSTATE and message (the message
is the code, as `EMERGENCY_PROBATION_LIMIT` is). Identity matches the two 42501
refusals by SQLSTATE and exact message, so any other 42501 stays 403
`CONSENT_COMMAND_DENIED`; an Identity image from before 0104 answers both 403
`CONSENT_COMMAND_DENIED`. While the purpose is not active (a database before
0104, or the kill switch), `create_access_request` answers 22023 `Invalid
purpose for a standard access request`, Identity's 400
`INVALID_CONSENT_COMMAND`. Every other answer is today's (404
`CONSENT_RESOURCE_NOT_FOUND` for an unknown Health ID, 400 for the DTO).
Direct-care, emergency and break-glass requests never fire the trigger.

The patient sees the request in `GET /api/v1/identity/me/access-requests`, whose
items now carry `purpose` (`direct-care` or `healthcare-operations`), from the
twelfth, last column `purpose_of_use` of `identity.list_my_access_requests()`
(never null for a listed row). The function was dropped and recreated with the
same owner and EXECUTE for `hid_identity_runtime` only. Identity selects every
column, so on a database before 0104 `purpose` is left out and the list still
answers; an earlier Identity image names its eleven columns and keeps working
on 0104, without `purpose`. Approval is today's (a sign-in within 10 minutes,
no recovery hold): the grant carries the request's purpose, ends with the
request's duration, and the patient can revoke it from the access history.
Staff read where they stand with today's `POST /api/v1/identity/consent-status`
and `purpose: "healthcare-operations"`.

What the grant opens, by step (permissions unchanged, 0013 and 0016):

| Step | Permission | Purpose and grant |
|---|---|---|
| Ask the patient | `identity.consent.write` and `ocr.job.write` | `healthcare-operations`; no grant |
| Create, read and retry OCR jobs; read extractions and validations | `ocr.job.write`, `ocr.job.read` | `healthcare-operations` grant (read for reads, write for retry) |
| Validate or reject | `ocr.validation.write` | `healthcare-operations` write |
| Confirm the source patient | `ocr.patient.confirm` (doctor, clinician, nurse) | `healthcare-operations` write |
| EHR documents (`/ehr/documents` upload intent, list, complete, download) and OCR's source read (`/ehr/internal/ocr/documents/:documentId/source`) | `ehr.document.*`, `ocr.job.read` | any purpose, the grant of that purpose |
| Publish into the chart | `ocr.publication.write` (doctor, clinician, nurse) | `direct-care` write, the publisher's own; or, for any reading as a draft note, the dedicated records-processing grant (an approved `healthcare-operations` `write_records` request; never the cover: section 42, 0113); otherwise 403 `OCR_PUBLISH_NEEDS_DIRECT_CARE` (section 39) |

Without a records-processing grant or a cover, OCR's create answers 403
`OCR_RECORDS_PROCESSING_CONSENT_REQUIRED` when the request names the patient
(`patientId`): OCR API prechecks that patient with Identity (`read_records`,
`healthcare-operations`, `service/authorization/precheck`) before it reads any
document, so the answer says nothing about whether the document exists. The
precheck notes nothing: the named patient gets no "Your records were opened"
notice and Identity records no allowed read for them. The one authorization
that notes and audits the read stays the check on the document's patient after
the source read. A named patient who has given cover but is not the document's
patient still ends in 409 `OCR_PATIENT_MISMATCH`, or 404 when EHR's source read
does not find the document, with no authorization of anybody. An
`Idempotency-Key` replay is answered before the precheck, as before it: the key
reused for a different request (a different `patientId` included) answers 409
`IDEMPOTENCY_CONFLICT`, and an exact replay is authorized as the existing job,
so after the cover has lapsed it answers 404 `OCR_JOB_NOT_FOUND`. Against an
Identity without the precheck route the source read decides, as before. Without a `patientId`,
create answers 404 (EHR's source read does not find the document under that
purpose, so nobody learns whether it exists), and 403 `OCR_ACCESS_DENIED` when
the source is found but the source patient's check refuses. The other job routes
(read, retry, extractions, validations) answer 404 `OCR_JOB_NOT_FOUND` for every
refusal: they act on an existing job, and a 403 there would reveal that a job
exists for the patient. Each 4xx answer is logged by OCR API and EHR API as one
`Request refused` warning carrying only the problem code, status, method, route
template and correlation id.

### 32.1 The patient's approval or Access PIN covers records processing for 24 hours (decision 34(1))

Since 0108 (section 36) the cover lasts as long as the grant (no 24-hour
bound) and an active patient share covers too; the rules below are 0104's,
with those two changes.

A records-processing check (`healthcare-operations`, `read_records` or
`write_records`) for a patient, staff member (membership) and facility is also
allowed while that membership holds a covering direct-care grant. A grant
covers when all of these hold, and only then:

- It is that membership's, at that facility, for that patient, on that live
  account: the grant every check already names (0012). Another staff member,
  another facility, or the same staff member's membership at another facility,
  is not covered.
- It is direct care (`purpose_of_use = 'direct-care'`), `read_records` or
  `write_records`, not break-glass, active, not held by the cutover, written by
  this branch (`source_system = 'hid'`).
- It came in one of exactly two ways: the patient approved the facility's
  direct-care access request (the request is approved by the patient,
  `approved_by_patient_id`, and neither row carries an authorization method:
  0072's approval), or the patient's Access PIN was used (grant and request
  both `authorization_method = 'patient_access_pin'`: 0075's and 0098's PIN
  command). A patient share (0095), a seeded or imported grant, an emergency
  grant and break-glass never cover it. (0108 D-b: an active patient share
  is a third way, section 36.)
- The check's time is from the grant's `starts_at`, before `least(expires_at,
  starts_at + 24 hours)`: never past the grant's end, and never more than 24
  hours from its start (requests last at most 24 hours and PIN grants at most
  60 minutes today, so today the grant's end comes first; until 0122: since
  0122 a PIN grant is write_records for exactly 24 hours, section 51). (0108 D-a: from
  `starts_at` before `expires_at`, with no 24-hour bound.)
- The patient is 18 or over on that day's Africa/Lagos date and has a date of
  birth on record (the request trigger's rule, at each check, since no request
  is made). The membership's roles hold `ocr.job.write` at the facility, at
  each check (pharmacists and receptionists, who may hold a direct-care grant,
  are not covered).
- Both codes, `healthcare-operations` and `direct-care`, are active (the kill
  switch ends the cover), and no active deny directive of the patient names
  records processing or direct care (or no purpose) for this facility,
  organization, staff member or all, for this action (0012's reading).

Within the cover both `read_records` and `write_records` are allowed for
records processing, also under a PIN grant, which is read only for direct care
(until 0122; since 0122 a PIN grant is write_records for exactly 24 hours,
section 51):
bringing in paper records means creating, validating, confirming and retrying
OCR jobs. Direct care itself is unchanged: the PIN still opens the chart for
reading only (until 0122; since 0122 the PIN opens the chart to read and
write, section 51), and publishing into the chart still needs the publisher's own
direct-care write grant.

The patient can still say no: denying the request (no grant), revoking the
grant from the access history (`POST /identity/me/consent-grants/:id/revoke`),
turning the Access PIN off (`DELETE /identity/me/access-pin`, which ends its
grants) or a deny directive each end the cover at the next check; ending the
direct-care grant ends this too. A separate records-processing request (above)
still works as before and was the way past 24 hours (since 0108 the cover
itself lasts as long as the grant).

Where it lives: `identity.records_processing_direct_care_cover(patient,
subject, membership, facility, action, at_time)` returns `(consent_grant_id,
covered_until)` or no row (sql, STABLE, SECURITY DEFINER, search_path
`pg_catalog, pg_temp`, owned by the table owner, EXECUTE for
`hid_identity_runtime` only). `identity.has_active_consent_grant` keeps 0012's
body and gains one last alternative: the purpose is `healthcare-operations` and
the cover returns a row (its md5 is now `732d11892dd4e27e1ff9093ae3b7de5a`;
later migrations pin that). Every row-level security policy that calls it
(OCR's jobs, EHR's documents and their scans) therefore honours the cover with
no policy change.

What staff and services see: Identity's `POST /identity/authorization/check` and
`POST /identity/consent-status` answer a covered check allowed, with
`consentGrantId` the covering direct-care grant and `expiresAt` the cover's end
(`covered_until`); a records-processing grant of the staff member's own, when
there is one, is named first. Audit is as today: Identity records
`identity.authorization.check` (`success`, purpose `healthcare-operations`,
details naming the covering `consentGrantId`) and OCR records its own job
events; the "Your records were opened" notice (0095) fires as for any grant. An
Identity image from before 0104 answers a covered check as not allowed (its own
lookup wants a records-processing grant), so OCR then answers 403
`ACCESS_DENIED` until the new Identity image serves.

What the patient must be told (website lane, health; this branch does not edit
the website): the owner's words are "said clearly to the patient". Each place
the patient approves a facility's direct-care request or gives the Access PIN
must say, before they agree, that this also lets that staff member bring in
(scan and read) the patient's paper records at that facility for up to 24 hours
(never longer than the access itself), and that they can stop it at any time by
ending the access; and the patient's access history should show the same
grant as also covering records processing until `covered_until`. Exact places
are listed in the release notes for the website lane (approval screen, PIN
screens, access history, the request inbox item and the PIN explainer). Under
18: the patient's approval or PIN still grants direct care as today, but the
words about paper records must not be shown for a patient under 18, who is not
covered.
Since 0108 this paragraph is replaced by "What the patient must be told
(0108)" in section 36: the cover lasts as long as the access (no 24-hour
limit), and the share screens must say it too.

The grant never opens the chart. The services refuse the purpose everywhere
else:

- ehr-api: the encounter routes (encounters, notes, diagnoses, vitals,
  prescriptions, lab requests), the offline routes and the staff chat take
  `direct-care` only, the order routes answer anything else 403
  `PERMISSION_DENIED` and the emergency summary takes `emergency` only, all
  as before. Imported records (`GET /ehr/patients/:patientId/imported-records`),
  an imported attachment (`GET
  /ehr/patients/:patientId/imported-attachments/:fileId/download`), the
  reported health profile (`GET
  /ehr/patients/:patientId/reported-health-profile`) and OCR's clinical-note
  import (`POST /ehr/internal/ocr/patients/:patientId/clinical-notes`) now answer
  `healthcare-operations` 400 `PURPOSE_OF_USE_REQUIRED` ("X-Purpose-Of-Use must
  be direct-care or emergency for the patient record") before any work; direct
  care and emergency answer as before. (Since 0113 the OCR clinical-note import
  takes `healthcare-operations` as a draft in the imported paper records; see
  section 42.)
- lab-api and pharmacy-api: every route takes `direct-care` or `emergency`; a
  `healthcare-operations` purpose answers 400 `PURPOSE_OF_USE_REQUIRED`
  ("X-Purpose-Of-Use must be direct-care or emergency"). No Lab or Pharmacy
  route used it, and OCR's lab and medication imports run at publication under
  direct care.
- The database fence (records-processing rules in `ehr.context_allows` and
  Lab's and Pharmacy's twins) is Stage 2; those functions' bodies are pinned
  by later migrations.

Kill switch: `update identity.purpose_of_use_codes set active = false where
code = 'healthcare-operations';`. New requests (and replays of pending ones)
then answer 400 `INVALID_CONSENT_COMMAND` and every records-processing
authorization is refused (`identity.has_active_consent_grant` requires an
active code, and the cover of 32.1 both active codes), so OCR answers 404
again. A grant approved while the code is off is written but authorizes
nothing; unexpired grants (and covers) work again if the code is reactivated. Who may set it and how it is recorded is an owner decision.

Unchanged: `create_access_request`, `approve_access_request` and every other
function body but `has_active_consent_grant`'s (32.1; their md5 pins stay
true), policy, role, permission and grant; break-glass (emergency only), the
PIN command (direct care, read only (until 0122; since 0122 read and write
for exactly 24 hours, section 51); its grant covers records processing as
32.1 says) and patient shares (direct care, never covering records
processing; since 0108 an active share covers it, section 36). A pending request is
not checked again on approval, so a requester whose role changes afterwards
keeps a request the patient may still approve.

Applying 0104 takes SHARE ROW EXCLUSIVE on `identity.access_requests` until
commit (CREATE TRIGGER), so an access request being written waits a few
milliseconds; reads are not blocked. 0104 has no down migration. Rolling the
service images back leaves the code, the trigger and the twelfth column in
place; earlier images keep working (they read the list by column name), and
the kill switch turns records processing off without a release.

Release order: the website first, which words today's answers (400
`INVALID_CONSENT_COMMAND`: records processing is not switched on yet; no
`purpose` on the patient's requests: no label); then the backend with 0104,
whose release applies 0104 before the images roll out. The service fences do
not depend on 0104. Tests: 0104's database suite
`services/ehr-api/test/database/records-processing.integration.sql`,
Identity's `consent.service.spec.ts`, ehr-api's
`ehr/shared/patient-record-context.spec.ts`, Lab's and Pharmacy's
`common/request-context.spec.ts`, and the runtime verifier
`services/ehr-api/scripts/verify-records-processing-runtime.mjs` (Identity,
EHR, Lab, Pharmacy and OCR booted from their own code as their runtime roles,
run by the TUF migration rehearsal): the request and its refusals, the
patient's approval, OCR's job and EHR's document under the grant, the fences,
the cover of a second patient's direct-care approval and then of the Access PIN
(OCR creates and reads a job; another staff member is not covered; revoking the
grant or turning the PIN off ends it), the kill switch and the revocation.
Identity's `postgres-identity.provider.spec.ts` covers naming the covering
grant. With `HID_RECORDS_PROCESSING_STAGE` it also
runs this branch's services on a database without 0104 (`before-0104`), and an
Identity from before 0104 (`HID_RECORDS_PROCESSING_IDENTITY_DIR`) on a database
with it (`old-identity`) or without it (today's Identity on today's database).
## 33. Document virus scanning: the scanner's account, routes and refusals (0105)

Migration 0105 (`0105_document_scanner.sql`, owner decisions of 2026-10-31,
D-Eminence: D1 GuardDuty, D2 a file it cannot scan is refused, D3 a type
mismatch is accepted under the real type, D4 enforcement only after the
backfill; numbered 0105 by the owner's decision 33 of 2026-11-03; unsigned
until the owner signs) and the EHR API changes beside it are the backend half
of the GuardDuty Malware Protection for S3 scanner (D1). It was built as 0101
on the scan-be branch and is written on 0103: it uses nothing 0104 (records
processing) adds. A bridge Lambda turns each GuardDuty result into a scan
event; Terraform, the bridge and the issuer cap are separate and are not part
of this release. Nothing here turns enforcement on: until the bridge holds a
token, nothing here is reachable, every document stays scan-pending (the
website's "checking for viruses" state) and uploads behave exactly as
today.

### The scanner's identity

- The workload issuer mints `sub` `hid:staging:document-scanner` for the
  bridge's Lambda role in production (the promoted staging stack; the
  application module's environment is `staging`), `aud` `hid-identity-api`,
  ES256, 300 seconds. identity-api's `authenticateScanner` accepts it only while
  that subject is an active `auth.accounts` row holding the platform
  `document_scanner` role.
- 0105 seeds that account (`d0c5ca40-0105-4000-8000-000000000001`, no email,
  no password, `source_system` `hid-workload`) and its role row
  (`d0c5ca40-0105-4000-8000-000000000002`, `document_scanner` grants only
  `ehr.document.scan`). `auth.admin_change_platform_role` refuses this role, so
  the seed bypasses the governed admin command; the owner signs that in the
  declaration. A different row already holding the subject or the ID stops the
  migration with nothing applied.
- Kill switch, no release: revoke the role row (`revoked_at`, `revoked_by`,
  an 8-500 character `revocation_reason`) or set the account's status to
  `disabled`. Every scanner route then answers 401 from Identity.

### Routes (ehr-api, internal load balancer only)

All three are `@Public` to the session guard and authorized exactly alike:
`Authorization: Bearer <workload JWT>` is sent to Identity
(`/api/v1/identity/service/workloads/document-scanner/authorize`) before any
database call; an optional `X-Correlation-Id` matching
`^[A-Za-z0-9][A-Za-z0-9._:-]{7,127}$` is kept (otherwise a UUID is generated)
and is passed to the database command, which checks it against the
transaction's. Bodies are JSON; unknown fields are refused (400
`VALIDATION_FAILED`). Errors are Problem Details with a `code`.

The public gateway answers 404 for `/api/v1/ehr/documents/scan-events`,
`/scan-targets` and `/scan-targets/resolve` (any case, trailing slash, encoded
or doubled-slash forms) before its EHR proxy.

`POST /api/v1/ehr/documents/scan-targets/resolve` (200)

```json
{ "storageBucket": "hid-staging-documents-...", "storageKey": "clinical/objects/<uuid>", "objectVersionId": "<S3 VersionId>" }
```

`storageBucket` must be the EHR API's own bucket (another answers 404
`DOCUMENT_NOT_FOUND`); `storageKey` must match
`^clinical/objects/<lower-case UUID>$`; `objectVersionId` 1-1024 characters.
Answer:

```json
{ "documentId": "<uuid>", "objectVersionId": "<bound VersionId>", "sha256Hex": "<64 hex>",
  "status": "uploaded", "declaredMediaType": "image/png", "latestEventType": null,
  "sniffResult": "supported", "sniffedMediaType": "image/jpeg" }
```

`latestEventType` is the latest event on the bound version (`scan_started`,
`failed` or null; a terminal one is a refusal). After the database answer the
EHR API reads bytes 0-1023 of exactly that VersionId (a ranged GetObject with
its own S3 and KMS rights) and sets `sniffResult`: `supported` with
`sniffedMediaType` one of `application/pdf` (`%PDF-`), `image/jpeg`
(`FF D8 FF`), `image/png` (`89 50 4E 47 0D 0A 1A 0A`), `image/tiff`
(`49 49 2A 00` or `4D 4D 00 2A`), each at byte 0; `unsupported` (null type)
when the bytes were read and match none (a PDF with anything before `%PDF-` is
unsupported); `unavailable` (null type) when they could not be read (access
denied, version gone, timeout). No patient or facility ID is returned. Audited
as `ehr.document.scan-target.resolve` (and the request as
`api.ehr.document.scan-target.resolve.request`).

`GET /api/v1/ehr/documents/scan-targets?olderThanSeconds=<0-31536000>&limit=<1-100>` (200; both required, decimal digits)

```json
{ "items": [ { "documentId": "<uuid>", "storageBucket": "...", "storageKey": "clinical/objects/<uuid>",
  "objectVersionId": "...", "sha256Hex": "<64 hex>", "declaredMediaType": "application/pdf",
  "updatedAt": "2026-10-31T09:00:00.000Z", "latestEventType": "scan_started", "scanStartedCount": 1,
  "lastScanStartedAt": "2026-10-31T10:00:00.000Z" } ] }
```

Uploaded documents whose row last changed (the upload completion sets it) at
least `olderThanSeconds` ago, with no clean or rejected event on their bound
version and SHA-256, oldest first. Every status other than `uploaded` is left
out (an upload never completed cannot be scanned). Keys outside
`clinical/objects/` are listed as they are; the bridge does not scan them.
Audited as `ehr.document.scan-target.list` naming the documents.

`POST /api/v1/ehr/documents/scan-events` (202 `{ "eventId": "<uuid>" }`) is
unchanged in shape (`documentId`, `objectVersionId`, `objectSha256Hex`,
`eventType` `scan_started|clean|rejected|failed`, `detectedMediaType` required
for clean and one of the four types, `scannerEngine`, `scannerVersion`,
`reasonCode` required for rejected and failed,
`^[A-Za-z0-9][A-Za-z0-9._:-]*$` up to 120, `idempotencyKey`
`^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$`). An identical replay of an
idempotency key answers 202 with the first event's ID.

### Status codes

| Status | `code` | Routes | Meaning |
| --- | --- | --- | --- |
| 401 | `WORKLOAD_AUTHENTICATION_REQUIRED` or Identity's code | all | no bearer token, or Identity refused it (bad signature, issuer or audience, no active scanner account: the kill switch) |
| 403 | Identity's code / `DOCUMENT_SCANNER_FORBIDDEN` | all | Identity refused; or the database found no active scanner for the actor or a mismatched correlation ID (42501) |
| 503 | `IDENTITY_SERVICE_UNAVAILABLE` and others | all | Identity, storage or the scanner database pool unavailable; retry |
| 400 | `VALIDATION_FAILED` / `INVALID_SCAN_REQUEST` | all | the request failed validation, or a database argument check (22023) |
| 404 | `DOCUMENT_NOT_FOUND` | resolve, scan-events | no document holds the object, or no such document (P0002 `Document not found`) |
| 409 | `DOCUMENT_NOT_UPLOADED` | resolve, scan-events | the upload is not completed (55000 `Only an uploaded document can be scanned`); retry later |
| 409 | `DOCUMENT_NOT_SCANNABLE` | resolve | the document is rejected or entered in error (55000 `Document is no longer awaiting a scan`) |
| 409 | `OBJECT_VERSION_MISMATCH` | resolve, scan-events | another version or SHA-256 is bound (55000 `Scan result does not match the current immutable document object`) |
| 409 | `SCAN_ALREADY_TERMINAL` | resolve, scan-events | clean or rejected already recorded for that object (55000 `Document object scan has already reached a terminal result`) |
| 409 | `SCAN_IDEMPOTENCY_CONFLICT` | scan-events | the key was used for another payload (23505 `Scanner idempotency key payload mismatch`) |

Any other database error stays a 500 `INTERNAL_ERROR`.
`services/ehr-api/src/documents/scan-errors.ts` holds the table;
`scan-errors.spec.ts` pins every message against the migration files and
`test/database/document-scanner.integration.sql` against the database.

### What a clean scan under the detected type changes (D3)

When the bridge sends `clean` with `detectedMediaType` the sniffed type, the
document is available under that type everywhere: the list
(`GET /api/v1/ehr/documents`, now read from `ehr.documents_effective`, so only
scans bound to the document's version and SHA-256 count, as for download and
OCR) and every document view show it as `mediaType`; the signed download is
served with `response-content-type` the detected type, `inline` under the
uploaded name with an extension that matches it (a JPEG uploaded as
`scan.png` opens as `scan.jpg`) and `Cache-Control: private, no-store`; the
internal OCR source (`GET /api/v1/ehr/internal/ocr/documents/:id/source`)
gains `mediaType`, the detected type or null; and `ocr.claim_worker_job`
returns the detected type as `media_type`, which the OCR worker uses to pick
its Textract path. The declared type stays on the row and in
`declaredMediaType`.

### The database (0105)

- `ehr.resolve_document_scan_target(text, text, text, text)` and
  `ehr.list_documents_awaiting_scan(integer, integer, text)`: SECURITY DEFINER,
  `search_path pg_catalog, pg_temp`, owned by `ehr.documents`' owner, EXECUTE
  for `hid_document_scanner` only. Each rechecks, as 0009 does, the scanner
  role and that the correlation ID passed is the transaction's
  (`app.correlation_id`). The comparison is IS DISTINCT FROM, so a transaction
  that carries no correlation ID (unset or empty) is refused as well (42501).
- `documents_scanner_function_lock`, a permissive UPDATE policy on
  `ehr.documents` (USING the scanner-role test of 0005's read policy, WITH
  CHECK false): `append_document_scan_event`'s row lock must pass the table's
  UPDATE policies under forced row-level security, so under an owner that does
  not bypass row-level security every append answered `Document not found`
  before 0105. It admits no written row.
- `ocr.claim_worker_job` in the RDS form, its `media_type` the clean scan's
  detected type.

Applying 0105 holds ACCESS EXCLUSIVE on `ehr.documents` from its CREATE POLICY
to commit (milliseconds); a long-running document read makes the apply stop
after its 5 s lock timeout with nothing applied. It holds no lock on
`ocr.jobs` at commit, but compiling the replaced claim briefly needs one, so a
session holding ACCESS EXCLUSIVE on `ocr.jobs` stops it the same way. 0105 has
no down migration. Today's EHR API, OCR worker and Identity keep working on it.

Release order: 0104 (records processing) ships first, in its own release with
its own signed declaration. 0105's declaration names only 0105 and
`runtime-grants.sql`, which is exact for a release whose base already has 0104
(once this branch is rebased onto it, `runtime-grants.sql` carries both blocks
and its hash in the declaration is measured again). 0105's prerequisite is
0103's admin gate body and it reads nothing 0104 adds, so it applies the same
way after 0104 as on 0103 alone.

## 34. The OCR worker's account (0106)

Migration 0106 (`0106_ocr_worker_account.sql`, unsigned until the owner signs)
gives the OCR worker the database identity its commands have always required.
`ocr.claim_worker_job` and the worker's other commands (0014, 0077, 0105) refuse
with 42501 `Authorized OCR workload context is required` unless
`app.actor_subject` is the subject of an active `auth.accounts` row holding the
platform `ocr_worker` role. Before 0106 no such row existed, so every claim in
production was refused and no OCR job was ever claimed.

- 0106 seeds the account `0c4e0106-0106-4000-8000-000000000001` (subject
  `hid:staging:ocr-worker`, display name `OCR worker`, no email, no password,
  `source_system` `hid-workload`) and its role row
  `0c4e0106-0106-4000-8000-000000000002` (platform `ocr_worker`, which grants
  only `ocr.job.process`). `auth.admin_change_platform_role` refuses this role,
  so the seed bypasses the governed admin command, as 0105 does for the
  scanner; the owner signs that in the declaration. A different row already
  holding the subject stops the migration with nothing applied. No function,
  policy or grant changes; `runtime-grants.sql` is unchanged.
- The worker sets `app.actor_subject` from `OCR_WORKER_SUBJECT`
  (`services/ocr-worker/src/repository.ts`) and uses no workload token. Its own
  subject keeps the OCR API's service identity (`hid:staging:ocr-api`) free of
  worker authority and tells the two apart in audit rows. Terraform on `dev`
  must set `OCR_WORKER_SUBJECT = "hid:${local.workload_identity_environment}:ocr-worker"`
  (`infra/terraform/modules/application/workloads.tf`); until then the worker
  keeps answering 42501 exactly as before 0106.
- A claim still takes only a job whose document's latest scan event is clean
  (0105), so claims return no job until the document scanner is live.
- Kill switch, no release: revoke the role row (`revoked_at`, `revoked_by`, an
  8-500 character `revocation_reason`) or set the account's status to
  `disabled`; the next claim answers 42501 again.

`test/database/ocr-worker-account.integration.sql` pins the seed and checks, as
`hid_ocr_worker`, that the seeded subject claims while `hid:staging:ocr-api`, a
random subject, an empty subject, the scanner's subject, a near-miss subject and
the seeded subject with its role revoked or its account disabled are refused
with 42501.

## 35. OCR page allowance (0107)

Owner decision (D-Eminence, 2026-11-02/03, Migrate item 7): 500 pages per
facility per month, Textract and the AI reading counted together; only a
super admin raises it; at 100% reading pauses but review and manual entry keep
working. 0107 is unsigned until the owner signs its declaration. Drafted as
0110 on 0103 and renumbered 0107, the next free number after 0106 (numbers
follow release order). It applies after 0106; it needs `ocr.claim_worker_job`
exactly as 0105 left it (the fair claim copies that body, md5 pinned) and uses
nothing 0104 or 0106 add.

Month: the Africa/Lagos calendar month. `resets_on` is the first day of the
next month; a parked job becomes due at 00:00 Africa/Lagos that day.
`paused` is `pages_used >= pages_limit`; `pages_used` is the sum of the
facility's job counts first recorded this month; `pages_limit` is 500 unless
a super admin set another (1-100000).

Database commands (every one returns `(pages_used integer, pages_limit
integer, resets_on date, paused boolean)` unless noted):

| Command | Caller (role) | Notes |
| --- | --- | --- |
| `ocr.worker_page_allowance(job_id, claim_token)` | OCR worker (`hid_ocr_worker`) | The facility of the job it holds; the same claim checks as `ocr.fail_worker_job` (42501 not a worker, 55000 claim not active). `paused` is false for a job whose pages are already recorded, so a retry is never parked by its own pages. |
| `ocr.record_worker_pages(job_id, claim_token, page_count, correlation_id)` | OCR worker | 1-200 pages (22023 otherwise). Once per job: a replay or a smaller count changes nothing; a larger count is kept. Audit `ocr.worker.pages_recorded` (`details.pages` only) when stored or raised. |
| `ocr.pause_worker_job_for_allowance(job_id, claim_token, correlation_id)` returns `timestamptz` | OCR worker | NULL, changing nothing, unless the allowance is used up and the job's pages are not yet recorded (a limit raised since the read, or a retry); the worker then reads the job. Otherwise the job goes processing -> failed -> queued, `attempt_count` back by one (a pause never uses an attempt), `last_error_code = OCR_PAGE_ALLOWANCE_USED_UP`, `last_error_summary = Reading is paused because this facility has used this month's page allowance`, `next_attempt_at` = the returned resume time. Job events `OcrFailed` and `OcrJobQueued` carry the reason code. Audit `ocr.worker.paused_for_allowance`. Takes the facility's page-limit lock (the transaction advisory lock `ocr.set_facility_page_limit` takes) before it reads the allowance, so a raise above use racing a pause never leaves the job parked: either the pause sees the new limit and answers NULL, or the raise waits and then resumes the job. |
| `ocr.facility_page_allowance(facility_id)` | OCR API (`hid_ocr_runtime`) and Identity API (`hid_identity_runtime`) | A session naming that facility and an active membership there with `ocr.job.read`, or a platform session (no facility, no membership) whose account has `platform.admin.access`; 42501 otherwise; P0002 for an unknown facility. |
| `ocr.set_facility_page_limit(facility_id, pages_limit, reason)` returns `void` | Identity API (`hid_identity_runtime`) | Platform session, `platform.admin.access` and an active platform `platform_super_admin` role (only: a limit is a cost decision; `platform_admin`, support admins and facility staff read the allowance and usage but cannot set it), a correlation id and purpose `healthcare-operations` (42501 otherwise); limit 1-100000 and reason 1-240 characters (22023); P0002 unknown facility. Audit `admin.ocr.page-limit.set` (`actor_type = 'platform'`, resource the facility, details: new and previous limit, use, resumed and skipped jobs). When the new limit is above this month's use, the facility's queued jobs parked with `OCR_PAGE_ALLOWANCE_USED_UP` become due now (same attempt count, next version). |
| `ocr.claim_worker_job_fair(provider, lease_seconds, max_in_flight_per_facility)` returns the row of `ocr.claim_worker_job` (`job_id, facility_id, document_id, patient_id, storage_bucket, storage_key, object_version_id, source_sha256_hex, size_bytes, media_type, provider, attempt_no, max_attempts, claim_token, claim_expires_at, correlation_id`; no row when nothing is claimable) | OCR worker (`hid_ocr_worker`) | The authorization (42501), validation (22023: provider 1-120 characters, lease 30-3600 seconds, cap 1-16), lease recovery, eligibility and result of `ocr.claim_worker_job` as 0105 left it (`media_type` is the detected type of the clean scan bound to the job's source, not the declared type), plus: a facility that already has `max_in_flight_per_facility` jobs `processing` under an unexpired lease (any provider) is skipped, and among the rest the job of the facility with the fewest such jobs is taken first, then `next_attempt_at`, `queued_at`, `id`. `FOR UPDATE SKIP LOCKED`; the candidate's facility is taken with `pg_try_advisory_xact_lock` (never waits) and counted again, so the cap is exact among fair claimers; claims through the unchanged `ocr.claim_worker_job` (an old worker image) are counted but not bounded. Audit `ocr.worker.claim` adds `maxInFlightPerFacility` and `inFlightBefore`. |
| `ocr.record_worker_ai_usage(job_id, claim_token, model, requests, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, correlation_id)` returns `void` | OCR worker | The claim checks of `ocr.fail_worker_job` (42501, 55000). `model` matches `^claude-[a-z0-9-]+$` (at most 100 characters) and every count is a non-NULL number >= 0 (22023). One row per (job, the job's current attempt, model): the totals given replace the stored ones, so a replay changes nothing. Audit `ocr.worker.ai_usage_recorded` (attempt, model and the counts only) when something changed. |
| `ocr.facility_ocr_usage(facility_id, month date)` returns `(model text, requests bigint, input_tokens bigint, output_tokens bigint, cache_read_tokens bigint, cache_write_tokens bigint, pages bigint)` | OCR API (`hid_ocr_runtime`) and Identity API (`hid_identity_runtime`) | The callers and errors of `ocr.facility_page_allowance`. The Africa/Lagos month containing `month` (NULL: this month). One row per Claude model with its summed requests and tokens (`pages` 0), then one row `model = 'textract'` with the month's pages from the page count (requests and tokens 0; present even when 0), ordered by model. |

Nothing else changes: job, extraction, validation, publication and manual
entry paths do not read the allowance. Tables `ocr.facility_page_limits`,
`ocr.page_usage` and `ocr.ai_usage` (key `(job_id, attempt_no, model)`;
facility, Lagos month, requests and the four token counts) hold ids, counts,
dates, the model name and the limit's reason only, have no runtime grant, no
foreign key to `ocr.jobs` (the 7-day deletion of a job's working data,
section 41, never waits on them or removes them) and are read only through these commands.
`ocr.claim_worker_job` keeps the body 0105 gave it. The only change to an existing function
is one more allowed transition in `ocr.validate_job_write`: a queued job whose
`last_error_code` is exactly `OCR_PAGE_ALLOWANCE_USED_UP` may move
`next_attempt_at` earlier, not before now minus one minute (with the next
version and optionally a new correlation id), nothing else; a queued job with
no or another error code, the same or a later time, or any other column
change is refused (23514). 0107 has no down
migration. The suite is
`services/ehr-api/test/database/ocr-page-allowance.integration.sql`.

## 36. Records processing cover: as long as the access, and patient shares (0108)

Owner decisions (D-Eminence, 2026-11-05, about 12:00 UTC, relayed by the
coordinator). At about 12:03 UTC the owner typed "approve 0108" after
reading: D-a no 24 h bound; D-b active patient shares count, view-only
included -- a view-only share can start, read and check a reading but never
publish into the chart, which needs the publisher's own direct-care write;
all other 0104 rules kept. The declaration's `reviewed_by` stays empty until
the owner signs it.
Migration `0108_records_processing_cover_lifetime.sql` replaces the body of
`identity.records_processing_direct_care_cover` (32.1) and nothing else:
signature, result `(consent_grant_id, covered_until)`, owner, SECURITY
DEFINER, STABLE, search_path, ACL (`hid_identity_runtime` EXECUTE only) and
`identity.has_active_consent_grant` (body md5
`732d11892dd4e27e1ff9093ae3b7de5a`) are unchanged; the cover's body md5 is now
`6928763d3b69f0e4b4acf96a6a255736`.

- D-a (lifetime). The owner answered "recommended" to removing the 24-hour
  bound. A covering grant (the patient's approval of a direct-care
  request, or the Access PIN) covers records processing (`read_records` and
  `write_records`) from its `starts_at` until its `expires_at`, and whenever it
  stops being active before that (revoked, PIN turned off, held by the
  cutover, membership or account ended). The 24-hour bound of decision 34(1)
  is gone; `covered_until` is the grant's `expires_at`.
- D-b (shares). The owner's answer: "Yes, shares count (Recommended)", to
  "Should a patient SHARE also let that staff member bring in the patient's
  paper records (OCR)?", option text "Any active access the patient gave
  (approval, Access PIN or share) lets that staff member at that facility
  bring in paper records for as long as the access lasts. Under-18s, deny
  choices and the OCR permission still apply. The share screen will tell
  patients this." An active patient share (0095) covers it too: a grant with
  its `identity.patient_consent_shares` row (same patient and membership),
  direct care, `read_records` or `write_records`, not break-glass, active, not
  held by the cutover, `source_system = 'hid'`, no request, no authorization
  method, granted by the patient. Any share level, `view_only` included
  (`view_only`, `clinical_review`, `clinical_collaboration`), covers
  records-processing read AND write, as a PIN grant does: under
  `healthcare-operations`, creating an OCR job and getting or listing jobs
  are `read_records`; retrying, validating, confirming the patient and
  creating a publication are `write_records`. Publishing a reading into the
  chart still needs the publisher's own direct-care `write_records` grant, so
  a `view_only` or `clinical_review` share can start, read and check a
  reading but never publish it. Direct care is unchanged (a `view_only` or
  `clinical_review` share still reads only). It ends when the patient revokes
  or replaces the share, or at its `expires_at` (24 hours, 7, 30 or 365 days).
  D-b is a separate alternative in the body; without it the sealed demo
  doctor (whose only grant is 0098's seeded share) would get no cover.

Everything else of 32.1 stays: the same membership at the same facility on
the live account; `ocr.job.write` at each check; the patient 18 or over on
the Africa/Lagos date with a date of birth on record; deny directives for
records processing or direct care; break-glass, emergency and seeded or
imported grants (`source_system` not `'hid'`) never cover; both codes active
(kill switch).

Which grants count as seeded or imported: a grant whose `source_system` is not
`'hid'` (imported, or seeded by a migration as a legacy row) never covers. A
grant a migration seeds with `source_system = 'hid'` in the shape of a share
is a share for D-b: 0098's sealed demo share (granted by the demo patient, no
request, no authorization method, with its `patient_consent_shares` row,
`clinical_collaboration`) covers records processing at Demo Hospital under
D-b's rules, the only migration-seeded grant that does.

What the patient must be told (0108; website lane, health; this branch does
not edit the website). This replaces 32.1's paragraph of the same name and
keeps the owner's rule from decision 34(1), "said clearly to the patient":

- D-a: the approval screen, the PIN screens, the request inbox item and the
  PIN explainer must no longer say "for up to 24 hours". They must say that
  approving the access (or giving the PIN) also lets that staff member bring
  in (scan and read) the patient's paper records at that facility for as long
  as the access lasts, and that ending the access stops it.
- D-b: the share screens must say, before
  the patient confirms, that a share at any level, `view_only` included, also
  lets that clinician bring in (scan and read, which creates OCR jobs from) the
  patient's paper records at that facility for the share's whole duration (24
  hours, 7 days, 30 days, or until revoked: up to 365 days), and that
  revoking the share stops it. The places are the share search and its
  confirmation (`POST /identity/me/shares`), the invitation confirmation
  (`POST /identity/me/share-invitations/:invitationId/confirm`) and the
  invitation creation (`POST /identity/me/share-invitations`), whose level and
  duration are chosen then.
- The access history shows each covering grant (approval, PIN or share) as
  also covering records processing until `covered_until`, which is now the
  grant's `expiresAt`.
- Under 18 or with no date of birth: the words about paper records are not
  shown, as in 32.1 (no cover).

Until the website shows these words, a patient who approves an access, gives
the PIN or creates a share is told less than the cover allows (with D-b, a
`view_only` share is not described as allowing paper records to be brought
in). The owner decides D-a and D-b knowing that this disclosure is not yet in
place; the release notes for the website lane list it.

Identity (`postgres-identity.provider.ts`) reads `covered_until` from the
cover and answers it as `expiresAt`, so `POST /identity/authorization/check`
and `POST /identity/consent-status` report the longer cover with no code
change. Applying 0108 takes only ACCESS SHARE
on the tables the cover reads and SHARE UPDATE EXCLUSIVE on the cover itself.
Suite: `services/ehr-api/test/database/records-processing.integration.sql`
(sections 10l-10o, 10r2-10r3, 10s, 10sk, 10za and 10zk change conditions of
the cover one at a time, on a share and on the approval or PIN grant). A
mutant run of the cover body (269 mutants, each one condition made true,
false or negated, or one comparison, literal, time zone or age boundary
changed; each on a fresh 0001-0108 database with the body-md5 case 1g2 set
aside) shows 255 caught by behavioural cases and 14 that no row the tables
allow can tell apart from the body: dropping `at_time is not null` or `dob is
not null` (NULL already fails the comparison that follows), the account's
subject or status test or the account join, the grant's facility test, the
directive membership's facility (all implied by
`auth.membership_has_permission` with the exact-membership foreign key), the
grant's scope test alone or its `break_glass` test alone (a consent_grants
CHECK ties them), the request's patient, membership, facility or purpose
test (the exact-request foreign key), and `coalesce(..., true)` on the
permission (it never answers null). The suite header lists them.

## 37. Support chat Health ID check (0109)

The public support chat (`POST /api/v1/support/chat`, support-api, Lex) never
passes an issued Health ID to Lex (owner decision of 2026-10-31, option (a)
with a server check). The website and the blue EHR's Help also refuse the
shapes they recognise before sending (health #61). The server check catches
what they miss.

### support-api

- Every message is read, after NFKC folding and upper-casing, for anything
  that could be a Health ID: after a `HID` label (`HID-AB2CD3`,
  `hid ab2 cd3`, `HID: AB2-CD3`, `HIDAB2CD3`), a word of 6 to 32 Health ID
  characters on its own, or two or three short parts typed apart with a digit
  among them (`AB2 CD3`). Ordinary words in the Health ID alphabet are
  candidates too.
- Only those candidates (`HID-` and 6 to 32 Health ID characters) go to
  identity-api, never the message. Each issued one is replaced with
  `[Health ID]` (with its label and separators) before the text goes to Lex.
- The answer to the browser is the same shape whether or not anything was
  replaced.
- **Fail closed.** support-api answers `503 SUPPORT_BOT_UNAVAILABLE` (the same
  as a Lex failure) and sends nothing to Lex when any of these happen:
  - `IDENTITY_API_URL` or the workload token is missing (for every message);
  - identity-api does not answer 200 with a valid answer within 2 s;
  - the answer names anything not asked;
  - a message holds more than 200 candidates.
- **Settings:** `IDENTITY_API_URL` (identity-api's internal HTTPS origin),
  `IDENTITY_SERVICE_IDENTITY_MODE` (`jwt`; `local-secret` only outside
  production) and `IDENTITY_SUPPORT_WORKLOAD_TOKEN_FILE`, which the
  `workload-token-agent` sidecar writes. A malformed URL or mode stops the
  service at start-up.
- Nothing about a message, candidate or match is logged.

### identity-api

```text
POST /api/v1/identity/service/support/health-id-matches
x-hid-internal-caller: support-api
x-hid-service-authorization: Bearer <workload JWT, sub = IDENTITY_SUPPORT_CALLER_SUBJECT, aud hid-identity-api>
{ "candidates": ["HID-AB2CD3", "HID-PLEASE"] }          ->  200 { "matches": ["HID-AB2CD3"] }
```

- **Who may call.** support-api's workload alone, with no browser session.
  support-api is not an Identity caller of any other service route, and no
  other caller is accepted here. Without `IDENTITY_SUPPORT_CALLER_SUBJECT` the
  route answers 503.
- **Body.** 1 to 200 candidates, each exactly `^HID-[A-HJ-NP-Z2-9]{6,32}$`,
  and nothing else. Anything else answers 400 `VALIDATION_FAILED` without
  echoing a value.
- **Answer.** The issued ones, each once, `Cache-Control: no-store`. Every
  status counts, because a Health ID stays personal once issued. Nothing else
  about a patient is returned.
- **Logs.** The counts only (`candidates`, `matches`).
- **Gateway.** The public gateway answers 404 for
  `/api/v1/identity/service/support/` and its aliases. support-api calls
  identity-api on the internal load balancer.

### The database (0109)

- `identity.support_health_id_matches(candidates text[]) RETURNS TABLE(health_id text)`:
  plpgsql, STABLE, SECURITY DEFINER, search_path `pg_catalog, pg_temp`.
- It is owned by `identity.patients`' owner, so it reads past that table's
  row-level security. The table must not force it; the migration checks.
- `hid_identity_runtime` alone may execute it.
- Input other than 1 to 200 well-formed candidates raises 22023, so a bad
  request never answers "no match".
- It uses the unique index on `upper(hid_code)`.

### Release order

1. hid-system #210 (Terraform, `dev`): support-api's workload caller,
   sidecar and settings, and identity-api's `IDENTITY_SUPPORT_CALLER_SUBJECT`.
2. identity-api with 0109, then support-api with the check. Until both
   releases and the apply are in, the new support-api answers 503 to every
   message.
3. Only then health #200 and #61.

## 38. Outreach: registering a person into a campaign (0110)

> Since 0118 a registration also takes an optional `area`, answers `area` and `hasScreening`, and
> has a screening (vital signs, tests, medicines given, referral): see §48.

Migration 0110 (`0110_outreach_campaign_registration_lock.sql`; coordinator of
2026-11-04, "0120 first (prove it, then fix)"; first numbered 0120 and
renumbered 0110 on 2026-11-11 so the release list stays contiguous after 0109;
signed by the owner on 2026-11-11) is written on 0105 and uses nothing
0106-0109 add. It applies after 0109 (its marker,
`identity.support_health_id_matches(text[])`, is a precondition): none of
0106-0109 touches an object 0110 reads, pins or replaces.

The gap: every registration into a campaign was refused in production. The
campaign trigger `outreach.validate_registration_campaign_write` (0045,
SECURITY DEFINER) ran as its owner, the migration login, which is neither a
superuser nor BYPASSRLS, and locked the campaign and the registering staff
member's campaign membership (`FOR SHARE OF campaign, member`).
`outreach.campaign_members` forces row-level security and has no UPDATE
policy, and a locking read must also pass the UPDATE policies, so the lock
found no row and the trigger raised 42501 `Exact Outreach campaign membership
is required` for a member of an active campaign; outreach-api answered 500.
Resolving a campaign-linked registration was blocked too: the trigger also
runs on UPDATE, so `linkExisting`'s resolve UPDATE met the same 42501 for a
member. Registrations without a campaign were not affected. CI and the
acceptance runner migrate as a superuser, so their suites did not see it.

The change:

- The trigger's body only (signature, language, volatility, SECURITY DEFINER,
  search_path, owner, ACL and the trigger unchanged): it locks the campaign
  row only and reads the membership in the same query without a lock. Every
  check and message is 0045's: 55000 `Outreach registration campaign
  association cannot be overwritten`, 42501 `Exact Outreach campaign
  membership is required`, and on insert 23514 `Outreach campaign is not
  accepting registrations`.
- The campaign lock still serializes a registration with a status change
  (`updateCampaignStatus` locks the campaign FOR UPDATE and waits for the
  registration). A membership is no longer locked: no API command changes or
  deletes one, and a membership removed while a registration is being
  written orders after it.
- No grant, policy, row-level security or FORCE change. The Outreach runtime
  still has no UPDATE on `outreach.campaign_members`, so it can neither
  update nor lock a membership (42501 `permission denied for table
  campaign_members`).
- outreach-api: `POST` registration (`create()`) answers a refusal that still
  comes from the trigger, after its own check passed, as that check does:
  42501 `Exact Outreach campaign membership is required` is 403
  `OUTREACH_CAMPAIGN_ACCESS_DENIED`, and 23514 `Outreach campaign is not
  accepting registrations` is 409
  `OUTREACH_CAMPAIGN_NOT_ACCEPTING_REGISTRATIONS`. Any other database error is
  unchanged.

Applying 0110 replaces one function body and takes no lock on an application
table to commit. It has no down migration. Today's outreach-api image works
on it unchanged (its registration into a campaign now succeeds; a late
trigger refusal stays a 500 until the new image). Tests:
`services/ehr-api/test/database/outreach-campaign-registration.integration.sql`
runs the trigger under an owner that does not bypass row-level security (on a
superuser-migrated database it lends the function to such a role until the
rollback) and fails on 0105 (a member's registration into a campaign and a
member's resolution of a campaign-linked registration with `linkExisting`'s
UPDATE are refused; a non-member's same UPDATE finds no row on both); it
covers a campaign admin and a member who is not an admin (an enumerator, the
campaign's volunteer), both refused on 0109 and kept with 0110; the
outreach-api service tests cover the 403 and 409.

## 39. Publishing needs direct care: the refusal a records-processing caller sees

The rule is unchanged (0104 D7, 0108 D-b): publishing a reviewed reading into
the chart, EHR, Lab, Pharmacy or `DOCUMENT_ONLY`, needs the publisher's own
direct-care `write_records` grant on the patient. The records-processing
cover (sections 32, 32.1, 36), which lets staff create, read, validate and
confirm OCR jobs, never publishes. Only the answer changes.

`POST /api/v1/ocr/validations/:validationId/publications` (purpose
`direct-care`), for the request and again for each attempt:

1. EHR's source read (`GET /api/v1/ehr/internal/ocr/documents/:documentId/source`,
   EHR's row-level security and Identity read check under the request's
   purpose) does not return the job's source (404 or 403): 404
   `OCR_JOB_NOT_FOUND`, so nothing is revealed. (Before, an EHR 403 on the
   source read was passed through with EHR's own code; it is now the same
   404, which reveals less.)
2. Identity allows `write_records` under `direct-care`, not break-glass: the
   publication proceeds as before.
3. Identity allows it only as break-glass: refused as before, 404
   `OCR_JOB_NOT_FOUND`.
4. Identity refuses it: 403 `OCR_PUBLISH_NEEDS_DIRECT_CARE`, message "Ask a
   clinician with access to this patient to publish it." Nothing is written.

A Migrate staff member working under the cover, with direct-care read access
(an approval or a share; an Access PIN too until 0122, which made a PIN read
and write for 24 hours) but no direct-care write, now sees step 4
instead of the 404 they got before. The cover never publishes; since 0113 the
patient's dedicated records-processing grant publishes an EHR reading as a
draft (section 42), checked between steps 3 and 4.

## 40. Outreach campaigns: their own admins manage them (0111)

> Since 0118 a registration also takes an optional `area`, answers `area` and `hasScreening`, and
> has a screening (vital signs, tests, medicines given, referral): see §48.

Decision (relayed in chat, 2026-11-11, ADR-045 option B): any staff member
allowed to write campaigns (`outreach.campaign.write`) may create one and
becomes its admin. Only that campaign's own admins can open or close it and
add members. Identity authorizes `outreach.campaign.write` from this release
on. Before, it refused it, because any holder could add themselves to any
campaign, read its linked registrations, or close it.

```text
GET  /api/v1/outreach/registration-cases/campaigns/governance          # outreach.campaign.read
GET  /api/v1/outreach/registration-cases/campaigns                     # outreach.campaign.read
POST /api/v1/outreach/registration-cases/campaigns                     # outreach.campaign.write
POST /api/v1/outreach/registration-cases/campaigns/:campaignId/status  # outreach.campaign.write, If-Match, the campaign's admins
GET  /api/v1/outreach/registration-cases/campaigns/:campaignId/members # outreach.campaign.read
GET  /api/v1/outreach/registration-cases/campaigns/:campaignId/staff   # outreach.campaign.read
POST /api/v1/outreach/registration-cases/campaigns/:campaignId/members # outreach.campaign.write, the campaign's admins
```

**governance**
- Answers `{ "rule": "campaign_admins" }`.
- A website asks it to learn that campaign management is served. A backend
  before 0111 answers 404.

**Creating** (`{ name, services, startsAt, endsAt? }`)
- Makes a `planned` campaign, and its creator its first `admin`.
- An `endsAt` not after `startsAt` answers 400
  `OUTREACH_CAMPAIGN_DATES_INVALID`.

**status** (`{ status: planned | active | closed, reason }`)
- `If-Match` must carry the campaign's `rowVersion`.
- A caller who is not one of the campaign's admins gets 403
  `OUTREACH_CAMPAIGN_ADMIN_REQUIRED`, before the version is compared.
- It cannot become `active` before `startsAt` (409
  `OUTREACH_CAMPAIGN_NOT_STARTED`).
- A closed campaign cannot be reopened (409 `OUTREACH_CAMPAIGN_CLOSED`).

**staff**
- Answers `{ yourRole, people: [{ membershipId, name, campaignRole }] }`:
  - to a member of the campaign, its members by name;
  - to its admins, also every active staff membership at the facility that
    could be added (`campaignRole` null).
- A non-member gets `{ "yourRole": null, "people": [] }`.
- `name` is the staff member's full name. Nothing else about a person is
  returned.

**members** (`{ membershipId, role: enumerator | health_worker | admin }`)
- A caller who is not one of the campaign's admins gets 403
  `OUTREACH_CAMPAIGN_ADMIN_REQUIRED`.
- Someone who is not an active staff member at the facility gets 422
  `OUTREACH_STAFF_NOT_AVAILABLE`.
- Someone already in the campaign gets 409
  `OUTREACH_CAMPAIGN_MEMBER_EXISTS`.
- No route removes a member.

**The database (0111)**
- `outreach.validate_campaign_write()` refuses any campaign update by a
  session whose membership is not one of the campaign's admins (42501). A row
  lock fires no trigger, so a member registering a person into the campaign
  (0045's `FOR SHARE`) is unaffected. Where the function's owner does not
  bypass row-level security (RDS), the check reads the members under their
  policies, so it also needs a direct-care session holding
  `outreach.campaign.read`; the campaigns update policy needs one already.
- Restrictive policies on `outreach.campaign_members`:
  - only a campaign's admins insert or delete its members;
  - the creator may seed themself as the first admin of a campaign with no
    member yet.
- `outreach.campaign_staff(uuid)` answers the staff list above. It is
  executable by `hid_outreach_runtime` alone.

**Release order.** Apply 0111 before identity-api ships with
`outreach.campaign.write` accepted. On a database without 0111, that would
reopen the ungoverned writes.

## 41. OCR source deletion after 7 days (0112)

Owner and coordinator decisions of 2026-11-11: (1) at 24 hours (7 days since
Q36, below) after an OCR job finishes, saved or not, the uploaded source file
goes with every S3 version, and so do the Textract text, the AI reading and
the content of the job's working rows; what a person saved or published into the record
(EHR rows, `ehr.ocr_import_provenance`), `ocr.page_usage`, `ocr.ai_usage`, a
deletion audit event and the job ids and status stay. (2) The source scan is
not kept in the chart; published records keep provenance by job id. (3)
Content is removed, rows are not deleted, through one narrow SECURITY DEFINER
purge; the append-only triggers stay. Owner decision Q36 of 2026-11-11
("make it 7days (signed)") made the 24 hours of (1) 7 days: a document is
due 7 days after its latest job finished and overdue 7 days and 2 hours
after.

**When.** A document is due when its status is `uploaded`, `legal_hold` is
false, it has at least one OCR job, every job is finished
(`awaiting_validation`, `validated`, `rejected`, `failed`, `cancelled`), and
the latest finish (`completed_at`; `failed_at` for a failed job; `updated_at`
for a cancelled one) is at least 7 days ago. A publication of its jobs that
could still run (`pending`, `processing`, or `failed` with
`OWNING_SERVICE_UNAVAILABLE` or `REQUEST_IN_PROGRESS` and attempts left)
blocks until 72 hours after the finish and no longer after that (a hard cap);
since 7 days is longer than the cap, it no longer delays deletion (`due_at` is
the finish + greatest(7 days, 72 hours while blocked)). A blocked document is
not due, so it counts neither as due nor as overdue.

**Claim, then S3, then purge.** The OCR worker
(`OCR_SOURCE_DELETION_INTERVAL_SECONDS`, default 900) first claims the
document: under a row lock on it and its jobs the database checks again that
it is due and sets status `source_deleting`. From then the database refuses
(55000) a new OCR job on it, a failed -> queued retry of its jobs, setting
`legal_hold` and any other change to the document; ocr-api answers 410 (see
below). Only after the claim does the worker delete every S3 version and
delete marker whose key is exactly the document's stored `storage_key` and
confirm none remain; then it purges, which requires `source_deleting`. If S3
fails the document stays `source_deleting` and is listed first in the next
round (ocr-worker README, "Source deletion after 7 days"). Claimed
documents go least recently attempted first (`ocr.source_deletion_attempts`:
ids, counts and times, no runtime grant) and take at most half of a batch
while due documents wait. There is no unclaim: a claim that keeps failing
stays for an operator and keeps counting as overdue. A job insert takes the
document row `FOR SHARE` first, so it serializes with a claim in flight and is
refused once the document is `source_deleting`.

Accepted: a publication requested near the 72-hour cap may run its attempt
after the claim or the purge. ocr-api reads the source again for each attempt
and answers 410 `DOCUMENT_SOURCE_DELETED`, recording a terminal failure before
any owning-domain call, so nothing is published; a blanked validation would
fail the candidate check (`OCR_INVALID_CLINICAL_NOTE`) anyway.

**What the purge changes**, once, under a row lock on the document and its
jobs:

| Table | Columns | Value after |
|---|---|---|
| `ehr.documents` | `status`, `original_file_name`, `row_version` | `source_deleted`, `Source page deleted after 7 days`, + 1 (+ 1 more at the claim; no `ehr.record_versions` row for either: the audit rows `ocr.source.deletion_claimed` and the one below record them; earlier record versions keep the original file name) |
| `ocr.extractions` | `raw_text`, `structured_payload` | NULL, `{}` |
| `ocr.validations` | `validated_payload`, `accepted_fields`, `rejected_fields`, `corrections`, `reason` | `{}`, `{}`, `[]`, `[]`, `Content deleted after 7 days` |
| `ocr.patient_confirmations` | `reason`, `evidence_reference` | `Content deleted after 7 days`, NULL |
| `audit.events` | one row `ocr.source.deleted_after_7d` | workload actor, resource the document; details `jobCount`, `objectVersionsDeleted` (summed over the worker's rounds for the document), `extractionsBlanked`, `validationsBlanked`, `confirmationsBlanked`, `alreadyDeleted`, `secondsPastDue` |

Every other column stays (dispositions, target domains, versions, reviewers,
extraction provenance, confidence and content hash), as do `ocr.jobs`,
`ocr.job_events`, `ocr.outbox_events`, `ocr.publications`,
`ehr.ocr_import_provenance`, `ocr.page_usage`, `ocr.ai_usage` and every EHR
record. A purge of a document already `source_deleted` blanks only what still
holds content (a row added after the purge) and writes an audit row only then.

**Triggers.** `ocr.reject_immutable_change()` still refuses (55000) every
DELETE and UPDATE of `ocr.job_events`, `ocr.extractions`, `ocr.validations`,
`ocr.patient_confirmations` and `ehr.ocr_import_provenance`, except an UPDATE
of the middle three that changes only the columns above to exactly the values
above, made by the OCR functions' owner (inside the purge), on a row whose
document is already `source_deleted`. No session setting is consulted. A
`source_deleting` or `source_deleted` document changes only by the two exact
steps the OCR functions' owner makes (the claim from `uploaded` with no legal
hold, nothing else changed; the purge to `source_deleted` with the neutral
file name, nothing else changed), and an insert with either status is refused
(55000). `ocr.validate_job_write` refuses a job insert and any change to
`queued` or `processing` on such a document (0107 let failed -> queued pass
without the document check).

**Worker commands** (`hid_ocr_worker` only; 42501 for a subject without the
`ocr_worker` role):

| Command | Notes |
|---|---|
| `ocr.list_worker_source_deletions(limit 1-500)` returns `(document_id, facility_id, storage_bucket, storage_key, due_seconds)` | `source_deleting` documents first (least recently attempted first, at most half the limit while due documents wait), then oldest due first. 22023 for a bad limit. |
| `ocr.worker_source_deletion_backlog()` returns `(due, overdue)` | Due or claimed now; overdue = those due for more than 2 hours (7 days and 2 hours after the finish), plus `uploaded` documents with a job stuck in `extracted` for more than 24 hours or in `queued` or `processing` for more than 48 hours, not counting a job parked by the page allowance (counted, never deleted). |
| `ocr.claim_worker_source_deletion(document_id, correlation_id 8-128)` returns `(outcome, storage_bucket, storage_key)` | `claimed` (now `source_deleting`; audit `ocr.source.deletion_claimed`), `already_claimed`, `already_deleted` or `not_due` (nothing changed; bucket and key NULL); P0002, 22023. |
| `ocr.purge_worker_source_document(document_id, versions_deleted 0-100000, correlation_id 8-128)` returns `(outcome, extractions, validations, confirmations)` | `deleted`, `already_deleted` or `not_claimed` (not `source_deleting`; nothing changed); P0002 for an unknown document; 22023 for bad input. |

**Services.**
- ehr-api: `GET /api/v1/ehr/documents/:id/download` for a
  `source_deleting` or `source_deleted` document answers 410 `DOCUMENT_SOURCE_DELETED`, detail
  `Source page deleted after 7 days` (after the read check, so a caller
  without access still gets 403). The document list shows status
  `source_deleting` or `source_deleted`. The internal OCR source read
  (`GET /api/v1/ehr/internal/ocr/documents/:documentId/source`) still answers
  the metadata, with that status: ocr-api needs the document's
  patient to authorize reads of the job.
- ocr-api: each item of `GET /api/v1/ocr/jobs/:jobId/extractions` carries
  `contentDeleted` (true when the job's document is `source_deleting` or
  `source_deleted`; then `rawText` is `''`, `structuredPayload` `{}` and the
  reading empty). Creating a job on such a document, and retry, validation,
  patient confirmation and publication of its jobs, answer 410
  `DOCUMENT_SOURCE_DELETED`; a publication already claimed fails terminally
  with that code. `@hid/api-client` parses a `contentDeleted` extraction
  without text and still rejects an empty `rawText` on any other; the EHR app
  shows `Source page deleted after 7 days` instead of the page and `Content
  deleted after 7 days` instead of the review.

Under an owner that neither is a superuser nor bypasses row-level security
(release checklist P8) the worker commands see no document, as every OCR
worker command sees no job. 0112 has no down migration; the declaration is
signed separately. Suite:
`services/ehr-api/test/database/ocr-source-deletion.integration.sql`.

Expected owner attributes (release checklist P8; recorded 2026-11-12 from the
triage of the suites under a migration login that is neither a superuser nor
BYPASSRLS): the owner of the OCR tables and of their SECURITY DEFINER commands
(one role for `ocr.jobs`, `ocr.validations` and `ocr.job_events`) bypasses
row-level security, as every OCR write needs (`ocr.job_events` has no INSERT
policy, so a non-bypass owner refuses every job insert and status change); the
owner of the outreach tables (`outreach.campaign_members`) does not (0110 fixed
the campaign check for that owner). These are expected, not verified; the owner
confirms them on production with this read-only query (also in the sealed QA
tenant migration's pre-sign header):
`select c.oid::regclass, c.relowner::regrole, r.rolsuper, r.rolbypassrls from pg_class c join pg_roles r on r.oid = c.relowner where c.oid in ('ocr.jobs'::regclass, 'ocr.validations'::regclass, 'ocr.job_events'::regclass, 'outreach.campaign_members'::regclass);`.
The suites treat that owner, the
migration login, as not a runtime role whatever its name, and
`ocr-source-deletion` runs the cases that need an owner who sees the source
document only when it does.

## 42. Records processing: publishing a reading as a draft (0113)

Owner decision (D-Eminence, 2026-11-11), verbatim: "Option B: allow drafts,
but only for staff given a dedicated "records processing" permission for that
patient. Never through shares or PINs. The draft stays a draft until a
clinician signs it. This needs database change 0113 and a little more work.
but the staff permission should cover publish to patient profile/health ID".

Dated note, 2026-11-11, amending the owner decisions recorded in 0104 D7 and
0108 D-b (both migrations are applied and unchanged; 0113's header carries the
same note): publishing into the chart still needs the publisher's own
direct-care write grant, and the cover (sections 32.1 and 36: approval, Access
PIN, any share) still never publishes. The one exception: the holder of the
patient's dedicated records-processing grant may publish any reading as a
DRAFT note. "Patient profile/health ID" is read as the patient's record: an EHR
clinical-note reading is published as it is; a Lab, medication or
`DOCUMENT_ONLY` reading becomes a draft note of the same kind in the same
encounter, built from the reviewed fields only (ocr-api
`paperRecordDraftNote`), titled "Lab results", "Medicines" or "Document" (EHR
shows "From a paper record (Migrate): Lab results"). Structured Lab and
Pharmacy records (Lab imported evidence, Pharmacy imported medications) still
need direct care: under the grant they are never written, and the publication's
`targetResourceType` is `clinical-note`. A clinician signs the draft later.

**The database keeps it a draft (0113 D4).** Under `healthcare-operations` the
API is not the only check: `ehr.records_processing_draft_guard()` (BEFORE
INSERT, UPDATE and DELETE on `ehr.encounters`, `ehr.clinical_notes` and
`ehr.clinical_note_revisions`) refuses with 42501
`RECORDS_PROCESSING_DRAFT_ONLY` every update and delete, and every insert but
the "Imported paper records" encounter, a draft note in it and that note's
first revision, for a patient for whom the session's dedicated grant is named.
The draft must be inserted unsigned, at revision 1, with the paper-record note
type and title prefix.

**One route per publication (0113 D5).** `ocr.publications.publication_basis`
(`direct_care` or `records_processing_grant`; NULL before 0113, read as direct
care) is written by the request and never changed. Every execution attempt is
authorized on that basis alone: a Lab or medicine reading requested under the
grant is retried as the same draft note, never as Lab or Pharmacy evidence,
and one requested under direct care is never retried as a draft note (403
`OCR_PUBLISH_NEEDS_DIRECT_CARE` when direct care is gone). The draft note of a
Lab reading writes each date as written on the paper; a document-only reading
too long for a note (100,000 characters) is refused at validation.
A `healthcare-operations` write grant that the check does not name (for
example one imported from legacy identity) writes nothing. Under any other
purpose the guard does nothing.

**The dedicated grant.** `identity.records_processing_write_grant(patient,
subject, membership, facility)` returns its id or NULL (SECURITY DEFINER, for
`hid_ocr_runtime` and `hid_ehr_runtime` only). It is the grant the patient's
approval of a records-processing access request writes (0104 D2-D4, 0072):
purpose `healthcare-operations`, scope `write_records`, active, at most 24
hours, this membership and facility and the live account, `source_system`
`hid`, not break-glass, not held, no authorization method, granted by the
patient; its request approved by the patient, `healthcare-operations`,
`write_records`, 5-1440 minutes. Still refused (0104 D8): a patient under 18 or
with no date of birth (Africa/Lagos), a membership without `ocr.job.write`,
`healthcare-operations` or `direct-care` inactive, a deny directive for writing
under records processing or direct care. Only the session's own subject,
membership and facility may be asked about. A share has no request, a PIN grant
is direct care with an authorization method, and a read-only approval writes a
`read_records` grant, so none of them is ever named.

**OCR API** (`POST /api/v1/ocr/validations/:validationId/publications`, the
request and each attempt):

1. Steps 1-3 of section 39 under `direct-care`, as before (with direct-care
   write, every target publishes as before; a visit named in the reading is
   used; a reading with no visit goes to the imported paper records, still
   `direct-care`).
2. Otherwise the check above is asked about the job's patient (the source's,
   or the confirmed patient's when the source is hidden under direct care). With
   a grant, the source is read again under `healthcare-operations` and must be
   that patient's; then an EHR reading is published as a draft (any other
   target: 403 `OCR_PUBLISH_NEEDS_DIRECT_CARE`). EHR is called under
   `healthcare-operations`, without `encounterId`, with `confirmedBy`.
3. Otherwise 403 `OCR_PUBLISH_NEEDS_DIRECT_CARE` (job readable) or 404
   `OCR_JOB_NOT_FOUND`, as section 39.

The same person may confirm the patient and publish. `ocr.publication.request`,
`.succeed` and `.fail` carry, ids only: `basis` (`records_processing_grant` or
`direct_care`), `grantId` (the dedicated grant), `confirmedBy` and
`publishedBy` (account ids).

**EHR API** (`POST /api/v1/ehr/internal/ocr/patients/:patientId/clinical-notes`):
now also takes `X-Purpose-Of-Use: healthcare-operations`; `encounterId` is
optional; `confirmedBy` (uuid) is optional. Under `healthcare-operations` it
checks the dedicated grant again in its transaction (403
`OCR_PUBLISH_NEEDS_DIRECT_CARE` without it, nothing written; 400
`OCR_DRAFT_ENCOUNTER_NOT_CHOSEN` if a visit is named). Without `encounterId`
(either purpose) the note goes to the patient's one "Imported paper records"
encounter at the facility, found or created by
`ehr.imported_paper_records_encounter(patient)`: `encounter_type` `other`,
`status` `completed`, `started_at` = `ended_at` = creation time,
`chief_complaint` "Imported paper records (Migrate)", the new column
`imported_paper_records` true (unique per patient and facility, a partial unique
index; INSERT ... ON CONFLICT DO NOTHING then SELECT, so concurrent publishers
share one row; the flag cannot be changed after insert). The note is a
`draft`, note type "From a paper record (Migrate)", title "From a paper record
(Migrate): " + the reading's title, with `ehr.ocr_import_provenance` linking
the OCR job, as before. The audit `ehr.note.import-ocr` names `basis`,
`grantId`, `confirmedBy`, `publishedBy` and `importedPaperRecords`. Signing is
unchanged: `PATCH .../encounters/:encounterId/clinical-notes/:noteId` is
`direct-care` only.

**What the patient sees.** The "Imported paper records" encounter is hidden
from every patient-self read until it holds a signed or amended note: the
patient-self row-level security policy on `ehr.encounters`
(`encounters_patient_self_read`, through
`ehr.imported_paper_records_signed`), and the patient record summary
(`GET /api/v1/ehr/me/records`) and patient chat evidence filter it
too. Drafts stay hidden as before. Staff encounter reads carry
`importedPaperRecords: true` so staff screens can label it; the patient's
record summary and chat evidence carry the same field and the title "Imported
paper records (Migrate)".

**Website (not in place).** Migrate's publish step must stop requiring a visit
under records processing and explain that the reading lands as a draft for a
clinician to sign; patient and staff record views should label the encounter
by `importedPaperRecords`.

## 43. Sign-up, setup wizard and registration desk fields (0114)

Migration 0114 (`services/ehr-api/database/migrations/0114_collect_signup_fields.sql`), unsigned.

Owner decisions: "don't remove them instead we need to collect those information" and
"allow trading name, all fields required". Every field below is required **on the website**,
which must always send it. For the release step (43.0) the API accepts a sign-up or desk request
that carries **none** of the new fields, and refuses one that carries only **some** of them
(400 `VALIDATION_FAILED`, with `errors[].field`). A follow-up release makes them required in the
API too. These stay
**not collected** until the document bucket and its virus scanner exist: operating licence,
CAC certificate, proof of address, and the facility logo. Hide them; do not grey them out (D5).
Sending any of them (for example `logo`) is refused as an unknown field.

All existing request validation stays the same: `whitelist` and `forbidNonWhitelisted`, so an
unknown field gets 400 `VALIDATION_FAILED`.

### 43.0. Release order (important)

Today's backend refuses unknown fields (`forbidNonWhitelisted`), so the website cannot send
the new fields before this backend is live. This backend therefore accepts both bodies: the old
one (none of the new fields) and the new one (all of them). A partial set is refused. Release in
three steps:

1. This backend (0114 and Identity). The live website keeps working unchanged.
2. The website that always sends every new field (sign-up, setup wizard, every desk screen).
3. A small follow-up backend release that makes the fields required in the API.

Every screen that posts to `POST /api/v1/identity/nin/resolve` must send the desk fields in
section 43.3 before step 3, including the pharmacy `newHealthId.tsx`, the classic Registration
screen and hid-system `apps/web/src/lib/patientRegistrationApi.ts`.

### 43.1. Shared shape: `FacilityProfile`

This object is used by facility sign-up (`facilityProfile`) and by the setup wizard's save.

| Field | Type | Rule |
|---|---|---|
| `tradingName` | string | Trimmed, 2-200 characters. The name people use. The CAC legal name is kept as QoreID reads it (D1). |
| `ownership` | string | One of `public`, `private`, `faith_based`, `ngo` |
| `careLevel` | string | One of `primary`, `secondary`, `tertiary` |
| `addressLine` | string | Trimmed, 5-300 characters. The site address. It is not shown in the public directory, which keeps the CAC address (D2). |
| `city` | string | Trimmed, 2-100 characters |
| `stateCode` | string | One of the 37 codes in section 43.5 |
| `lga` | string | Trimmed, 2-100 characters. Free text until the official list is loaded (D6). |
| `gpsLatitude` | number | 4 to 14, at most 6 decimal places |
| `gpsLongitude` | number | 2.5 to 15, at most 6 decimal places |
| `phone` | string | E.164 (`+` and 8-15 digits). Spaces, dots, dashes and brackets are ignored. A Nigerian local number (`0` and 10 digits) is read as `+234…`. |
| `email` | string | A valid email, at most 254 characters. It is lower-cased and trimmed. |
| `bedCount` | integer | 0 to 100000 |
| `operatingHours` | string | Trimmed, 2-200 characters, for example `Mon-Sun 24 hours` |
| `emergency24h` | boolean | |
| `departments` | string[] | 1-15 codes, no repeats, from section 43.6. Informational only: it creates no departments (D7). |
| `servicesOffered` | string | Trimmed, 2-2000 characters |
| `smohLicenceNumber` | string | Trimmed, 2-100 characters. The State Ministry of Health licence number. |
| `hasRegistryId` | boolean | |
| `registryId` | string or null | 2-100 characters **exactly when** `hasRegistryId` is true. Must be `null` or left out when it is false. |
| `hasNhiaAccreditation` | boolean | |
| `nhiaAccreditationNumber` | string or null | 2-100 characters **exactly when** `hasNhiaAccreditation` is true. Must be `null` or left out when it is false. |
| `medicalDirectorName` | string | Trimmed, 2-200 characters |
| `medicalDirectorMdcn` | string | It is upper-cased with spaces collapsed, then must match `^[A-Z0-9][A-Z0-9/. -]{1,98}[A-Z0-9]$` (the staff-licence format). Example: `MDCN/12345`. |
| `expectedStaff` | integer | 1 to 100000 |
| `migratingRecords` | boolean | "Will you bring records from an older system?" |
| `needsInteroperability` | boolean | "Do you need to exchange records with other systems?" |

### 43.2. Facility sign-up: `POST /api/v1/identity/provider-enrollments` (start)

The existing body gains three fields, sent together (all or none, see 43.0):

```json
{
  "productCode": "ehr", "organizationType": "hospital", "cacRegistrationNumber": "RC1234567",
  "administratorName": "…", "administratorEmail": "…",
  "turnstileAction": "provider-enrollment", "turnstileToken": "…",

  "administratorRole": "owner",
  "administratorPhone": "+2348098765432",
  "facilityProfile": { …FacilityProfile… }
}
```

| Field | Rule |
|---|---|
| `administratorRole` | One of `owner`, `medical_director`, `administrator`, `other_authorised_representative` |
| `administratorPhone` | Same phone rule as `FacilityProfile.phone`. It is stored encrypted (personal data, D4) and is never returned. |
| `facilityProfile` | The object in section 43.1 |

The response is unchanged. The profile is stored with the emailed code that this request sends.
When the application is activated (self-service activation, or a platform administrator's
approval), the profile sent with the confirmed code is copied to the facility.

New refusal: **400 `FACILITY_PROFILE_INVALID`** ("Check the facility details and try again").
The database refused the profile; this should not happen when the DTO rules above are followed.
**503 `COLLECTED_FIELDS_UNAVAILABLE`** means the server's encryption key is missing. Nothing is
written or charged.

Suggested website mapping: "Role at facility" is `administratorRole` and "Your phone" is
`administratorPhone`. If the role is Medical Director, the website may prefill
`medicalDirectorName`.

### 43.3. Staff patient registration: `POST /api/v1/identity/nin/resolve`

The existing body (`nin`, `firstName`, `lastName`, `dateOfBirth`, `gender?`, `purpose`) gains
these fields, sent together (all or none, see 43.0; `existingHealthId` follows its own rule):

| Field | Type | Rule |
|---|---|---|
| `phone` | string | Same phone rule as in section 43.1 |
| `addressLine` | string | Trimmed, 5-300 characters |
| `city` | string | Trimmed, 2-100 characters |
| `stateCode` | string | One of the 37 codes in section 43.5 |
| `lga` | string | Trimmed, 2-100 characters |
| `hasExistingHealthId` | boolean | "Does the patient already have a Health ID?" (D13) |
| `existingHealthId` | string or null | **Exactly when** `hasExistingHealthId` is true: `HID-` and 6-32 of `A-H J-N P-Z 2-9`. Trimmed and upper-cased before the check, so `hid-abc234` is accepted. Must be `null` or left out when false. |

Not collected: allergies (D11, left to clinical records) and "provisional local identity" (D12, off).
Sending `allergies` is refused as an unknown field.

The phone and address are stored encrypted with the registration case. When the case resolves to
a patient (an existing NIN match, an approved new patient, or a linked existing patient), they
are copied as a **facility-held, unverified** contact at the same moment. They are never used
for sign-in or recovery and are never returned in plain text.

Deletion rule (NDPA): this data is never changed and never deleted, except by **erasure**: the
encrypted phone and address, their key version and the stated Health ID are set to null and the
erasure time and reason are recorded. Erasure happens for every facility's copy when the
patient's account deletion completes (0096), and on an NDPA erasure request, which Health ID
support has run through the database owner (`identity.erase_patient_facility_contacts`). The
same erasure removes the patient's Health ID from any other person's case that stated it (for
example by a typo); that person's own phone and address stay. A case that never became a
patient (rejected, cancelled or never reviewed) is erased by case on an NDPA erasure request
(`identity.erase_registration_case_contact`, run through the database owner). Both erasures
refuse to run, rather than erase nothing, if they are not run as the owner of the contact
tables.

The Idempotency-Key is bound to all of these fields. A retry with a different phone, address or
stated Health ID under the same key is refused (409 `IDEMPOTENCY_KEY_REUSED`).

Stated Health ID (D13). It is a hint only. It never adds a review candidate, never shows
staff a patient they could not otherwise see, and never bypasses the name and date-of-birth
matching (a patient-lookup by Health ID needs the patient's consent; this route does not).
- If the patient it names is already a review candidate (by name and date of birth against the
  verified NIN details), that candidate gains the reason `stated_hid`. Nothing else changes.
- If the NIN matches a patient, the NIN match wins.
- Otherwise it is noted internally as `no_match`. Staff are never told whether the Health ID
  exists.
- link-existing refuses (409 `PATIENT_NOT_A_REVIEW_CANDIDATE`) a candidate whose only reason is
  `stated_hid`.

Response (`RegistrationCaseResult`) gains one field:

```json
{ "caseId": "…", "status": "…", "version": 1, "candidateCount": 1,
  "contactRecorded": true, "patient": { "patientId": "…", "hid": "HID-…" } }
```

`contactRecorded` is false when the request carried no desk fields (43.0) or the contact has
been erased.

The same `contactRecorded` field appears on `GET /api/v1/identity/registration-cases/:id`,
approve-new and link-existing. No phone or address is ever returned.

### 43.4. Setup wizard and facility profile (after activation)

Both routes need a staff session at the `X-Facility-ID` facility with `workforce.manage` (the
facility administrator), plus the usual CSRF header and `X-Purpose-Of-Use: healthcare-operations`.
Only **self-service** facilities can use them. Governed, legacy and sealed demo facilities are
refused.

### `GET /api/v1/identity/facility-profile`

200, with header `ETag: "<version>"`:

```json
{
  "facility": { "id": "uuid", "name": "Name as Health ID has it (CAC)", "reviewState": "pending|reviewed|…" },
  "version": 0,
  "profile": null
}
```

When the facility has a profile, `version` is at least 1 and `profile` is:

```json
{ …every FacilityProfile field…,
  "source": "self_service_signup" | "facility_administrator",
  "submitterRole": "owner" | "medical_director" | "administrator" | "other_authorised_representative" | null,
  "submitterPhoneOnRecord": true,
  "updatedAt": "2026-11-11T10:00:00.000Z",
  "version": 3 }
```

`registryId` and `nhiaAccreditationNumber` are `null` when the matching yes/no is false.
The applicant's phone is never returned; only `submitterPhoneOnRecord` says it was given.

### `POST /api/v1/identity/facility-profile` (save; POST because the API's CORS allows GET and POST only)

Headers:
- `If-Match: "<version>"`: the `version` from the GET. Use `"0"` for a facility with no profile
  yet. `W/"3"`, `"3"` and `3` are all accepted.
- `Idempotency-Key`: 16-128 URL-safe characters (`[A-Za-z0-9][A-Za-z0-9._:-]{15,127}`). Use a
  new key for each save the user makes.

Body: a `FacilityProfile` (section 43.1), with every field required.

200, with header `ETag: "<new version>"`:

```json
{ "facilityId": "uuid", "version": 4, "changedFields": ["phone", "tradingName"], "replayed": false }
```

`changedFields` lists API field names (sorted by their database column names), never values.
A save with no changes answers the same version and `changedFields: []`. Replaying the same key
with the same body answers the first answer with `replayed: true`.

Refusals:

| Status | code | When |
|---|---|---|
| 400 | `VALIDATION_FAILED` | A field is missing or invalid (DTO) |
| 400 | `FACILITY_PROFILE_INVALID` | The database refused the profile |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | The Idempotency-Key header is missing or malformed |
| 428 | `IF_MATCH_REQUIRED` | If-Match is missing or not a whole number of 0 or more |
| 412 | `VERSION_CONFLICT` | Someone saved first. Reload, then save again. |
| 409 | `IDEMPOTENCY_KEY_REUSED` | The same key was used with a different body |
| 409 | `FACILITY_PROFILE_SEALED` | A sealed demo facility (D9) |
| 403 | `STAFF_MANAGEMENT_NOT_AVAILABLE` | Not a self-service facility. Health ID support keeps its details. |
| 403 | `PERMISSION_DENIED` | Not the facility administrator |
| 503 | `FACILITY_PROFILE_UNAVAILABLE` | Anything else |

The GET uses the same 403 and 503 codes.

The setup wizard and the review step should load from GET, show the real values, and save with
POST. `FacilityProfile.tsx` can show the GET answer.

### 43.5. State codes (ISO 3166-2:NG), as `identity.nigeria_states` holds them

AB Abia, AD Adamawa, AK Akwa Ibom, AN Anambra, BA Bauchi, BY Bayelsa, BE Benue, BO Borno,
CR Cross River, DE Delta, EB Ebonyi, ED Edo, EK Ekiti, EN Enugu, FC Federal Capital Territory,
GO Gombe, IM Imo, JI Jigawa, KD Kaduna, KN Kano, KT Katsina, KE Kebbi, KO Kogi, KW Kwara,
LA Lagos, NA Nasarawa, NI Niger, OG Ogun, ON Ondo, OS Osun, OY Oyo, PL Plateau, RI Rivers,
SO Sokoto, TA Taraba, YO Yobe, ZA Zamfara.

The website's facility list says "FCT". Show "Federal Capital Territory (FCT)" and send `FC`.

### 43.6. Department codes

`general_outpatient`, `emergency`, `inpatient`, `laboratory`, `pharmacy`, `maternity`,
`pediatrics`, `radiology`, `dental`, `physiotherapy`, `dialysis`, `oncology`, `cardiology`,
`icu`, `theatre`.

### 43.7. Not in this backend change

- The admin console's application list does not show the new fields yet. The admin dashboard
  belongs to other agents; ask the coordinator.
- The current-staff-context `facility` object does not include the profile. Use
  `GET /identity/facility-profile`.
- The QoreID state, LGA, city and company email are not captured for pre-fill yet (plan A.5).

## 48. Outreach screening (0118, provisional)

Migration 0118 (`0118_outreach_screening.sql`; owner request of 2026-11-13, for the medical outreach
of 14 November 2026; the number is a placeholder) adds a screening to each outreach registration,
an optional area on the registration, raises the outreach-group notes limit, and accepts a second
organiser terms version. Provisional: the shapes below were agreed with the website team and may
still be adjusted before the migration is signed.

### 48.1. Read a screening

`GET /api/v1/outreach/registration-cases/:caseId/screening` (permission `outreach.registration.read`)

- `200 { "screening": null, "offers": Offers }` when none was recorded.
- `200 { "screening": Screening, "offers": Offers }` with header `ETag: "<version>"` otherwise.
- `Offers` (since 0170; absent from an API before it): `{ "fields": [...], "sensitiveTests": [...] }`.
  `fields` lists the 0170 checks this API saves (48.7); a website draws their inputs and sends their keys
  only when listed, so an older or rolled-back API (which refuses unknown fields with 400) never gets them.
  `sensitiveTests` lists the sensitive tests on at the session facility (48.8) when the caller holds
  `outreach.sensitive-test.read`, and `[]` otherwise. The answer before the first save is `{ screening: null }`,
  so the keys of `screening` cannot show what the API supports; `offers` does.
- `404 OUTREACH_REGISTRATION_NOT_FOUND` when the session cannot see the registration.
- One audit row per read (`outreach.registration-screening.read`, resource the case id; ids only, no values).

### 48.2. Save a screening (the whole screening, replaced)

`PUT /api/v1/outreach/registration-cases/:caseId/screening` (permission `outreach.registration.write`)

Headers: `Idempotency-Key` (required, 16-128 URL-safe characters). `If-Match: "<version>"` is omitted
for the first save and required once a screening exists (send the version from the last read or save).

Body: every field optional and nullable; an omitted 0118 field is saved as `null` (the save replaces the
whole screening, so send every field you want kept). Unknown fields are refused. The 0170 checks (48.7) are
the exception: an omitted 0170 key keeps its stored value and an explicit `null` clears it, so a page or an
offline save from before 0170 (which sends whole bodies without those keys) never erases a value a newer
device saved. The idempotency digest covers the 0118 fields and only the 0170 keys a body gives, so a body
without them keeps the digest it had before 0170 (a retry from before the release replays instead of answering
`409 IDEMPOTENCY_CONFLICT`).

| Field | Type | Rule |
|---|---|---|
| `bpSystolic`, `bpDiastolic` | integer | both or neither; systolic 50-300, diastolic 20-200 and lower than systolic (mmHg) |
| `pulseBpm` | integer | 20-250 |
| `temperatureC` | number, 1 decimal | 30.0-45.0 |
| `weightKg` | number, 1 decimal | 0.5-400 |
| `heightCm` | integer | 30-250 |
| `glucoseValue` | number, 1 decimal | 1.0-40.0 in mmol/L, 18-720 in mg/dL; needs `glucoseUnit` and `glucoseTiming` |
| `glucoseUnit` | `'mmol/L'` \| `'mg/dL'` | with a value only |
| `glucoseTiming` | `'fasting'` \| `'random'` | with a value only |
| `malariaRdt` | `'positive'` \| `'negative'` \| `'not_done'` | |
| `hearingLeft`, `hearingRight` | `'pass'` \| `'refer'` \| `'not_done'` | |
| `mainComplaint` | string | up to 200 (trimmed; empty is null) |
| `seenByClinician` | boolean | |
| `clinicianName` | string | up to 100 (name or role) |
| `outcome` | string | up to 500 (outcome or advice) |
| `medicinesGiven` | array of `{ name, dose? }` | up to 10; name 1-100, dose up to 200; null or omitted is `[]` |
| `referred` | boolean | |
| `referredTo` | string | up to 200; only with `referred: true` |

Answers: `201` for the first save, `200` for an update; body `{ "screening": Screening }` and
header `ETag: "<version>"`. The first save is version 1; each update is the next version. A retry with
the same `Idempotency-Key` and the same body answers `200` with the current screening (only the last
save's key is kept); the same key with another body is `409 IDEMPOTENCY_CONFLICT`.

`Screening`: every body field (null when absent; `medicinesGiven` `[]` when none, each item
`{ name, dose: string | null }`) plus `caseId`, `version`, `recordedAt`, `recordedByMembershipId`
(the first recording) and `updatedAt`.

Refusals (problem+json, `code`):

| Status | Code | When |
|---|---|---|
| 400 | `VALIDATION_FAILED` | wrong type or shape, too long, unknown field or value, more than 10 medicines, more than 1 decimal |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | no or malformed `Idempotency-Key` |
| 404 | `OUTREACH_REGISTRATION_NOT_FOUND` | the registration is not visible to the session |
| 409 | `OUTREACH_SCREENING_EXISTS` | no `If-Match`, but a screening exists (reload it and save over it) |
| 409 | `IDEMPOTENCY_CONFLICT` | the key was used for another body |
| 409 | `OUTREACH_REGISTRATION_REDACTED` | the registration was redacted |
| 412 | `VERSION_CONFLICT` | `If-Match` is not the current version (or no screening exists yet) |
| 422 | `OUTREACH_SCREENING_OUT_OF_RANGE` | a value outside its range; `detail` names it in plain words, e.g. "Check the blood pressure: systolic must be 50–300 mmHg." |
| 422 | `OUTREACH_SCREENING_INCOMPLETE` | a part that means nothing alone: one blood pressure number without the other; a glucose value without its unit or a unit without a value (a timing without a value or meter limit, unless a meter limit is kept); `referredTo` with `referred: false`; since 0170: a value with its meter limit (haemoglobin, blood sugar, cholesterol), a cholesterol value without its unit or a unit without a value or limit. Since the owner's decision of 2026-12-17 (no field left empty stops a save) a blood sugar value saves without its timing, a meter limit without its timing or unit, and `referredTo` while `referred` is unanswered (`null`); the website preselects mmol/L, so a value always has a unit |
| 428 | `IF_MATCH_REQUIRED` | `If-Match` present but not a positive version |

The service checks ranges and pairs before writing; the database checks them again (its check
violations answer 422 `OUTREACH_SCREENING_OUT_OF_RANGE`). One audit row per save
(`outreach.registration-screening.recorded`, ids only). The API's CORS now allows `PUT` and exposes `ETag`.

### 48.3. Who can see a screening, and redaction

A screening row follows its registration's row-level security: a staff session with
`outreach.registration.read` / `.write` at the registration's facility, and only for a registration
that session can see (a campaign's registrations to its members only, 0045). There is no delete
route. When a registration is redacted (the retention sweep or support), its screening is deleted
in the same transaction and its `area` is cleared.

### 48.4. Registration changes

- `POST /api/v1/outreach/registration-cases` takes an optional `area` (area, town or LGA; up to 100
  characters; trimmed, inner spaces collapsed, empty treated as not given). It is set only at
  registration and never changed.
- `GET /api/v1/outreach/registration-cases/:caseId`, the list, and the create and link answers include
  `area` (`null` if none) and `hasScreening` (whether a screening the session can see exists).
- Outreach-group notes (`operationalNotes`) may be up to 1000 characters (was 280); the refusal is
  still 422 `OUTREACH_NOTES_TOO_LONG`.
- An area the database refuses (its length counted as Postgres does, which can differ from the
  request check for variation selectors) answers 422 `OUTREACH_AREA_INVALID`. NUL characters are
  removed from the area and the screening's text fields.

### 48.5. Organiser terms and the registration notice

- The organiser activation and "Start an outreach group" bodies accept `termsVersion` `'2026-11-01'`
  or `'2026-11-14'` (the live website sends 2026-11-01 until the new terms ship). The availability
  answer (`GET identity/outreach-organisers/availability`) stays `'2026-11-01'` in this release: the
  live website compares it with its own version and would lock sign-up behind a reload screen on a
  mismatch. It moves to `'2026-11-14'` only in a later release, after the website with that text is live.
- The registration notice version is not pinned (only its form is checked), so
  `outreach-notice-2026-11-14` needs no backend change.

### 48.6. Client

`@hid/api-client`'s `OutreachApiClient` has `getRegistrationScreening(caseId, context)` and
`saveRegistrationScreening(caseId, input, expectedVersion | undefined, context, idempotencyKey)`
(types `SaveOutreachRegistrationScreening`, `OutreachRegistrationScreening`), and
`OutreachRegistrationCase` has `area` and `hasScreening` (optional in the client type, as a backend before 0118 omits them).

### 48.7. More routine checks (0170)

Migration 0170 (`0170_outreach_more_health_checks.sql`, booked as 0222; owner decisions of 2026-12-17, entry ranges from the
clinical lead's review of the same day) adds optional columns to `outreach.registration_screenings`. They are
ordinary health data: read, saved, kept offline and exported like 0118's checks, by the same roles. The
database keeps entry ranges only (typo guards). The website's FLAG ("a clinician should see them before they
leave") and REFER TODAY prompts are computed from the age and sex of the registration and are never saved (a
blood sugar meter's LO or HI, and a haemoglobin meter's LO, are REFER TODAY, for the clinical lead to confirm).

| Field | Type | Rule |
|---|---|---|
| `respiratoryRate` | integer | 4-100 breaths a minute, counted for a full minute |
| `spo2Percent` | integer | 50-100 %, at rest on room air |
| `haemoglobinGDl` | number, 1 decimal | 2.0-25.0 g/dL; never with `haemoglobinMeterLimit` |
| `haemoglobinMeterLimit` | `'below'` \| `'above'` | the meter showed LO or HI instead of a number |
| `pcvPercent` | integer | 6-75 % (recorded as measured; never converted from or to haemoglobin) |
| `urineProtein`, `urineGlucose` | `'negative'` \| `'trace'` \| `'plus1'` \| `'plus2'` \| `'plus3'` \| `'plus4'` \| `'not_done'` | urine dipstick, 1+ to 4+ as plus1-plus4 |
| `cholesterolValue` | number, 1 decimal | with `cholesterolUnit`: 1.0-20.0 mmol/L or 39-770 mg/dL; never with `cholesterolMeterLimit` |
| `cholesterolUnit` | `'mmol/L'` \| `'mg/dL'` | with a value; optional with a meter limit |
| `cholesterolMeterLimit` | `'below'` \| `'above'` | the meter showed LO or HI |
| `glucoseMeterLimit` | `'below'` \| `'above'` | 0118's blood sugar meter showed LO or HI: never with `glucoseValue`; `glucoseTiming` and `glucoseUnit` optional |

An omitted 0170 key keeps its stored value (48.2). Keys that belong together are saved together: when a body
gives any of `haemoglobinGDl`/`haemoglobinMeterLimit`, or any of `cholesterolValue`/`cholesterolUnit`/
`cholesterolMeterLimit`, that group is taken from the body (its other keys `null` when omitted); when it gives
none, the stored group stays. `glucoseMeterLimit` belongs with 0118's blood sugar: omitted, a stored limit stays
while the body gives no blood sugar value (an older page re-saving the person as loaded, with or without the
timing), and a value clears it. The ranges answer 422 `OUTREACH_SCREENING_OUT_OF_RANGE` with plain words
(for example "Check the breathing rate: it must be 4–100 breaths a minute."); the pairs 422
`OUTREACH_SCREENING_INCOMPLETE`. The database checks the same (0118's blood sugar check is replaced by one that
also admits a meter limit and a value without its timing, and 0118's referral check by one that admits
`referred_to` unless `referred` is false; every row the old checks admitted is admitted). `Screening` answers every 0170 field
(`null` when not recorded). The client has the keys on `SaveOutreachRegistrationScreening` and the answer, and
`OutreachScreeningOffers` on `OutreachRegistrationScreeningResult.offers` (optional: absent before 0170).

### 48.8. Sensitive test results (0171)

Migration 0171 (`0171_outreach_sensitive_tests.sql`, booked as 0223; owner decisions of 2026-12-17, the DPO's
approval "under those safeguards", the clinical lead's review "approve with changes" and sign-off "yes, with one
blocking condition") records HIV, hepatitis B surface antigen,
hepatitis C antibody and hepatitis A IgM rapid tests, the syphilis rapid test, the urine pregnancy test and the
haemoglobin genotype in their own table, one row per (registration, test), never in the screening. A screening
save never touches them and a save here never touches the screening.

**Who.** Permissions `outreach.sensitive-test.read` and `.write`, held by `clinician` and `nurse` (hospitals
and clinics) and `outreach_organiser` and `outreach_volunteer` (outreach groups; the owner's decision of
2026-12-17: "let any outreach groups can now with no tester expilicity requires"; no tester role). Open pull
request #351's 0174 refuses unless the volunteer holds exactly 0115's three codes: its precondition must accept
these two codes too (its author is changing it). Not held by the receptionist, administrators, `org_admin*` or
the doctor (nor by #351's community health worker unless #351 grants them). Rows are read and written at the registration's facility, for a registration the
session can see (a campaign's members only). Identity's Outreach authorization accepts the two codes; deploy
identity-api before outreach-api's routes.

**Every test on; the owner's OFF list.** Every test is on at every outreach group and hospital or clinic,
existing and newly signed up, with no switch-on step (owner decision of 2026-12-17, DPO signed: "Auto Switching
a test on for all groups signup, no separate switch on should ne required (DPO SIGNED)"; it supersedes the
earlier per-facility switch-on and its conditions). `outreach.sensitive_test_settings` is the owner's emergency
OFF list, one row per facility: `disabled_tests` (a subset of the seven tests), `reason` (1-500, required while
any test is off) and `changed_at`; no row means every test on, and 0171 creates no row. Only the owner, as the
schema owner, writes it (no runtime may read or write the table); no deploy is needed.
`outreach.sensitive_tests_enabled(facility)` answers outreach-api the seven tests minus that facility's list. While a
test is off, the follow-up of a result already stored for it cannot be recorded either, only on paper (48.8.1).

`GET /api/v1/outreach/registration-cases/:caseId/sensitive-tests` (permission `outreach.sensitive-test.read`):
`200 { "sensitiveTests": null, "offers": { "sensitiveTests": [...] } }` when none was recorded, else
`200 { "sensitiveTests": SensitiveTests, "offers": {...} }` with `ETag: "<set version>"`. `offers.sensitiveTests`
lists the tests on at the session facility, in the order hiv, hbsag, anti_hcv, anti_hav_igm, syphilis,
pregnancy, genotype. `Cache-Control: no-store`. One audit row (`outreach.registration-sensitive-tests.read`, ids
only). 404 `OUTREACH_REGISTRATION_NOT_FOUND` when the session cannot see the registration.

`PUT /api/v1/outreach/registration-cases/:caseId/sensitive-tests` (permission `outreach.sensitive-test.write`):
`Idempotency-Key` required; `If-Match: "<set version>"` omitted for the first save and required after it. Body
`{ "tests": [Entry, ...] }`, 1-7 entries, each test once; a stored test the body leaves out stays as it is
(results are never deleted; withdraw one by saving it as `not_done`). Each changed entry is written at the next
set version; an unchanged one is left alone. Answers `201` (first save) or `200` with
`{ "sensitiveTests": SensitiveTests }` and `ETag: "<set version>"`; a retry with the same key and body answers
`200` with the current set, the same key with another body `409 IDEMPOTENCY_CONFLICT`. One audit row
(`outreach.registration-sensitive-tests.recorded`, ids only) when anything was written.

`Entry`:

| Field | Type | Rule |
|---|---|---|
| `test` | `'hiv'` \| `'hbsag'` \| `'anti_hcv'` \| `'anti_hav_igm'` \| `'syphilis'` \| `'pregnancy'` \| `'genotype'` | |
| `result` | string | rapid tests: `non_reactive`, `reactive`, `invalid`, `not_done`; pregnancy: `positive`, `negative`, `invalid`, `not_done`; genotype: `AA`, `AS`, `AC`, `SS`, `SC`, `CC`, `invalid`, `not_done` |
| `consented` | boolean | optional (default `false`): this test's own consent answer; no result needs it, as the registration's consent covers the sensitive tests |
| `consentMethod` | `'self'` \| `'guardian'` | optional: who agreed |
| `guardianName` | string | 1-100, optional |
| `consentNoticeVersion` | string | optional: the website's sensitive-test notice version, `^[a-z0-9][a-z0-9.-]{2,63}$` |
| `hivPretestCounselled` | boolean | HIV only, optional; `null` for every other test |
| `repeatedAfterInvalid` | boolean | the result is a repeat with a new kit after an invalid one (default false) |
| `resultGivenInPerson`, `posttestCounselled` | boolean | optional: the follow-up of a `reactive` or `positive` result (the website asks for them) |
| `referredTo` | string | 1-200, optional: where a `reactive` or `positive` result was referred (the website asks for it) |
| `testerName` | string | 1-100, optional: who did the test |
| `counsellorName` | string | "Tested and counselled by": 1-100 (trimmed; may be the tester), optional for every test |
| `testerTrained` | boolean | a tick that they are trained to test and counsel for this test: optional, never required; default `false` |

Only `test` and `result` are required: nothing a person leaves empty stops a save (the owner's decision of
2026-12-17, verbatim: "Just make sure no field is required not to be able to summit. Cause multiple people can be
imputing things on the same simultaneously or after the other. They should be able to save at any point"). The
website still asks for the consent, the counselling, the tester and a reactive or positive result's follow-up and
gives the advice, and never blocks on them. Trained-tester status is not enforced in the app: the owner decided on
2026-12-17 ("Remember "trained tester" rule should not be enforce. Not trained tester required cause they are all
with our own verification methods") that the organisation verifies its testers itself; the clinical lead had asked
for `counsellorName` and the `testerTrained` tick on every HIV, syphilis, HBsAg and anti-HCV result (sign-off of
2026-12-17). The registration's consent covers the sensitive tests: the owner decided on 2026-12-17 ("Remove the
consent tick, the age tick box at the registration covers it"), replacing the per-test consent tick the DPO had
approved; the DPO is being told. Under 18 (the age of consent, confirmed by the clinical lead) the website still
asks for a parent's or legal guardian's consent (`consentMethod: 'guardian'`, no "mature minor" exception); the
API does not hold that age. A pregnancy test is refused only for a registration recorded as male (a
registration's sex defaults to `unknown` and never changes, so `female`, `unknown` and `other` are allowed).

`SensitiveTests`: `{ caseId, version, tests: [...] }`, `version` the set version (the highest row's), `tests` in
the order above, each the entry's fields (`counsellorName` `null` when not given, `testerTrained` a boolean) plus `version` (the row's), `recordedAt`, `recordedByMembershipId` and
`updatedAt`, and `followUpNeeded` and `followUpMissing` (48.8.1).

Refusals (never with a result in them):

| Status | Code | When |
|---|---|---|
| 400 | `VALIDATION_FAILED` | wrong shape, unknown test, result or field, too long, no entries or more than 7 |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | no or malformed `Idempotency-Key` |
| 404 | `OUTREACH_REGISTRATION_NOT_FOUND` | the registration is not visible to the session |
| 409 | `OUTREACH_SENSITIVE_TEST_OFF` | a new or changed result for a test the owner switched off at the session facility (`details.test` names it); withdrawing a stored result as `not_done` is still allowed, and an entry identical to the stored result is skipped (nothing written), so re-sending it does not block the other tests in the body |
| 409 | `OUTREACH_SENSITIVE_TESTS_EXIST` | no `If-Match`, but results exist |
| 409 | `IDEMPOTENCY_CONFLICT` | the key was used for another body |
| 409 | `OUTREACH_REGISTRATION_REDACTED` | the registration was redacted |
| 412 | `VERSION_CONFLICT` | `If-Match` is not the current set version (or nothing exists yet) |
| 422 | `OUTREACH_SENSITIVE_TEST_RESULT_INVALID` | a result the test does not have (`details`: `{ test, field: 'result' }`) |
| 422 | `OUTREACH_SENSITIVE_TEST_INCOMPLETE` | HIV pre-test counselling on another test. `details` name the test and the field: `{ test, field: 'hivPretestCounselled' }`; a database check answers `{ field }` where one check is about one field (`testerName`, `counsellorName`, `guardianName`, `referredTo` for a blank or too-long text, `hivPretestCounselled`). Never a result. Nothing left empty answers this code |
| 422 | `OUTREACH_SENSITIVE_TESTS_DUPLICATE` | a test listed twice |
| 422 | `OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE` | a pregnancy test for a registration recorded as male |
| 423 | `OUTREACH_ORGANISER_SUSPENDED` | the outreach group is paused |
| 428 | `IF_MATCH_REQUIRED` | `If-Match` present but not a positive version |

The database checks every rule again (trigger `outreach.validate_registration_sensitive_tests`: 55000
`OUTREACH_SENSITIVE_TEST_OFF`, 23514 `OUTREACH_PREGNANCY_TEST_NOT_APPLICABLE`, the version rule; the
`registration_sensitive_tests_*` checks: each test's results, HIV-only pre-test counselling, the lengths and
shapes; no check requires a field a person may leave empty). There is no delete
route; the runtime holds no DELETE. When a registration is redacted (the retention sweep or support), its sensitive rows are deleted in the same
transaction. Never exported: the export audit (48.x) counts registrations only, and the website keeps these
results out of exports, slips, notes, the screening's readings, telemetry and the AI chat, and out of lists,
cards and queue panels (shown only when a registration is opened; at most "Sensitive results waiting to send: N",
with no values, as the clinical lead advised). The one list built from them, "Follow-up needed" (48.8.1), names no
test and no result. Offline: on the
Outreach site (volunteers' phones) the website saves a sensitive result on the device automatically when there is
no signal, in its own IndexedDB database apart from the checks queue (14 days at most, removed once sent and on
sign-out), and sends it later as an ordinary `PUT` with its `Idempotency-Key` and `If-Match`; on the hospital
EHR (shared desktops) they are online only. The API treats a late save like any other (409/412 on a clash).

Client: `getRegistrationSensitiveTests(caseId, context)` and `saveRegistrationSensitiveTests(caseId, tests,
expectedVersion | undefined, context, idempotencyKey)` (types `SaveOutreachSensitiveTest`, every field
but `test` and `result` optional, `OutreachRegistrationSensitiveTests`, `OutreachRegistrationSensitiveTestsResult`,
`OutreachSensitiveTestField`); `OutreachApiProblem.details`
carries a problem's plain-value `details` (`{ test, field }` above, `{ test }` on `OUTREACH_SENSITIVE_TEST_OFF`).

#### 48.8.1. Follow-up needed (no migration)

Nothing left empty stops a save (above), so a `reactive` or `positive` result can be stored before the person was
told, counselled or referred. Two reads show that it is unfinished, so that it is never forgotten. Both are worked
out from the stored rows on every read; nothing is stored for them and nothing blocks a save.

**The rule.** A stored result needs a follow-up when `result` is `reactive` or `positive` and any of these is not
recorded: `resultGivenInPerson` is not `true`, `posttestCounselled` is not `true`, `referredTo` is `null` (`false` and
`null` both count as missing). `non_reactive`, `negative`, `invalid`, `not_done` and every genotype result never need
one. Record the missing fields, or correct or withdraw a wrong result, with the same `PUT` as always, except as
follows.

**When the follow-up cannot be saved.** While the owner has a test switched off at the facility (`offers.sensitiveTests`
leaves it out), its follow-up cannot be recorded: a `PUT` that changes the entry is refused (409
`OUTREACH_SENSITIVE_TEST_OFF`), and the one change taken is withdrawing the result as `not_done`. The person stays on
the list, and their follow-up is kept on paper until the test is on again and it can be recorded. A paused outreach
group can read the list but save nothing (423 `OUTREACH_ORGANISER_SUSPENDED`), so it too keeps paper until it is
active again. Withdrawing is for a wrong result, never a way to clear the list: it would erase a true one, and the
person would be forgotten.

**On each entry.** Every entry of `SensitiveTests`, from `GET` and `PUT .../sensitive-tests`, also has:

| Field | Type | Rule |
|---|---|---|
| `followUpNeeded` | boolean | whether anything is missing |
| `followUpMissing` | array of `'resultGivenInPerson'` \| `'posttestCounselled'` \| `'referredTo'` | what is missing, in that order; `[]` when nothing is |

They are answered only: like `version` and `recordedAt`, a `PUT` body that carries them is refused as unknown fields
(400 `VALIDATION_FAILED`), so build a save from the entry fields above and never from a whole answered entry.

**The list.** `GET /api/v1/outreach/sensitive-follow-ups` (permission `outreach.sensitive-test.read`;
`Cache-Control: no-store`). Query, each optional:

- `campaignId` (uuid): only that campaign's people;
- `limit` (1-100, default 50): the page size;
- `before` (opaque): the previous page's `nextCursor`.

`200 { items, total, nextCursor? }`, longest waiting first, then by `caseId`:

| Field | Type | Meaning |
|---|---|---|
| `items[].caseId` | uuid | the registration; open its sensitive tests section from here |
| `items[].fullName` | string | |
| `items[].ageYears` | number \| null | |
| `items[].phone` | string \| null | |
| `items[].campaignId` | uuid \| null | |
| `items[].waitingSince` | ISO time | when the earliest of their unfinished results was first recorded (for one saved offline, when it reached Health ID; a later correction does not restart it) |
| `items[].missing` | array, as `followUpMissing` | everything any of their unfinished results misses, in the fixed order |
| `total` | number | everyone waiting that the query admits, not only this page |
| `nextCursor` | string | only when there are more; stop when it is absent |

```json
{
  "items": [
    {
      "caseId": "123e4567-e89b-42d3-a456-426614174004",
      "fullName": "Fictional Person",
      "ageYears": 31,
      "phone": "+2348000000001",
      "campaignId": "123e4567-e89b-42d3-a456-426614174006",
      "waitingSince": "2026-12-17T09:00:00.000Z",
      "missing": ["posttestCounselled", "referredTo"]
    }
  ],
  "total": 12,
  "nextCursor": "MTc5NzQ5ODAwMDAwMDAwMC4xMjNlNDU2Ny1lODliLTQyZDMtYTQ1Ni00MjY2MTQxNzQwMDQ"
}
```

There is one item per person, however many of their results are unfinished. An item never names the test or the
result, nor says how many there are: the list may be open on a phone in a crowd, and the person's own page shows the
detail to those who may read it. Row-level security decides who is listed: the session facility's registrations, a
campaign's only to its members, a registration in no campaign to everyone there who holds the code. A person leaves
the list by themselves once all three are recorded, the result is corrected or withdrawn, or the registration is
redacted; a test the owner has since switched off stays on it. A campaign the session cannot see lists nobody (`200`,
`total` 0), so a 404 always means that the API does not serve the list yet. Refusals: 400 `VALIDATION_FAILED` (a bad
`limit` or `campaignId`, an unknown parameter), 400 `OUTREACH_LIST_CURSOR_INVALID` (a cursor the API did not give),
503 `OUTREACH_FOLLOW_UPS_BUSY` ("Many people are opening this list right now. Try again in a moment."): each task of
the API runs two of these reads at a time, so that they never hold every database connection a save needs; the others
wait their turn, and one that has waited 8 seconds is answered this.
One audit row per read (`outreach.sensitive-follow-ups.read`, resource type `outreach-sensitive-follow-ups`, the
campaign asked for as the resource when given), with `{ campaignId }` only: never who was listed nor how many, since
the audit trail is open to people who may not read these results.

For the website:

1. Online only. Read the list only when it is opened or the person asks for it again, never on a timer or after each
   save, and leave trying again after a 503 to the person. Keep it in memory, and never store it on the phone (no
   IndexedDB, web storage or service worker cache) or put it in telemetry or an export.
2. Show "Follow-up not recorded" only inside the person's sensitive tests section and in this list. Never put it on a
   card or beside a name in the general registration list: there it would reveal that a result was reactive.
3. Hide the list when the caller lacks `outreach.sensitive-test.read` or the route answers 404 (an API before it).
4. When a follow-up is refused with 409 `OUTREACH_SENSITIVE_TEST_OFF` or 423 `OUTREACH_ORGANISER_SUSPENDED`, say that
   it is to be kept on paper for now and that the person stays on the list. Never suggest `not_done`, or any other
   result, as a way to take someone off it.

Client: `listSensitiveFollowUps(query, context)` (types `OutreachSensitiveFollowUpQuery`, `OutreachSensitiveFollowUp`,
`OutreachSensitiveFollowUpList`, `OutreachFollowUpField`); `followUpNeeded` and `followUpMissing` are optional on
`OutreachSensitiveTest`, as an API before the list omits them.

### 48.x Recording an export (no migration)

`POST /outreach/registration-cases/exports`, permission `outreach.registration.read`,
body `{ "format": "csv" | "pdf" | "docx" | "xlsx", "count": 0-100000, "campaignId"?: uuid }`,
answers 204. The website builds the CSV, PDF, Word or Excel file itself from the
list and case reads and then calls this once per export. It writes one audit row,
`outreach.registration.exported` (resource type `outreach-registration-export`,
the campaign as the resource when given), with `{ format, count, campaignId }` only,
never a registration's contents. A campaign that is not this facility's, or that the
session is not a member of (0045), answers 404 `OUTREACH_CAMPAIGN_NOT_FOUND`; a wrong
body answers 400 `VALIDATION_FAILED`.

### 48.y Paging the registration list (no migration)

`GET /outreach/registration-cases` takes optional query parameters:

- `campaignId` (uuid): only that campaign's registrations;
- `limit` (1-500, default 100): the page size;
- `before` (opaque): the `X-Next-Cursor` header of the previous page.

It answers the same array as before, newest first (`created_at`, then `id`), still only
registrations the session can see (the facility and campaign membership, 0045). When more
rows exist, the response carries `X-Next-Cursor` (exposed to the browser by CORS); pass it as
`before` for the next page, and stop when the header is absent. Without parameters the
answer is exactly as before: the newest 100. A cursor that is not one the API gave answers
400 `OUTREACH_LIST_CURSOR_INVALID`; a bad `limit` or `campaignId` answers 400
`VALIDATION_FAILED`. An export of a large outreach should page through the whole list.

NUL characters are removed from the name, phone, notes, area and guardian name on
registration create (Postgres text cannot hold them); nothing else about those values changes.

## 49. Outreach assisted Health ID (0119, provisional)

Migration 0119 (`0119_outreach_health_id.sql`; owner request of 2026-11-13; the number is a placeholder)
lets a volunteer or organiser at an outreach group create a Health ID for a person they registered, from
the registration's name and sex, once the person proves an email address with a 6-digit
code sent to it. The Health ID holds only the proven email: the registration's phone, typed by the
volunteer and never proven, is not stored on it (it would block the number's real owner from signing
up); the person adds a phone later in the app through the verified contact change. Provisional: the shapes below were agreed with the website team for the outreach of
14 November 2026 and may still be adjusted before the migration is signed. Codes go by email only; SMS
is not live. The registration itself is not changed (it stays `identity_resolution_pending`; 0115's rule G
stands); the link is kept in `identity.outreach_registration_health_ids`.

The account is created with no password (status `pending_reset`) and a verified email. **The person sets
a password later, in the Health ID app, with "Forgot password" by email.** No date of birth is stored.

Both routes: permission `outreach.registration.write`, the same session, Origin and CSRF checks as the
other registration writes, and a required `Idempotency-Key` (16-128 URL-safe characters). Problems are
problem JSON with `code` and a plain-words `detail`. Under-18s, registrations without a visible campaign
membership, and groups that are not outreach groups (or are sealed demo or QA tenants) are refused.

### 49.1. Send the code

`POST /api/v1/outreach/registration-cases/:caseId/health-id/start`

Body: `{ "channel": "email", "email": "ada@example.test" }` or `{ "channel": "sms" }`.

`202 { "channel": "email", "expiresAt": "<ISO>", "destinationHint": "a***@example.test", "resendAfterSeconds": 60 }`

The code works for the OTP lifetime (`OTP_EXPIRY_SECONDS`, default 5 minutes, at most 10) and allows `OTP_MAX_ATTEMPTS`
wrong tries. A new code ends the previous one. At most 3 codes per registration in 24 hours and one per
60 seconds; the volunteer and the email also have rate windows. A retry with the same `Idempotency-Key`
(and the same email) while its code is open and unexpired answers the same `202` without sending another;
once that code has failed delivery or expired, the same key is refused `409 OUTREACH_HEALTH_ID_REQUEST_USED`
(use a new key). Start answers the same for any email: it never checks whether the email already belongs
to a Health ID or any sign-in (so the route cannot probe who is registered); confirm refuses a taken email
only after the person proves it. The email
(subject "Your Health ID code", plain text only) names the outreach group (or "An outreach team"):

> &lt;Group&gt; is creating a Health ID for you. Your code is 123456. It works for 10 minutes. If you are with
> their volunteer now, read this code to them. If you didn't ask for this, ignore this email: no Health ID
> is made without the code. Afterwards, set your password in the Health ID app with 'Forgot password'.

| Status | `code` | When |
|---|---|---|
| 404 | `OUTREACH_REGISTRATION_NOT_FOUND` | not visible to this session |
| 409 | `OUTREACH_REGISTRATION_REDACTED` | the registration's details were removed |
| 409 | `OUTREACH_HEALTH_ID_ALREADY_CREATED` | a Health ID exists for it; the body carries `"healthId": "HID-..."` and the same in `"details": { "healthId": "HID-..." }` |
| 422 | `OUTREACH_HEALTH_ID_UNDER_18` | "Health IDs for under-18s can't be created at outreach yet. A parent or guardian can do it later in the app." |
| 422 | `OUTREACH_HEALTH_ID_PHONE_INVALID` | the registration has a phone that is not a valid number (a phone is optional and is never stored on the Health ID) |
| 422 | `OUTREACH_HEALTH_ID_EMAIL_INVALID` | missing or not an email (max 254) |
| 403 | `OUTREACH_HEALTH_ID_NOT_AVAILABLE` | not an outreach group, or a sealed demo/QA one |
| 423 | `OUTREACH_ORGANISER_SUSPENDED` | the group is paused by Health ID |
| 409 | `OUTREACH_HEALTH_ID_PHONE_TAKEN` | the registration's phone is already on a Health ID (refuses only this registration): "This phone number already has a Health ID. Ask them to sign in with it." |
| 429 | `OUTREACH_HEALTH_ID_TOO_MANY_CODES` | one code, its own words: "Too many codes for this person today. Try again tomorrow." (3 per registration in 24 hours); "Too many codes were sent to this email today. Try again tomorrow, or use another email." (3 per email across registrations); "You have sent too many codes today. Try again tomorrow." (per volunteer: OUTREACH_HEALTH_ID_VOLUNTEER_DAILY_MAX, 1000 a day by default, with a database backstop of 2000); "Wait a minute before sending another code." with `Retry-After: <seconds>` (60-second cooldown); "Too many codes were sent just now. Try again in N minutes." with `Retry-After` (the short per-volunteer window, OUTREACH_HEALTH_ID_VOLUNTEER_WINDOW_MAX, 120 per 15 minutes by default, and the per-email window) |
| 409 | `OUTREACH_HEALTH_ID_REQUEST_USED` | "This request was already used. Start again to send a new code." (retry with a new `Idempotency-Key`) |
| 503 | `OUTREACH_HEALTH_ID_UNAVAILABLE` | `channel: "sms"` ("Codes by SMS aren't available yet. Use the person's email."), or the email could not be sent (that code is ended) |

### 49.2. Confirm the code and create the Health ID

`POST /api/v1/outreach/registration-cases/:caseId/health-id/confirm`

Body: `{ "code": "123456" }`.

`201 { "healthId": "HID-XXXXXX", "registration": <the registration as GET returns it> }`; a replay that
Identity recognises answers `201` too. A retry after the Health ID was created (the code is spent) answers
`409 OUTREACH_HEALTH_ID_ALREADY_CREATED` with `healthId`: treat it as success.

| Status | `code` | When |
|---|---|---|
| 422 | `OUTREACH_HEALTH_ID_CODE_INVALID` | "That code isn't right. Check the email and try again." (also not 6 digits) |
| 422 | `OUTREACH_HEALTH_ID_CODE_EXPIRED` | "That code has expired. Send a new one." (no open code) |
| 429 | `OUTREACH_HEALTH_ID_TOO_MANY_TRIES` | "Too many wrong codes. Send a new one." (the code's 5 tries), or "Too many codes were tried for this email today. Try again tomorrow." (30 confirmations a day per volunteer and email) |
| 409 | `OUTREACH_HEALTH_ID_EMAIL_TAKEN` | "This email is already used by another Health ID or account. Use another email." (after the code is proved; any sign-in with that email, or one created meanwhile) |
| 409 | `OUTREACH_HEALTH_ID_PHONE_TAKEN`, `OUTREACH_REGISTRATION_REDACTED`, `OUTREACH_HEALTH_ID_ALREADY_CREATED` (+ `healthId`) | as in 49.1 |
| 404, 403, 422, 423 | as in 49.1 | |
| 503 | `OUTREACH_HEALTH_ID_UNAVAILABLE` | try again |

### 49.3. Registration reads

`GET /api/v1/outreach/registration-cases/:caseId` and the list add `"healthId": string | null` and
`"healthIdCreatedByOutreach": boolean` (read in the same transaction with
`identity.outreach_registration_health_ids_for`, which answers only registrations the session can see).

### 49.4. Internal (outreach-api to identity-api)

`POST /api/v1/identity/outreach/health-id/start` body `{ caseId, channel, email? }` and
`POST /api/v1/identity/outreach/health-id/confirm` body `{ caseId, code }`, authenticated as
`POST identity/outreach/authorize` is: the Outreach workload identity plus the volunteer's forwarded sign-in
(cookie with Origin and CSRF, or bearer) and `X-Facility-ID`, purpose `direct-care`; they are not
delegated-browser routes, so a forwarded cookie always needs Origin and CSRF. Identity runs 0119's commands
in the volunteer's own session. Answers as 49.1 and 49.2 (`confirm` answers `{ healthId, outcome }`; a
429 carries `retryAfterSeconds`). Identity alone holds the contact keys, the OTP verifier key and the
Health ID generator: the email is stored encrypted with patient sign-up's contact key and key version,
with sign-up's lookup HMAC (no phone is stored; the registration's phone is only checked against existing
Health IDs at start); the database keeps only a
keyed verifier of the code. The patient's assurance is `CONTACT_VERIFIED` with source `hid-public-signup`
(reference `outreach-health-id:<challenge>`), so NIN verification can follow later. The code
email is `POST notification-api /notifications/otp` with purpose `OUTREACH_HEALTH_ID_VERIFY` (email only,
plus `groupName` and `expiresInMinutes`).

## 50. Outreach Health ID with no contact (0120, provisional)

Migration 0120 (`0120_outreach_health_id_unclaimed.sql`; owner request of 2026-11-13; the number is a
placeholder and it releases right after 0119, which it extends) lets a volunteer or organiser create a
Health ID for a person they registered who has **no email** (and possibly no phone), from the
registration's name and sex. Provisional, as §49.

**Release order:** apply 0120 before deploying the services built for it: outreach-api's registration
reads select `created_via`, which a database before 0120 does not answer.

**There is no account.** The Health ID is created with no account, no password and no contact-verified
assurance, so **nobody can sign in to it until the person claims it** (50.4). No date of birth is stored.
Instead the person gets a one-time **claim code** (8 characters from `ABCDEFGHJKMNPQRSTUVWXYZ23456789`),
**shown once**, in the answer to the create: **print it on the person's slip** with the Health ID. It is
never shown again, never stored (the database keeps only a keyed HMAC of it), and never logged or audited.

As in §49, the registration itself is not changed: it stays `identity_resolution_pending` (0115's rule G
stands); the link is kept in `identity.outreach_registration_health_ids`, with `created_via: 'unclaimed'`
(0119's are `'email'`).

### 50.1. Create the Health ID with no contact

`POST /api/v1/outreach/registration-cases/:caseId/health-id/create-unverified`

Permission `outreach.registration.write`, the same session, Origin and CSRF checks as the other
registration writes, and a required `Idempotency-Key`. Body: `{}` (no body is also accepted); any field
is refused `400 VALIDATION_FAILED`. Answers `Cache-Control: no-store`. A volunteer may create at most
`OUTREACH_HEALTH_ID_CREATIONS_PER_HOUR` such Health IDs an hour (identity-api configuration, 150 by default; a window per account, counted before the phone is checked); beyond that
`429 OUTREACH_HEALTH_ID_TOO_MANY_CREATIONS` with `Retry-After`.

`201 { "healthId": "HID-XXXXXX", "claimCode": "K7MP2QXW", "claimExpiresAt": "<ISO, 180 days on>", "registration": <the registration as GET returns it> }`

**The claim code is answered once.** A retry, with the same `Idempotency-Key` or another, finds the
Health ID created and answers `409 OUTREACH_HEALTH_ID_ALREADY_CREATED` with `healthId` and never the
claim code. A client must not retry this call by itself (the api-client's `createUnverifiedHealthId` never
does), and must show and print the code from the `201` before anything else. If the `201` was lost (a
timeout), the Health ID exists but its code cannot be shown again; a reissue is not part of 0120. To make
that rare, the services never throw away a code Identity returned: outreach-api waits up to 20 s for
Identity (no retry), reads the registration before asking Identity, and if reading it again afterwards
fails it still answers the `201` with the earlier read (with `healthId` and `healthIdStatus` set); Identity
answers the `201` even if its request-level audit row cannot be written afterwards (the database already
wrote the creation's own audit row in the same transaction).

The guards are 0119's: campaign membership, not redacted, not a sealed demo or QA group, not suspended,
18 or over, one Health ID per registration.

**Where the phone lives.** The registration's phone is unproven, so it is **not** put on the patient: it
is kept (encrypted, with its lookup HMAC and key version) on the Health ID's claim row,
`identity.outreach_health_id_claims`. Public sign-up and 0119 never see these unclaimed phones, so the
number's real owner can still sign up with it; 0120 reads them only to flag a duplicate (below). `OUTREACH_HEALTH_ID_PHONE_TAKEN` is answered only when
the phone (in any stored form) is on a **real patient**. When it is already on another unclaimed Health
ID's live claim (not expired, not out of attempts, not invalidated), the new one is still created and
flagged `possible_duplicate`. With no phone there is nothing
to check a duplicate person against: when an active patient has the same name and sex, the Health ID is
still created and flagged `possible_duplicate`. Flags are for review later (50.4); nothing is refused on
them. The claim's phone is removed when the registration is redacted, and once the claim can no longer be
used (expired, out of attempts or invalidated) by `identity.outreach_health_id_scrub_claims`, which each
creation and 0116's daily retention sweep run (in batches, so up to a day later); the scrub also catches
a redaction that ran while the claim was still being created. The Health ID and its claim code stay.

| Status | `code` | When |
|---|---|---|
| 400 | `VALIDATION_FAILED` | the body has a field |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | no valid `Idempotency-Key` |
| 404 | `OUTREACH_REGISTRATION_NOT_FOUND` | not visible to this session |
| 409 | `OUTREACH_REGISTRATION_REDACTED` | the registration's details were removed |
| 409 | `OUTREACH_HEALTH_ID_ALREADY_CREATED` | a Health ID exists for it (also a retry of this call); the body carries `"healthId": "HID-..."` only |
| 409 | `OUTREACH_HEALTH_ID_PHONE_TAKEN` | the phone is on a real patient: "This phone number already has a Health ID. Ask them to sign in with it." |
| 422 | `OUTREACH_HEALTH_ID_UNDER_18` | as in 49.1 |
| 422 | `OUTREACH_HEALTH_ID_PHONE_INVALID` | the registration has a phone that is not a valid number |
| 422 | `OUTREACH_HEALTH_ID_NAME_INVALID` | the registration's name has nothing printable: "The person's name on this registration can't be used for a Health ID. Check the name and register them again." |
| 429 | `OUTREACH_HEALTH_ID_TOO_MANY_CREATIONS` | "Too many Health IDs created in a short time. Try again in *N* minutes." (*N* from the real wait; refused tries count, so it can be most of the hour); `Retry-After` |
| 403 | `OUTREACH_HEALTH_ID_NOT_AVAILABLE` | not an outreach group, or a sealed demo/QA one |
| 423 | `OUTREACH_ORGANISER_SUSPENDED` | the group is paused by Health ID |
| 503 | `OUTREACH_HEALTH_ID_UNAVAILABLE` | "The Health ID couldn't be created right now. Try again in a few minutes." |

### 50.2. Registration reads

`GET /api/v1/outreach/registration-cases/:caseId` and the list add, beside `healthId` and
`healthIdCreatedByOutreach`, `"healthIdStatus": "verified" | "unclaimed" | null`: `verified` for a Health
ID created after the person proved an email (§49), `unclaimed` for one created here, `null` when none was
created. It says how the Health ID was created (`created_via`); the claim flow (50.4) will decide whether a
claimed one reads differently. Read, as before, with
`identity.outreach_registration_health_ids_for`, which now also answers `created_via`.

### 50.3. Internal (outreach-api to identity-api) and the counts

`POST /api/v1/identity/outreach/health-id/create-unclaimed` body `{ caseId }`, authenticated as 49.4's
routes (the Outreach workload plus the volunteer's forwarded sign-in; not a delegated-browser route), in
the volunteer's own session; no `Idempotency-Key`. `201 { healthId, claimCode, claimExpiresAt }`
(`Cache-Control: no-store`); refusals as 50.1. Identity generates the Health ID (another is drawn on a
clash) and the claim code (`crypto.randomInt`), and stores `HMAC-SHA256`, keyed with the key of 0119's
code verifier, the OTP key (no new secret), of `outreach-claim-code` US `v1` US *Health ID* US *code*
(both uppercased; US is U+001F), so it is labelled like every other use of that key and bound to the
Health ID; `code_key_version` is `claim-v1` and `hmac_key_version` the OTP key version. The browser
(`OutreachApiClient.createUnverifiedHealthId`) waits 45 s, longer than outreach-api's 20 s wait for
Identity, so it does not give up while the claim code can still arrive. A phone is encrypted as 0119's confirm does it (sign-up's contact key and key
version, its lookup HMAC; the ciphertext is bound to that lookup HMAC) and kept on the claim row (50.1).
A 429 carries `retryAfterSeconds`. The database writes one audit row,
`outreach.health-id.created-unclaimed`, with ids and flags only (`channel: none`, `phoneOnRecord`). The
duplicate flag is not audited: facility audit readers see `details`, and it would tell them the phone or
name is on another group's record; it is kept on the Health ID record, which only the platform reads.

**The claim key.** Each claim row stores the OTP key version it was keyed with (`hmac_key_version`,
`OTP_HMAC_KEY_VERSION` at creation), and the claim flow verifies with that version's key. An OTP key
version must not be retired while unclaimed claim codes created under it are still valid (180 days). In
non-production without `OTP_HMAC_KEY_B64`, the process-local key changes on restart, which invalidates
claim codes made there.

**Counts for the platform admin.** `GET /api/v1/admin/overview` (permission `platform.admin.access`) adds
`outreachHealthIds: { createdAtOutreach, createdWithEmail, createdUnclaimed, unclaimedNotYetClaimed,
possibleDuplicates }` (numbers; counts only, from `identity.outreach_health_id_counts()`, which itself
refuses `42501 PLATFORM_ADMIN_REQUIRED` unless the session account holds `platform.admin.access`), or
`null` on a database before 0120.

### 50.4. Later, after the campaign (not built in 0120)

- **The claim.** The person enters their Health ID, the claim code from the slip and their own email,
  proves the email with a code sent to it, and **the account is created then**, bound to that Health ID.
  A claim code works for **180 days** and allows **5** wrong tries; after either it is spent. Until it is
  claimed nobody can sign in. The phone kept on the claim row is moved onto the patient then, **only if
  it is still free** (no real patient has it by then).
- **Possible duplicates** (a phone already on another unclaimed Health ID's live claim; or no phone and an
  active patient with the same name and sex) are flagged
  `possible_duplicate` and counted (`possibleDuplicates`) for review later; nothing is merged or refused
  automatically.

## 44. Allergies and the allergy check at prescribing (0117)

Two sources, always kept apart and labelled on screens:

- **Recorded** (`ehr.recorded_allergies`, 0117): what a clinician recorded at a facility.
- **Reported by the patient** (`ehr.patient_reported_health_profiles.allergies`, 0094): free text the patient typed.

All routes are direct care only (`X-Purpose-Of-Use: direct-care`), go through `ClinicalRepository.run` (Identity's
authorization, then forced RLS) and are audited by action, resource and counts, never by substance, reaction or
reason text.

| Route | Permission | Answer |
| --- | --- | --- |
| `GET ehr/patients/:patientId/allergies[?includeEnteredInError=true]` | `ehr.note.read` | `{ recorded: RecordedAllergy[], patientReported: { allergies: string \| null, updatedAt } }` |
| `POST ehr/patients/:patientId/allergies` (`Idempotency-Key`) | `ehr.note.write` | 201 `RecordedAllergy` |
| `POST ehr/patients/:patientId/allergies/:allergyId/entered-in-error` | `ehr.note.write` | 200 `RecordedAllergy` |
| `POST ehr/patients/:patientId/allergy-check` | `ehr.prescription.write` | `{ matches: AllergyMatch[], acknowledgementRequired, warningToken }` |

`RecordedAllergy`: `id, patientId, facilityId, createdBy, createdByMembershipId, substance, reaction, severity
(mild | moderate | severe | unknown), status (active | entered_in_error), enteredInErrorBy, enteredInErrorAt,
enteredInErrorReason, rowVersion, createdAt, updatedAt, recordedHere`. Recorded allergies follow the patient: a
clinician with read access at any facility sees those recorded at every facility; only the recording facility
(`recordedHere: true`) may mark one entered in error (else 409 `ALLERGY_RECORDED_ELSEWHERE`, decided from a plain
read before the row is locked, because under forced RLS a locking read at another facility sees no row).

Create body: `{ substance (1-200, one line), reaction? (1-500, one line), severity }`. "NKDA", "No known allergies",
"none" and the like are refused with 400 `ALLERGY_NOT_A_SUBSTANCE` (they are not an allergy). The list answers active
allergies first, the most serious first (severe, not known, moderate, mild), then newest first.
Entered in error body: `{ expectedRowVersion, reason (3-500) }`; 412 `VERSION_CONFLICT`, 409
`ALLERGY_ALREADY_ENTERED_IN_ERROR`. Nothing is ever deleted.

**The check.** `AllergyMatch`: `source (recorded | patient_reported), allergyId? (recorded only; the first when
grouped), allergyIds? (recorded only: every recorded allergy the line stands for), substance, reaction, severity,
matchKind (same_medicine | same_class | cross_reactivity), className?, recordedHere? and recordedOn? (recorded only:
whether it was recorded at the current facility, and when), message`. The message is plain English: the allergy with
its severity and reaction ("Penicillin allergy: SEVERE (Anaphylaxis)." or "Patient-reported allergy: “…”."), why
it matched, then where it came from ("Recorded by a clinician at this facility on 3 Mar 2026.", "… at another
facility …", or "Entered by the patient in their Health ID portal, not checked by a clinician."). The same substance,
severity and reaction recorded more than once is one line with every id in `allergyIds` ("recorded at 2
facilities"). The medicine's display text and code are compared with each allergy (the patient's text is split into
terms on commas, semicolons, slashes, new lines and "and"; "none", "nil", "NKDA" and the like are ignored; a hyphen
separates words, so "Amoxicillin-clavulanate" names amoxicillin; "sulph" is read as "sulf"; brand and other names are
read as their generics, both ways, e.g. Flagyl as metronidazole, Augmentin as amoxicillin with clavulanic acid, Keflex
as cefalexin, Tramal as tramadol, Ciprotab as ciprofloxacin, Panadol as paracetamol and co-codamol as codeine with
paracetamol, and acetaminophen and paracetamol (or cefalexin and cephalexin) as one medicine; one-letter
misspellings and plurals of names of 8 letters or more match; salts, forms and strengths such as "sodium",
"sulfate", "capsules" or "500mg" do not name a medicine on their own): the same medicine; the same class
(`className`: "penicillins", "cephalosporins", "carbapenems", "sulfonamides (“sulfa” medicines)", "NSAIDs, the
anti-inflammatory painkillers", "fluoroquinolones" (also named "quinolones"; any "-floxacin") or "macrolides" (any
"-thromycin"); by class words, members, prefixes and name patterns; quinine, chloroquine and the other quinolines are
not quinolones); and cross-reactivity between penicillins, cephalosporins and carbapenems, both ways, and between
ceftazidime and aztreonam (`className` is then the medicine's name). No match never means "safe".

`warningToken` names exactly the warning shown: the sha256 (hex) of the medicine (its normalized display text and
code) and every matched allergy with how it matched. The prescriber's acknowledgement must carry it.

**At prescribing, at the send and at the hand-off.** The check runs, inside the transaction that writes the
prescription (or the route, or the hand-off's eligibility audit) and under a per-patient lock shared with recording an
allergy, whenever a prescription is written as or becomes active, and again before it goes to a pharmacy, because an
allergy may have been recorded since it became active:

- `POST ehr/patients/:patientId/encounters/:encounterId/prescriptions` (create);
- `PATCH …/prescriptions/:id` with `status: active` from draft (Activate) or on hold (Resume);
- `POST …/prescriptions/:id/order-routes` (send to another facility) of a draft, which the send makes active, or of
  an active prescription: every status `ehr.send_order_route` accepts (0098: draft and active). A prescription in any
  other status is not checked, so the send's own 409 `ORDER_ROUTE_ORDER_NOT_ELIGIBLE` (or its 404) answers;
- `POST …/prescriptions/:id/pharmacy-work-item` (the hand-off to this facility's pharmacy, permission
  `pharmacy.work-item.accept`), after its own checks, which answer first: 412 `PRESCRIPTION_VERSION_CONFLICT`, 409
  `PRESCRIPTION_NOT_ELIGIBLE` (not active) and 409 `PRESCRIPTION_ROUTED`. Its 409 answers before pharmacy-api is
  called, so nothing is written in the EHR or in Pharmacy.

The check reads the allergies under forced RLS, which needs `read_records`, so when the facility may write but not
read the patient's records (a deny directive of the patient's naming only `read_records`) it refuses with 403
`CONSENT_REQUIRED`, as a missing consent is refused everywhere else, before it reads or writes anything (the send asks
before it reads the prescription), so a prescription is never written, activated, resumed, sent or handed on unchecked.

On Activate, Resume, send and hand-off, a match already covered by an acknowledgement stored for the prescription (at
any stage: its recorded allergy ids, and each of the patient's own terms) needs no new one. Otherwise, with a match and
no accepted `allergyAcknowledgement`, nothing is written and the answer is 409 `ALLERGY_ACKNOWLEDGEMENT_REQUIRED` with,
in `errors[]`:

- one entry per match: `{ field: "allergyAcknowledgement", messages: [the match's message] }`;
- one entry `{ field: "allergyAcknowledgement.warningToken", messages: [the current warning's token] }`;
- one entry per part of the acknowledgement that failed: `{ field: "allergyAcknowledgement.rejected", code,
  messages: [a plain-English sentence] }`. A reason and a token can both fail (two entries).

| `code` | When | What the client does |
| --- | --- | --- |
| `ALLERGY_ACKNOWLEDGEMENT_MISSING` | no `allergyAcknowledgement` was sent (the first warning) | show the warning, ask for a reason |
| `ALLERGY_ACKNOWLEDGEMENT_REASON_MISSING` | `reason` absent, or only spaces | ask for a reason; the token was fine unless a token entry is also present |
| `ALLERGY_ACKNOWLEDGEMENT_REASON_INVALID` | `reason` under 10 or over 500 characters after trimming, no word of three letters, or a control character other than a new line | keep the warning, ask to fix the reason |
| `ALLERGY_WARNING_TOKEN_INVALID` | `warningToken` absent or not 64 lower-case hex | run the check again (or use the token in this 409) |
| `ALLERGY_WARNING_TOKEN_STALE` | a well-formed token of another warning (an allergy recorded meanwhile, another medicine, or the patient's text changed) | show the new warning, clear the tick, send the token from this 409 |

The `detail` is "The allergy warning changed since it was shown. Check the allergies again and give a reason to go
ahead." when the token is stale; "The reason to go ahead after the allergy warning was not accepted. …" for a reason
or token problem otherwise; and "This medicine may match an allergy on the patient's record. …" when none was sent. A
client reads `errors[].code` on the `allergyAcknowledgement.rejected` entries, not the detail. The create, PATCH,
send and hand-off bodies take `allergyAcknowledgement: { reason, warningToken }`, an object; the request validation
only refuses (400) a non-object, a non-string or null `reason` or `warningToken`, a `reason` over 2000 or a
`warningToken` over 200 characters, or another property. The reason's rules (10-500 after trimming, at least one word
of three letters, no control character but new lines) and the token are checked by the allergy check, so their
refusals are the 409 above with the current warning, never a 400. A valid acknowledgement writes the prescription (or
the change, or the route, or lets the hand-off go on) and one `ehr.prescription_allergy_acknowledgements` row with
its stage (`create | activate | resume | send | handoff`), the reason, the matched recorded allergy ids and the
patient's own terms that matched. The audit of that create, update, send or hand-off
(`ehr.prescription.pharmacy-handoff.eligibility-checked`) adds `allergyOverride: true, matchedRecordedCount,
patientReportedMatched` (counts and a flag, never the substance or the reason). The hand-off stores its row in the
EHR transaction that ends before pharmacy-api is called, as it does its audit row, so a refusal by Pharmacy after
that keeps the row, and a retry finds the match covered. A send's replay (the same key and body) is checked like the
first send: it answers the stored route unless an allergy recorded since matches and no stored reason covers it, and
then the 409; a reason given on a replay is not stored, since the route was already sent. An acknowledgement sent
when nothing needs one is ignored, whatever it holds. A client must only send `allergyAcknowledgement` after a
warning: an ehr-api without 0117 refuses the unknown property (on the hand-off body, so does an ehr-api from before
the hand-off check).

**The stored acknowledgements on the prescription reads.** `GET …/encounters/:encounterId/prescriptions/:id` and each
item of `GET …/encounters/:encounterId/prescriptions` carry `allergyAcknowledgements:
PrescriptionAllergyAcknowledgement[]` (oldest first; `[]` when none), so a second clinician activating, resuming,
sending or handing it off sees the earlier reason. `PrescriptionAllergyAcknowledgement`: `id, stage (create |
activate | resume | send | handoff), reason, createdBy (account id), createdByMembershipId, createdAt,
matchedRecordedAllergyIds (uuid[]: the recorded allergies it covered; `GET …/allergies?includeEnteredInError=true`
names them), patientReportedMatched, patientReportedTerms (string[]: the patient's own terms it covered,
normalized)`. Same permission (`ehr.prescription.read`), authorization and RLS as before (acknowledgements are read
at their own facility with read access); the read's audit adds `allergyAcknowledgementCount` (the list: the page's
total), never the reason.

**Severity in the messages.** `severe` reads "SEVERE", `moderate` "moderate", `mild` "mild" and `unknown` "severity
not known" (the clinician's choice "Not known" in the form): "Latex allergy: severity not known."

**In the emergency read (0117).** `GET /api/v1/ehr/patients/:patientId/emergency-records` (purpose `emergency`, a
current break-glass grant, as before) also answers `allergies`, read-only and labelled by source:

```text
allergies: {
  recorded: [{ source: "recorded", id, substance, reaction | null, severity (mild | moderate | severe | unknown),
               recordedHere, recordedOn }],          // active only, every facility, most serious first, at most 200
  patientReported: { source: "patient_reported", allergies: string | null, updatedAt | null }
}
```

`recordedHere` is whether it was recorded at the current facility; `recordedOn` when. No route changes an allergy
under the emergency purpose. RLS needs no new policy: 0117's and 0094's read policies
(`ehr.imported_record_read_context`) go through `ehr.context_allows` at the current facility, which admits the
reasoned break-glass grant for `read_records` under purpose `emergency` (and only that action). The audit
(`ehr.emergency.records.read`) adds `recordedAllergyCount` and `patientReportedAllergies` (a flag), never the
substance, reaction or text.

Retention of the codes (0119): a code keeps the email's ciphertext only until it is used (the patient
then holds the email) and its lookup HMAC until 24 hours after it expired (for the per-email daily
cap); then both are removed (by start, confirmation and 0116's daily retention sweep). When a
registration is redacted, all its codes lose their email at once. 0116's sweep no longer redacts a
registration that has a Health ID created at the outreach (it was linked); support can still redact it.
The code email never names a group whose name carries a link or a domain ("An outreach team" instead).
outreach-api waits up to 20 seconds for Identity on start and confirm (start sends the email).


## 51. Access PIN: 24 hours, read and write (0122)

Owner decision (10 Nov 2026, relayed by Ola, clinical owner): a patient's
Access PIN gives the staff member who enters it read AND write access to all
of that patient's records for exactly 24 hours (1440 minutes), whatever
duration is asked, for the same staff roles as today (doctor, clinician and
nurse: the roles that hold `identity.patient-access-pin.verify`, set by 0033
and checked by the release rehearsal), with no separate "Ask for more
access". The owner signed 0122 on 17 Nov 2026 (Q84), and it was released with
0123 (hid-system#253). Written as 0121 (hid-system#208), renumbered
0120 by the release order on 2026-11-11, and renumbered 0122 on 2026-11-17
on staging 91e9fb0a, where 0001-0121 are applied (0120 and 0121 are the
outreach migrations, section 50 and its read-once follow-up, live in
production). It requires 0001-0121 applied.

Route, unchanged in shape: `POST /identity/standard-access/pin`
(permission `identity.patient-access-pin.verify`, purpose `direct-care`), body
`{ hid, pin, durationMinutes? }`, answer
`{ accessRequestId, consentGrantId, patientId, status, expiresAt, existingGrant }`.

| | Before | From 0122 |
|---|---|---|
| `durationMinutes` accepted | 5 to 60 | 5 to 1440 (still checked; outside it, or missing in the database call, is refused as before) |
| `durationMinutes` left out | 15 | 1440 (24 hours) |
| How long the grant lasts | the minutes asked | exactly 1440 minutes (24 hours), whatever duration is asked; the access request's `requested_duration_minutes`, the audit's `duration_minutes` and `expiresAt` say so. A reused grant keeps its own 24-hour expiry and its replay audit says 1440 |
| Grant and request scope | `read_records` | `write_records` (also lets the holder read) |
| A still-valid PIN grant is reused (`existingGrant: true`) | if `read_records` | if `write_records`; an older read grant is not reused, a new write grant is made and the read one runs out by itself |
| A patient's deny directive stops the PIN | if it covers reading | if it covers reading or writing (or every action) |
| Audit `identity.patient-access-pin.verify` / `.replay` details | `access_request_id`, `duration_minutes`, `expires_at`, `existing_grant`, `review_required` | the same plus `scope` |
| `PatientAccessPinVerified` payload | `{ consentGrantId, reviewRequired }` | `{ consentGrantId, reviewRequired, scope }` |

Database: `access_requests_pin_scope_ck` and `consent_grants_pin_scope_ck`
allow `read_records` or `write_records` for a PIN row (still direct care,
never break-glass); `identity_outbox_minimum_necessary` accepts the PIN notice
with or without `scope` (`read_records` or `write_records`); the insert policy
`identity_outbox_patient_access_pin_insert` admits a PIN grant of either scope
and requires the payload's `scope`, when present, to be the grant's.
`identity.access_patient_with_pin` body md5 is now
`e17925c512f5f3e9fc79d84faded6ea1` (0098's was
`830c1baa4bca3df57cc02b7b002a8831`; the two comments inside the body that
name the migration said "0121", the number it was written under, then
"0120", and say 0122 since 17 Nov 2026, changed before the declaration was
signed, so the md5 is that of the body as renumbered); its signature, result, owner, SECURITY DEFINER, search_path and ACL
are unchanged. 0123 (section 52), released with it, replaces this function
again to add the sealed QA tenant boundary: one line, nothing else. From 0123
on, the live body md5 is `6f44fc5433a8e2ddf1febbb711c88037`, the value 0123's
post-check and `sealed-demo-tenant.integration.sql` pin. Every other rule is kept: the
permission, direct care only, the exact active membership, the failure
windows and locks (0075), the sealed demo boundary (0098), the denial answers
(`verified: false`) and their audit rows.

What the patient keeps: each PIN use is in their access list
(`access_granted`) and raises the PIN notice; they can end the access at any
time (`revoke_my_consent_grant`, or turning the PIN off, which ends every PIN
grant); their deny choices still apply. Records processing (section 36)
already counted a PIN grant of either scope and now lasts its 24 hours.

Order of release:
1. The event dispatcher and the notification worker change that accepts the
   three-key PIN notice (they also accept the two-key one). It is in its own
   pull request (hid-system#206, branch
   `claude/fervent-galileo-datz4t-pin-notice-scope`, no migration) and must be
   merged and released before 0122 (it is live since 2026-11-11). It cannot share a
   release with 0122: a release that carries a migration applies it before it
   rolls out the services (`scripts/production_deployment.py`), so a PIN
   notice raised in between would be refused by the old check and not
   retried.
2. 0122 with identity-api (hid-system#208; written as 0121, renumbered 0120
   and then 0122 by the release order).
3. The websites, in either order with 0122: hid-system's own `apps/web`
   (hid-system#207) and health's staff site (health#197) say "see and add to
   records for 24 hours" and still ask for 60 minutes, which identity-api
   accepts before this release (at most 60) and after it (5 to 1440). 0122
   gives 1440 minutes whatever is asked, so neither site breaks the PIN if it
   ships before identity-api or if identity-api is rolled back. Until 0122 is
   live, a PIN used there gives the old 60 minutes of read access, so the new
   wording is ahead of the backend for that time.

A staff member whose role loses `identity.patient-access-pin.verify` keeps a
PIN grant they already have until it ends (24 hours after it was made), unless the
patient ends it, turns the PIN off, or the membership at that facility ends:
`has_active_consent_grant` checks the membership, not the permission.

Re-running 0122 by hand on a database where 0123 is applied refuses with
"0122: a function this migration relies on differs from 0001-0108:
identity.access_patient_with_pin(text,text,integer) md5 6f44fc54...", and
nothing is applied. There it means 0122 is already applied and 0123 changed
the body since, not that the database has drifted. The runner never re-runs
an applied migration.

To undo: a follow-up migration that puts back 0098's body (60 minutes,
`read_records`) and narrows the two PIN constraints again, after every
`write_records` PIN grant has ended or run out (at most 24 hours); identity-api's
default and limit go back to 15 and 60.

The suite is `services/ehr-api/database/tests/patient-access-pin.integration.sql`.

## 52. The sealed QA tenant (0123)

Migration 0123 (`0123_sealed_qa_tenant.sql`; owner decision Q60 of
2026-11-12) adds a third tenant beside the real ones and the sealed demo
(section 26), for the owner's own end-to-end testing by hand and with a browser
agent. Unlike the demo it is not a showcase: every QA login can do every real
action. Like the demo it is sealed in the database: nothing QA reaches, shares
with, orders to or finds a real or a demo facility, patient or person, and
nothing real or demo reaches QA. The marker is the owner-only table
`identity.sealed_qa_members` (as `identity.sealed_demo_members`; a member is
never both). 0098's rule ("both demo or neither") is unchanged; 0123 adds the
same rule for QA at every place 0098 enforces its own, so the three sides are
sealed from each other. Every answer is one a real tenant already gets for an
unknown or ineligible value: across the boundary a Health ID is not found, a
facility is not a destination, a clinician is not in the share directory.

The tenant (seeded only on Amazon RDS, i.e. production; CI and rehearsals get
the seal without the seed): QA Hospital (`QA-HOSPITAL`), QA Laboratory
(`QA-LABORATORY`) and QA Pharmacy (`QA-PHARMACY`), verified and active. Seven
staff logins, each with its own staff record, one mailbox of the owner's domain
per role:

| Login | Role |
| --- | --- |
| `ehr@healthidentitydirectory.com` | doctor at QA Hospital (EHR, Migrate, shares, orders) |
| `migrate@healthidentitydirectory.com` | clinician at QA Hospital (Migrate) |
| `lab@healthidentitydirectory.com` | lab at QA Laboratory |
| `lab2@healthidentitydirectory.com` | lab at QA Laboratory (a result's second check) |
| `pharmacy@healthidentitydirectory.com` | pharmacist at QA Pharmacy |
| `admin@healthidentitydirectory.com` | org_admin at QA Hospital, QA Laboratory and QA Pharmacy |
| `outreach@healthidentitydirectory.com` | no membership: starts the QA Outreach group |
| `frontdesk@healthidentitydirectory.com` | receptionist (front desk) at QA Hospital; added by 0151 (QA-2, below) |
| `nurse@healthidentitydirectory.com` | nurse at QA Hospital; added by 0151 (QA-2, below) |
| `cashier@healthidentitydirectory.com` | cashier at QA Hospital; added by 0157 (BILL-1, below; the owner confirmed the mailbox on 26 November 2026, BILL-17) |
| `billing@healthidentitydirectory.com` | billing_officer at QA Hospital; added by 0157 (BILL-1, below; the owner confirmed the mailbox on 26 November 2026, BILL-17) |

Two patient logins: `patient1@healthidentitydirectory.com` (`HID-ZQAAAAA2`, QA
Patient One) and `patient2@healthidentitydirectory.com` (`HID-ZQAAAAA3`, QA Patient
Two). Those were the demo patients' logins (section 26), so in the same
transaction, before the QA seed, 0123 moves the two demo patient logins to
`patientdemo1@healthidentitydirectory.com` and `patientdemo2@healthidentitydirectory.com`
(`identity.demo_patient_logins_move()`, the owner's): address only; their
passwords, sessions, status, verification, Health IDs, shares and seal stay.
It refuses (55000, nothing moved, the release stops) a new address held by
another account, staff record, open organization application or pending staff
invitation (`DEMO_PATIENT_ADDRESS_TAKEN`), or a demo patient login on neither
address or whose patient record holds an email of its own
(`DEMO_PATIENT_LOGIN_UNEXPECTED`), or while a demo patient has a live email
emergency contact (before 0123 it could only be `operations@`, `patient1@` or
`patient2@`, and the database holds only its HMAC) or a pending share
invitation to `patient1@` or `patient2@` (`DEMO_PATIENT_OLD_ADDRESS_IN_USE`;
the owner removes or cancels them in the app first, and may add contacts again
with the new addresses afterwards); it writes one audit row
(`identity.sealed-demo.patient-logins-moved`, correlation id
`0123-demo-patient-logins`, a count only). The demo's exact allowlist
(`identity.sealed_demo_recipient`) and seed (`identity.sealed_demo_install`)
name the new addresses; a demo patient can no longer invite, add as a contact
or change their email to `patient1@` or `patient2@`. Every account is seeded `pending_reset` without a password,
its email verified; the owner sets each password with Forgot password. QA
Patient One shares with the QA clinician at QA Hospital (written as section 26
writes the demo's shares, with the migration's own audit row,
`identity.sealed-qa.seed-share`, correlation id `0123-sealed-qa-install`); QA
Patient Two has no share, so the owner tests the real share flow with it.
Identity's Health ID generator never issues a code starting `ZQA` or `ZDEM`.

QA Outreach: an outreach group (0115) must hold its organiser's
contact phone encrypted with Identity's key, which a migration cannot write
truthfully. The owner starts it with the organiser login through "Start an
outreach group" (with `outreach_organiser_signup_enabled` on), naming it "QA
..."; a group whose organiser is a QA account becomes QA as it is made, and its
name must start with "QA " (else 22023 `OUTREACH_ORGANISER_SIGNUP_INVALID`). A QA
group invites volunteers at `@healthidentitydirectory.com` addresses only (400
`OUTREACH_INVITATION_INVALID` otherwise), so no QA invitation email reaches
anyone outside the owner's domain.

Kept off for QA (coordinator, 2026-11-12): QoreID (a QA account consumes no
QoreID quota, so no paid lookup; 42501 `QOREID_QUOTA_PERMISSION_DENIED`), a QA
patient's phone (so no SMS; 400 `PATIENT_CONTACT_CHANGE_INVALID`), platform roles,
and the platform overview's counts. A QA patient's share invitations, emergency
contacts and email changes go to `@healthidentitydirectory.com` addresses only
(plus-addresses allowed); any other domain is refused as the demo refuses a
non-demo address (400 `SHARE_INVITATION_EMAIL_INVALID`, 409
`CONTACT_UNAVAILABLE`, `EMERGENCY_CONTACT_DESTINATION_NOT_ALLOWED`).

Known limits (accepted): a QA facility admin cannot invite a new login (the new
account is real, and the seal refuses a real account at a QA facility); no new
patient is created inside QA (facility registration needs a QoreID NIN check,
kept off, and app. sign-ups are platform-wide). Testing uses the seeded logins
and patients.

## 53. Each staff product is its own site; the staff reset email (owner decision of 17 November 2026, Q88, Q89 and Q97)

identity-api (with one new notification-api route) and, for the
administrator rule decided by the owner as Q90 and Q91, migration 0126
(`identity.organization_staff_kinds`, below). The gate reads the permissions
the seeds already grant and, for an administrator, the recorded kinds of its
organisation and the products it holds; the session carries its product in the signed access token.

### The product of a request

The product is the request's `Origin` host, matched exactly (https, no port,
no path) against the hosts `turnstile.service.ts` names:

| Product | Production host | Staging host |
| --- | --- | --- |
| `ehr` | `ehr.healthidentitydirectory.com` | `ehr.staging.healthidentitydirectory.com` |
| `lab` | `lab.healthidentitydirectory.com` | `lab.staging.healthidentitydirectory.com` |
| `pharmacy` | `pharmacy.healthidentitydirectory.com` | `pharmacy.staging.healthidentitydirectory.com` |
| `migrate` | `migrate.healthidentitydirectory.com` | `migrate.staging.healthidentitydirectory.com` |
| `outreach` | `outreach.healthidentitydirectory.com` | `outreach.staging.healthidentitydirectory.com` |

Every other host (`app.`, `www.`, the apex, `admin.`, and every local or
development host) has no product and keeps the behaviour before Q88: all the
account's memberships, and platform administrators sign in as before.

### Which memberships a product site keeps (Q88-1)

`POST /api/v1/auth/login` (and a staff Google sign-in), `POST
/api/v1/auth/refresh` and `POST /api/v1/auth/facility` keep only the facility
memberships whose permissions fit the product of the site:

| Site | A membership fits when it holds any of |
| --- | --- |
| `ehr.` | `ehr.encounter.write`, `organization.manage` (hospital roles) |
| `lab.` | `lab.work-item.read`, `lab.work-item.accept` (lab roles), or `organization.manage` (an administrator) |
| `pharmacy.` | `pharmacy.work-item.read`, `pharmacy.dispensing.read` (pharmacy roles), or `organization.manage` |
| `migrate.` | `ehr.encounter.write`, `organization.manage` only (lab staff are not admitted, although they hold `ocr.job.*`) |
| `outreach.` | `outreach.registration.read`, `outreach.campaign.read` (outreach roles), or `organization.manage` |

The billing roles (cashier and billing officer, 0157) hold none of these
codes. They have their own rule, "Billing roles follow the facility's type"
below.

Each staff site is for its own job (owner decision Q97, "Q97 A", 17 November
2026): a membership that holds `ehr.encounter.write` without
`organization.manage` (doctor, clinician, nurse and receptionist) fits `ehr.`
and `migrate.` only, although the seeds also grant those roles the lab,
pharmacy and outreach reading codes for their own hospital work (0018, 0023,
0024, 0038). A hospital administrator (`admin`, `org_admin`, which hold
`organization.manage`, and the review-pending administrator below) keeps every
site of its own organisation. Lab staff, pharmacists, outreach organisers and
volunteers, and the account-only outreach session are unchanged. A doctor who
also helps an outreach group signs in on `outreach.` with the group only. A
membership that also holds a site's own job keeps that site: one that holds
`lab.result.enter`, `lab.specimen.receive` or `lab.order-route.receive` (the
lab role's codes, never seeded to the hospital clinical roles) is admitted on
`lab.`, and one that holds `pharmacy.dispensing.create`,
`pharmacy.work-item.accept` or `pharmacy.order-route.receive` (the
pharmacist's) on `pharmacy.`; for example a nurse also given the lab role at a
small clinic.

Owner decision 5 (11 November 2026, the same login can also run its own
outreach group) still holds for these roles. "Start an outreach group"
(`GET .../outreach-organisers/for-my-account/availability` and `POST
/api/v1/identity/outreach-organisers/for-my-account`) checks no product: any
staff session on any site may use it, so the website runs the form on `ehr.`
for a login whose `actor.products` does not list `outreach`, instead of
linking to `outreach.`, which would refuse it. The new group's organiser
membership fits `outreach.`; the login then signs in there with the group
only, and `actor.products` lists `outreach` from the next session read.

In identity-api the Q97 rule is `facilityAdmittedOnProduct` (product-gate.ts):
the permission rule `facilityFitsProduct`, then the hospital clinical rule.
Every caller (sign-in, refresh, each request, `POST /auth/facility` and
`actor.products`) uses `facilityAdmittedOnProduct`, never
`facilityFitsProduct` alone; `product-gate-own-job.spec.ts` pins this.

An administrator's membership (`organization.manage`, or the administrator
awaiting review below) is the one exception: it counts as a hospital role only
at a hospital organisation, and otherwise fits only the sites of its
organisation's recorded kinds (owner decisions Q90 and Q91, below).

From the seeds: `ehr.encounter.write` is held by doctor, clinician, nurse and
receptionist (0006); `organization.manage` by admin and org_admin (0006);
`lab.work-item.read` by lab, doctor, clinician, nurse and admin (0018);
`pharmacy.work-item.read` and `pharmacy.dispensing.read` by pharmacist, doctor,
clinician, nurse and admin (0023); the outreach reads by outreach_organiser and
outreach_volunteer (0115) and the hospital roles (0024, 0038). So an outreach
organiser or volunteer is admitted only on `outreach.`; lab staff (and a lab
second checker) only on `lab.`; a pharmacist only on `pharmacy.`; a doctor,
clinician, nurse or receptionist only on `ehr.` and `migrate.` (Q97). One
addition: the administrator of a facility that signed
itself up and awaits support's review (membership `org_admin`, permissions
`org_admin_awaiting_review`'s, which hold `workforce.manage` but not
`organization.manage`, 0086) is admitted wherever org_admin is, so it can sign
in again on the site it signed up on.

Administrators follow their organisation's kind (owner decisions of 17
November 2026, verbatim: Q90 "Q90 A since its the best option that gives each
product seperate environment"; Q91 "Q91 A"). A membership is an
administrator's when it holds `organization.manage` (admin and org_admin,
0006) or is the administrator awaiting review above, and does not hold
`ehr.encounter.write`. Its sites depend only on the recorded kinds of its
organisation and the products it holds, not on its other codes (org_admin
also reads outreach registrations, admin also reads lab and pharmacy work):

| The organisation's recorded kinds | The administrator is admitted on |
| --- | --- |
| none recorded (Q91 A), or any `hospital` or `clinic` | every product site, as a hospital role |
| `laboratory` only | `lab.`, and the site of each product it holds |
| `pharmacy` only | `pharmacy.`, and the site of each product it holds |
| `laboratory` and `pharmacy` (no hospital or clinic) | `lab.` and `pharmacy.`, and the site of each product it holds |

A held product's site is `ehr.` for `ehr`, `migrate.` for `migrate`, `lab.`
for `laboratory` and `pharmacy.` for `pharmacy`; `outreach.` is never one. So
a laboratory or a pharmacy that bought `ehr` or `migrate` (both sign-up forms
accept any organisation type with any product) keeps that product's site for
its administrator, and the administrator awaiting review of a pharmacy that
signed itself up on `migrate.` can sign in there again.

The kinds and products are `identity.organization_staff_kinds(organization_id)`
(0126, one row of `organization_kinds text[]` and `organization_products
text[]`, STABLE, SECURITY DEFINER, `search_path` pinned, EXECUTE for
`hid_identity_runtime` only). `organization_kinds` is the distinct
`organization_type`s, sorted, of every approved application of the
organisation (each governed approval, also one that reused the organisation,
whose product row already existed or was later suspended, and the self
sign-up while it is pending or reviewed; a released self sign-up is
`rejected` and gives nothing). `other` gives the kind its product makes it,
exactly as `identity.staff_invitable_roles` and identity-api's
`staffInvitableRoles` read it: `ehr` or `migrate` `hospital`, `laboratory`
`laboratory`, `pharmacy` `pharmacy`. An organisation promoted from the legacy
system (`identity.organizations.source_system` `legacy_identity`) also gives
`hospital`, so the hospital status Q91 A gave it stays when a governed
approval later reuses it for a laboratory or a pharmacy product. The answer
holds only `clinic`, `hospital`, `laboratory` and `pharmacy`, and is empty
when nothing is recorded: the sealed QA Hospital (0123) and Demo Hospital and
Demo Outreach (0098) and outreach groups (0115) have no kind, so they are
hospitals. `organization_products` is the distinct product codes, sorted, of
the organisation's active `identity.organization_products` rows (a suspended
product is not held, but its application's kind stays recorded, so
suspending a laboratory's only product narrows its administrator to `lab.`
instead of widening it to every site). The staff context reads it with one
lateral call per membership and adds `organizationKinds` (sorted, once each)
to that facility only when it is not empty, and `organizationProducts`
(sorted, once each) only beside `organizationKinds` and when it is not empty,
so a membership with no recorded kind answers exactly as before.

So, at the sealed QA tenant, admin@ (org_admin at QA Hospital, which has no
application, QA Laboratory and QA Pharmacy) keeps QA Hospital alone on `ehr.`,
`migrate.` and `outreach.`, QA Hospital and QA Laboratory on `lab.`, and QA
Hospital and QA Pharmacy on `pharmacy.`. The org_admin of a laboratory-only
organisation is refused (`403 PRODUCT_NOT_AUTHORISED`) on every site but
`lab.` (and the site of any other product it holds). The administrator
awaiting review of a self-signed-up laboratory is admitted on `lab.` (and on
the site of the product it signed up for), of a hospital or clinic on every
site. Clinical
hospital roles (`ehr.encounter.write`: doctor, clinician, nurse, receptionist)
and the lab, pharmacy and outreach roles are unchanged, at any organisation:
a hospital receptionist, for example, is still admitted on `migrate.`.
`product-gate.spec.ts` pins these answers; the database suite
`organization-staff-kinds.integration.sql` pins the function's.

#### Billing roles follow the facility's type (owner decision of 2 December 2026)

Owner decision, verbatim: "1A and migrate too cause we want to be able
charge per scans".

The cashier and the billing officer (0157, BILL-5) hold only `billing.*`
codes, so no rule above admits them. The seeds also give
`billing.bill.read` and `billing.payment.record` to other roles for their own
work: the receptionist, lab and pharmacist hold both, and the administrators
hold `billing.bill.read`.

So the gate admits by a billing code only a **billing membership**. A
membership is a billing membership when all three hold:
- it holds `billing.bill.read` or `billing.payment.record`;
- it holds no code that any site above admits a job by (the codes in the
  first table, and the lab and pharmacy own-job codes);
- it is not an administrator's.

| The organisation's recorded kinds | A billing membership is admitted on |
| --- | --- |
| none recorded (Q91 A), or any `hospital` or `clinic` | `ehr.` and `migrate.` (on `migrate.`, so that a scan can be charged) |
| anything else | its administrator's sites: `lab.` for `laboratory`, `pharmacy.` for `pharmacy`, and the site of each product the organisation holds |

A billing membership is never admitted on `outreach.`.

A billing role held beside another job adds no site, because the other job
already holds the cashier's codes:
- a receptionist who is also a cashier keeps `ehr.` and `migrate.`;
- a hospital lab scientist who is also a cashier keeps `lab.`, and a hospital
  pharmacist keeps `pharmacy.` (Q97; owner decision 4B).

At the sealed QA tenant, cashier@ and billing@ (QA Hospital) are admitted on
`ehr.` and `migrate.` only.

In product-gate.ts this rule is `billingMembership` and `billingProducts`.
`facilityAdmittedOnProduct` admits a membership by the rules above, or else by
`billingProducts`, which is empty for every other membership. So no other
membership's sites change. `product-gate.spec.ts` pins this:
- every seeded role at every kind of place;
- both billing roles at each kind of place;
- each billing role beside another role.

The session's `actor.facilities`, `actor.facilityIds` and the selected
`actor.facility` hold only fitting memberships. The access token carries the
product (`product` claim); every request, including the delegated
`/auth/service-session` other services call, keeps only the fitting
memberships, and `X-Facility-ID` naming any other facility is `403
FACILITY_ACCESS_DENIED`. A session that no longer fits its site (its last
fitting membership ended) ends with `401`, as an ended membership always has.
This holds on `POST /auth/refresh` too: a refresh that no longer fits its site
(or, off the product sites, an account whose last membership ended) is `401`
with the cookies cleared, never one of the 403 sign-in refusals below, so every
website signs out cleanly.
`POST /auth/facility` also keeps only the facilities that fit the product of
its own `Origin` (`403 FACILITY_ACCESS_DENIED` otherwise). An access token
issued before this release carries no product and keeps today's behaviour
until its refresh, which applies the gate. After Q97, a doctor's, clinician's,
nurse's or receptionist's session issued on `lab.`, `pharmacy.` or `outreach.`
no longer fits its site: its next request or refresh answers `401` and the
website signs out, the mechanism above, unchanged.

### The sites a login can open: `actor.products` (Q97)

Every staff session answer carries the staff product sites this login can
open, so the website shows only those:

```ts
actor.products: ('ehr' | 'lab' | 'pharmacy' | 'migrate' | 'outreach')[]
```

- Always present on a staff actor; never on a patient actor.
- Order is fixed: `ehr`, `lab`, `pharmacy`, `migrate`, `outreach`; no
  duplicates.
- Computed with the gate's own rule over **all** the account's active
  memberships, before the current site's filter, so it is the same whatever
  site (or no-product host such as `admin.`) the session was issued on. A site
  is listed when at least one membership fits it.
- `["outreach"]` for the account-only outreach session (Q88-2).
- `[]` for a platform administrator with no membership (it opens `admin.`,
  which is not a staff product site).
- Carried in the answers of `POST /api/v1/auth/login`, a staff Google sign-in,
  `POST /api/v1/auth/refresh`, `GET /api/v1/auth/session` and `POST
  /api/v1/auth/facility` (each `{ actor, ... }`). It is not an access-token
  claim; it is read from the database on every request with the rest of the
  actor.

Examples (fictional): a doctor `["ehr", "migrate"]`; a doctor who also helps
an outreach group `["ehr", "migrate", "outreach"]`; lab staff `["lab"]`; a
hospital `org_admin` `["ehr", "lab", "pharmacy", "migrate", "outreach"]`.

The product is bound to the session, not to the `Origin` of each refresh (the
`Origin` is the client's to set). A staff session issued on a product site
carries its product in the server-made refresh token
(`<session id>.<secret>.<product>.<method>`; the token's hash is what
`auth.sessions` stores, so it cannot be altered). `POST /auth/refresh`
re-applies that product, and answers `401` with the cookies cleared when the
request's `Origin` names any other product or none (for example a session
issued on `lab.` refreshed with `Origin: https://app.healthidentitydirectory.com`).
A refresh token with no product (issued before this release, or on a host with
no product) takes the product of the site it is refreshed on, and keeps it from
then on.

When the password is right but no membership fits:

```json
{ "status": 403, "code": "PRODUCT_NOT_AUTHORISED",
  "detail": "This account isn't set up for this Health ID product.", "product": "lab" }
```

A platform administrator with no fitting membership gets the same answer on a
product site; on `admin.` (no product) nothing changes.

### A verified staff login with no membership (Q88-2)

An active account with an active, verified staff record, no platform role
assignment and not one of the sealed demo accounts (0098), that has no
active membership:

- on `outreach.`, signs in with an account-only session: `actor.accountOnly:
  true`, no facility, no roles, no permissions. It reaches only `GET
  /api/v1/auth/session`, `POST /api/v1/auth/logout`, `POST
  /api/v1/auth/refresh` (public) and "Start an outreach group" (`GET
  /api/v1/identity/outreach-organisers/for-my-account/availability`, `POST
  /api/v1/identity/outreach-organisers/for-my-account`); every other route,
  the delegated service session included, answers `403
  NO_ACTIVE_FACILITY_MEMBERSHIP` before its handler. The start still needs
  `outreach_organiser_signup_enabled` on (`423
  OUTREACH_ORGANISER_SIGNUP_UNAVAILABLE` while it is off). Once the group is
  started, a refresh gives the normal outreach session at the new group.
- on every other site (and hosts with no product):

```json
{ "status": 403, "code": "NO_ACTIVE_FACILITY_MEMBERSHIP",
  "detail": "You aren't part of a facility or outreach group yet." }
```

Neither 403 is a failed sign-in: they are answered only after the password
was checked, they neither count towards nor clear the principal's lockout,
and no `login_failed` row is written. Each writes one audit row
(`auth.login.refused`, outcome `denied`, details `reason` and `product`). A
wrong password, an unknown email, a locked-out principal, and a right password
for any other account with no membership (a patient login, a sealed demo
account, an account with a platform role) still answer the one `401` "Invalid
credentials" and are counted, as before.

"Start an outreach group" (`for-my-account`) no longer writes an interceptor
audit row: with no `X-Facility-ID` it would be a staff row with no facility,
which the audit layer refuses (the answer became `503`). The start command
writes its own success row at the new group (`identity.create_outreach_group`,
0115), as the signed-in staff invitation routes do (S5).

### The staff password reset code email (Q89)

`POST /api/v1/auth/otp/start` with `PASSWORD_RESET` and the Turnstile action
`staff-reset` (the five product sites) or `admin-reset` (`admin.`), for an
account with an email that is not a patient the patient email could name,
sends the code through a new notification-api route under the same key
(`otp:<challengeId>`):

```text
POST /api/v1/notifications/staff-password-reset-code
{ channel: "email", recipient, code, firstName?, expiresInMinutes (1-60), plan }
```

Workload-authenticated, `Idempotency-Key`, email only, unknown fields refused
(no `healthId`). The email is the patient reset code's layout: subject "Your
Health ID password reset code", header "Health ID Security", "Hello <first
name>," (or "Hello there,"), "A password reset was requested for your Health
ID staff account. Use the code below to continue.", the boxed "Verification
Code", and "This code expires in <N> minutes. If you did not request this
reset, ignore this message and consider changing your password after you sign
in.", with N from `OTP_EXPIRY_SECONDS`. The first name is the first word of
`auth.accounts.display_name` after any leading titles (Dr, Dr., Prof,
Professor, Mr, Mrs, Ms, Miss, Nurse), cut to notification-api's person-name
pattern. A notification-api that does not serve the route yet answers 404
having sent nothing; Identity then sends the code once through `POST
/api/v1/notifications/otp` under the same key, so either service may be
released first. Any other answer is final. A patient account keeps the
patient email whatever site asked; the patient portal's reset of a staff-only
account, legacy recovery and SMS keep the generic code message. The start
still answers every identifier alike.

## 45. Patient details on this facility's own lab and pharmacy work (0124)

Owner decision 25 of 2026-11-01 (D-Eminence, "all recommended except D5", on
the Akos handover backend plan, item 3a; D8: emergency sessions see the
patient details with the work). Laboratories and pharmacies run as
stand-alone products for the whole facility, so their staff need the
patient's name, sex, date of birth and Health ID ending on their own work,
not only on work sent from another facility. 0124 is unsigned until the
owner signs its declaration. It ships after 0123. It was numbered 0121 by
the coordinator's release order of 2026-11-11 and renumbered 0124 after
staging's 0117-0121 (0122 and 0123 are other work). It needs 0001-0123
applied. Its read consent test is the one 0104 left (0105-0123 kept it).
0122 and 0123 are sections 51 and 52, so this section keeps the number 45.

Routes (paths, permissions, requests unchanged):
`GET /api/v1/lab/work-items` and `GET /api/v1/lab/work-items/:workItemId`
(`lab.work-item.read`), `GET /api/v1/pharmacy/work-items` and
`GET /api/v1/pharmacy/work-items/:workItemId` (`pharmacy.work-item.read`).

While `OWN_WORK_PATIENT_CARD_ENABLED` is `true` in lab-api or pharmacy-api, a
work item that is this facility's own work (it has `sourceEhrOrderId` or
`sourceEhrPrescriptionId`, and no `orderRoute`) carries the existing
optional `patient` that route-backed work items already carry:

| Field | Value |
| --- | --- |
| `patient.fullName` | the patient's full name |
| `patient.sex` | as recorded, or `null` |
| `patient.dateOfBirth` | `YYYY-MM-DD`, or `null` |
| `patient.healthIdLast4` | the last 4 characters of the Health ID |

It is left out when the member may not read the work now (no read grant at
this facility for this purpose, a revoked or expired grant, a deny
directive, no work-list read permission, a disabled account), when the
database read fails (it runs in a savepoint and never fails the answer), and
whenever the setting is off. Off is the default and answers exactly as
before. `infra/aws` passes the setting to lab-api and pharmacy-api only, from
`HID_OWN_WORK_PATIENT_CARD_ENABLED` at synth: `false` unless that is `true`
(production's environment switches are made in `dev`'s Terraform). An
emergency session with an active break-glass grant gets it, because its work
rows are shown too. Route-backed work items are unchanged: their patient
still comes from the route card, only while the route allows a read.

Database (0124, functions only): `lab.work_item_patient_cards(uuid[])` and
`pharmacy.work_item_patient_cards(uuid[])`, SECURITY DEFINER, owned by
`identity.patients`' owner, at most 200 ids (else 22023
`WORK_ITEM_PATIENT_CARDS_INVALID`). A row is answered only for own work at
the session's facility whose member holds the work-list read permission
there and passes the read consent test of the work items' read policy.
EXECUTE: the Lab one to `hid_lab_runtime`, the Pharmacy one to
`hid_pharmacy_runtime`, both to `hid_schema_test_runtime`; nobody else. No
table, column, policy or existing function changes.

Audit rows, in the request's transaction, ids only:

| Route | Rows added while the setting is on |
| --- | --- |
| `GET /lab/work-items` | one `lab.work-item.list` per patient shown on own work: `patient_id` that patient, `resource_id` the first of their work items, `details` `{ "basis": "consent", "workItemIds": [...] }` |
| `GET /pharmacy/work-items` | the collection row as before, then one `pharmacy.work-item.list` per patient shown on own work, the same shape |
| `GET .../work-items/:workItemId` | none: the existing `lab.work-item.read` or `pharmacy.work-item.read` row already names the patient |

The patient's access log (`identity.patient_self_access_log`, 0093) shows
these names as views by the member at the facility (entries less than 10
minutes apart collapse into one). Responses are otherwise unchanged;
request bodies and error mapping are unchanged. `PharmacyWorkItem` in
`@hid/api-client` gains the optional `patient`.

Runtime check with the setting on: lab-api and pharmacy-api answer 200
whatever the reader does, so the runtime verifier
`services/ehr-api/scripts/verify-own-work-patient-cards-runtime.mjs` calls the
real functions through the real services. It boots Identity, EHR, Lab and
Pharmacy from their own code as their runtime roles, Lab and Pharmacy with
`OWN_WORK_PATIENT_CARD_ENABLED=true`, and runs in the TUF migration rehearsal
(`scripts/tuf-staging-migration-rehearsal.mjs`, the workspace job of
`tuf-local-gates.yml`) after the order-routes and records-processing
verifiers. It fails when an own work item the member may read comes back
without `patient` (on the list or by id), when the list writes no
`basis: consent` audit row for it, when a member without consent sees the
work or a patient, or when route-backed work shows any patient but its route
card's (none once the route has closed, though its reader holds consent).

Cost while the setting is on: each list load calls the reader once for its
own rows (at most 200), as a statement of its own, so it does not count
toward the list query's 15-second limit and does not grow with the size of
the laboratory or pharmacy. Under a NOBYPASSRLS owner, as in production, each
of those rows pays the work items' read policy and then the same consent
test again (0124's header, D5). Measured on PostgreSQL 16 on a shared 4-CPU
2.8 GHz Xeon with 200 own rows: the Lab reader 0.7-1.1 s against 0.8-1.2 s
for the Lab list query, the Pharmacy reader 0.6-1.0 s against about 0.6 s
for the Pharmacy list query. So the setting roughly doubles a list's
database time. The Lab list's known limit (about 2,000 work items) is
unchanged.

0124 has no down migration. To withdraw the feature, set
`OWN_WORK_PATIENT_CARD_ENABLED=false` in lab-api and pharmacy-api; the two
functions stay and nothing calls them. Do not drop them: 0124 stays
recorded, so the runner does not re-create them, and runtime-grants.sql's
0124 block would then stop `db:bootstrap` with 42883. The suite is
`services/ehr-api/test/database/work-item-patient-cards.integration.sql`.

## 46. Prescription strength, form, duration, quantity and priority for the pharmacy (0125)

Owner decision 25 of 2026-11-01 (D-Eminence, "all recommended except D5", on
the Akos handover backend plan, items 3b and 4; D6: no drug picture until the
price list; D9: the quantity to dispense is the prescriber's suggestion, the
pharmacist still confirms it and nothing compares the two). The prescriber
records how urgent a prescription is, the strength and form meant, how long
it is for and how much to hand over, and this facility's pharmacy sees them
on its own work. 0125 is unsigned until the owner signs its declaration.
It was numbered 0122 by the coordinator's release order of 2026-11-11 and
renumbered 0125 after staging's 0117-0121 (0122 and 0123 are other work).
It ships after 0124 (section 45). It needs 0001-0124 applied. Its read
consent test is the one 0104 left (0105-0124 kept it). It accepts
`ehr.send_order_route` as 0098 left it or as 0123 left it (0098's with the
QA seal on the receiving facility). 0122 and 0123 are sections 51 and 52,
so this section keeps the number 46.

Routes (paths and permissions unchanged): `POST
/api/v1/ehr/patients/:patientId/encounters/:encounterId/prescriptions`
(`ehr.prescription.write`), the prescription reads and update, and
`GET /api/v1/pharmacy/work-items` and `GET
/api/v1/pharmacy/work-items/:workItemId` (`pharmacy.work-item.read`).

While `PRESCRIPTION_DISPENSING_DETAILS_ENABLED` is `true` in ehr-api, the
create body takes these optional fields, at creation only (the update body is
unchanged and never changes them):

| Field | Value |
| --- | --- |
| `priority` | `routine`, `urgent`, `asap` or `stat` |
| `strength` | as written, 1-80 characters after trimming ("500 mg") |
| `doseForm` | `tablet`, `capsule`, `liquid`, `injection`, `cream`, `inhaler`, `drops` or `other` |
| `durationValue`, `durationUnit` | a whole number 1-3650 and `day`, `week` or `month`, both or neither |
| `quantityToDispense`, `quantityUnit` | a number above 0 with at most 4 decimals (at most 99,999,999.9999) and 1-80 characters, both or neither |

`null` for any of them is refused, as for every optional field. A pair sent
half answers 400 `DURATION_INCOMPLETE` ("Duration value and unit must be
supplied together") or `QUANTITY_INCOMPLETE` ("Quantity to dispense and its
unit must be supplied together"); a bad value answers 400
`VALIDATION_FAILED` naming the field. Every prescription answer (list, read,
create, update and an idempotent replay) adds each of the seven that is set,
under the same name (`quantityToDispense` as a number), and the list answer
adds `dispensingDetails: true`, which tells the website it may send them. A
create body without them keeps its Idempotency-Key digest, so a retry across
the deploy replays.

While the setting is off (the default), the routes answer exactly as
before: the create body is validated against today's fields with the
validation the app installs globally, so each new field answers 400
`VALIDATION_FAILED`, `"property priority should not exist"`, word for word;
no statement names the new columns, and no answer or list carries a new key.

`infra/aws` passes the setting to ehr-api and pharmacy-api only, from
`HID_PRESCRIPTION_DISPENSING_DETAILS_ENABLED` at synth: `false` unless that
is `true` (production's environment switches are made in `dev`'s Terraform).
It switches both services at once, so set it to `true` only after 0125 is
applied (the ehr-api setting needs the schema, below).

While `PRESCRIPTION_DISPENSING_DETAILS_ENABLED` is `true` in pharmacy-api, a
work item that is this facility's own work (it has
`sourceEhrPrescriptionId`, and no `orderRoute`) carries, each only when there
is a value:

| Field | Value |
| --- | --- |
| `medication.strength`, `medication.doseForm` | as the prescriber gave them |
| `priority` | as the prescriber gave it |
| `duration` | `{ "value": n, "unit": "day" \| "week" \| "month" }` as the prescriber gave it; else, when the work item has both a start and an end date, the whole days from one to the other, both included, as `day` |
| `quantityToDispense`, `quantityUnit` | as the prescriber gave them; the dispensing form starts with them and the pharmacist confirms the quantity |

The values are those of the prescription version Pharmacy accepted, so they
do not change when the prescription later changes (the work item is then not
dispensable, as before). A prescription written before 0125, or without
them, gives none (only the duration from the dates). The prescriber's values
are left out when the member may not read the work now and when the database
read fails (it runs in a savepoint and never fails the answer); the duration
from the work item's own dates is still given then. Nothing is added while
the setting is off.
Route-backed work items and the acceptance answer are unchanged (the same
details on work from another facility need the route to carry them, item 4b,
later). An emergency session with an active break-glass grant gets them,
because its work rows are shown too. No audit row is added: no new person is
shown. `PharmacyWorkItem` in `@hid/api-client` gains the optional fields.

Database (0125): seven nullable columns on `ehr.prescriptions` (`priority`,
`medication_strength`, `medication_dose_form`, `duration_value`,
`duration_unit`, `quantity_to_dispense` numeric(12,4), `quantity_unit`), no
default, and one CHECK, `prescriptions_dispensing_details_ck`, for the value
sets, the lengths, the ranges and the two pairs, added NOT VALID and then
validated (one CHECK, so the table is scanned once). Nothing is copied into
`pharmacy.work_items`, so the 0100 and 0101 guards are unchanged.
`pharmacy.work_item_prescription_details(uuid[])`, SECURITY DEFINER, owned by
`pharmacy.work_items`' owner, at most 200 ids (else 22023
`WORK_ITEM_PRESCRIPTION_DETAILS_INVALID`), reads the accepted version's
snapshot (`ehr.record_versions`, resource type `prescriptions`, the work
item's prescription id and version, its patient, facility and encounter) for
own work at the session's facility whose member holds
`pharmacy.work-item.read` there and passes the read consent test of the work
items' read policy. It joins the snapshot by its key (the work item's ids
are turned into text first, so the join can use the key under the snapshot
table's forced read policy), so that policy runs once per work item whatever
the prescription history. EXECUTE: `hid_pharmacy_runtime` and
`hid_schema_test_runtime`; nobody else. The EHR runtime's privileges on
`ehr.prescriptions` are table-wide, so they cover the new columns.

Locks: 0125 takes ACCESS EXCLUSIVE on `ehr.prescriptions` NOWAIT, retrying
for at most 5 seconds (an open Pharmacy acceptance or any open read of the
table makes it wait and then stop the release with nothing applied; it never
blocks them), and holds it to commit. Once taken, EHR prescription reads and
writes and Pharmacy acceptances and dispensings wait while the one
validation scans the table: about 0.07 s for 200,000 prescriptions and 0.5 s
for 1,000,000, measured on synthetic tables (nine separate CHECKs took 0.43 s
and 3.05 s there, one scan each).

Cost while the pharmacy-api setting is on: each list load calls the reader
once for its own rows (at most 200), as a statement of its own. Under a
NOBYPASSRLS owner, as in production, each row pays the work items' read
policy, the same consent test again and the snapshot table's read policy,
once each: 1.0-1.7 s for 200 own rows, against 0.4-0.7 s for reading the same
200 rows under row-level security, with 1, 5, 20 or 50 prescription
snapshots per patient and with 300,000 other snapshots at the facility
(fictional data, PostgreSQL 16 on a shared 4-CPU machine). The reader is
called under pharmacy-api's 15 s statement limit, so its cost must not grow
with the history: the first draft joined on the prescription id cast to text
inside the join, which the planner cannot use under the read policy; it took
8.8 s with 20 snapshots per patient and passed the 15 s limit with 100,000
other prescription snapshots at the facility.

0125 has no down migration. To withdraw the feature, set
`PRESCRIPTION_DISPENSING_DETAILS_ENABLED=false` in ehr-api and pharmacy-api:
the EHR API then refuses the fields again and pharmacy-api stops reading
them; the columns, the values already written and the function stay, and
nothing reads them. Do not drop the function: 0125 stays recorded, so the
runner does not re-create it, and runtime-grants.sql's 0125 block would then
stop `db:bootstrap` with 42883.

The ehr-api setting needs the schema. Switch
`PRESCRIPTION_DISPENSING_DETAILS_ENABLED` on in ehr-api only after 0125 is
applied, and switch it off before restoring ehr-api's database to a point
before 0125 or pointing ehr-api at a database without it. While it is on
without the seven columns, every statement of the prescription routes names
them and fails (42703), so every prescription list, read, create, update and
Pharmacy acceptance hand-off from the EHR answers 500. pharmacy-api is safe
either way: without 0125 its read fails inside the savepoint and only the
prescriber's values are left out.

The suite is
`services/ehr-api/test/database/prescription-dispensing-details.integration.sql`.

Runtime check with the setting on: pharmacy-api answers 200 whatever its
reader does, so the runtime verifier
`services/ehr-api/scripts/verify-prescription-details-runtime.mjs` calls the
real function through the real services. It boots Identity, EHR and Pharmacy
from their own code as their runtime roles, EHR and Pharmacy with
`PRESCRIPTION_DISPENSING_DETAILS_ENABLED=true`, and runs in the TUF migration
rehearsal (`scripts/tuf-staging-migration-rehearsal.mjs`, the workspace job of
`tuf-local-gates.yml`) after the own-work patient verifier (section 45). It
fails when ehr-api does not take, store and echo the seven details, when an
own work item the pharmacist may read comes back without exactly the
prescriber's details (on the list or by id), when a prescription written
without them gains some, when a pharmacist without consent sees the work or a
detail, or when route-backed work shows any detail (though its reader holds
the patient's consent at that facility).

## 54. Single sign-on on the product sites, staff with a password only (0127, owner decision Q92 B)

hid-system#142 (ADR-070, written on main as 0102), ported onto production as
migration 0125 and renumbered 0127 after hid-system#254's 0124, #255's 0125
and #259's 0126 (booked on hid-system#258); it needs 0001-0126 applied and
reads nothing 0124-0126 add. Owner decision Q92 B: single sign-on goes to production with
staff signing in by password only, as they sign in today. Production has no
staff authenticator (no `auth.mfa_factors`, `auth.session_assurance`,
`auth.session_facility_selection`, `MfaService` or `issueStaffSession`), so
nothing here reads or writes one. The provider on `auth.` (its sign-in page,
its session, authorize, token, discovery, key set, end-session and sending
back-channel logout) is not in this change. Each product site is an OpenID
Connect relying party of it, built with panva's `openid-client` 6.8.8;
Identity issues each product its own host-only session, as a password
sign-in there does today. No cookie has a `Domain` (ADR-033), and the session
cookies of section 53 and before are unchanged. The website switch
(`VITE_HID_SSO`) is a separate release.

### Off until configured

With `AUTH_SSO_ISSUER` unset (production today), every route below answers
exactly as a route that does not exist (`404 NOT_FOUND`, no cookie, no audit
row); sign-in, the session check and sign-out are unchanged. Two reads of the
0127 tables stay on once 0127 is applied, because a sign-in issued while
single sign-on was on keeps its rows after it is switched off: the patient
recent-sign-in check still counts such a family from its provider `auth_time`
(on a database without 0127 it sends today's statement), and a refresh of a
sign-in ended with reason `sso_logout` is still answered as an ended sign-in,
not as reuse (below). `POST /auth/sso/logout` answers `404` with or without a
session. The same holds on a host that is not a configured client (`admin.`,
`auth.` itself, a request that did not come through the edge). Identity refuses to start with any bad
setting:

| Setting | Meaning |
| --- | --- |
| `AUTH_SSO_ISSUER` | The provider's public issuer, an exact origin (`https://auth.<root>`). HTTPS in production. Requires `AUTH_MODE=local` |
| `AUTH_SSO_INTERNAL_BASE_URL` | Optional origin through which Identity reads discovery and the key set and calls the token endpoint, without going out through the edge. HTTPS in production. The browser is always sent to the public endpoints |
| `AUTH_SSO_CLIENTS` | JSON array, one entry per product site: `client_id` (`ehr`, `lab`, `pharmacy`, `migrate`, `outreach` of kind `staff`; `web` of kind `patient`; never `admin`), `host`, `kind`, `token_endpoint_auth_method` (`private_key_jwt` or `client_secret_basic`) and optional `sign_in_path` (default `/provider/sign-in` on staff sites, `/sign-in` on the patients' site) |
| `AUTH_SSO_CLIENT_CREDENTIALS` | Secret store JSON by client id: `{ "private_jwk": <EC P-256 private JWK with kid> }` or `{ "client_secret": <32+ characters> }` |

A client's `host` is one exact host named in `CORS_ORIGINS` and the client's
own site. A staff client's host starts with its `client_id`; `web`'s with a
patients' site label (`app.`, `www.`, or `staging.` or `development.` in those
environments); no staff client is ever on the patients' site. New for
production: with `NODE_ENV=production` (production and AWS staging), a staff
client's host must be one of its own product's sites in section 53's table
(`lab.healthidentitydirectory.com` or `lab.staging.healthidentitydirectory.com`
for `lab`, and so on), so its sign-ins pass that product's gate; another host
is refused at start-up. No wildcard, administration or issuer host; no port or
IP address in production.

The product site is the origin the edge names in `X-HID-Edge-Origin` (the
edge deletes any value a client sends). Every answer below carries
`Cache-Control: no-store` and `Referrer-Policy: no-referrer`; redirects are
`303` to configured addresses or the checked return path, never to an
address read from the request.

| Route (under `/api/v1`) | Answer |
| --- | --- |
| `GET /auth/sso/start?return_to=<path>[&prompt=none\|login]` | With a live session of this product (the session's kind is the client's and, for staff, it was issued for this site's product), unless `prompt=login`: `303` to `return_to`. Otherwise `303` to the provider's authorization endpoint (`client_id`, `redirect_uri=https://<host>/api/v1/auth/sso/callback`, `response_type=code`, `scope=openid`, `state`, `nonce`, S256 `code_challenge`, `max_age` = the absolute lifetime of the client's kind (`AUTH_ABSOLUTE_TTL_SECONDS` for staff, `AUTH_PATIENT_ABSOLUTE_TTL_SECONDS` for patients), `prompt` when given) with the transaction cookie. `return_to` must be a page path on this host (no other host, scheme, `//`, `\`, dot segment, encoded `/`, `\` or control character, encoded unreserved character, fragment, `/api/` route or Health ID); anything else becomes `/`. Over a live session, `prompt=login` makes the callback accept only that session's account and end the earlier sign-in. Provider unreachable: `303` to the client's `sign_in_path` |
| `GET /auth/sso/callback` | Signed in: the three session cookies a sign-in sets, `303` to the transaction's return page. A quiet attempt answered `login_required` (or `interaction_required`, `consent_required`, `account_selection_required`): `303` to the provider again, without `prompt`, with a new transaction. Anything else, the product gate's refusals included: no session, `303` to `sign_in_path`, nothing in the address |
| `POST /auth/sso/backchannel-logout` | Form `logout_token`, server to server, no cookie, CSRF token or Origin. `200` (empty) when accepted; `400 SSO_LOGOUT_TOKEN_INVALID` when refused (also a reused `jti`); `413` over 16 KiB; `503 SSO_PROVIDER_UNAVAILABLE` when the key set cannot be read |
| `POST /auth/sso/logout` | Product sign-out. With a live session it is admitted exactly as `POST /auth/logout` (a session, by bearer or by cookie with its Origin and CSRF checks; any session kind, an account-only outreach session included), and today's sign-out runs first (the session ends, the cookies are cleared, `auth.logout` is audited). With no live access token (none, or one that no longer verifies) it still answers, as hid-system#142 did and the patient website relies on: the request must come from an allowed Origin (`403 ORIGIN_DENIED` otherwise, unless it names a bearer token); a refresh cookie must come with its CSRF token (`403 CSRF_VALIDATION_FAILED` otherwise; nothing ends, nothing is cleared); a sign-in of the client's kind that the refresh cookie could still renew is ended as today's sign-out ends one (reason `logout`, a `logout` session event, `auth.logout` audited), and with none nothing ends; the cookies are cleared. When a sign-in was ended, every other unrevoked sign-in of that account and kind ends too (reason `sso_logout`). Then `200 { "endSessionUrl": "<end_session_endpoint>?client_id=…&post_logout_redirect_uri=https%3A%2F%2F<host>%2F" }` for the frontend to open. It never carries `id_token_hint`. Provider unreachable: `503 SSO_PROVIDER_UNAVAILABLE` (this product is signed out all the same). `POST /auth/logout` itself is unchanged (`204`) |

Cookies of the hand-off, each `HttpOnly`, `Secure`, `Path=/`, no `Domain`,
`SameSite=Lax`: `__Host-hid_sso_tx_<16 hex>` (the transaction: state, nonce,
PKCE verifier, return page, client; HMAC-signed with a key derived from
`AUTH_SIGNING_SECRET`; 10 minutes; spent once, by digest, in
`auth.sso_spent_tokens`; cleared by its callback) and `__Host-hid_sso_fallback=1`
(2 minutes after start or callback sent the browser to `sign_in_path`; while it
is present start never hands off quietly, and while the provider stays
unreachable it sends the browser to `/`, so no page loops).

### The session: a password sign-in on that site (Q88, Q92 B)

The callback issues the session through `TokenService.issue`, the code a
password sign-in uses, for staff and patients alike:

- **Staff.** The ID token must say the person signed in with a password
  (`amr` contains `pwd`; a second factor the provider also lists is
  accepted, never required); otherwise it is refused (`staff_password`). The
  session's product is the client's site's product (section 53), taken from
  the configured client and never from the request (a navigation from `auth.`
  carries no product `Origin`). So the same product gate applies: only the
  memberships admitted on the site (section 53's `facilityAdmittedOnProduct`:
  the Q88/Q90 permission and kind rule, then Q97's own-job rule, so a
  hospital clinical membership opens only `ehr.` and `migrate.` through
  single sign-on too), and the session's `actor.products` lists every site
  the login can open, as for a password sign-in; `403 PRODUCT_NOT_AUTHORISED` or `403
  NO_ACTIVE_FACILITY_MEMBERSHIP` refuse it, recorded exactly as for a password
  sign-in (one `auth.login.refused` audit row with `reason` and `product`, plus
  `singleSignOn`; no `login_failed` row, nothing counted towards the lockout),
  and the browser is sent to the site's own sign-in page with no session; a
  verified staff login with no membership gets its account-only session on
  `outreach.` only, with `outreach.`'s short idle lock; and the refresh token
  is bound to the product (`<session>.<secret>.<product>.local`), so refresh
  and every request keep the gate exactly as for a password sign-in.
- **Patients** on the patients' site (`web`), as a patient password sign-in.

The account must be active and not disabled. The family records the client,
the provider `sid` and the provider `auth_time` (`auth.session_single_sign_on`;
the ID token is not kept). The sign-in's absolute end, and a patient's
recent-sign-in check (`PATIENT_RECENT_AUTH_REQUIRED`), count from that
`auth_time`; idle and absolute lifetimes are otherwise those of a password
sign-in of that kind and site. A provider sign-in older than the account's
`password_changed_at` (five seconds' allowance) is refused
(`stale_provider_sign_in`), so a provider session from before a password
recovery opens nothing. The session is issued only at the account token
version read in the same statement as `password_changed_at`; a reset or
recovery that commits between that check and the issue raises the version, and
the hand-off is refused the same way (`stale_provider_sign_in`). Every other check of #142 is kept: `state` (single
use), `nonce`, S256 PKCE, `iss`, `aud`/`azp`, `exp`, `iat` within five
minutes, `auth_time` against `max_age`, `sid`, `sub` an account id,
`hid_kind` the client's kind, asymmetric signatures only.

A success is audited as a password sign-in's (`auth.login`, with
`singleSignOn` and, for staff, `product`); its session event
`login_succeeded` carries `sso_client`. A refusal other than the product gate
is a `login_failed` session event with `authentication_method: "sso"`, the
client and a reason (never a token, code or account value).

### Sign-out everywhere

Back-channel logout ends every unrevoked staff or patient sign-in that the
provider session `sid` opened, whichever product (revocation reason
`sso_logout`, a `revoked` session event each, one `auth.sso.backchannel-logout`
audit row), or, when the token names only `sub`, every staff and patient
sign-in of that account. Product sign-out also ends every other sign-in of
the account of the same kind, including one made on a product's own sign-in
page and the account's sign-ins on other devices. The other sites keep their
cookies until a request reaches Identity: then a refused `POST /auth/refresh`
clears them, as today, and so does a refused `GET /auth/session` on a single
sign-on site when nothing of the sign-in can still renew. That refused refresh
of a sign-in ended with reason `sso_logout` is an ended sign-in, not a stolen
refresh token: `401`, one `refresh` session event with outcome `denied` and
details `{ reason: "session_ended", revocation_reason: "sso_logout",
session_kind }`, and its family is left as it is. No `reuse_detected` event is
written for it. A refresh of a session ended for any other reason is answered
as production answers it today.

### What the provider must do (to confirm before switching on)

Discovery at `<issuer>/.well-known/openid-configuration` whose `issuer` is
exactly `AUTH_SSO_ISSUER` and whose authorization, token, key-set and
end-session endpoints are all on that origin; the code flow; S256 PKCE; ID
tokens signed with ES256, PS256, RS256 or EdDSA; ID token claims `iss`, `aud`
= client id, `exp`, `iat`, `nonce`, `sub` = the Identity account id (UUID),
`sid`, `auth_time`, `hid_kind` (`staff` or `patient`) and, for staff, `amr`
containing `pwd`; a token response with `access_token` and `token_type` as
well as `id_token`; logout tokens per Back-Channel Logout 1.0; and, per
client, `redirect_uris`, `post_logout_redirect_uris` and
`backchannel_logout_uri` as above, with `backchannel_logout_session_required`,
PKCE required and no consent screen. The provider ends its sessions whenever
the account's `token_version` changes (suspension, reactivation, password
recovery, deletion).

### Database (0127)

`auth.session_single_sign_on` (family, account, client, provider sid,
authenticated at; one row per sign-in family, only for the root session of a
staff or patient sign-in of the client's kind, never changed or deleted:
`auth.guard_session_single_sign_on_change()`) and `auth.sso_spent_tokens`
(purpose, sha256 digest, expiry). `hid_identity_runtime` holds `SELECT,
INSERT` on the first and `SELECT, INSERT, DELETE` on the second; no other
runtime holds anything on either. The suite is
`services/ehr-api/database/tests/sso-relying-party.integration.sql`.

## FR-1. No typed reason for a first signature or a first activation (wave 1, no migration)

Owner decision of 18 November 2026: signing a note or activating a
prescription for the first time needs no typed reason. A reason is still
needed to change anything already signed or active. ehr-api only; no
migration, no new setting. `schema.integration.sql` is unchanged.

### Request bodies

`changeReason` becomes optional in three bodies: `PATCH
/ehr/patients/:patientId/encounters/:encounterId/clinical-notes/:noteId`
(UpdateClinicalNote), `PATCH .../prescriptions/:prescriptionId`
(UpdatePrescription) and `PATCH .../lab-requests/:requestId`
(UpdateLabRequest). Q105 adds two more: `PATCH
/ehr/patients/:patientId/encounters/:encounterId` (UpdateEncounter) and
`POST .../clinical-notes/:noteId/revisions` (new note text). When it is
sent, the rules are unchanged: a string, trimmed, 3 to 500 characters,
never `null` (`400` from validation otherwise). Diagnosis updates and
vitals corrections still require it in the body.

### When the server records a fixed reason

| Change | Typed reason | What is recorded in `ehr.record_versions.change_reason` |
| --- | --- | --- |
| A draft note signed (`status: "signed"`) with no other field (no `title`), and the note's version history shows it was never signed or amended | Not needed | `First signature (no reason needed)` |
| A draft prescription activated (`status: "active"`) with no other field (no `frequency`, `instructions` or `endsOn`; `allergyAcknowledgement` may be sent), and its version history shows it was never active, on hold or completed | Not needed | `First activation (no reason needed)` |
| Either of the above with a typed reason | Optional | The typed reason |
| Q105 adds: a lab request's first activation, starting and finishing a visit, and edits to a draft note, prescription or lab request that was never signed or active (see the Q105 section for the conditions and the recorded reasons) | Not needed | The Q105 fixed reason |
| Anything else: amend, hold, resume after a hold, stop or cancel (drafts included), entered in error (drafts and visits included), completing an order, any change to something already signed or active, a visit's chief complaint | **Required** | The typed reason |

"First" is checked against the record's version history, not only its
current status, and fails closed: if the record's create version cannot be
read, a reason is required. The `record_versions` row still records who
changed it and when, as before.

A missing reason where one is required answers:

```
400 { "code": "CHANGE_REASON_REQUIRED", "detail": "Please say why you are changing this.", ... }
```

before anything is written. For prescriptions the reason rule is decided
before the allergy check; the allergy check itself is unchanged, so an
allergy match on a first activation still answers `409
ALLERGY_ACKNOWLEDGEMENT_REQUIRED` until the acknowledgement is sent. For lab
requests and visits, a change that can never go without a typed reason
answers the `400` before the request reaches the database; one that might
(a lab request's first activation or draft edit, a visit's start or finish)
is decided under the row lock (Q105).

### Audit

When a fixed reason is used, the update's audit row (`ehr.note.update` or
`ehr.prescription.update`) carries `fixedReason: "first_signature"` or
`"first_activation"`. Q105 adds `"draft_edit"`, `"visit_start"` and
`"visit_finish"`, and the same field on `ehr.lab-request.update`,
`ehr.encounter.update` and `ehr.note-revision.create`. With a typed reason
the audit details are unchanged (the typed text is never in the audit row).

### Extended by Q105

Owner question 6 was answered yes on 18 November 2026: the first activation
of a lab request, starting and finishing a visit, and edits to drafts no
longer need a typed reason. The request bodies, the table, the `400` and
the audit above include it; the Q105 section has the conditions and the
recorded reasons. For notes and prescriptions, a draft edit (and an edit
sent with the first signature or first activation) now records a fixed
reason too.

### Screen change needed (Akos frontend branch)

The note "Sign" and prescription "Activate" actions may send no
`changeReason`. Since Q105, starting or finishing a visit, a lab request's
first send and draft edits may send none too (see Q105's Website section).
Every other change keeps asking for a reason and shows the server's plain
message on `CHANGE_REASON_REQUIRED`.

## EHR-C1. The open visit today, and starting a visit without a duplicate (wave 1, no migration)

Akos P0-2 and N-3. ehr-api only; no migration, no new setting. "Today" is
the calendar day in Lagos (`Africa/Lagos`, UTC+1) until international
settings (P2-4). Both routes still need the patient's consent (normal
`read_records` or `write_records` grant) until the waiting list (EHR-C7)
lands; a refusal is `403 CONSENT_REQUIRED` and is audited as today.

### `GET /ehr/patients/:patientId/encounters/open-today`

Permission `ehr.encounter.read`. `patientId` is the UUID (never a Health
ID). Answers `200`:

```json
{ "day": "2026-11-18", "timeZone": "Africa/Lagos", "encounter": { ...visit... } }
```

`encounter` is the newest visit of this patient at this facility that is
open (`planned`, `in_progress` or `on_hold`) and was started on today's Lagos
day (from 00:00 to before 24:00 Lagos time), or `null` when there is none.
The imported paper records visit is never returned. The visit has the same
fields as `GET .../encounters/:encounterId`. Audited as
`ehr.encounter.open-today` with `day` and `found` (true or false).

### `POST /ehr/patients/:patientId/encounters` with `reuseOpenVisit`

The create body gains `reuseOpenVisit` (optional boolean, never `null`).

- Absent or `false`: exactly as before (the Idempotency-Key digest of a body
  without it is unchanged, and the answer has no new field).
- `true`: only with `status` `planned` or `in_progress` (otherwise `400
  REUSE_OPEN_VISIT_NEEDS_OPEN_STATUS`, "To use the open visit today, start
  the visit as planned or in progress."), and only with a `startedAt` on
  today's Lagos day by the server's clock (otherwise `400
  REUSE_OPEN_VISIT_STARTED_AT_NOT_TODAY`, "To use the open visit today, the
  visit must start today (Lagos time). Check the date and time on this
  device."). So a device whose clock is behind cannot create a visit dated
  yesterday that no later lookup finds, and a planned visit for another day
  is booked without `reuseOpenVisit`. Both checks run before the database
  is touched. The server takes a transaction
  lock for this patient at this facility
  (`pg_advisory_xact_lock(hashtextextended('ehr.open-visit:<facility>:<patient>', 0))`)
  **before** it looks for today's open visit, and holds it until the
  transaction ends. If an open visit today exists, it is answered and
  nothing is created; otherwise the visit is created. Two requests at the
  same moment therefore give one visit.

The answer is `201` with the visit plus `reusedOpenVisit: true` (an
existing visit) or `false` (a new one). When `reusedOpenVisit` is `true`,
the answer is the existing visit as it is: its `encounterType`, `status`,
`startedAt` and `chiefComplaint` are the existing visit's, not the request's
(an `emergency` request can get back an `ambulatory` visit that is
`on_hold`); the screen shows the visit it got back. An idempotent replay of
the same request answers the same visit, with `reusedOpenVisit: false` only
when that request created it: the visit's create version in
`ehr.record_versions` has the same correlation id and account as the
Idempotency-Key's create version (both are written by the request that
created them). Only if either version cannot be read does the replay fall
back to comparing creation times. A client must not send the same
`X-Correlation-Id` on two different requests. The audit row
(`ehr.encounter.create`) carries `reusedOpenVisit` and `day`.

### Screen change needed (Akos frontend branch)

Before "Start visit", read `open-today` and offer to continue the open
visit; when starting, send `reuseOpenVisit: true` so a double tap or two
staff at once do not make two visits.

## EHR-C3. Latest vitals for a patient (wave 1, no migration)

Akos P1-14. ehr-api only; no migration, no new setting.

### `GET /ehr/patients/:patientId/vitals/latest`

Permission `ehr.vital.read`. `patientId` is the UUID (never a Health ID).
Read under the patient's consent (`read_records`), like every vitals read.
A refusal answers `403 CONSENT_REQUIRED` and is audited (`ehr.vital.latest`,
outcome `denied`); a read is audited as `ehr.vital.latest` with
`measureCount` (never the values). Answers `200`:

```json
{
  "facilityId": "<uuid>",
  "measures": {
    "bloodPressure": { "value": { "systolicMmhg": 128, "diastolicMmhg": 84 }, "recordedAt": "...", "vitalId": "<uuid>", "encounterId": "<uuid>", "corrected": false },
    "pulseBpm": { "value": 76, "recordedAt": "...", "vitalId": "<uuid>", "encounterId": "<uuid>", "corrected": true },
    "temperatureC": { "value": 37.2, "...": "..." }
  }
}
```

Rules:

- Only this facility's vitals for this patient.
- For each measure (`heightCm`, `weightKg`, `temperatureC`, `pulseBpm`,
  `respiratoryRate`, `bloodPressure`, `oxygenSaturationPercent`) the newest
  reading (by `recordedAt`, then entry time) that has that measure. A measure
  with no reading is left out of `measures`.
- The vital's current correction is applied first (the correction's values
  over the original ones, as the patient record already applies them);
  `corrected` says whether the reading's current correction set this measure
  (per measure, not per reading: a correction that changes only the pulse
  leaves the weight of the same reading `corrected: false`; for
  `bloodPressure`, true when the correction set either half of the pair).
- Blood pressure is one measure and is always the systolic and diastolic
  pair from the same reading; it is never mixed across readings.
- Vitals of a visit entered in error are left out, and so is a single
  reading marked entered in error (EHR-C8b, migration 0142): the next newest
  reading is used.
- Values are JSON numbers (the per-visit vitals list still returns numeric
  columns as strings, unchanged).

### Screen change needed (Akos frontend branch)

The patient header or chart may show "Latest vitals" from this route, one
call per patient, and label each value with its date.

## EHR-C8a. A completed visit entered in error (wave 1, no migration)

QA open question. ehr-api only; no migration, no new setting.

### `PATCH /ehr/patients/:patientId/encounters/:encounterId`

A `completed` visit may now move to `entered_in_error` (before, a completed
visit could not change status). The body is the usual UpdateEncounter body,
and **a typed `changeReason` is required** (3 to 500 characters; it is
recorded in `ehr.record_versions` as for every change). Since Q105 the body
may leave `changeReason` out, but only to start or finish a visit; entering
a visit in error still needs a typed one:

```json
{ "expectedRowVersion": 3, "status": "entered_in_error", "changeReason": "Wrong patient chosen" }
```

Refusals. The two `400`s come first, before the visit is read; the `409`s
are checked under the visit's row lock, before anything is written:

| Answer | When |
| --- | --- |
| `400` (validation) | A `changeReason` shorter than 3 characters after trimming (a blank one included), longer than 500, or `null` |
| `400 CHANGE_REASON_REQUIRED` "Please say why you are changing this." | No `changeReason` (Q105 lets the body leave it out, but only for a start or finish) |
| `409 IMPORTED_VISIT_NOT_ENTERED_IN_ERROR` "The imported paper records visit cannot be marked as entered in error." | The visit is the patient's imported paper records visit (0113) |
| `409 VISIT_HAS_OPEN_ORDERS` "Cancel or stop this visit's prescriptions and lab requests, drafts included, before marking it as entered in error." | The visit still has a `draft`, `active` or `on_hold` prescription or lab request (so no pharmacy or lab keeps acting on a visit that should not exist; a draft counts because it could otherwise be activated later) |
| `409 VISIT_HAS_SIGNED_NOTES` "Mark this visit's signed notes as entered in error before marking the visit as entered in error." | The visit still has a `signed` or `amended` note (so the patient's own record never lists a note of the visit; see below) |
| `409 INVALID_ENCOUNTER_TRANSITION` | A completed visit to any status other than `entered_in_error` (unchanged) |

On success the audit row (`ehr.encounter.update`) carries
`completedVisitEnteredInError: true`. Entering a planned, in-progress or
on-hold visit in error is unchanged.

### Nothing new on a visit entered in error (any visit, not only a completed one)

Every path that adds to a visit or starts something on it now reads the
visit first, under a `FOR SHARE` row lock, and refuses a visit entered in
error with
`409 VISIT_ENTERED_IN_ERROR` "This visit was marked as entered in error. Nothing new can be added to it or started on it."

| Route | Refused on a visit entered in error | Still allowed |
| --- | --- | --- |
| `POST .../encounters/:encounterId/prescriptions` | always | |
| `PATCH .../prescriptions/:id` | activate, resume, complete, any edit | `on_hold`, `cancelled`, `entered_in_error` |
| `POST .../prescriptions/:id/pharmacy-work-item` | always (before the pharmacy is called) | |
| `POST .../encounters/:encounterId/lab-requests` | always (before the laboratory is called) | |
| `PATCH .../lab-requests/:id` | activate, resume, complete, any edit | `on_hold`, `cancelled`, `entered_in_error` |
| `POST .../lab-requests/:id/lab-work-item` | always (a read, no lock: this route writes nothing in the EHR) | |
| `POST .../encounters/:encounterId/clinical-notes` | always | |
| `PATCH .../clinical-notes/:id` | sign, title change | `entered_in_error` |

The visit is locked before the order or note row, in every path. Marking a
completed visit as entered in error locks the visit `FOR UPDATE` before it
counts orders and signed notes, so a concurrent activation, resume or
signature either commits first (and the count refuses with 409) or waits and
then gets `409 VISIT_ENTERED_IN_ERROR`. `FOR SHARE` does not conflict with the
`FOR KEY SHARE` that foreign keys take, so orders on the same visit do not
wait for each other. A replay of an Idempotency-Key that was already
completed is answered as before.

### What the patient sees afterwards

- The patient's own record (`GET` patient self records) lists only completed
  visits, so the visit disappears from it.
- The notes in that read are unchanged for the patient: a signed note of a
  visit that is not completed yet is still listed, as before. The read leaves
  out a note only when its visit can be seen and is entered in error
  (`not exists (... status = 'entered_in_error')`). The patient-self policy on
  `ehr.encounters` hides every visit that is not completed, so for the patient
  this changes nothing; a completed visit entered in error has no signed note
  left (`VISIT_HAS_SIGNED_NOTES`), so its notes never reach the patient.
- The emergency read (staff, who can see every visit at the facility) now
  leaves out notes of a visit entered in error.
- Known gap, unchanged from before: a planned, in-progress or on-hold visit
  can still be entered in error with signed notes in it (that path has no new
  check), and the patient's record still lists those notes. Closing it needs
  a database helper the patient's read can call (a migration), or the same
  `VISIT_HAS_SIGNED_NOTES` rule on that path: an owner decision.
- The patient chat reads visits, notes, prescriptions, tests, diagnoses and
  vitals only from completed visits (unchanged; the database's patient-self
  policies hide diagnoses and vitals of other visits).

### Screen change needed (Akos frontend branch)

Offer "Entered in error" on a completed visit, ask for the reason, and show
the plain message of each `409` (for open orders, link to the visit's
prescriptions and lab requests).

## ID-0. NIN status on staff answers, and the NIN service breaker (Akos wave 1, no migration)

Owner decision of 18 November 2026: screens say "NIN Verified" or "NIN Not
Verified". The service answers one field with two values and the screen
shows the words.

### `ninStatus`

`ninStatus` is `"verified"` or `"not_verified"`. No other value is ever
returned, and no stored verification value is passed through as it is.

- `"verified"`: the patient holds a NIN that was checked and has not been
  revoked (`identity.patient_identifiers`: `identifier_type = 'nin'`,
  `verified`, `revoked_at is null`).
- `"not_verified"`: everything else, including a NIN that was revoked.

Added to:

- `POST /api/v1/identity/patient-lookup`: `patient.ninStatus`, beside
  `patient.version`. The lookup is audited as before
  (`identity.patient.lookup`).
- Every registration-case answer (`POST identity/nin/resolve`,
  `GET identity/registration-cases/:caseId`, `approve-new`,
  `link-existing`, and their replays): top-level `ninStatus`. A case is
  `"verified"` when its NIN was checked and, once the case points at a
  patient, that patient still holds a checked NIN that is not revoked. Every
  case today has a checked NIN; `"not_verified"` cases arrive with ID-2.
- Desk search cards (ID-3a, lane B) use the same rule:
  `services/identity-api/src/identity/nin-status.ts` exports
  `patientHasVerifiedNinSql()` and `ninStatusOf()`.

### `GET /api/v1/identity/registration-capabilities`

Same permission and headers as before (`identity.registration.write`,
`X-Facility-Id`). The answer gains `nin.available` and `withoutNin`:

```json
{
  "nin": { "enabled": true, "state": "test-only", "available": true },
  "withoutNin": { "enabled": false },
  "newPatientRegistrationRequiresNin": true
}
```

Staging (deferred) answers
`{"nin":{"enabled":false,"state":"deferred","available":false},"withoutNin":{"enabled":false},"newPatientRegistrationRequiresNin":true}`.

- `nin.available` is `false` when NIN checks are off (`enabled: false`) or the
  breaker below is tripped; otherwise `true`.
- `withoutNin.enabled` is `false` until ID-2 (0130) ships desk registration
  without a NIN. `newPatientRegistrationRequiresNin` stays `true` until then.

### The breaker

Kept in memory in each Identity process (no table, no secret, no setting).

- A `503` from the NIN service trips it at once.
- Three other failures (a `5xx`, a bad answer, a network error) within 5
  minutes trip it.
- A NIN that does not match (`422 NIN_VERIFICATION_FAILED`), or that the NIN
  service has no record of (`422 NIN_NOT_VERIFIED` since Q117, section Q108),
  is an answer, not a failure, and does not count. Nor does a `4xx`.
- While tripped, `POST identity/nin/resolve` answers `503` with code
  `NIN_PROVIDER_UNAVAILABLE` and detail "The NIN service is not answering
  right now. Please try again in a minute." without calling the service. The
  refusal is audited (`identity.nin.verify`, outcome `failure`). A replay of
  an earlier request is still answered.
- After 60 seconds one check is let through. While that check waits for its
  answer, other checks are refused as above (so a busy desk does not send a
  burst of charged checks to a service that may still be down). Success
  closes the breaker and clears the count; a failure trips it again; a `4xx`
  leaves it as it was and lets the next check through. A check with no
  answer after 60 seconds no longer holds the place.
- NIN checks switched off (`NIN_PROVIDER_MODE=unavailable`) are a setting,
  not an outage: the breaker is not touched and no warning is logged. The
  desk gets `503` `NIN_PROVIDER_UNAVAILABLE`, "NIN verification is not
  configured", every time (not "try again in a minute"), audited as below.
  Deferred staging is unchanged (`NIN_PROVIDER_DEFERRED`).

Every failed `identity.nin.verify` audit row says whether the NIN was sent
to the NIN service. Details are `{ provider, errorType, code, providerCalled }`:
`providerCalled: true` when the service was asked and the check failed;
`providerCalled: false` when nothing was sent (deferred, switched off, or the
breaker refused it, which also adds `breaker: "open"`). `code` is the problem
code (for example `NIN_PROVIDER_UNAVAILABLE`). No NIN is ever written.

Every counted failure writes one warning log line with
`event: "identity.nin_provider.unavailable"`, the provider name, the error
code, the HTTP status, the failures in the last 5 minutes, the breaker state
and the correlation id. It never holds a NIN, a name or a date of birth.

### Screen change (Akos's frontend branch)

Show `ninStatus` as "NIN Verified" or "NIN Not Verified" on the patient
lookup and registration-case screens. When `nin.available` is `false`, tell
the desk the NIN service is not answering and to try again in a minute. Do
not offer registration without a NIN until `withoutNin.enabled` is `true`.

### Tests

`services/identity-api/src/identity/nin-status.spec.ts` (verified,
not_verified and revoked on the lookup and the case answer; breaker trip,
window, retry, recovery, log event; one check at a time while retrying, with
two desks at once; checks switched off do not trip it; the audit row says
whether the NIN was sent; capabilities; no answer contains the word the
owner ruled out). `nin-deferred-staging.spec.ts` exact bodies updated.

## Q108. Desk NIN check through QoreID (owner "Q108 A", no migration)

`POST /api/v1/identity/nin/resolve` can now check the NIN with QoreID, the
same check app. patient enrollment makes. No Terraform change: it is chosen
from settings production already has.

### When the desk uses QoreID

- `NIN_PROVIDER_MODE=deferred` (staging) and `NIN_PROVIDER_MODE=test` are
  unchanged.
- `NIN_PROVIDER_MODE=unavailable` with `QOREID_ENABLED=true`: the desk uses
  QoreID. Before every check Identity reads QoreID's switch, the same gate as
  patient enrollment: `QOREID_ENABLED`, `QOREID_NIN_ONLY_ENROLLMENT_ENABLED`
  and the admin integration control for QoreID NIN checks
  (`platform.integration_runtime_provider('qoreid','patient_nin')`), never a
  cached answer. While the switch is off the desk gets today's answer: `503`
  `NIN_PROVIDER_UNAVAILABLE`, "NIN verification is not configured", nothing
  sent, the breaker not touched, audited with `provider: "qoreid"` and
  `providerCalled: false`.
- `NIN_PROVIDER_MODE=unavailable` with `QOREID_ENABLED=false`: NIN checks stay
  off, as before.

Pausing QoreID NIN checks in the admin console pauses the desk check, app.
patient enrollment and the patient's own NIN check together (they share the
`patient_nin` control).

### The sealed demo and QA tenants (0098, 0123)

The seals' signed rules say a demo account "never causes a QoreID call" (0098
G6), a QA account "consumes no QoreID quota" (0123 G6q) and "facility
registration needs a QoreID NIN check, refused for QA" (0123 D9). Both seals
relied on QoreID's quota (`platform.consume_qoreid_quota`) refusing their
accounts, and the desk's QoreID check takes no quota (Q109). So, after the
switch check and before anything else is read or sent, Identity asks the seals
whether the desk's facility or its staff account is a member of the sealed
demo or QA tenant (`identity.sealed_demo_facility`,
`identity.sealed_qa_facility`, `identity.sealed_demo_ids('account')` and
`identity.sealed_qa_ids('account')`, which 0098 and 0123 grant Identity's
runtime). For a sealed desk NIN checks are off, as they were before Q108:

| The seal | Desk answer | `identity.nin.verify` audit |
| --- | --- | --- |
| the facility or the account is the demo's or QA's | `503 NIN_PROVIDER_UNAVAILABLE`, "NIN verification is not configured" | `failure`, `providerCalled: false`, `sealedTenant: true` |
| it cannot be read | `503 NIN_PROVIDER_UNAVAILABLE`, "NIN checks cannot be started right now. Please try again in a minute." (it fails closed) | `failure`, `providerCalled: false` |
| neither | the check goes on as below | |

Nothing is sent to QoreID, the holder read (a NIN on a Health ID, below) and
0137's guard and its stored answers are never reached, so a sealed desk can
neither pay for a check nor compare its details with a real person's stored
record, and the breaker is not touched. `registration-capabilities` says NIN
checks are off at such a desk (below). The test provider
(`NIN_PROVIDER_MODE=test`), which sends nothing anywhere, does not ask the
seals. Proved on PostgreSQL, as Identity's runtime role, by
`services/ehr-api/test/database/desk-nin-holder.integration.sql` (2a-2g).

### The check

Only the NIN is sent (QoreID's NIN-only check). Identity compares the record
QoreID returns with the name and date of birth the desk entered (letter case
and spacing ignored, first and last name in that order):

| QoreID's answer | Desk answer | Audit `ninCheck` |
| --- | --- | --- |
| the record matches | the case is recorded with `verification_provider = 'qoreid'`, QoreID's reference and the time; `ninStatus: "verified"` ("NIN Verified") | `match` (`identity.nin.verify`, `success`, written before the case; and on `identity.nin.resolve`) |
| QoreID has no record of the NIN: its "no record", or its "not found" (`404`); or its check is not finished ("incomplete") | `422 NIN_NOT_VERIFIED`, "This NIN could not be verified. Check the number and try again." (owner Q117: the same code and text as sign-up and the profile; for "incomplete" the implementer's choice, to be confirmed by the owner, and the profile answers it 200 `state: "incomplete"`); QoreID's answer, never counted as a failure | `no_match` (`identity.nin.verify`, `denied`) |
| the name or date of birth differs | `422 NIN_VERIFICATION_FAILED`, "The name or date of birth does not match the NIN record. Check the spelling and the date of birth." | `name_mismatch` (`identity.nin.verify`, `denied`) |
| QoreID fails (5xx, timeout, network, bad answer) | QoreID's own `5xx` problem (its timeout, `504 QOREID_TIMEOUT`, with `retryAfterSeconds: 60`, as the guard's 504), which the browser gets as the gateway's `503 UPSTREAM_UNAVAILABLE` ("What the website gets", below); counts toward the breaker | `provider_error` (`identity.nin.verify`, `failure`, `providerCalled: true`) |
| (0137) the guard refuses or reuses an answer | see "One QoreID check per NIN" below | |

QoreID's `404` was `502 QOREID_PROVIDER_REJECTED` here, and its "no record"
(and "incomplete") `422 NIN_VERIFICATION_FAILED`, "The NIN could not be
verified", before Q117.
The desk's `no_match` from any NIN provider (the test provider's included) is
now `422 NIN_NOT_VERIFIED` with the owner's text; only a record whose name or
date of birth is not the desk's is `422 NIN_VERIFICATION_FAILED`.

A record is any the QoreID adapter can read a name and a date of birth from
(a real date from 1800, not in the future): a record born before 1900 is
QoreID's answer like any other and, since the desk's own date of birth is from
1900, is answered "does not match" (and counts as an answer for the breaker),
never `502`.

The case keeps the desk's spelling of the name (it equals the record's but
for letter case and spacing) and the desk's sex, or the record's when the desk
gave none and the record's is known and not "unknown". The case keeps nothing
else from the record but QoreID's reference; the desk's answers, audit rows
and logs never name the record's details. QoreID's answer itself is kept by
0137's guard, encrypted, as on every path (docs/QOREID_VERIFICATION_CONTRACT.md,
"One QoreID check per NIN"): the NIN-only record (name, date of birth, sex,
and the middle name, phone, home address and photo when QoreID sends them) for
as long as 0137 keeps a record (90 days from this first check, Q110 and Q115)
when it matched the desk's details, and 24 hours when it did not (probably
someone else's NIN, as a profile check keeps a record it did not match), each
until a later use keeps it longer (below); "no record" and QoreID's `404` for
24 hours.

### A stored record the desk uses is kept by 0137's begin (Q115)

Owner Q115 (it changes Q110's 90 days from each match): a stored NIN record
for someone not on a Health ID is kept 90 days from the first check (when that
check matched; one that did not is kept 24 hours, below), and each later use
(the desk, sign-up or the profile) keeps it at least 30 days from that use; it
ends at whichever is later, the first check plus 90 days or the last use plus
30 days. 0137 (#276, Rahman's, as built at adf5e14a) holds that as one rule,
`identity.qoreid_nin_record_used(lookup, key version)`, granted to no role:
the record's end becomes the later of its current end and now plus 30 days (it
never shortens a keep, changes nothing but the end, and keeps only a live
record, complete or not, under the caller's key version, for a NIN whose login
was not deleted). `begin_qoreid_nin_check` applies it to every stored record
it answers, whichever path asks. The first check's 90 days are 0137's own
(`finish_qoreid_nin_check`).

The desk's part: none of its own. The desk gets a stored record only from the
guard's `begin` (`verifyNinRecord`, path `desk`), which has kept it by that
rule before the desk compares its name and date of birth, so every desk check
answered from a stored record (0137's outcome `record`, complete or not,
whichever path stored it: a desk or profile check whose details did not match
it, a sign-up, an earlier desk check) is a use of it, kept 30 days from that
use. That holds whether the desk's details then match the record or not: a
"does not match" answered from a stored record is a use too (the owner
question below). A record whose first check did not match (a desk typo, or a
profile mismatch) is kept 24 hours; a later use within them keeps it 30 days
from that use, not until 90 days after the first check (an open owner
question, "What #276 settled, and what is left for it", below). A fresh
answer is the record's first check (90 days when it matched, 24 hours when it
did not). The desk makes no keep call of its own:
`NinCheckOnce.keepRecord` (0137's `identity.keep_qoreid_nin_record(lookup,
key version)`, the same rule for a use made without `begin`) would only
repeat what `begin` did, so the desk's earlier call after a match, its
`identity.nin.verify` row's `recordKept` and its
`identity.nin.record_keep_failed` log are removed. Nothing is sent to QoreID.

Any other stored answer keeps 0137's own time, which for anything but a record
is at most 7 days (`finish_qoreid_nin_check` refuses longer): "no record",
QoreID's "not found", and an answer HID cannot use (one the desk compares for
its readable name and date of birth is not a record, so its use keeps nothing
longer). A record that lacks something a sign-up needs (no recognised sex, a
photo or home address HID cannot read) but whose name, date of birth and
QoreID reference can be read is kept as an incomplete record, as long as a
record, whichever path got it (a sign-up's own such answer included), so its
uses keep it like any other. 0137's own suite
(`services/ehr-api/test/database/qoreid-nin-check-once.integration.sql`)
proves the rule, `begin`'s use of it and `keep_qoreid_nin_record` on
PostgreSQL; the desk's earlier take-over of the row (`DeskNinRecordKeep`, the
key version `desk-keep-matched-record`, and
`desk-nin-record-keep.integration.sql`) is removed.

### A NIN already on a Health ID (Q110)

Owner Q110: once a NIN is on a Health ID, its checked answer stays with the
record, and the record is the answer: a NIN already verified on a Health ID
is never sent to QoreID from the desk, however long ago it was checked (0137's
stored answer may have ended). Before the NIN service is asked (after the
switch check and the seals, so not while NIN checks are off or at a sealed
desk), Identity reads the active
patient who holds this NIN verified and not revoked. A revoked NIN, or a
patient who is not active, is not a holder: such a NIN goes to the NIN service
as any other.

| The holder's record | Desk answer | `identity.nin.verify` audit |
| --- | --- | --- |
| the name and date of birth the desk entered are the record's (letter case and spacing ignored, first and last name in that order) | the case is `resolved_existing_identity` for that patient, with the identifier's own `verification_provider`, `verification_reference` and time | `success`, `ninCheck: "match"`, `providerCalled: false`, `healthIdRecord: true` |
| any other name or date of birth (the names the other way round, or a record without a date of birth, included) | `422 NIN_VERIFICATION_FAILED`, "The name or date of birth does not match the NIN record. Check the spelling and the date of birth.": the same code and text as a QoreID record that does not match | `denied`, `ninCheck: "name_mismatch"`, `providerCalled: false`, `healthIdRecord: true` |
| its check's evidence cannot be read (0011 requires it, so this should not happen) | `503 NIN_PROVIDER_UNAVAILABLE`, "NIN checks cannot be started right now. Please try again in a minute." | `failure`, `providerCalled: false` |

In every row nothing is sent to the NIN service, QoreID is not paid, 0137's
guard is not asked and nothing is kept there, and the breaker is neither asked
nor touched (the record answers while the breaker is tripped). A "does not
match" answer writes no case and names nothing from the record. If the patient
or the NIN changes between this read and the case being written, nothing is
written: `409 NIN_CHECK_IN_PROGRESS`, "The record for this NIN changed while
it was being checked. Please wait a minute, then try again.", with
`retryAfterSeconds: 60`, and the retry decides again. No NIN check is running
then: the code is 0137's only because the website's handling of it (wait
`retryAfterSeconds`, then retry with the same `Idempotency-Key`) is what this
needs; the text says what happened.

### One QoreID check per NIN (0137, Q109)

The desk's check goes through 0137's once-per-NIN guard (`NinCheckOnce`;
docs/QOREID_VERIFICATION_CONTRACT.md, "One QoreID check per NIN") as
`verifyNinRecord(nin, { correlationId: <this request's>, path: 'desk' })`:
the same gate and guard as sign-up's `verifyNin`, but any record QoreID
returned for the NIN will do, complete or not, because the desk compares only
the name and date of birth. A record kept as incomplete (no recognised sex, a
photo or a home address HID cannot read; a sign-up cannot enrol from it) by
any path, or an older answer kept as unusable with a readable name and date of
birth by a sign-up or a desk check (which ask with the NIN alone; a profile
check's is not reused here, see below), is compared, not paid for again, and
such a record checked at the desk is answered, not refused with `502`. The
desk keeps one it gets from QoreID as an incomplete record, as every path does
(as long as a record; 24 hours when it is not the desk's patient), so later
desk and profile checks of that NIN reuse it, and a sign-up refuses it from
storage (`502 QOREID_PROVIDER_RESPONSE_INVALID`, as the first time) without
QoreID being paid again (0137's `record_source` `nin_only`, #276 at
c780b095). A stored record is compared with the desk's name and date of
birth as a fresh one is, so correcting a name or a date of birth after "does
not match" is not charged again. The guard writes its own audit row
(`identity.qoreid.nin-check`, `path: "desk"`, the same `correlationId` as the
desk's `identity.nin.verify` row) saying whether QoreID was called or a stored
answer reused; never the NIN or its HMAC.

While a NIN's answer is kept or its check is running, QoreID is asked once
for it whichever path asks (sign-up, the profile, the desk) and the stored
answer is reused, except in these cases today. Each is a second charge for
the same NIN, and each is 0137's rule (#276, Rahman's), not changed here:

- A sign-up of a NIN whose kept record is an incomplete one a profile check
  got (asked with the name and date of birth, which may come back without
  what the NIN-only check returns) takes the NIN over, asks QoreID again and
  keeps the NIN-only answer. An incomplete record from a desk check or a
  sign-up (`nin_only`) is answered to a sign-up from storage.
- 0137 keeps a profile check's "no record" and an answer HID cannot use for
  the question it was asked with, and reuses them only for a check that asks
  the same question (`begin_qoreid_nin_check`: the row's `question_hmac` null
  or equal to the caller's). A profile check asks with the patient's name and
  date of birth; the desk and a sign-up ask with the NIN alone. So within the
  24 hours 0137 keeps a profile check's "no record", a desk check or a sign-up
  of the same NIN asks QoreID again and is charged again, and so does a
  profile check with other details (`nin-double-charge.spec.ts`: the
  profile's "no record", then a sign-up, 2 charges). QoreID's `404` is about
  the NIN, so 0137 keeps it for every question whichever path got it (#276 at
  c780b095): the profile's `404`, then the desk and a sign-up, 1 charge,
  each answered `422 NIN_NOT_VERIFIED` (`qoreid-nin-desk-once.spec.ts`). An
  answer a desk check or a sign-up got answers every question, a profile
  check's included.
- When `NIN_KEY_VERSION` changes, no answer kept under the old version is
  reused (0137 reuses only a row kept under the caller's key version): the
  next check of each such NIN, by any path, asks QoreID again, a record
  included, and keeps the new answer under the new version
  (`nin-double-charge.spec.ts`: "an answer stored under another NIN key
  version is not reused").

The guard's answers, as the desk gives them:

| The guard | Desk answer | `identity.nin.verify` audit | Breaker |
| --- | --- | --- | --- |
| a stored record | compared as a fresh one: the case, or `422` name mismatch (either way `begin` kept the record by 0137's Q115 rule as it answered, above) | as for a fresh answer, with `storedAnswer: true` | not counted: the retry place is freed, but the breaker is neither closed nor its failures cleared (QoreID was not asked) |
| a stored "no record" or "incomplete", or a stored QoreID "not found" (`404`) from any path | `422 NIN_NOT_VERIFIED`, "This NIN could not be verified. Check the number and try again." (Q117; for "incomplete" the implementer's choice, to be confirmed by the owner) | `denied`, `ninCheck: "no_match"`, `storedAnswer: true` | not counted; the retry place is freed |
| another check of this NIN is still running when this request's wait ends | `409 NIN_CHECK_IN_PROGRESS`, "We are still checking this NIN. Please wait a minute, then try again.", `retryAfterSeconds: 60` | `failure`, `providerCalled: false` | not counted; the retry place is freed |
| the NIN is held after a check QoreID may have charged | `409 NIN_CHECK_HELD`, "We could not finish checking this NIN. Please try again in 5 minutes." (or "... in 6 hours."), `retryAfterSeconds`: the time left | `failure`, `providerCalled: false` | not counted; the retry place is freed |
| this request's wait (`QOREID_TIMEOUT_MS`) ended before QoreID answered | `504 QOREID_TIMEOUT`, `retryAfterSeconds: 60`; the check goes on and its answer is kept for the retry | `failure`, `providerCalled: true`, `ninCheck: "provider_error"` | the wait counts as one failure, as a timeout; when the check later answers, that answer is recorded as a success; when it later fails, it is not counted again |
| its store could not be read (`NIN_CHECK_UNAVAILABLE`) | `503 NIN_PROVIDER_UNAVAILABLE`, "NIN checks cannot be started right now. Please try again in a minute." | `failure`, `providerCalled: false` | not counted |
| its NIN keys are missing | `503 NIN_PROTECTION_UNAVAILABLE` | `failure`, `providerCalled: false` | not counted |
| a stored answer HID cannot use (one without a readable name and date of birth) | `502 QOREID_PROVIDER_RESPONSE_INVALID`, as the first time | `failure`, `providerCalled: true`, `ninCheck: "provider_error"`, `storedAnswer: true` | not counted; the retry place is freed |
| the guard's own audit write or another part of HID failed (not QoreID) | the error as raised (the audit's `503`, or `500`) | `failure`, `providerCalled: true` (no `ninCheck`) | not counted; if this request's own QoreID check ended, how it ended is counted (an answer as a success); if it is still running, it is counted when it ends |

`providerCalled` says whether the desk's check was handed to the NIN service
(for QoreID, to the guard); `storedAnswer: true` says the guard answered from
an answer it kept, so nothing was sent for this request; whether QoreID itself
was called is the guard's row's `qoreidCalled`. A `5xx` problem's `detail` is
replaced by the problem filter ("The service could not complete the
request."); Identity sends its `code` and `retryAfterSeconds`, but the gateway
answers every identity `502`, `503` and `504` itself, so for those they never
reach the browser ("What the website gets", below). Every `504
QOREID_TIMEOUT` the desk answers carries `retryAfterSeconds: 60`: the guard's
(this request's wait ended, the check goes on) and QoreID's own (its token
request timed out at `QOREID_TIMEOUT_MS`, which starts before the guard's
wait and so ends first; or the check at its deadline). After QoreID's own
timeout nothing is kept for the retry when the NIN was not sent (the retry
checks it again) and 0137's hold answers it when it was.

How long a desk request takes, after a few database reads (the replay,
QoreID's switch, the seals, a Health ID's record, the gate): about
`QOREID_TIMEOUT_MS` when it sends its own check, and up to
`QOREID_TIMEOUT_MS` + 3 s when it waits for another check of the same NIN that
answers (0137's guard fixes that wait when the request starts). In the worst
case the other check ends without sending anything (its token request timed
out, QoreID's `401` after the one replay, its `429`) just before that wait
ends; this request then sends its own check and waits for it too: up to
2 × `QOREID_TIMEOUT_MS` + 3 s. Recording the answer adds milliseconds. When
0137's write fails at once, its tries add about 4.2 s of pauses (it tries
again after 0.2, 1 and 3 s): 2 × `QOREID_TIMEOUT_MS` + about 7 s in all (on
the desk-once fixture, with `QOREID_TIMEOUT_MS` at 1 s and every write failing
at once: 9.2 s). When the database cannot hand out a connection, each of the
four tries can wait out the pool's 5 s connection timeout before it fails, so
recording can take about 24 s, and the guard's audit write up to 5 s more; no
`QOREID_TIMEOUT_MS` keeps such a request inside 30 s. These figures leave out
the desk's own reads (above) and writes (the case and its `identity.nin.verify`
audit row).

| `QOREID_TIMEOUT_MS` | up to, waiting for another check that answers | worst case | worst case, every write failing at once |
| --- | --- | --- | --- |
| 5 s (infra/aws/src/hid-regional-stack.ts) | about 8 s | 13 s | about 17 s |
| 11 s (the code default, owner Q118) | about 14 s | 25 s | about 29 s |
| 12 s (#271's default, before Q118) | about 15 s | 27 s | about 31 s |
| 20 s (the highest the environment allows) | about 23 s | 43 s | about 47 s |

The website's timer for this request must allow 30 s (health#272 does), and
the gateway's read timeout for `/api/v1/identity/` is 30 s
(`proxy_read_timeout 30s` in `gateway/nginx.conf.template`, not changed for
that location). With writes that fail at once, only a `QOREID_TIMEOUT_MS` of
11 s or less keeps the worst case inside 30 s, with less than a second to
spare; at 12 s that worst case passes 30 s, and at 20 s the worst case passes
it even when every write succeeds. So QoreID waits 11 s by default (owner
Q118, the code's default; no setting needs applying), so that even in that
worst case a match's answer reaches the website inside 30 s. Where
`QOREID_TIMEOUT_MS` is set it should be 11 s or less: every AWS environment
(staging and production) sets 5 s in `infra/aws/src/hid-regional-stack.ts`,
so the 11 s default applies only where it is unset (local runs, CI). A
request that runs past 30 s gets the gateway's `503 UPSTREAM_UNAVAILABLE`
(below), the same answer the website gets for the desk's own `504
QOREID_TIMEOUT`. Nothing more is charged; the server still finishes and, on a
match, writes the case. A request the website stopped waiting for is answered
from storage on its retry with the same `Idempotency-Key` (the case, or the
stored answer); a new submission with a new key after a match is `409
NIN_REGISTRATION_IN_PROGRESS`, the receptionist's own case.

What the website gets. The public gateway answers every identity `502`, `503`
and `504` itself (`gateway/nginx.conf.template`: `error_page 502 503 504 =
@upstream_unavailable` for the server, which every location except ehr-api's
keeps; `gateway/proxy-headers.conf`, included in `location ^~
/api/v1/identity/`, sets `proxy_intercept_errors on`). The browser receives
`503` `{code: "UPSTREAM_UNAVAILABLE"}`, "A required platform service is
temporarily unavailable.", with no `retryAfterSeconds`.
That includes the desk's `504 QOREID_TIMEOUT`, its `503
NIN_PROVIDER_UNAVAILABLE` (the guard's `NIN_CHECK_UNAVAILABLE` among them)
and `503 NIN_PROTECTION_UNAVAILABLE`, and `502
QOREID_PROVIDER_RESPONSE_INVALID`. A request that runs past the gateway's read
timeout gets the same `503`. The desk's own codes and `retryAfterSeconds` for
these answers reach only internal callers and the audit and log. Every `4xx`
passes through as the desk wrote it: `409 NIN_CHECK_IN_PROGRESS` and `409
NIN_CHECK_HELD` with `retryAfterSeconds`, `400` and `422`. So on `503
UPSTREAM_UNAVAILABLE` the desk screen shows its general message and lets the
receptionist try again with the same `Idempotency-Key` (the guard and the
stored answer mean a retry after QoreID answered is not charged again). On a
`409` with `retryAfterSeconds` it shows the message and offers to try again
after that time, with the same `Idempotency-Key`. It never retries on its own.

ehr-api and Billing are different (owner Q299 A). Every gateway location that
proxies to ehr-api (`= /api/v1/ehr`, `^~ /api/v1/ehr/` with its nested staff
chat, `= /api/v1/ehr/me/chat` and Billing's seven `^~ /api/v1/commercial/...`
locations) sets `error_page 502 504 = @upstream_unavailable` instead, so
ehr-api's own `503` passes through with its own code and body
(`APPOINTMENTS_NOT_AVAILABLE`, `ED_BOARD_NOT_AVAILABLE`,
`PATIENT_CHAT_DISABLED`, `PATIENT_CHAT_UNAVAILABLE`, `BILLING_UNAVAILABLE`,
`DEPENDENCY_UNAVAILABLE`, `PLATFORM_CONTROL_UNAVAILABLE`,
`PLATFORM_MAINTENANCE`, ...). Any `502` or `504` there still becomes `503
UPSTREAM_UNAVAILABLE`: nginx's own (ehr-api down, refusing connections or past
the read timeout) and ehr-api's own, including the single lab request create's
`502 LAB_HANDOFF_UNCONFIRMED` (EHR_PLANNED_CONTRACT.md), so behind the public
gateway the browser receives `503 UPSTREAM_UNAVAILABLE` for it, as before Q299
A. Q299 A passes through only `503`s. A website treats a `503` with a code it does not know as
the general "unavailable". Identity, lab, pharmacy, OCR, outreach and support
`502`/`503`/`504` stay intercepted. The gateway's own `503
UPSTREAM_UNAVAILABLE` carries the server's security headers
(`X-Content-Type-Options`, `Referrer-Policy`, `Permissions-Policy`,
`Cross-Origin-Opener-Policy`) and `Cache-Control: no-store`.

### Details refused before any check

A date of birth in the future or before 1900, or a first or last name with a
control character (a tab, a line break), is refused before anything is sent
or charged: `400 NIN_DETAILS_INVALID`, "Check the name and the date of birth.
The date of birth cannot be in the future or before 1900.", audited with
`providerCalled: false`, the breaker not touched. This is the answer the
website gets: the request body check only refuses a malformed body (`400
VALIDATION_FAILED` with `errors`: a blank or over-100-character name, a date
that is not a real `YYYY-MM-DD` date, an NIN that is not 11 digits).

### One check per desk request

0137's guard (above) is what keeps one desk request from being paid for
twice, and more: it is per NIN, not per request. The review build's own
per-request claim (a keyed row of `auth.otp_rate_limits` per facility,
account, `Idempotency-Key` and body, with its stored "could not be verified"
or "does not match" answer for 24 hours) is removed: every case it covered
the guard covers with no second QoreID call, and it no longer writes those
rows.

- The same request twice at once (a double click), or two desks with the
  same NIN: the second waits for the first's answer and reuses it, or gets
  `409 NIN_CHECK_IN_PROGRESS` when that answer does not come within its wait.
- A resend of a request answered "could not be verified" (`422
  NIN_NOT_VERIFIED`): the stored "no record" or `404`, the same `422`, for as
  long as 0137 keeps it.
- A resend after "does not match", with the same body or a corrected name or
  date of birth (a new body, under the same key or a new one): the stored
  record, compared again, for as long as 0137 keeps it (24 hours after a
  record that did not match, and each such resend is a use that keeps it 30
  days from then: Q115, above). A corrected request is no longer a new charge,
  and its use keeps the record, so it is not paid for again soon after
  either.
- A resend of a request that matched: the case it created (as before).
- A NIN already in an active registration case (pending approval or review)
  at any facility: `409 NIN_REGISTRATION_IN_PROGRESS`, known only when the
  case is written, after the check (Identity cannot read another facility's
  cases). Each desk check answered from the stored record is a use that
  keeps it (Q115, above: 30 days from that use, never less than 90 days from
  a first check that matched), so while the next check comes within that time
  it is answered from storage; after a longer gap with no use in between, one
  new charge starts a new record (90 days from that check). A pending case is
  not a Health ID (Q110).
- A resend after a check that may have been charged without an answer HID
  could keep: `409 NIN_CHECK_HELD` until the hold ends; after a check that
  sent nothing (switched off, the switch or the guard's store unreadable, the
  connection refused before sending): a new check at once.
- QoreID's "incomplete" answer is kept only as long as 0137's short hold, as
  for every path (its check is not finished and may change). The desk answers
  it `422 NIN_NOT_VERIFIED`, the Q117 sentence (the implementer's choice, to
  be confirmed by the owner), and a resend within those 5 minutes gets the
  same answer from storage; after them the next check asks QoreID again (one
  more charge).

The desk's `identity.nin.verify` rows no longer carry `replay: true`; a
reused answer is marked `storedAnswer: true` there, and is the guard's row
with `source: "stored"`.

### No request limits (Q109)

The owner wants no per-staff, per-facility or Health ID-wide limit on desk
NIN checks (18 November 2026). The review build's limits (20 per staff
account per hour, 100 per day, 300 per facility per day, `429
NIN_CHECK_LIMIT_REACHED`, and `503 NIN_CHECK_LIMIT_UNAVAILABLE` when they
could not be read) are removed; the desk never answers either code. What
stops a NIN being paid for twice is the check itself, not a count. There is no
limit or hold of any other kind either: no count per staff account, per NIN,
per facility or across Health ID, and no answer is held because of how often
a NIN was checked or how often its details did not match. `409
NIN_CHECK_HELD` means only 0137's hold after a check QoreID may have charged
(below).

### The breaker with QoreID

As ID-0: a `503` from QoreID trips it at once; three other failures within 5
minutes trip it; while tripped no check is sent (`503
NIN_PROVIDER_UNAVAILABLE`, "The NIN service is not answering right now.
Please try again in a minute."); after 60 seconds one check is let through:
its success closes it, its failure trips it again. It counts only what QoreID
did for a request that asked it (D4):

| What happened | Breaker |
| --- | --- |
| QoreID answered: a record (complete or not, a date of birth before 1900 included), "no record", "incomplete", or its `404` "not found" | success: closes it and clears the failures |
| QoreID failed: a `5xx`, a timeout at its own deadline, a network failure (before or after sending), its `401`, a `4xx` other than `404` and `429` (such as an account-level `403`, answered `502 QOREID_PROVIDER_REJECTED`), or an answer HID cannot use (no readable name and date of birth) | one failure; a `503` (QoreID's `5xx`, a network failure, its `401`) trips it at once |
| QoreID's `429` (rate limited) | not counted |
| the desk's wait ran out while QoreID had not answered (`504 QOREID_TIMEOUT`, the check still running) | one failure, so a QoreID that hangs trips it after three waits within 5 minutes, not at `QOREID_NIN_ANSWER_CEILING_MS`; when that check later answers, the answer is recorded as a success; when it later fails, it is not counted again |
| an answer the guard kept (any outcome, `404` included) | not counted, and the breaker is neither closed nor its failures cleared; the retry place is freed |
| the guard refused before sending (`409 NIN_CHECK_IN_PROGRESS`, `409 NIN_CHECK_HELD`), or its store or keys were unavailable | not counted; the retry place is freed |
| an error of HID's own code or database (the guard's audit write, its store), not QoreID's | not counted; how this request's own QoreID check ended, if it was sent, is counted as above (now, or when it ends); the retry place is freed meanwhile |
| QoreID switched off, or its switch unreadable | not counted (found during the check, the retry place is freed) |
| a NIN on a Health ID, answered from the record; details refused before any check | the breaker is not asked |

A switch that cannot be read, before the check or when it is read again just
before sending, answers `503 NIN_PROVIDER_UNAVAILABLE`, "NIN checks cannot be
started right now. Please try again in a minute.", audited with
`providerCalled: false`.

### What #276 settled, and what is left for it

This branch keeps 0137's files as #276 has them (merged at adf5e14a). There
#276 made these changes the desk asked for; each is proved in
`nin-double-charge.spec.ts`, and the last also in 0137's PostgreSQL suite:

- Each stored record says which check it came from (`record_source`
  `nin_only` or `profile`). A sign-up after the desk kept an incomplete
  NIN-only record is answered `502 QOREID_PROVIDER_RESPONSE_INVALID` from
  storage, with no second charge and the row left as it was ("For #276
  (1)"); only an incomplete profile record is taken over.
- QoreID's `404` is kept with no question, so a profile check's `404`
  answers a sign-up and the desk from storage ("For #276 (2)"), each now
  `422 NIN_NOT_VERIFIED` (Q117).
- Q115 as one rule (adf5e14a): `identity.qoreid_nin_record_used` keeps a
  stored record at least 30 days from each use, never shorter, and `begin`
  applies it to every stored record it answers, so a sign-up's and a profile
  check's use of a stored record count as the desk's does, and a record kept
  90 days from its first check is not shortened by a use.
  `identity.keep_qoreid_nin_record(lookup, key version)`
  (`NinCheckOnce.keepRecord`) applies the same rule to a use made without
  `begin`; it replaces c780b095's keep of 90 days from a match. The desk no
  longer calls it: its use is counted by `begin` (above, "A stored record the
  desk uses is kept by 0137's begin"), so no path on this branch calls it.

Left for #276 (Rahman's) or the owner, not changed here:

- A profile check's "no record" stays bound to its question (it may depend
  on the details sent): a desk check or a sign-up after it is a second
  charge until the owner or Rahman decides otherwise.
- Q117 on the profile: a profile check that reuses a NIN-only "no record"
  (a sign-up's or the desk's, which answers every question) is answered as
  QoreID's "not verified" for the profile's details (`200 state:
  "not_verified"` or `"incomplete"`, or `409 PATIENT_NIN_DETAILS_MISMATCH`),
  not `422 NIN_NOT_VERIFIED`: 0137's `begin` still answers only the outcome,
  completeness, answer and end of a stored row, not whether a stored "no
  record" was asked with the NIN alone, so the profile cannot tell it from
  its own. For the owner's one 422 there, `begin` needs to return which
  question a stored "no record" answered (or its source).
- Owner question (Q115): a record first kept 24 hours because its details did
  not match (at the desk or on the profile) is, as built, kept 30 days from
  its next use, and that use need not match: `begin` counts every stored
  record it answers, so the same wrong details sent again within the 24 hours
  keep someone else's record 30 days. Should a later match instead run the
  record until 90 days after its first check (0137 would need the first
  check's time, which only `finish_qoreid_nin_check` should set), and should a
  use whose details do not match count as a use at all? Either is 0137's
  change, not the desk's.

### `GET /api/v1/identity/registration-capabilities` with QoreID

- QoreID's switch on: `"nin": { "enabled": true, "state": "live", "available": <breaker> }`.
- QoreID's switch off, or a desk of the sealed demo or QA tenant: `"nin": { "enabled": false, "state": "unavailable", "available": false }` (as today).
- The switch or the seal cannot be read: `"nin": { "enabled": true, "state": "live", "available": false }`.

`withoutNin` and `newPatientRegistrationRequiresNin` are unchanged here
(Release A's lane turns `withoutNin` on).

### Tests

`services/identity-api/src/identity/qoreid-nin-desk.spec.ts` (choosing the
check; match, case and spacing, no match, name and date-of-birth mismatch, a
record born before 1900 answered "does not match", bad records, QoreID
failures, QoreID's own 504 with `retryAfterSeconds`; the switch off,
unreadable, and switched off during the check, or unreadable just before
sending; no request limits (Q109: 25 checks by one account, and 400 by 40
accounts at one facility, are never refused for volume; no hold or count is
read or written); a desk of the sealed demo or QA tenant ("not configured"
before anything is read or sent, "cannot be started" when the seal cannot be
read, capabilities off; the seal read word for word in the database suite); a
NIN already on a Health ID (the record is the answer: matched, or "does not
match" for other details or no date of birth, never the NIN service, even with
the breaker tripped; evidence that cannot be read; a patient changed before
the write, with its own text; not read while switched off); any record will
do (no recognised sex), and stored answers said to be stored; no keep call
of the desk's own for a stored record (0137's `begin` counts the use) and no
other way to 0137;
QoreID's "no record", fresh or stored, and its `404`, fresh or kept, through
the real `verifyNinRecord`, answered `422 NIN_NOT_VERIFIED` with the owner's
sentence (Q117) and audited `no_match`; no claim or stored answer
of the desk's own (every resend goes to the guard); details refused before any
check, over HTTP with the same validation pipe and problem filter as `main.ts`
(`400 NIN_DETAILS_INVALID`, and `VALIDATION_FAILED` only for a malformed
body); the breaker (D4: a stored answer neither counts nor closes it; each 504
wait counts once and a late answer closes it, a late failure is not counted
again; QoreID's "no record" and `404` are answers; the guard's audit write failing is HID's own
and only what QoreID did counts); the audit rows; capabilities; no NIN in an
audit row or log line; 0137's answers as the desk's). The QoreID adapter is
mocked: no test calls QoreID.
`services/identity-api/src/identity/qoreid-nin-desk-once.spec.ts` drives the
real desk service and providers, 0137's guard, the real profile check
(`QoreIdVerificationService`) and the real QoreID adapter against a fake
QoreID that bills every NIN request (two desks at once; the same request
twice at once; a resend after "could not be verified"; a corrected name; a
typo, the corrected request two hours later and another desk and the profile
29 days after that, one charge, the record kept 30 days from the corrected
request (Q115, 0137's `begin`); a record used at the desk on days 10, 80 and
109, its 90 days from the first check unchanged by day 10's use and kept 30
days from day 80's and day 109's, one charge and no keep call of the desk's
own; a record another check kept 24 hours, used by the desk and reused 29
days later; a stored record a "does not match" request used, kept 30 days
from that use, and a stored "no record" left as it was; QoreID's `404` at
the desk, at sign-up and on the profile, each `422 NIN_NOT_VERIFIED` with the other two
answered the same from storage,
one charge, and the profile's evidence as before; QoreID's "no record" at the
desk and at sign-up, fresh and from storage; "does not match" still its own
answer (Q117); a desk of the
sealed demo or QA tenant, no charge and 0137's stored answers never reached; a
sign-up or the profile and the desk, one after the other and at once; a
record without a recognised sex or with a line break in its address, kept by
the profile or met at the desk, one charge; a record the desk did not match
kept 24 hours, a matched one 90 days; a NIN on a Health ID after the stored
answer ended, no charge, and other details "does not match" from the record
with no charge and nothing kept; slow answers whose three waits open the
breaker and whose answers close it; a hang that opens it after three waits;
QoreID's 404, fresh or stored, late behind a desk wait (its answer closes the
breaker the waits opened) or followed by the guard's audit write failing,
never counted; the guard's audit write failing, never counted; records born
before 1900, "does not match" and never counted; a stored answer that does not
close a retrying breaker; forty "does not match" answers for one NIN by one
account, each answered, none held; a timeout and the retry with the same
`Idempotency-Key`; QoreID's token request hanging, `504` with
`retryAfterSeconds` and nothing charged or kept; held, in progress, store
unreachable; every NIN request sent under the guard's lease; no NIN in an
audit row or log line). `services/identity-api/src/config/env-example-qoreid.spec.ts`
keeps `.env.example`'s QoreID waits at the code defaults.

## SX-10. Registration-case list for the desk and approvers (Akos wave 1, no migration)

Default agreed in the 18 November plan: the desk sees its own cases, approvers
see every case at the facility.

```text
GET /api/v1/identity/registration-cases?view=mine|facility[&status=...][&limit=...][&cursor=...]
```

- Permission `identity.registration.write`, `X-Facility-Id`, and
  `X-Purpose-Of-Use` (`direct-care`, `emergency` or `healthcare-operations`,
  as on `GET registration-cases/:caseId`). `Cache-Control: no-store`.
- `view=mine` (the default): the cases this member's account started at this
  facility.
- `view=facility`: every case at this facility. It also needs
  `identity.registration.approve`; without it the answer is `403`
  `REGISTRATION_CASE_LIST_DENIED`, "Only staff who approve registrations can
  see every case at this facility." (audited, outcome `denied`).
- `status` (optional): one of `pending_new_identity_approval`,
  `review_required`, `resolved_existing_identity`, `linked_existing`,
  `approved_new_identity`, `rejected`, `cancelled`.
- `limit`: 1 to 100, default 50. `cursor`: the `nextCursor` of the previous
  page, as given. A cursor that is not one we gave answers `400`
  `REGISTRATION_CASE_CURSOR_INVALID`, "This page link is not valid. Start
  again from the first page."
- Any other query parameter (for example a Health ID) answers `400`. Health
  IDs are never taken in the URL.
- Only cases of the facility in `X-Facility-Id` are read, whatever else the
  member may read; another facility sees nothing.

Answer, newest first:

```json
{
  "view": "mine",
  "cases": [
    {
      "caseId": "uuid",
      "status": "approved_new_identity",
      "version": 2,
      "candidateCount": 0,
      "contactRecorded": true,
      "ninStatus": "verified",
      "patient": { "patientId": "uuid", "hid": "HID-QX7K2M" },
      "fullName": "Ada Fictional",
      "dateOfBirth": "1991-04-05",
      "createdAt": "2026-11-18T10:00:58.000Z",
      "updatedAt": "2026-11-18T10:05:58.000Z",
      "createdByMe": true,
      "createdByMembershipId": "uuid",
      "createdByName": "Ada Desk"
    }
  ],
  "nextCursor": null
}
```

The item has the same fields as `GET registration-cases/:caseId` (with
`ninStatus` from ID-0; `patient` only once the case points at a patient), plus
`fullName`, `dateOfBirth`, `createdAt`, `updatedAt`, `createdByMe`,
`createdByMembershipId` (the membership at this facility that started the case,
from `identity.registration_cases.created_by_membership_id`, 0011) and
`createdByName`, that member's name as a record shows a staff member (rename
B, the owner's decision of 7 December 2026): the staff record's full name (the
registered name), or "<display name> (registered as <full name>)" when the
login's display name differs from it (each trimmed and compared in NFC, a
blank name counting as unset); the display name when the full name is unset;
`null` once the login is deleted or when neither is set (a disabled or locked
login is still named, as SX-9 names past staff). Only a name: no contact, account, role or
licence of theirs is returned. The coordinator agreed it on #258 (25 Nov,
21:20 UTC): approvers at the same facility may see the display name of the
member who started a case, and the read needs no migration (Identity's runtime
already reads `identity.staff_facility_memberships`, `identity.staff` and
`auth.accounts`, none under row-level security). No NIN digits are read or
returned (not even the last four), and candidates are not listed; open one
case for them.

Audit: one `identity.registration-case.list` row per answer, outcome
`success`, details `{ view, status, page: "first" | "next", count, caseIds,
patientIds }` (the patients the page shows). No names or dates of birth are
written to the audit row.

The facility view uses `registration_cases_facility_status_idx`
(facility, status, created_at desc) when filtered by status; the mine view
filters on the facility and the creating account.

### Screen change (Akos's frontend branch)

A "My registrations" list for the desk (`view=mine`) and an "All
registrations" list for approvers (`view=facility`), with "NIN Verified" /
"NIN Not Verified" from `ninStatus`, and "Load more" while `nextCursor` is
not null. Opening a row calls `GET registration-cases/:caseId`.

### Tests

`services/identity-api/src/identity/registration-case-list.spec.ts`: mine and
facility views, another facility sees nothing, the refusal and its audit row,
the success audit row, no NIN digits in the answer or the query, who started
each case (membership and name, `null` when the read gives no name, and no
email, phone, licence or role read), paging and bad cursors, and query
parameters (a Health ID is refused). Those run on a
fake database; one test checks that the Postgres suite below runs the read
the service sends, word for word.

`services/ehr-api/test/database/registration-case-list.integration.sql`
(rollback-only, run with the other ported suites by
`scripts/run-container-database-acceptance.sh`): the exact read, under
row-level security as `hid_identity_api_runtime` in Identity's transaction
context. A registration member of facility B reads none of facility A's
cases (also when naming facility A); a member without
`identity.registration.write` reads nothing; a platform reviewer, whom
row-level security lets read every facility, still gets only A's cases in
A's list; `view=mine` shows only the member's own cases; the status filter;
paging one case at a time through two cases with the same `created_at`, with
the cursor's text in Africa/Lagos time; and `ninStatus` for a case with no
patient yet (verified), a patient with a checked NIN (verified), a patient
whose NIN was revoked (not verified) and one with none (not verified); who
started each case, by membership and by name, with the name rule: the
display name first, trimmed, else the staff record's full name, no name when
neither is set or once the login is deleted, and a disabled or locked login
still named.

`services/identity-api/src/identity/registration-case-list.http.spec.ts`
(supertest, the real security guard, audit interceptor and the global
validation pipe as `main.ts` sets it): `200` with `Cache-Control: no-store`
and the audit row; `403 PERMISSION_DENIED` without
`identity.registration.write`; `400 VALIDATION_FAILED` for
`?hid=HID-QX7K2M`, with nothing read and the Health ID written nowhere;
`400 PURPOSE_OF_USE_REQUIRED` without `X-Purpose-Of-Use`.

## SX-5. My staff profile, read only (no migration)

Akos P1-8, read part. The account menu's "My profile" for staff. Changing a
password while signed in and the name (SX-6, below) are served behind their
settings; preferences and home shortcuts (SX-7) come later. `canChange`
answers `false` for each change that is not on, and the screen shows no edit
control for it.

| Route (under `/api/v1`) | Who | Answer |
| --- | --- | --- |
| `GET /identity/me/staff-profile` | Any staff session, by bearer or cookie, including a platform administrator with no facility membership. `X-Facility-ID` is optional; when sent it must be one of the caller's own facilities and only marks that facility as current. No permission is needed: it reads the caller's own account. | `200` below. A patient session: `403 PATIENT_SCOPE_DENIED`. An outreach account-only session (no facility membership): `403 NO_ACTIVE_FACILITY_MEMBERSHIP`. An `X-Facility-ID` that is not one of the caller's own facilities: `403 FACILITY_ACCESS_DENIED`. An account that is no longer active: `401 AUTHENTICATION_REQUIRED`. |

```json
{
  "accountId": "uuid",
  "name": "Ada Fictional",
  "email": "ada@example.test",
  "signIn": { "method": "password", "hasPassword": true, "passwordChangedAt": "2026-10-01T09:00:00.000Z" },
  "licence": { "numberHint": "4567" },
  "memberSince": "2026-01-05T08:00:00.000Z",
  "currentFacilityId": "uuid or null",
  "facilities": [
    { "id": "uuid", "membershipId": "uuid", "name": "Fictional Clinic", "roles": ["doctor"], "isPrimary": true, "isCurrent": true }
  ],
  "products": ["ehr", "migrate"],
  "profileVersion": 1,
  "canChange": { "name": true, "password": false, "preferences": false }
}
```

The example is the answer with `STAFF_NAME_CHANGE_ENABLED` on (and
`AUTH_MODE=local`); with it off there is no `profileVersion` and
`canChange.name` is `false`.

- `profileVersion` (SX-6) is sent only while `STAFF_NAME_CHANGE_ENABLED` is
  on and `AUTH_MODE` is `local`: 1, plus one for each name change. It is the
  `expectedVersion` of `POST /identity/me/staff-profile`.
- `canChange.name` is `true` while `STAFF_NAME_CHANGE_ENABLED` is on and
  `AUTH_MODE` is `local` (with `AUTH_MODE=oidc` it is `false` whatever the
  setting says, and the route answers `404`); `canChange.password` is `true`
  while `STAFF_PASSWORD_CHANGE_ENABLED` is on (Identity's own sign-in,
  `AUTH_MODE=local`) and `signIn.hasPassword` is `true`. `preferences` stays
  `false` (SX-7). A sealed QA or demo login is still refused the change
  itself (`STAFF_PROFILE_CHANGE_NOT_ALLOWED`).
- `name` is the account's display name, else the staff record's full name.
- `signIn.method` is `password` or `single_sign_on` (how this session was
  signed in). `hasPassword` is `false` for a login that has never set one
  (Google only); `passwordChangedAt` is then `null`.
- `licence` is `null` when no licence number is recorded, or when the
  recorded one has no letter or digit (for example `--`), so `numberHint` is
  never `null`. Only the last four letters or digits are answered (the same
  rule as `identity.licence_number_hint`), never the full number.
- `facilities` and `products` are the session's own (every active
  membership this site admits, section 53), so the profile never shows a
  facility the session itself cannot use.
- The read is by the session's account id and subject together, active
  accounts only. The password hash is never selected.
- `currentFacilityId` is `null`, and every `isCurrent` is `false`, when no
  `X-Facility-ID` is sent.
- Audited on success and on refusal or failure (one row each time) as
  `auth.staff-profile.read`, resource `session`, at the `X-Facility-ID`
  facility when one is sent and with no facility otherwise; outcome
  `success`, `denied` (401 or 403) or `failure`. It is not audited as an
  `api.` request row: such a staff row needs a facility, and this route must
  answer without one. No patient is read.

Screen change (Akos frontend branch): the account menu gains "My profile",
which shows these fields; the licence is shown as "Licence number ending
4567".

## SX-6. Change your own password while signed in, and edit your own name (migration 0173, behind settings)

Akos P1-8, edit part. Database: migration 0173 (release J), its
functions `auth.change_own_password`, `auth.change_own_display_name` and
`auth.own_profile_version` (EXECUTE for the Identity runtime only, granted by
0173 and by `runtime-grants.sql`), and two append-only tables only those
functions use (`auth.staff_name_changes`, `auth.password_change_requests`).
Each route is off by default and answers a plain `404` while off:

| Setting | Route | While off |
| --- | --- | --- |
| `STAFF_PASSWORD_CHANGE_ENABLED` (`true`/`false`, default `false`) | `POST /identity/me/password` | `404`; also `404` whenever `AUTH_MODE` is not `local` (no Identity session to renew) |
| `STAFF_NAME_CHANGE_ENABLED` (`true`/`false`, default `false`) | `POST /identity/me/staff-profile` | `404`, and SX-5 sends no `profileVersion`; also both whenever `AUTH_MODE` is not `local` (a session then has no Identity session id for 0173 to check, so every edit would answer `401`) |

Both are identity-api settings (`services/identity-api/.env.example`). In
AWS they would be set at synth time as `HID_STAFF_PASSWORD_CHANGE_ENABLED`
and `HID_STAFF_NAME_CHANGE_ENABLED`, as SX-8's
`HID_STAFF_OPEN_PATIENT_ENABLED` is; that infra wiring is a separate change
still to be made, so until it lands both stay off in AWS.

Nothing waits on the owner for either setting. The owner answered the
name-edit question on 7 December 2026 (hid-system#258: rename B and one
alphabet), and this release carries both answers, so
`STAFF_NAME_CHANGE_ENABLED` may go on once 0173 and this Identity ship.
`STAFF_PASSWORD_CHANGE_ENABLED` may go on with the same release: a password
sign-in that straddles a change is refused (below).

With either setting on, Identity refuses to start unless its runtime may
execute the 0173 functions that setting needs (the deploy then fails its
health checks and the running tasks keep serving). Turn a setting on only
after 0173 and its grants are applied.

Who: any staff session, including a platform administrator with no facility
membership (as SX-5). A patient session: `403 PATIENT_SCOPE_DENIED`. An
outreach account-only session: `403 NO_ACTIVE_FACILITY_MEMBERSHIP`. No
permission: the caller's own account. `X-Facility-ID` is optional; when sent
it must be one of the caller's own facilities (else
`403 FACILITY_ACCESS_DENIED`). Cookie calls need Origin and CSRF, as every
cookie write. Both need `Idempotency-Key` (16-128 URL-safe characters, else
`400 IDEMPOTENCY_KEY_REQUIRED`). A sealed QA or sealed demo login (shared by
testers) is refused both: `403 STAFF_PROFILE_CHANGE_NOT_ALLOWED` "This
shared test login can't be changed."

### POST /identity/me/password

```json
{ "currentPassword": "…", "newPassword": "…" }
```

`currentPassword` 1-256 characters, `newPassword` at most 256 (else
`400 VALIDATION_FAILED`). Cookie sessions only: a bearer caller's token ends
with the change and cannot be renewed into a cookie, so it is refused first,
after the guard and the body's validation and before `X-Facility-ID`, the
Idempotency-Key or anything else is read (`403 COOKIE_SESSION_REQUIRED`
"Change your password on the Health ID website."). Then, in this order:

1. A replay of the Idempotency-Key (the same key from the same account)
   answers the stored change with `replayed: true` and changes nothing,
   before any password is checked. The key alone identifies it: nothing
   derived from a password is kept, so a reused key with other passwords is
   also answered as the replay (there is no `IDEMPOTENCY_KEY_REUSED` on this
   route). A replay sets no cookie: the renewed cookies went with the first
   answer (a lost first answer means this device is signed out).
2. No password on the account (Google only): `409 PASSWORD_NOT_SET`, before
   any check, so it never counts towards the lockout.
3. Sign-in locked for the account's email (five wrong passwords in 15
   minutes lock it for 15 minutes): `429 STAFF_REAUTHENTICATION_LOCKED`; the
   try is not counted.
4. The current password is checked against the stored hash as a sign-in
   checks it. A wrong one counts towards the sign-in lockout and answers
   `403 STAFF_REAUTHENTICATION_FAILED`. An account with no email has no
   lockout key and cannot be checked: the same `403`.
5. A new password under 12 characters: `400 PASSWORD_TOO_SHORT`; the same as
   the current one: `400 PASSWORD_SAME_AS_CURRENT`.
6. One transaction: the stored hash must still be the one checked (else
   `409 PASSWORD_CHANGED_MEANWHILE` "Your password was changed meanwhile.
   Sign in again."); the presented session must still be this account's live
   staff session with this access token (a refresh in another tab got there
   first: `401 AUTHENTICATION_REQUIRED`). The new argon2id hash and
   `password_changed_at` are stored and the account's token version goes up
   by one; every other session of the account, staff and patient kinds and
   every product site alike, is revoked with reason `password_changed`; the
   presented session is renewed in its own sign-in (same family, so the
   chosen facility, the open patient and single sign-on provenance stay; same
   product site and authentication method; never past the sign-in's absolute
   end); the sign-in lockout is cleared; one audit row is written.

A sign-in with the old password that was in flight when the change committed
gets no session: a password sign-in carries the account's row and token
versions from the statement its password was checked against, and the
session is stored only if the account still holds both (else `401`, "Retry
login"). A `POST /auth/refresh` already in flight with the presented
session's refresh cookie when the change commits answers `401` and leaves the
renewed sign-in alone (no refresh-token reuse is recorded); later ones fail
as described below.

Answer `200`, with the renewed sign-in's three cookies (as `POST
/auth/refresh` sets them) and its `x-csrf-token` header; `Cache-Control:
no-store`:

```json
{ "changed": true, "otherSignInsEnded": 2, "passwordChangedAt": "2026-11-20T09:00:00.000Z", "replayed": false }
```

`otherSignInsEnded` counts the other sign-ins (session families) that were
live; ones that had already expired are revoked but not counted. After `200`,
re-read `GET /auth/session` and use the new `x-csrf-token`; run no other
request meanwhile (a `POST /auth/refresh` with the old refresh cookie fails
after the change and clears the cookies). Afterwards: "Your Health ID
password was updated" goes to the account's email through notification-api's
`password-updated` route (`NotificationOtpClient.deliverPasswordUpdated`,
`notification-otp.client.ts` lines 251-265), keyed `password-updated:<change
id>`, greeting the first name of the display name; best-effort, never
failing the change. A single sign-on provider session from before the change
opens nothing (section 54's `stale_provider_sign_in`). A "Forgot password"
code still pending, and a dormant-staff invitation session, are refused after
the change (they hold the old token version).

### POST /identity/me/staff-profile

```json
{ "name": "Ada Fictional-Bello", "expectedVersion": 1 }
```

`name` (at most 200 characters before trimming) and `expectedVersion` (a
whole number from 1 to 9007199254740991, SX-5's `profileVersion`) only, else
`400 VALIDATION_FAILED`. The name is trimmed and put in Unicode NFC, then must
be a person's name by the chosen-name rule (`acceptableChosenStaffName`,
`staff-names.ts`; Ola's S3 on #349 and the owner's one alphabet of
7 December 2026), else `400 STAFF_NAME_INVALID`: 2 to 6 words, each a letter
followed by letters and combining marks, joined by single spaces,
apostrophes or hyphens; no invisible character (Unicode's default-ignorable
code points: joiners, variation selectors, tags and the like); 2 to 80
characters counted as JavaScript counts them; none of the reserved words;
and every letter and mark in one script (a Cyrillic "А" in a Latin name is
refused; Japanese kanji with kana, and Korean hanja with hangul, count as
one, as Unicode's confusable detection counts them). The database checks it
again (0173's `auth.staff_person_name_acceptable`: the same rule but the
script, so it accepts a superset as a backstop; Unicode letters and every
combining mark, so Arabic, Devanagari, Thai and Hebrew names with their
marks pass as in Identity). The other difference is the Unicode version of
letters: a letter newer than the database server's ICU (Unicode 15.1 today)
is refused there with the same `400 STAFF_NAME_INVALID`. Staff invitations
take the invitee's name by the same chosen-name rule, also trimmed and put
in NFC. Then, in one
transaction: a replay of the key with the same name answers the profile as
it is (`IDEMPOTENCY_KEY_REUSED`, `409`, for the same key with another name);
`expectedVersion` must be the current profile version (else
`412 VERSION_CONFLICT`, as Identity's other version checks); the current name,
trimmed and in NFC, is refused (`400 STAFF_NAME_UNCHANGED` "That's already
your name."; a change of capitals is a change); a fourth
change within 24 hours is refused (`429 STAFF_NAME_CHANGE_LIMITED`). Bearer
callers may use it. Answer `200`: the SX-5 profile with the new `name` and
`profileVersion`. If the change has committed but the profile read after it
fails, the answer is `503 DEPENDENCY_UNAVAILABLE` (the change stands; a
retry with the same Idempotency-Key and name is answered as a replay, with
the profile).

The name is written to `auth.accounts.display_name` only (with the account's
row version raised by one). It is the name the staff member uses: SX-5, the
session's name, the staff names list's `name` (SX-9) and the facility staff
list show it. The registered name (`identity.staff.full_name`, under which a
licence was vouched) is never changed here. Records name staff by the
registered name (rename B, the owner's decision of 7 December 2026): where a
record names who accepted an order route, who reported or recorded a wrong
patient or reviewed the report, who vouched for a licence and who sent an
invitation (0173's B8: the lab and pharmacy correction lookups, support's
wrong-patient reports, the facility staff list's vouched-by, support's
facility staff list, the licences lists, the invitations list, and the
invitation's own pages: `inviterName` on the page the invitee opens and on a
signed-in staff member's preview), and who started a registration case
(`createdByName`), it shows the registered name, or "<display name>
(registered as <registered name>)" when the two differ (each trimmed,
compared in NFC); a login with no staff record (a platform administrator) by
its display name as before. The invitation pages send `inviterName` as null
("the facility administrator") when either name in it does not read as a
person's name. SX-9 answers the registered name beside the name
(`registeredName`), so a screen naming a signer or starter by membership
shows it the same way. Order routes copy the registered name when sent, and
the patient's access log, share search and the outreach team read it. Email,
licence and roles are not editable here.

A licence attestation still stores the member's name as it was when the
licence was vouched (`attested_person_name`: the display name, else the
registered name; 0086 and 0139, unchanged by 0173). So a licence vouched
after a self-rename stores the chosen name. Support's facility staff list
sets `nameMismatch` by comparing that stored name with the current display
name, not with the registered name: it is not set for a member who renamed
before the licence was vouched, and every rename after it sets it. Storing
and comparing the registered name instead is left to a later migration.

### Errors

| HTTP | Code | Message |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. |
| 400 | `PASSWORD_TOO_SHORT` | Use at least 12 characters. |
| 400 | `PASSWORD_SAME_AS_CURRENT` | Choose a new password that is different from your current one. |
| 400 | `STAFF_NAME_INVALID` | Enter your full name in one alphabet: 2 to 6 words of letters (2 to 80 characters in all), joined by single spaces, apostrophes or hyphens, without digits or the words Health ID, HID, support, admin, administrator or ministry. |
| 400 | `STAFF_NAME_UNCHANGED` | That's already your name. |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | Idempotency-Key must contain 16 to 128 URL-safe characters |
| 401 | `AUTHENTICATION_REQUIRED` | Valid authentication is required |
| 403 | `PATIENT_SCOPE_DENIED` | This operation requires workforce authorization |
| 403 | `COOKIE_SESSION_REQUIRED` (password) | Change your password on the Health ID website. |
| 403 | `STAFF_REAUTHENTICATION_FAILED` (password) | That password isn't right |
| 403 | `STAFF_PROFILE_CHANGE_NOT_ALLOWED` | This shared test login can't be changed. |
| 403 | `FACILITY_ACCESS_DENIED` | The actor is not active at this facility |
| 404 | (plain) | The route's setting is off, or `AUTH_MODE` is not `local`. |
| 409 | `PASSWORD_NOT_SET` (password) | This account signs in with Google and has no password. Use "Forgot password" on the sign-in page to set one. |
| 409 | `PASSWORD_CHANGED_MEANWHILE` (password) | Your password was changed meanwhile. Sign in again. |
| 409 | `IDEMPOTENCY_KEY_REUSED` (name) | This request was already used for a different change. Please reload and try again. |
| 412 | `VERSION_CONFLICT` (name) | This changed meanwhile; reload before retrying. |
| 429 | `STAFF_REAUTHENTICATION_LOCKED` (password) | Too many wrong passwords. Try again in 15 minutes. |
| 429 | `STAFF_NAME_CHANGE_LIMITED` (name) | You have changed your name 3 times today. Try again tomorrow. |
| 503 | `DEPENDENCY_UNAVAILABLE` | The service could not complete the request. |

`503 DEPENDENCY_UNAVAILABLE` is the answer to any failure of the database
(or of the password check or hash) in either route, at any step: the
account and lockout reads, counting a wrong password, the change itself and
the read after it; never a `500`. As for every 5xx here, the detail sent is
"The service could not complete the request."; the website matches on the
code.

Corrections to the planned contract (`docs/EHR_PLANNED_CONTRACT.md`, SX-6):
`VERSION_CONFLICT` is `412`, not `409`; `STAFF_NAME_INVALID`'s rule is 2 to 6
words and 2 to 80 characters (not "2 to 80 letters");
`STAFF_REAUTHENTICATION_LOCKED` and `PASSWORD_TOO_SHORT` are new codes;
`PASSWORD_CHANGED_MEANWHILE`, `STAFF_NAME_UNCHANGED`,
`STAFF_PROFILE_CHANGE_NOT_ALLOWED` and `COOKIE_SESSION_REQUIRED` are added; a
password replay answers `200` without cookies; and where the planned
contract says records keep the name they were written with, a record shows
the registered name, or "<display name> (registered as <registered name>)"
when the two differ, read when it is shown (rename B, the owner's decision
of 7 December 2026). The email route is `notification-otp.client.ts` lines
251-265.

### Audit

`auth.password.change` and `auth.staff-profile.update`, actor staff, resource
`session` (the renewed session for a password change, the presented one for
a name), no facility, purpose `healthcare-operations`. A success's row is
written by 0173's function in the change's own transaction: the password
row holds only `otherSignInsEnded` and `changeId`, the name row
`previousName`, `newName` and `profileVersion` (staff data, not patient
data). A replay (`details.replayed: true`) and every refusal after the guard
and the body's validation (outcome `denied` for a 4xx, `failure` otherwise;
`details` the method, the route and the problem code) get their own row
from Identity. The guard's own refusals (`401`, `403 CSRF_VALIDATION_FAILED`
and the like) record its row instead (`auth.authorization.denied`, or
`security.authorization` when a facility was resolved); a patient session's
`403 PATIENT_SCOPE_DENIED` and a `400 VALIDATION_FAILED` from the body's
validation get no row of these actions. A name edit that committed but whose profile read failed (`503`) gets
no refusal row beside 0173's success row. No row, log, request
digest or stored value holds a password. A wrong current password also
writes the sign-in lockout's `login_failed` session event, as a failed
sign-in does. No patient is read.

Tests: `services/ehr-api/test/database/own-password-and-name.integration.sql`
(0173's tables and functions as the Identity runtime, rollback-only; the
record name, the licences list and support's facility staff list by rename
B; the sign-in and refresh checks and SX-9's list as Identity sends them) and
`own-password-and-name-migration.integration.sql` (the file itself: busy
refusals, already applied, half states, pinned bodies and readers, its
locks); rename B also in `order-routes-wrong-patient.integration.sql`,
`order-routes-late-correction.integration.sql`,
`registration-case-list.integration.sql` and
`staff-invitation-acceptance.integration.sql` (the invitation pages and the
invitations list); `runtime-roles.integration.sql`
fails a role bootstrap whose grants file lacks 0173's block;
`services/identity-api/src/staff-profile/staff-profile-changes.http.spec.ts`
(supertest through the real module, guard, middlewares, pipe and filter),
`staff-profile-changes.service.spec.ts`, `staff-profile-changes-startup.spec.ts`,
`staff-profile-changes-sql.spec.ts` (the suite runs Identity's statements
verbatim; 0173's name rule has JavaScript's marks and reserved words),
`staff-profile.spec.ts`, `src/auth/token-renewal.spec.ts`,
`src/auth/own-password-local-auth.spec.ts`, `src/auth/token.service.spec.ts`
and `src/auth/local-auth.provider.spec.ts` (the sign-in and refresh races),
`src/identity/staff-invitation.dto.spec.ts` (the chosen-name rule and the
inviter's name), `src/identity/staff-invitations.service.spec.ts` and
`src/staff-profile/facility-staff-names.spec.ts` (`registeredName`).

## SX-9. Saved lists: this facility's OCR jobs and staff names (no migration)

Akos P1-10. OCR jobs no longer disappear when the page is left: the Migrate
desk reads this facility's jobs, newest first, a page at a time, and shows
who started each one by name. (The registration-case list is SX-10, lane A;
it carries the same name itself, as `createdByName`, by the same rule.)

| Route (under `/api/v1`) | Who | Answer |
| --- | --- | --- |
| `GET /ocr/job-list[?status=<status>][&mine=true][&limit=<1-50>][&cursor=<nextCursor>]` | Staff with `ocr.job.read` at the `X-Facility-ID` facility (doctor, clinician, nurse, lab, admin). Purpose is always `healthcare-operations`, whatever `X-Purpose-Of-Use` says. | `200 { items, nextCursor }` below. No `X-Facility-ID`: `400 FACILITY_REQUIRED`. A facility the caller is not active at: `403 FACILITY_ACCESS_DENIED`. No `ocr.job.read`: `403 PERMISSION_DENIED`. Any other query key, a status that does not exist, `mine` other than `true`, a limit outside 1-50: `400 VALIDATION_FAILED`. A cursor this route did not make: `400 OCR_JOB_LIST_CURSOR_INVALID`, "This page of the list can no longer be opened. Start the list again." |
| `GET /identity/facility-staff-names[?membershipIds=<id>,<id>,…]` | Any staff member active at the `X-Facility-ID` facility. No permission beyond membership. | `200 { facilityId, staff, complete }` below. No `X-Facility-ID`: `400 FACILITY_REQUIRED`. A facility the caller is not active at: `403 FACILITY_ACCESS_DENIED`. A patient session: `403 PATIENT_SCOPE_DENIED`. More than 100 ids, or anything but comma-separated UUIDs: `400 VALIDATION_FAILED`. |

`status` is one of `queued`, `processing`, `extracted`,
`awaiting_validation`, `validated`, `rejected`, `failed`, `cancelled` (the
`ocr.jobs` status check as 0016 left it); an item's `status` is always one of
these. `mine=true` lists
only the jobs the caller started at this facility. `limit` defaults to 25.

```json
{
  "items": [
    {
      "id": "uuid",
      "documentId": "uuid",
      "status": "awaiting_validation",
      "createdAt": "2026-11-18T10:00:00.123Z",
      "createdByMembershipId": "uuid",
      "createdByMe": false,
      "attemptCount": 1,
      "maxAttempts": 3,
      "completedAt": null,
      "failedAt": null,
      "failureCode": null
    }
  ],
  "nextCursor": "opaque string, or null on the last page"
}
```

- Only this facility's jobs are read: the query filters on the request's
  facility, and row-level security on `ocr.jobs` (0013) allows only that
  facility as well. Another facility's jobs are never listed.
- No patient field is answered and no patient or document table is read.
  A job's patient is shown only when the job is opened with
  `GET /ocr/jobs/:jobId`, which checks access to that patient as today.
  No Health ID is ever accepted in this URL.
- `failureCode` is the stored code only (for example `PROVIDER_TIMEOUT`); the
  stored free-text summary is not answered.
- Paging is by `(createdAt, id)`, newest first, kept to the microsecond, so a
  page never repeats or skips a job. Pass `nextCursor` back as `cursor` with
  the same filters.
- Each answer writes one audit row, `ocr.job.list` (resource
  `ocr-job-list`), in the same transaction as the read (an ordinary
  READ COMMITTED transaction, not a read-only one: PostgreSQL refuses an
  insert in a read-only transaction), with the count, the job ids shown, the
  filters and whether it was the first page; if that row cannot be written
  nothing is answered. The route changes no job. The request itself is
  audited as `api.ocr.job.list.request`, on success and failure, with
  purpose `healthcare-operations` whatever `X-Purpose-Of-Use` or a `purpose`
  query key says (a `purpose` key is still refused as an unknown key).

```json
{
  "facilityId": "uuid",
  "staff": [
    { "membershipId": "uuid", "name": "Bola Fictional", "registeredName": "Bola Fictional", "current": true },
    { "membershipId": "uuid", "name": "Chi Fictional", "registeredName": "Chidinma Fictional", "current": true },
    { "membershipId": "uuid", "name": null, "registeredName": null, "current": false }
  ],
  "complete": true
}
```

- The facility is the request's own, never one the caller names.
- `staff` holds the facility's members past and present, current members
  first, then by name. `current` is `false` once the membership, the staff
  record or the login has ended. `name` is `null` for a login that was
  deleted; the screen shows "Former staff member".
- `name` is the name the member uses (the login's display name, else the
  staff record's full name). `registeredName` is the staff record's full name
  (trimmed; `null` when blank or once the login is deleted). A record names
  the member by `registeredName`, or "<name> (registered as
  <registeredName>)" when the two differ (rename B, the owner's decision of
  7 December 2026; SX-6).
- Only names are answered: no email, role, licence or account id.
- Without `membershipIds`, at most 500 names; `complete` is `false` when
  there are more, and the screen then asks for the ids on its page with
  `membershipIds`.
- Audited on success and refusal as `api.identity.facility-staff-names.read`,
  with purpose `healthcare-operations` (the purpose it always reads under)
  whatever `X-Purpose-Of-Use` says.

Screen change (Akos frontend branch): the Migrate desk gains a "Documents
read here" list (status filter, "Only mine", "Load more"), showing "Started
by <name>" from the names route; a row opens the job as today.

## ORD-3. Own pharmacy and laboratory progress on prescriptions and lab requests (wave 1, no migration)

Akos items N-1b and N-8 (build plan of 18 November 2026, lane D). A
clinician sees, on each prescription and lab request, where it is in this
facility's own pharmacy or laboratory, for example "Dispensed 11:05". No
migration, no new setting and no new secret: the internal calls use the
ehr-api to pharmacy-api and ehr-api to lab-api workload identity that
already exists (`PHARMACY_*` and `LAB_*` settings in ehr-api).

### Internal routes (ehr-api only)

`POST /api/v1/pharmacy/work-items/progress` and
`POST /api/v1/lab/work-items/progress`. Read-only: they change nothing.
Internal caller `ehr-api` only (`x-hid-internal-caller` plus the service
token or workload JWT, as `accept-ehr-prescription` and `accept-ehr-order`),
sent with the clinician's own bearer token or cookie, `X-Facility-Id` and
`X-Purpose-Of-Use` (`direct-care` or `emergency`). Permission:
`ehr.prescription.read` (pharmacy) and `ehr.lab-request.read` (lab), the
clinician's EHR permissions, not a pharmacy or lab one. The read depends on
the clinician's own consent grant (row-level security and Identity's
decision), never on a pharmacist's or laboratory member's grant. Because the
browser request behind them is a read, the guard does not ask Identity for
the browser-write (Origin and CSRF) check of a forwarded cookie on these two
routes only (`ReadOnlyPost`), and the patient check
(`service/authorization/check`, scope `read_records`) reports the browser
method as `GET` (`X-HID-Original-Method`), not the POST of the internal
call: the website sends no CSRF token on a read, so a reported POST would be
refused. Answer `200`, `Cache-Control: no-store`.

ehr-api also sends `X-HID-Own-Progress: 0133` on the pharmacy call (always;
not a setting): it reads the 0133 statuses `withdrawn` and `sent_elsewhere`.
pharmacy-api answers them only to a call that carries it. To a call without
it, from an ehr-api older than 0133, it answers `withdrawn` as `received`
(times kept) and `sent_elsewhere` as `not_received` (times null). That
ehr-api knows four statuses, and one it does not know would turn its whole
page `unknown`. The lab call carries no such header.

ORD-4 (Release B, migration 0144, not live until signed): ehr-api also
sends a second header on the pharmacy call, `X-HID-Own-Progress-Accepted:
ord4` (always; not a setting): it reads the status `accepted` and the field
`acceptedAt`. pharmacy-api answers them only to a call that carries both
headers, each value matched exactly; `X-HID-Own-Progress` stays exactly
`0133`, the value a Release A pharmacy-api matches. To a call without the
second header it answers `accepted` as `received` (times kept) and leaves
`acceptedAt` out; the second header without the first changes nothing. A
Release A pharmacy-api ignores the second header and never sends `accepted`
or `acceptedAt` (the new ehr-api reads a missing `acceptedAt` as `null`).
So either image may be deployed, or rolled back, first. The lab call
carries neither header.

Request (ids only, in the body; never a Health ID, never in the URL):

| Field | Pharmacy | Lab |
| --- | --- | --- |
| `patientId` | the patient's UUID | the patient's UUID |
| ids | `sourceEhrPrescriptionIds`: 1-100 distinct UUIDs | `sourceEhrOrderIds`: 1-100 distinct UUIDs |

Any other field is refused (`400 VALIDATION_FAILED`).

Answer: `{ "items": [...] }`, one item per id asked, in the order asked.

Pharmacy item: `sourceEhrPrescriptionId`, `status`, `receivedAt`,
`dispensedAt`, `reversedAt` (ISO times or `null`). With both headers (ORD-4)
every item also carries `acceptedAt`: when a pharmacist at this pharmacy
accepted it, kept with every later status (`dispensed`,
`dispensing_reversed`, `withdrawn`, `sent_elsewhere`), or `null` (not
accepted, `not_received`, or not readable: a database without 0144, or the
reader failed).

| `status` | Meaning |
| --- | --- |
| `not_received` | no work item here that the clinician may read |
| `received` | the pharmacy has it and has not dispensed it (with both headers, ORD-4: and no pharmacist has accepted it) |
| `accepted` | (ORD-4, only with both headers) a pharmacist at this hospital's pharmacy accepted it at `acceptedAt`, and it is not dispensed. A prescription a pharmacist brought in by hand is accepted from the moment it was brought in (`acceptedAt` equals `receivedAt`). Without the second header it is answered `received` |
| `dispensed` | dispensed at `dispensedAt` |
| `dispensing_reversed` | dispensed, then the dispensing was reversed at `reversedAt` |
| `withdrawn` | (0133) sent to this hospital's pharmacy by itself, then held, cancelled, entered in error, edited or resumed before it was dispensed: the pharmacy holds the version sent, which it can no longer dispense |
| `sent_elsewhere` | (0133, owner's Q121 A) this hospital's pharmacy had it (`receivedAt`), and it was sent to another facility's pharmacy before it was dispensed: the item here is withdrawn and off the pharmacy's list. Where it went is the prescription's `orderRoute` |

Which status wins: `dispensing_reversed`, `dispensed`, `sent_elsewhere`,
`withdrawn`, `accepted` (ORD-4), `received`. So an accepted prescription
put on hold reads `withdrawn`, with its `acceptedAt` kept. A prescription a
pharmacist brought in by hand is never `withdrawn` on a hold (0133 D8 marks
automatic sends only), so with both headers it reads `accepted` (before
ORD-4, `received`).

Lab item: `sourceEhrOrderId`, `status`, `receivedAt`, `collectedAt`
(the first sample taken), `lastResultAt` (the latest released result).

| `status` | Meaning |
| --- | --- |
| `not_received` | no work item here that the clinician may read |
| `received` | the laboratory has it; no sample taken yet |
| `sample_collected` | a sample was taken (collected or received; not rejected, cancelled or entered in error) |
| `some_results_ready` | some of its tests have a released result |
| `results_ready` | every test it asks for has a released result |

A result counts only while its current version is released and not marked
entered in error (the laboratory work list's rule). Only this facility's
own work is read: work on an order route to another facility is left out
(its progress is on the EHR item's `orderRoute`).

Refusals: `401` without the internal caller proof; `403 PERMISSION_DENIED`
without the EHR read permission; `403 PHARMACY_ACCESS_DENIED` or
`403 LAB_WORK_ITEM_ACCESS_DENIED` when Identity refuses the patient read,
or Identity's own `403` passed on (both audited with outcome `denied`); `400`
for a bad body or purpose.

Runtime proof: `services/ehr-api/scripts/verify-order-routes-runtime.mjs`
step 10b signs a doctor in with the cookie, reads through ehr-api a
prescription dispensed by the hospital's own pharmacist (`dispensed`, with
the dispensing's time) and a lab request with results released by its own
laboratory (`results_ready`), each under the doctor's own grant only; a
routed prescription and lab request stay `not_received`; a prescription the
hospital's pharmacy received and that was then sent to another pharmacy
reads `sent_elsewhere`; a doctor without a
grant gets `403` from ehr-api, pharmacy-api and lab-api, and the denials are
audited with the patient.

Audit: every lookup writes one row naming the patient,
`pharmacy.work-item.progress.read` or `lab.work-item.progress.read`
(resource `*-work-item-collection`, the facility), with `requestedCount`,
`foundCount`, the work item ids found and `breakGlass`, in the read's
transaction. The Lab request row `api.lab.work-item.progress.request` is
written as for other Lab routes. lab-api also writes its own
`identity.authorization.check` row for the patient on each lookup.

### Several patients in one call (decision 4, 20 November; no migration, not yet released)

`POST /api/v1/pharmacy/work-items/progress/batch` and
`POST /api/v1/lab/work-items/progress/batch` give the same read for several
patients in one call, for "Ordered by me" (MY-1). Internal caller `ehr-api`
only, the clinician's own credentials, `X-Facility-Id`, the same permission,
`ReadOnlyPost`, each patient check reported to Identity as `GET`, `200` with
`Cache-Control: no-store`, as above. `X-Purpose-Of-Use` must be
`direct-care` (`400 PURPOSE_OF_USE_REQUIRED`); emergency reads keep the
one-patient routes. ehr-api always sends both `X-HID-Own-Progress: 0133` and
`X-HID-Own-Progress-Accepted: ord4` on the pharmacy call, and pharmacy-api
reads them exactly as on the one-patient route, with the same answers by
header. The lab call carries neither.

Request: `{ "patients": [ { "patientId", "sourceEhrPrescriptionIds" } ] }`
(lab: `sourceEhrOrderIds`). Each entry is exactly the one-patient body; 1-50
patients; at most 100 ids in all; each patient once and each id once in the
call (letter case ignored). Anything else is `400 VALIDATION_FAILED`.

Each patient is decided as by a call of its own: one Identity check per
patient (at most 4 at once, all within 2 seconds; a check not done by then
is not read, and a patient not yet checked then is not checked; see the
exception below). Only a patient Identity allowed is read, with the unchanged
one-patient statement bound to that patient, under the row-level security
above, all in one transaction; a decision with break-glass is never read
here.

Answer `200`: `{ "patients": [...] }`, one entry per patient asked, in the
order asked, with `patientId` as sent and `outcome`:

- `answered`, with `items` exactly as the one-patient answer;
- `denied`, with `code` (`PHARMACY_ACCESS_DENIED`,
  `LAB_WORK_ITEM_ACCESS_DENIED`, or Identity's own `403` code,
  `IDENTITY_AUTHORIZATION_DENIED` when its refusal carried none), audited
  `denied`; no items;
- `unavailable`, with `code`: Identity's own code;
  `IDENTITY_SERVICE_UNAVAILABLE` (Identity could not be reached);
  `IDENTITY_AUTHORIZATION_DENIED` (Identity's problem or decision carried
  no usable code); `PROGRESS_CHECK_TIME_LIMIT`; `PROGRESS_CHECK_FAILED`
  (the check failed in any other way); or `INVALID_IDENTITY_RESPONSE` (a
  decision with break-glass). Not audited as a denial; no items.

A patient that is not `answered` changes nothing in another patient's
entry, except through the shared 2-second limit: while 4 checks are still
running, the patients after them wait, and a patient not checked within the
2 seconds is `unavailable` (`PROGRESS_CHECK_TIME_LIMIT`) without a check.

A refusal (a `403`, or a decision with `allowed` false) that completes
after the 2 seconds is `unavailable` (`PROGRESS_CHECK_TIME_LIMIT`), with no
`denied` row; Identity keeps its own row of the refusal. This is the
designed outcome of the limit: the one-patient route, which waits up to
Identity's 5 seconds, would have written a `denied` row.

The whole call is refused as the one-patient route is (`401`,
`403 FACILITY_ACCESS_DENIED`/`PERMISSION_DENIED`, `400`,
`503 IDENTITY_SERVICE_UNAVAILABLE`); a database failure answers `5xx` with
no patient answered (denials already written stay). These routes never
answer `404`.

Audit, per patient, as the one-patient lookup:
`pharmacy.work-item.progress.read` / `lab.work-item.progress.read` naming
the patient, with that patient's `requestedCount`, `foundCount`, work item
ids and `breakGlass`, plus `"via": "batch"`, in the read's transaction; one
`denied` row per denied patient, written before the read; lab-api's own
`identity.authorization.check` for each patient checked (none for a patient
not checked within the 2 seconds; a check stopped by the limit writes its
row when it ends, which may be after the answer: `failure` when the limit
aborted it, or the outcome of a decision Identity was already sending);
Identity's rows and records-opened notice for each check it receives. Lab's
request row is `api.lab.work-item.progress.batch.request`, once per call.
Nothing new appears in the patient's access log.

Deploying: an image without these routes answers `404 NOT_FOUND` before any
check, and ehr-api then asks that service once per patient on the
one-patient route: at most 6 one-patient calls at once for the page, across
both kinds, when the caller passes one `OwnProgressSlots` to both (as
"Ordered by me" does); otherwise at most 6 at once for each call of
`pharmacyForPatients` or `labForPatients`. An ehr-api without this change
keeps calling the one-patient routes, which do not change. Either image may
be deployed, or rolled back, first.

`pharmacyForPatients` and `labForPatients` also tell the caller each id's
progress as soon as it is known (`onAnswer`): a draft at once, each
patient when its entry in the batch answer, or its own one-patient call, is
read. "Ordered by me" keeps each one, so at its page deadline only the
patients not answered by then are `unknown`; on the one-patient fallback,
one slow or stalled patient leaves the others answered, as before decision
4, and a draft stays `not_received`.

Runtime proof: `verify-order-routes-runtime.mjs` step 10c;
`verify-own-facility-work-runtime.mjs` checks the header answers on this
form too.

### ehr-api answers

`GET .../encounters/:encounterId/prescriptions` and
`GET .../prescriptions/:prescriptionId`: each prescription gains
`ownProgress` with the pharmacy fields above (`status`, `receivedAt`,
`dispensedAt`, `reversedAt`). With ORD-4 it is `{ status, receivedAt,
acceptedAt, dispensedAt, reversedAt }`, here and on the chart summary's
`medications` (EHR-C4): `status` may be `accepted`, and `acceptedAt` is
always present, `null` when there is none, also from a pharmacy-api that
does not send it. An `acceptedAt` that is not a time makes the batch
`unknown`, as for the other times.

`GET .../encounters/:encounterId/lab-requests` and
`GET .../lab-requests/:requestId`: each lab request gains `ownProgress` with
the lab fields above (`status`, `receivedAt`, `collectedAt`, `lastResultAt`).

`ownProgress.status` is also:
- `not_received` for a draft (never sent, so not asked about);
- `unknown` (all times `null`) when the pharmacy or laboratory could not be
  asked or answered something unexpected: down, slower than 3 seconds (the
  several-patient form waits 3.5 seconds for the whole answer, headers and
  body), refused, or a malformed answer. The EHR answer itself never fails
  because of it.

ehr-api asks once per page (at most 100 ids per call), after its own read
and audit, with the clinician's own credentials. "Ordered by me" (MY-1) asks
with the several-patient form, one call per kind for its page. Nothing else
in these answers changes.

Screen change (Akos frontend branch): show `ownProgress` on each order row,
for example "Received 10:40", "Dispensed 11:05", "Sample taken 09:30",
"Results ready 11:05"; show "Progress not available right now" for
`unknown`, and nothing for `not_received` on a draft. For `withdrawn` (0133)
show "The pharmacy can no longer dispense this prescription" (whatever
stopped or changed it). For `sent_elsewhere` (0133) show "Sent to
<orderRoute.receivingFacility.name> instead of this hospital's pharmacy", or
"Sent to another pharmacy instead" when there is no `orderRoute`. For
`accepted` (ORD-4) show "Accepted 10:52" (`acceptedAt`), between "Received"
and "Dispensed", with no pharmacist's name (`ownProgress` carries none).

## ORD-10 phase 1. Same-medicine warning when prescribing (wave 1, no migration)

Akos items N-9c and P0-5 (build plan of 18 November 2026, lane D). A
warning, never a block. Phase 2 (with Release B) adds medicines of the same
class (ATC).

### The check before saving

`POST /api/v1/ehr/patients/:patientId/duplicate-medicine-check`, direct care
only, permission `ehr.prescription.write` (as the allergy check). Read-only;
answer `200`, `Cache-Control: no-store`.

Request: `medicationDisplay` (1-500 characters), optional
`medicationCodeSystem` (up to 255), `medicationCode` (up to 100) and
`excludePrescriptionId` (a UUID: the prescription being changed or
activated, left out). Any other field is refused.

Answer:

| Field | Value |
| --- | --- |
| `checked` | `true` when the check ran |
| `matches` | the current prescriptions of the same medicine, newest first |
| `message` | plain words for the form, or `null` when there are no matches |

Each match: `prescriptionId`, `encounterId`, `medicationDisplay`, `status`
(`draft`, `active` or `on_hold`), `startsOn`, `endsOn` (`YYYY-MM-DD` or
`null`), `createdAt`, `matchedBy` (`code` or `name`).

Messages: "This patient already has a current prescription for this
medicine. Check it before you continue." or "This patient already has N
current prescriptions for this medicine. Check them before you continue."

What is compared: only this patient's prescriptions at this facility that
the clinician may read under consent, and only current ones (draft, active
or on hold, not ended before today in Lagos), at most 500, newest first.
They match when the codes are the same (and the code systems are the same,
or one is missing), or when the two name a medicine in common once
numbers, units, dose form and anything in brackets are set aside
(`matchedBy: name`). A strength ends the name of its medicine and a
separator (`/`, `+`, `&`, `,`, "and", "with", "plus") starts the next, so a
combination product names each of its medicines. A number is set aside on
its own: the word after it is kept, and a name such as B12 or D3 keeps its
digits. Examples: "Amoxicillin 500 mg capsules" and "amoxicillin 250mg"
match; "Codeine 30 paracetamol 500" and "Paracetamol 1 g" match (both hold
paracetamol); "Amoxicillin" and "Ampicillin" do not; "Vitamin B12 1000 mcg"
and "Vitamin B6 50mg" do not; "Insulin 70/30 mixtard" and "Insulin" do not
(words after the last strength with no separator before them belong to the
medicine before it).

Refusals: `403 CONSENT_REQUIRED` when Identity refuses the read, or when the
database does not allow this patient's records to be read here (so "no
match" never stands for "could not read"); `400` for a bad body or purpose.

Audit: `ehr.prescription.duplicate-check` naming the patient, with
`comparedCount` and `matchCount` only, never the medicine.

### On a new prescription

`POST .../encounters/:encounterId/prescriptions` (unchanged request and
status) gains `duplicateMedicines` with the same shape, compared with the
patient's other current prescriptions (the new one left out). It never
fails the create: when the check cannot run, `duplicateMedicines` is
`{ "checked": false, "matches": [], "message": null }`. A prescription
created already cancelled, completed or entered in error gets
`{ "checked": true, "matches": [], "message": null }` without a check.

Screen change (Akos frontend branch): run the check when a medicine is
chosen and show `message` with the matches (medicine, status, dates) above
Save; Save stays enabled. After Save, show `duplicateMedicines.message` if
present.

## Q105. No typed reason for a lab request's first activation, starting and finishing a visit, and draft edits (no migration)

Owner decision of 18 November 2026 (owner question 6, answered yes; Akos
N-12: reasons only for things already signed or active). It extends FR-1 in
ehr-api only: no migration, no new setting, `schema.integration.sql`
unchanged. The rule and the fail-closed "first" check are FR-1's: "never
signed or active" is read from the record's version history
(`ehr.record_versions`), and if its create version cannot be read, a typed
reason is required.

### Request bodies

`changeReason` may now also be left out of `PATCH
/ehr/patients/:patientId/encounters/:encounterId` (UpdateEncounter) and `POST
.../clinical-notes/:noteId/revisions` (new note text). When sent, the rules
are unchanged (trimmed, 3 to 500 characters, never `null`). Diagnosis
updates and vital corrections still require it in the body.

### When the server records a fixed reason

| Change (no typed reason sent) | Condition | Recorded reason (`change_reason`) | Audit `fixedReason` |
| --- | --- | --- | --- |
| Lab request `status: "active"` from `draft` (may also change `priority` or `clinicalInformation`); it is then sent to Lab as before | never active, on hold or completed | `First activation (no reason needed)` | `first_activation` |
| Lab request `priority` or `clinicalInformation` while it stays `draft` | never active, on hold or completed | `Draft edit (no reason needed)` | `draft_edit` |
| Prescription `frequency`, `instructions` or `endsOn` while it stays `draft` | never active, on hold or completed | `Draft edit (no reason needed)` | `draft_edit` |
| Prescription `status: "active"` from `draft` together with those edits | as FR-1 | `First activation (no reason needed)` | `first_activation` |
| Note `title` while it stays `draft` | never signed or amended | `Draft edit (no reason needed)` | `draft_edit` |
| Note signed together with a `title` change | never signed or amended | `First signature (no reason needed)` | `first_signature` |
| New note text (`revisions`) on a `draft` note; the revision row's `change_reason` holds the same text | never signed or amended | `Draft edit (no reason needed)` | `draft_edit` (on `ehr.note-revision.create`) |
| Visit `status: "in_progress"` from `planned`, no other field | never in progress, on hold or completed | `Visit started (no reason needed)` | `visit_start` |
| Visit `status: "completed"` from `in_progress`, with or without `endedAt`, no `chiefComplaint` | never completed | `Visit finished (no reason needed)` | `visit_finish` |

A typed reason, when sent, is always recorded instead, and the audit details
are then unchanged (the typed text is never in the audit row).

### Still needs a typed reason

`400 CHANGE_REASON_REQUIRED`, "Please say why you are changing this.",
before anything is written, for: putting on hold, resuming after a hold,
cancelling (drafts included), entering in error (drafts and visits
included), completing a lab request or prescription, amending a signed note,
any change to an active, held or ended order, a visit's chief complaint, and
any of the changes in the table when the history shows the record was
signed or active before or cannot be read. For lab requests, a change to
`on_hold`, `completed`, `cancelled` or `entered_in_error` without a reason
answers the `400` before the request reaches the database; a draft's
activation or edit is decided under the request's row lock. For visits, a
change without a reason that can be neither a start (`in_progress`, no other
field) nor a finish (`completed`, with at most `endedAt`) answers the `400`
before the visit is read, so before EHR-C8a's `409`s (`VISIT_HAS_OPEN_ORDERS`
and the others); a move to `in_progress` or `completed` is decided under the
visit's row lock (a resume after a hold, or a start or finish the history
shows happened before, then answers the `400`). The allergy check on a prescription's activation is unchanged (409
`ALLERGY_ACKNOWLEDGEMENT_REQUIRED` until acknowledged). For notes and
prescriptions, EHR-C8a's 409 `VISIT_ENTERED_IN_ERROR` is unchanged and comes
first; for lab requests and visits, the early `400` above comes before it.

### Website

Akos's frontend may leave the reason box out for these changes. Every
other change keeps it.

## Q100 B. "No such patient" on the staff Health ID lookup (no migration)

Owner decision of 18 November 2026 (Q100, option B): a Health ID that no
patient has answers "No such patient" distinctly. identity-api only: no
migration and no new setting.

### `POST /api/v1/identity/patient-lookup`

Body unchanged (`hid` in the body, never in a URL; `purpose`). Answers:

| Case | Status | Body |
| --- | --- | --- |
| The patient opens (unchanged) | `200` | as before |
| No patient record of any status has this Health ID, and the Health ID is on the member's facility's side of the seals (below) | `404` | `{ "code": "PATIENT_NOT_FOUND", "detail": "No patient has this Health ID." }` |
| The patient exists but is not available here (another facility's patient without consent, not active, sealed tenant) | `404` | today's answer, unchanged (`code` `NOT_FOUND`, "Patient was not found or is not available") |
| The Health ID is on another side of the seals than the member's facility, or starts `ZDEM` or `ZQA` without being a sealed one, or the facility's side cannot be told (below) | `404` | today's answer, whether or not any record has the Health ID, never `PATIENT_NOT_FOUND` |
| The patient can be seen here but this lookup is not authorized | `403` | today's answer, unchanged; never counted toward the limit below |
| The staff account has had 30 lookups answered `404` in 10 minutes, at any of its facilities | `404` | today's answer (`404` `NOT_FOUND`) for 10 minutes to every lookup that finds no patient, never `PATIENT_NOT_FOUND` and never a `429`; a `403` stays today's `403` |

"No record has this Health ID" is read with
`identity.support_health_id_matches` (0109), which identity-api's runtime
may already execute: it answers only whether the one Health ID asked is
issued (any status), nothing else about any patient. Note: 0109's comment
names the support route as its caller; this is a second caller of the same
function, with no database change.

Every lookup that finds no patient (every `404`) is counted for the person
before anything is said about the Health ID (`auth.otp_rate_limits`,
`account` bucket keyed by an HMAC of the staff account with the existing
`OTP_HMAC_KEY_B64`). It is one limit per account, not per membership: a
member of several facilities gets no fresh 30 by changing `X-Facility-ID`.
A lookup that opens a patient is not counted, and neither is today's `403`:
the issued check is never asked for it and a limited account gets the same
`403`, so counting it would only limit a desk working through patients who
have not yet given consent. A limited account keeps getting today's `404`,
never a new status: the website ends access and closes an open record on any
`403` or `404` from this lookup (its check before every save), so a `429`
there would leave a record open after access has ended. If the member cannot be counted, the side of
the member's facility cannot be told, or the issued check cannot be read
(or answers anything but the one Health ID or nothing), the answer is
today's `404`, never `PATIENT_NOT_FOUND`.

### The seals (demo 0098, QA 0123)

Nothing in a sealed tenant ever finds a real patient, and nothing real finds
a sealed one (0098 D2, 0123). The issued check reads past row-level
security, so it is asked only when the Health ID and the member's facility
are on the same side:

| Health ID | Its side |
| --- | --- |
| `HID-ZDEM` and 4 more Health ID characters (8 in all, 0098 D7) | demo |
| `HID-ZQA` and 5 more Health ID characters (8 in all, 0123 D7) | QA |
| Any other Health ID starting `ZDEM` or `ZQA` (any length) | none: always today's `404` |
| Every other Health ID | real |

Identity's generator has never issued an 8-character Health ID and, since
Q60, never starts one with `ZDEM` or `ZQA`; a real Health ID issued earlier
that starts so is never answered `PATIENT_NOT_FOUND` (it gets today's `404`
when it does not open).

The member's facility's side is read with `identity.sealed_demo_facility`
(0098) and `identity.sealed_qa_facility` (0123), which identity-api's runtime
may already execute: demo when only the first says yes, QA when only the
second does, real when neither does. When both say yes, when either cannot
be read, or when the request has no facility, the side cannot be told and
the answer is today's `404`. So a demo or QA member learns nothing about
real Health IDs, a real member nothing about demo or QA ones, and the demo
and QA tenants nothing about each other; each learns only whether a Health
ID of its own side is issued. Nothing is asked about the Health ID (no side
query and no issued check) when it is malformed or starts `ZDEM` or `ZQA`
without being a sealed one.

### Audit

Every answer writes `identity.patient.lookup` as before (`success`, or
`denied`), never with the Health ID. A `denied` row now carries
`details.lookupResult`: `no_such_patient`, `not_available`,
`not_authorized` (with the patient id, as before; a `403`, never counted)
or `limited` (a `404` while the account is limited).
`not_available` is every `404` that is not `PATIENT_NOT_FOUND` and not
limited: a record has the Health ID, the Health ID is of another side of the
seals, or it could not be told.

### Not changed

Access requests, the Access PIN and emergency access by Health ID keep
their answers (`404 CONSENT_RESOURCE_NOT_FOUND` and so on). They are lane A's
(`src/consent/*`) and are being changed by hid-system#264 (0128).

### Website

Find a patient shows the owner's words, "No patient has this Health ID."
(the answer's `detail`), with Register for roles that register (health repo,
`PatientsWorkspace.tsx`), only on `PATIENT_NOT_FOUND`. Every other `404` and
every `403` stays a refused lookup, as today. A limited account gets today's
`404`, never a `429`.

## Wave 0: answers for the EHR screens (R-1 to R-4, P2-5, P2-6)

**These are answers, not new behaviour.** Nothing in any service, migration,
grant or setting changes. They answer the questions in Akos's note "Health ID
EHR QA (Doctor role): backend needs" (17 Nov 2026), items R-1, R-2, R-3, R-4,
P2-5 and P2-6. The only new files are the HID-LAB code list
(`docs/codes/hid-lab-codes.json`) and its check
(`scripts/tests/hid-lab-codes.test.mjs`).

Every statement was checked against `staging-novu-ci-20261005` at `964fabdf`
(19 Nov 2026). File references are to that branch, and a migration number
such as `0004:181` means `services/ehr-api/database/migrations/0004_*.sql`,
line 181. Infrastructure facts come from the Terraform on the `dev` branch at
`4e64b064`, which is the source of production AWS (`infra/aws/README.md:3-9`
on this branch); they are marked "dev". Anything marked **Planned** is in the
18 Nov build plan and is not built.

Rules shared by the three order bodies below: every text field is trimmed of
outer spaces before it is checked (`clinical.dto.ts:23`), lengths count
characters after trimming, an optional field may be left out but `null` is
refused, and a field the body does not declare is refused with `400
VALIDATION_FAILED` (`services/ehr-api/src/common/validation.ts:3-9`,
`common/validation-pipe.ts:11-28`). `clinical.dto.ts` is
`services/ehr-api/src/ehr/shared/clinical.dto.ts`.

### R-1. Diagnoses: "ICD-10" and dotted codes

`POST /api/v1/ehr/patients/:patientId/encounters/:encounterId/diagnoses`
(`diagnoses.controller.ts:9,34`).

| Field | Required today | What is accepted | Source |
| --- | --- | --- | --- |
| `codeSystem` | Yes | Any text, 1 to 255 characters. There is no list and nothing checks it. `ICD-10` is stored exactly as sent. | `clinical.dto.ts:333-336`, `0004:180` |
| `code` | Yes | Any text, 1 to 100 characters. There is no pattern, so dotted codes such as `B50.9`, `O14.9` and plain ones such as `B54` are accepted. | `clinical.dto.ts:338-341`, `0004:181` |
| `display` | Yes | Any text, 1 to 500 characters. | `clinical.dto.ts:305-308`, `0004:182` |

- **Yes:** code system `ICD-10` exactly as written, and WHO codes with a dot,
  are accepted.
- **A diagnosis must have a code today.** A body without `code` gets `400
  VALIDATION_FAILED`, and the column is `NOT NULL` (`0004:181`). Free text is
  allowed for the name only. Until this changes, the screen should ask for a
  code, or say the diagnosis cannot be saved without one.
- **Planned (0166, draft, not live):** with 0166 and its ehr-api, while
  `DIAGNOSIS_NAME_ONLY_ENABLED` is on (off by default, and kept off until
  0165's sensitive-test list build is live), a diagnosis may be
  saved by its name only, with `codeSystem` and `code` both left out, and
  the create answer carries `codeStatus` (`EHR_PLANNED_CONTRACT.md`, ORD-9,
  "Second slice, second part"). Off, everything above holds.
- Send the code system as `ICD-10` (or `ICD-11` with an ICD-11 code). The
  patient's own record chat leaves out sensitive diagnoses by code only when
  the code system contains "ICD"; it also checks the name, whatever the code
  system (`services/ehr-api/src/ehr/patient-records/patient-evidence.policy.ts:719,774-813,864-868,902-903`).
  Both code checks below run for every code system containing "ICD",
  whichever revision it names (`ICD-10`, `ICD-11`, `ICD-10/11`, `ICD`,
  `http://id.who.int/icd/release/11/mms`): the label is free text and the
  staff forms suggest `ICD-10`, so an ICD-11 code sent as `ICD-10` is still
  hidden, and an ICD-10 code sent as `ICD-11` too.
  - **ICD-10**, unchanged: HIV (B20-B24, Z21, R75), viral hepatitis
    (B15-B19), sexually transmitted infections (A50-A64), neoplasms (C,
    D00-D09), mental and behavioural disorders (F) and pregnancy (O,
    Z32-Z36), matched at the start of the code as stored, as before.
  - **ICD-11, a draft waiting for the clinical lead**, who confirms the
    ranges below before release (owner decision Q124 A sign-off; Ola's
    decision 5 on #258). It reads each part of the code in ICD-11 form (a
    letter second, as in `1C62.0`). No WHO ICD-10, ICD-10-CM or ICD-9 code
    has that form (theirs have a digit second), so no ICD-10 result changes;
    only an ICD-10-PCS procedure code of section 6A, which is not a
    diagnosis, would read as chapter 06 and be hidden. The code is
    upper-cased and split at `&`, `/`, `,`, `;` and spaces (`1C62.0&XN487`,
    `5A11/1C62.1`, `QE84, 7A00`, `HA60 gender incongruence`); each part is
    read from its start, with or without the dot (`1C620` is `1C62.0`), as
    the ICD-10 check reads `F640`; extension codes (X...) are ignored. A code
    in neither form is not sensitive by code.

  | Group | ICD-10 | ICD-11 (draft) |
  | --- | --- | --- |
  | HIV disease | B20-B24, Z21 | 1C60-1C62.Z (Z21 is 1C62.0), KA62.6 (congenital) |
  | Laboratory evidence of HIV | R75 | MA14.0 only |
  | Viral hepatitis | B15-B19 | 1E50-1E5Z |
  | Sexually transmitted infections | A50-A64 | 1A60-1A9Z |
  | Malignant neoplasms, except lymphoid, haematopoietic or CNS | C00-C69, C73-C80, C97 | 2B50-2E2Z |
  | Neoplasms of haematopoietic or lymphoid tissues | C81-C96 | 2A20-2B3Z, the whole block (it also holds what ICD-10 files under D45-D47) |
  | Neoplasms of the central nervous system (uncertain: the code does not say malignant or benign) | C70-C72 | 2A00-2A0Z except 2A02.3 and 2A02.4 |
  | In situ neoplasms | D00-D09 | 2E60-2E6Z |
  | Mental, behavioural or neurodevelopmental disorders | F00-F99 | 6A00-6E8Z (chapter 06) |
  | F conditions ICD-11 moved out of chapter 06 | F51, F52, F64, F95, F98.4, F80.3, F84.2, F43.0, F66 | HA00-HA0Z, HA20-HA2Z, HA60-HA6Z, 8A05, 8A07.0, 8A62.2, LD90.4, QE84, QA15.1, and 25 sleep-wake codes, each alone (7A00, 7A01, 7A0Z, 7A23, 7A25, 7A26, 7A2Y, 7A2Z, 7A85, 7A86, 7A88, 7A8Y, 7A8Z, 7B00.1, 7B00.2, 7B01, 7B01.2, 7B01.Y, 7B01.Z, 7B02, 7B02.2, 7B0Y, 7B0Z, 7B2Y, 7B2Z): the 24 that WHO maps back to F51, and 7A0Z (insomnia disorders, unspecified), where WHO's 10-to-11 map sends F51.0 |
  | Pregnancy, childbirth or the puerperium | O00-O99 | JA00-JB6Z (chapter 18) |
  | Pregnancy care contacts | Z32-Z36 | QA40, QA41, QA42, QA43, QA45 |

  A range takes in every code under its categories (`1C62.30`, `1C62.Z`);
  a single code takes in its subcodes (`KA62.6` and `KA62.6x`), except the
  sleep-wake codes, which count alone. The ranges come from WHO's ICD-11
  MMS 2026-01 release files (tabular list and the 10-to-11 and 11-to-10
  maps).

  For the clinical lead: the table also hides ICD-11 codes that WHO's
  11-to-10 map sends only to ICD-10 codes shown today. Each needs a decision:
  - Haematopoietic block: what ICD-10 files under D45-D47 (polycythaemia
    vera, myelodysplastic syndromes, MGUS...).
  - Central nervous system block: 2A00.21 (mixed neuronal-glial tumours,
    D33.2) and 2A00.22 (choroid plexus tumours, D33.0 and D33.1), as well
    as the codes that do not say malignant or benign. Only 2A02.3 and
    2A02.4 are left out.
  - HA01.1-HA01.1Z, male erectile dysfunction (N48.4). ICD-10 hid only
    F52.2, so ICD-11 hides all erectile dysfunction, diabetic and
    hypertensive included.
  - 7A85 (benign sleep myoclonus of infancy) and 7A86 (propriospinal
    myoclonus at sleep onset): neurological, mapped only to the catch-all
    F51.9.
  - 8A05.11 (G25.6) and QA15.1 (Z70.1).
  - Insomnia: 7A00, 7A01 and 7A0Z follow F51.0 together; if insomnia should
    not, all three go.

  Not hidden by code: MB2Y, where WHO maps hypomania (F30.0), is a residual
  ("other specified") category. The name check hides "hypomania" and
  "hypomanic" instead.
- The code and code system cannot be changed after saving
  (`UpdateDiagnosisDto`, `clinical.dto.ts:369-387`, has no code fields). A
  wrong code is corrected by marking the diagnosis entered in error and
  saving a new one.
- **Planned (number given at merge, after Release B):** ICD terminology search, and a diagnosis
  saved with a name and no code. It waits for owner question 8 (ICD-10
  licence or ICD-11). The route Akos suggested,
  `GET /api/v1/ehr/terminology/icd10`, does not exist today.

### R-2. Lab tests: "LOINC", and local codes for tests without one

`POST /api/v1/ehr/patients/:patientId/encounters/:encounterId/lab-requests`
(`lab-requests.controller.ts:15,47`).

| Field | Required today | What is accepted | Source |
| --- | --- | --- | --- |
| `testCodeSystem` | Yes | Any text, 1 to 255 characters. No list; nothing checks it. | `clinical.dto.ts:635-638`, `0004:242` |
| `testCode` | Yes | Any text, 1 to 100 characters. No pattern. | `clinical.dto.ts:640-643`, `0004:243` |
| `testDisplay` | Yes | Any text, 1 to 500 characters. | `clinical.dto.ts:602-605`, `0004:244` |
| `specimenTypeCode` | No | Any text up to 100 characters. | `clinical.dto.ts:614-618`, `0004:247` |

When the request is sent to the facility's own lab, Lab takes the same
lengths (`services/lab-api/src/lab/dto/accept-ehr-order.dto.ts:22-24`,
`0018:27-29`), so every request EHR saves can be sent.

- **Yes:** `LOINC` is accepted as the test code system (as text, like any
  other).
- **A test must have a code today.** A request with a name and no code gets
  `400 VALIDATION_FAILED`, and the column is `NOT NULL` (`0004:243`). So the
  13 tests the screen fills by name only are refused unless the clinician
  types a code.
- **Planned (0166, draft, not live):** with 0166 and its ehr-api and
  lab-api, while `LAB_REQUEST_NAME_ONLY_ENABLED` is on (ehr-api's setting
  only, off by default; Ola asked on 7 Dec 2026 to keep it off until her
  fix below is released and the website's "Use as written" flow has passed
  her review), a request may be saved and sent to Lab by its name only,
  with `testCodeSystem` and `testCode` both left out
  (`EHR_PLANNED_CONTRACT.md`, ORD-7, "Lab requests by name only"). Such a
  request and its result are kept out of the patient's record chat until
  0179's "Discussed with the patient" mark is live; a routed one still
  shows its test name on the patient's Sent orders card, as Ola accepted.
  Off, everything above holds.
- **Answer for tests with no LOINC code: use the local code system
  `HID-LAB`.** Send `testCodeSystem: "HID-LAB"`, the code from the table as
  `testCode`, and the name from the table as `testDisplay`. The codes are
  fixed: a code is never changed and never re-used for another test. They
  use only capital letters A to Z, digits and single hyphens. The same list is
  in `docs/codes/hid-lab-codes.json`, and `scripts/tests/hid-lab-codes.test.mjs`
  checks that its codes are unique and well formed and that this table matches
  it. The specimen is a plain-words suggestion; the screen may send it as
  `specimenTypeCode` (optional).

The list is every test in the screen's built-in list that has no LOINC code
(health repo, `main` at `14779584`,
`apps/patient-web/src/ehr-blue/clinical/parts/vocabulary.ts:77-104`). Akos's
note names three of them (malaria smear, Widal, genotype).

| HID-LAB code | Test name (`testDisplay`) | Specimen |
| --- | --- | --- |
| `MP-SMEAR` | Malaria parasite (blood film) | Blood (EDTA) |
| `MP-RDT` | Malaria rapid diagnostic test | Blood |
| `WIDAL` | Widal test | Serum |
| `URINALYSIS` | Urinalysis | Urine |
| `HB-GENOTYPE` | Haemoglobin genotype | Blood (EDTA) |
| `HIV-SCREEN` | HIV screening | Blood |
| `HBSAG` | Hepatitis B surface antigen | Serum |
| `HCV-AB` | Hepatitis C antibody | Serum |
| `EUCR` | Electrolytes, urea and creatinine | Serum |
| `LFT` | Liver function test | Serum |
| `LIPID-PROFILE` | Lipid profile | Serum |
| `STOOL-MICRO` | Stool microscopy | Stool |
| `SPUTUM-AFB` | Sputum for AFB | Sputum |

- Keep these names as they are. The patient's own record chat leaves out
  sensitive tests. For a code that is not LOINC it checks both the name and
  the code text against its word list (`patient-evidence.policy.ts:84-541,723-749`),
  and the database filter checks the name only
  (`patient-evidence.query.ts:126-130`). "HIV screening",
  "Hepatitis B surface antigen", "Hepatitis C antibody" and "Haemoglobin
  genotype" all match that list.
- **Planned (Ola's decision of 7 Dec 2026, #258, 7496653943; branch
  `feature/sensitive-test-names`, not live):** the list also takes the
  typed names clinicians use for these tests ("Retro status", "RVD
  screening", "H.B.s.Ag", "QhCG", "Hb gen", "Drug test" and others, and,
  since Ola's calls for round 2, "Epatitis B", "PT urine", "HbS level",
  "Ethanol level", "Baby PCR", "Kògbóògùn" with its tone marks and
  "ƙanjamau" with the Hausa k, and, since her calls for round 3,
  "Kò-gbóògùn" split, "EtOH level", "Alcohol level" and "Serum alcohol";
  `EHR_PLANNED_CONTRACT.md`, 0165, "Privacy gate"). The Determine kit is
  read as a whole word or run on into anything but "determined",
  "determinedly" and "determines", and "Determined" before one of its
  results (positive, negative, reactive, invalid, indeterminate, P, N, R,
  NR, "+", its lines; "result" or the first test or line may come
  between) or one of its test words (1/2, I/II, test, kit, RDT, rapid,
  screening, Ag/Ab, Combo, TP, Early Detect, finger prick, strip,
  cassette, 4th gen) is the kit ("Determined positive", "Determined
  result: R", "Determined 1/2", "Determined Ag/Ab Combo"), so "Not
  determined" is shown and "DetermineHepB" and "Determined reactive" are
  not. A diagnosis typed "Kanjamau" or "Kògbóògùn" is left
  out of the record chat too. A released result is also left out when its
  value's text, its unit, its reference range or its specimen type matches
  the list (lab-api's patient query and the chat's second layer), so a
  vague name such as "Rapid test" with the value "HIV-1/2 antibodies:
  REACTIVE", or with the reference range "Non-reactive (HIV-1/2)", is not
  shown. The reference range is read without the list's pregnancy words
  (Ola's call 2 for round 3), so an Hb, TSH or prolactin result whose
  range has a pregnancy row ("Women (non-pregnant): 12-16 g/dL",
  "Antenatal booking: 11.0 or more") is shown; a range that names the
  antenatal panel or the pregnancy test ("Antenatal screen:
  non-reactive", "Pregnancy test: negative") is not.
  And a request or
  result with no code (0166's name-only path)
  is kept out of the patient's record chat, whatever its name, until
  0179's "Discussed with the patient" mark is live; a routed one still
  shows its test name on the patient's Sent orders card, as Ola accepted.
  A coded request is judged as above.
- **Planned (ORD-7, Release B):** a lab test catalogue with LOINC codes, into
  which the HID-LAB codes move, and a lab request saved with a name and no
  code.

### R-3. Prescriptions: route words, frequency, medicine code

`POST /api/v1/ehr/patients/:patientId/encounters/:encounterId/prescriptions`
(`prescriptions.controller.ts:15,49`).

| Field | Required today | What is accepted | Source |
| --- | --- | --- | --- |
| `medicationDisplay` | Yes | Any text, 1 to 500 characters. | `clinical.dto.ts:402-405`, `0004:211` |
| `medicationCodeSystem` | No | Any text up to 255 characters. | `clinical.dto.ts:390-394`, `0004:209` |
| `medicationCode` | No | Any text up to 100 characters. | `clinical.dto.ts:396-400`, `0004:210` |
| `routeCode` | No | Any text up to 100 characters. There is no code list. | `clinical.dto.ts:418-422`, `0004:214` |
| `frequency` | Yes | Free text, 1 to 240 characters. | `clinical.dto.ts:424-427`, `0004:215` |
| `doseUnit` | No | Any text, 1 to 80 characters. | `clinical.dto.ts:412-416` |
| `instructions` | Yes | Free text, 1 to 4000 characters. | `clinical.dto.ts:429-432` |

- **`routeCode` takes plain words** such as "oral", "intravenous" or
  "intramuscular", up to 100 characters. No HL7 or SNOMED CT route list is
  checked, so the screen does not need to switch.
- **`frequency` is free text**, 1 to 240 characters: "Twice daily" and
  "Every 8 hours" are accepted as written.
- **The medicine code and its code system are optional.** A prescription can
  be saved with the generic name only.
- Leave an optional field out rather than sending an empty string. EHR
  accepts `""` for `routeCode`, `medicationCode` and `medicationCodeSystem`
  (only a maximum is checked), but EHR passes the value on unchanged when the
  prescription is sent to the facility's pharmacy
  (`prescriptions.service.ts:347-352`), and Pharmacy needs at least one
  character in each (`services/pharmacy-api/src/pharmacy/dto/accept-ehr-prescription.dto.ts:13-14,18`,
  `0023:63-64,68`). Such a prescription could not be sent.
- The medicine and route cannot be changed after saving. An update changes
  only status, frequency (1 to 240), instructions and end date
  (`UpdatePrescriptionDto`, `clinical.dto.ts:533-564`).
- **Planned (ORD-7, Release B):** formulary search from the catalogue.

### R-4. Rate limits on the pages the drawers re-read

**Answer: yes, one extra read when a drawer closes stays inside every limit.**
No per-route limit applies to the reads a page makes (visits, vitals,
diagnoses, notes, lab requests, prescriptions, allergies, access requests,
registration cases, pharmacy work items). The one limit that counts them is
the AWS firewall's general limit, and one re-read per drawer close adds very
little to it.

Every limit on the path from the website to the services:

| Where | What is limited | Limit | Counts a drawer re-read? | Source |
| --- | --- | --- | --- | --- |
| AWS firewall on the public load balancer (dev) | Every API request | 2,000 requests in 5 minutes per connecting address, then blocked (AWS's default 5-minute window; the rule sets no other) | Yes | `infra/terraform/modules/application/ingress.tf:380-401,403-407` (dev) |
| Gateway | Patient record chat `POST /api/v1/ehr/me/chat` and support chat `POST /api/v1/support/chat` | 6 a minute per address, 2 extra at once, then `429` | No | `gateway/nginx.conf.template:1,103-120` |
| Gateway | Staff record chat `POST /api/v1/ehr/patients/:patientId/chat` | 20 a minute per address, 5 extra at once, then `429` | No | `gateway/nginx.conf.template:12,140-148` |
| Identity | Health ID lookups answered `404` (no such patient, or a patient this facility may not see) | 30 in 10 minutes per staff account, then `404` for 10 minutes (never `429`). A lookup that opens a patient, or is refused with `403`, is not counted. | No | `services/identity-api/src/identity/patient-lookup-miss.service.ts:15-26,53` |
| Identity | Order destination search `GET /api/v1/identity/order-destinations` | 60 an hour per staff membership, then `429` | No: it is a typed search, not re-read when a drawer closes | `services/identity-api/src/identity/order-destinations.controller.ts:17`; `order-destinations.service.ts:44-46,78` |
| Identity | Emergency access activation | Database limit, then `429 EMERGENCY_RATE_LIMITED` | No | `services/identity-api/src/consent/consent.service.ts:425-430` |
| EHR | Sending orders to another facility | Daily limits, then `429` | No | `services/ehr-api/src/ehr/order-routes/order-route.problems.ts:22-23` |
| Services | Other actions: sign-in and sign-up codes, enrolment, invitations, outreach sign-up and Health IDs, contact changes, share searches, shares and share invitations, web push, offline key escrow, the patient record chat, and accepting, correcting or ending orders at Lab and Pharmacy | Each its own limit, then `429` (or `404` as above) | No: none of these is a page read | For example `services/identity-api/src/auth/rate-limit.ts:18` and its callers; `services/ehr-api/src/offline/offline.service.ts:298`; `services/ehr-api/src/ehr/patient-records/patient-chat.service.ts:162`; `services/lab-api/src/lab/lab-order-route.mapping.ts:134,175,190`; `services/pharmacy-api/src/pharmacy/pharmacy-order-route.mapping.ts:143,181` |
| Gateway and services | The page reads listed above | None | — | No `limit_req` in `gateway/nginx.conf.template:61-101,121-149`; none of these reads has a limit in its service |

The website reaches AWS through the Cloudflare Worker (this contract,
"Current browser and notification boundary"), and the firewall refuses any
request without Cloudflare's origin secret (`ingress.tf:299-333`, dev). So the
address the firewall counts is the one Cloudflare connects from, not the
clinic's own. The 2,000 in 5 minutes is not set aside per clinic: it is
shared by all traffic Cloudflare sends from that same address, from every
clinic, patient and page. One re-read per drawer close still adds very little
to it. Re-reading only after a drawer saved something keeps the load lower
still.

### P2-5. Coding systems and FHIR today

- **No code checking.** Diagnoses, lab tests and medicines accept any code
  system and any code as text, within the lengths in R-1 to R-3. ICD-10,
  ICD-11, SNOMED CT, LOINC and HID-LAB are all accepted the same way; none is
  looked up or checked against a code list.
- Code systems are read in one place only: the patient's own record chat
  recognises LOINC (`patient-evidence.policy.ts:542-562,745-749`) and ICD-10 and ICD-11
  (`patient-evidence.policy.ts:719,774-813,864-868,902-903`) to leave out sensitive
  tests and diagnoses. The ICD-11 ranges are a draft waiting for the clinical
  lead (R-1).
- **No FHIR API.** No service on this branch has a FHIR route or returns
  FHIR resources.
- **Planned:** the lab test catalogue with LOINC and HID-LAB codes (ORD-7) and
  ICD terminology search (number given at merge, after owner question 8: ICD-10 licence or
  ICD-11). The 18 Nov build plan has no FHIR item.

### P2-6. Where data is kept, and compliance

Facts, as configured:

| Topic | Fact | Source |
| --- | --- | --- |
| Region | Production runs in AWS `eu-west-1` (Ireland), in two zones, `eu-west-1a` and `eu-west-1b`. Releases deploy there. | `infra/terraform/environments/production.tfvars:19,50` (dev); `scripts/production_deployment_core.py:21` |
| Database | PostgreSQL 16 on RDS, not reachable from the internet, storage encrypted with its own KMS key (key rotation on), a standby copy in a second zone, automated backups kept 30 days. | `infra/terraform/modules/data/main.tf:2-6,368-394` (dev); `infra/terraform/variables.tf:125-128` (dev); `production.tfvars:301` (dev) |
| Documents | S3, encrypted with a KMS key, versioned, all public access blocked. | `modules/data/main.tf:75-108` (dev) |
| In transit | The public and internal load balancers listen only on HTTPS, with the TLS 1.2 and 1.3 policy. Encryption ends at the load balancer: it passes requests to the containers inside the private network over plain HTTP. The database refuses connections without TLS (`rds.force_ssl`), and services connect with the RDS certificate. | `modules/application/ingress.tf:29-35,51-56,212-216,231-237` (dev); `modules/data/main.tf:326-333` (dev); `modules/application/workloads.tf:74` (dev) |
| Audit | Clinical and identity actions are written to `audit.events`, which refuses every update and delete. ehr-api writes an audit row for each request through a global audit interceptor, except on routes marked as not audited; routes marked to audit failures only write a row only when they fail. | `0003:210,277-282`; `services/ehr-api/src/app.module.ts:28`, `services/ehr-api/src/audit/audit.interceptor.ts:21-41` |
| Logs | Application logs are kept 90 days, Identity and security logs 365 days. | `infra/terraform/variables.tf:136-150` (dev); `modules/application/workloads.tf:527` (dev) |

Data that leaves `eu-west-1`, as configured:

| What | Where it goes | Source |
| --- | --- | --- |
| Record chat (the patient's "ask about my records" and staff "Ask about this patient"): text from the record | The Claude API, processed in the United States | `production.tfvars:257-261` (dev); `services/ehr-api/src/ehr/patient-records/claude-ai.service.ts:197-202` |
| Paper records read for Migrate: text read from the page | The Claude API, processed in the United States | `production.tfvars:262-265` (dev); `services/ocr-worker/src/reading/claude.client.ts:12-13`, `services/ocr-worker/src/config.ts:73` |
| Error reports | Sentry, EU (Germany) host; scrubbed errors only | `production.tfvars:303-307` (dev) |
| NIN checks | QoreID | `production.tfvars:46` (dev) |
| Notifications | Novu (`api.novu.co`), with email through Brevo | `production.tfvars:26-27` (dev) |
| Google sign-in | Google | `production.tfvars:44` (dev) |
| Every website and API request | Cloudflare, in front of AWS | this contract, "Current browser and notification boundary" |

This repository does not record where QoreID, Novu, Brevo, Google or
Cloudflare keep data.

Not done, said plainly:

- **No in-country hosting.** All Health ID data is kept in one AWS region,
  `eu-west-1` (Ireland), not in Nigeria. There is no option today to keep a
  country's data in that country, and the 18 Nov build plan has no item for
  it (it lists P2-6 among the gaps no design covers yet).
- **Certification is held outside this repository.** Health ID told us on
  19 Nov 2026 that it holds NDPA (formerly NDPR) certification, and that the
  service is aligned with GDPR and HIPAA. The certificate and any assessment
  papers are kept by Health ID, not here; ask Health ID for them. When you
  describe this to buyers, use exactly those words: "NDPA certified" and
  "GDPR- and HIPAA-aligned". Do not say "GDPR certified" or "HIPAA certified".
- The AWS Backup plan is off (`production.tfvars:58`, dev); RDS's own
  automated backups above still run.
- The Terraform defines no CloudTrail trail of its own; whether the AWS
  account has one is not recorded here.
- Traffic between the load balancers and the containers is not encrypted
  (it stays inside the private network; see "In transit" above).

## EHR-C4: chart summary

Akos P1-1 and N-11 (wave 1, lane C). ehr-api only; no migration, no new
permission, no new grant, no new setting. One call returns the sections a
doctor's chart opens with. Each section follows the rules of the route that
already reads it; nothing here lets anyone read more than those routes allow.

### `GET /ehr/patients/:patientId/chart-summary`

`patientId` is the patient's UUID (never a Health ID). `Cache-Control:
no-store`. The caller needs at least one of `ehr.encounter.read`,
`ehr.diagnosis.read`, `ehr.prescription.read`, `ehr.lab-request.read`,
`ehr.vital.read` or `ehr.note.read`, or the answer is `403
PERMISSION_DENIED`. `X-Purpose-Of-Use` is `direct-care` or `emergency`; any
other value is `400 PURPOSE_OF_USE_REQUIRED`.

Each section is included only when the caller holds the permission of the
route that reads it today:

| Section | Permission | What it holds | At most |
| --- | --- | --- | --- |
| `demographics` | `identity.patient.read` | `patientId`, `fullName`, `firstName`, `lastName`, `dateOfBirth`, `gender` (the patient card Identity already gives the EHR; no Health ID, no NIN) | 1 |
| `problems` | `ehr.diagnosis.read` | diagnoses that are `active`, `recurrence` or `relapse`, not `refuted` or `entered_in_error`, newest first | 50 |
| `medications` | `ehr.prescription.read` | prescriptions `active` or `on_hold`, not ended before today (Lagos), newest first, each with `ownProgress` (ORD-3) | 50 |
| `allergies` | `ehr.note.read` | active recorded allergies (any facility, most serious first, `recordedHere`) and the patient's own allergy text, as the emergency read answers them | 200 |
| `latestVitals` | `ehr.vital.read` | exactly the EHR-C3 answer (`facilityId`, `measures`) | 7 measures |
| `recentVisits` | `ehr.encounter.read` | this facility's visits, newest first | 10 |
| `openLabRequests` | `ehr.lab-request.read` | lab requests `active` or `on_hold`, newest first, each with `ownProgress` (ORD-3) | 50 |
| `recentResults` | `lab.result.released.read` | the newest, by release time, of the released results the summary reads from Lab (see `complete` below) | 10 |

Lists answer `{ "items": [...], "more": true | false }`; `more` says there
were more than the limit. `recentResults` also has `complete` (false when Lab
had more pages than the summary reads: at most 5 pages of 200). Lab gives its
pages in record order, not by time. So when `complete` is false (more than
1,000 released results), the items are the newest of the 1,000 read, and may
not be the patient's newest results. The pages are read one after another,
each with the Lab client's own 10-second limit, and the summary sets no
overall limit on them: a slow Lab can make the whole answer slow, though a
Lab that fails or times out only leaves `recentResults` out as
`unavailable`.

Each section reads the same records as its own route: this facility's
visits, diagnoses, prescriptions, lab requests and vitals; the patient's
allergies from any facility, as the allergy list does; and the results Lab
gives the EHR, as the staff record does. Anything entered in error is left
out: a visit entered in error, and every diagnosis,
prescription, lab request and vital recorded in it; a diagnosis or allergy
entered in error; a prescription or lab request entered in error, cancelled
or completed.

Answer `200`:

```json
{
  "patientId": "<uuid>",
  "facilityId": "<uuid>",
  "purposeOfUse": "direct-care",
  "limits": { "recentVisits": 10, "problems": 50, "medications": 50, "openLabRequests": 50, "allergies": 200, "recentResults": 10 },
  "sections": {
    "demographics": { "patientId": "<uuid>", "fullName": "...", "firstName": "...", "lastName": "...", "dateOfBirth": "1990-01-01", "gender": "female" },
    "problems": { "items": [{ "id": "<uuid>", "encounterId": "<uuid>", "codeSystem": "ICD-10", "code": "B50.9", "display": "...", "clinicalStatus": "active", "verificationStatus": "confirmed", "onsetAt": null, "notes": null, "createdAt": "..." }], "more": false },
    "medications": { "items": [{ "id": "<uuid>", "encounterId": "<uuid>", "medicationDisplay": "...", "medicationCodeSystem": null, "medicationCode": null, "doseQuantity": "1", "doseUnit": "tablet", "routeCode": "oral", "frequency": "...", "instructions": "...", "startsOn": "2026-11-18", "endsOn": null, "status": "active", "createdAt": "...", "ownProgress": { "status": "dispensed", "receivedAt": "...", "dispensedAt": "...", "reversedAt": null } }], "more": false },
    "allergies": { "recorded": [{ "source": "recorded", "id": "<uuid>", "substance": "...", "reaction": "...", "severity": "severe", "recordedHere": true, "recordedOn": "..." }], "patientReported": { "source": "patient_reported", "allergies": null, "updatedAt": null } },
    "latestVitals": { "facilityId": "<uuid>", "measures": { "pulseBpm": { "value": 76, "recordedAt": "...", "vitalId": "<uuid>", "encounterId": "<uuid>", "corrected": false } } },
    "recentVisits": { "items": [{ "id": "<uuid>", "encounterNumber": "...", "encounterType": "ambulatory", "status": "in_progress", "startedAt": "...", "endedAt": null, "chiefComplaint": "...", "importedPaperRecords": false }], "more": false },
    "openLabRequests": { "items": [{ "id": "<uuid>", "encounterId": "<uuid>", "testCodeSystem": "HID-LAB", "testCode": "MP-SMEAR", "testDisplay": "...", "priority": "routine", "status": "active", "specimenTypeCode": null, "clinicalInformation": null, "createdAt": "...", "ownProgress": { "status": "received", "receivedAt": "...", "collectedAt": null, "lastResultAt": null } }], "more": false },
    "recentResults": { "items": [{ "id": "<uuid>", "version": "...", "title": "...", "recordedAt": "...", "effectiveAt": "...", "fields": {} }], "more": false, "complete": true }
  },
  "leftOut": [
    { "section": "recentResults", "reason": "unavailable", "message": "This part of the chart could not be loaded just now. Try again in a moment." }
  ]
}
```

With ORD-4 (Release B, migration 0144, not live until signed), each
medication's `ownProgress` also carries `acceptedAt`, always present, after
`receivedAt`. The example's would read `{ "status": "dispensed",
"receivedAt": "...", "acceptedAt": "...", "dispensedAt": "...",
"reversedAt": null }`, with `"acceptedAt": null` when no pharmacist at this
hospital's pharmacy accepted the prescription, or the pharmacy-api does not
say. Its `status` may also be `accepted` (ORD-3's section).

### Sections left out

A section that is not in `sections` is listed in `leftOut` with a reason and
a plain sentence to show:

| `reason` | When | `message` |
| --- | --- | --- |
| `permission` | the caller does not hold the section's permission, or the other service (Identity or Lab) refused (`403`) | "You do not have permission to see this part of the chart." |
| `permission` | an emergency read (below), for every section it does not show | "Emergency access shows allergies and past visits only. This part of the chart is not shown." |
| `unavailable` | Identity or Lab could not be reached, timed out or answered something unexpected | "This part of the chart could not be loaded just now. Try again in a moment." |

When the pharmacy or the laboratory cannot tell the progress of an item, the
section is still answered, each such item carries `ownProgress: { "status":
"unknown" }` (as on the per-visit lists), and `leftOut` lists
`medications.ownProgress` ("Pharmacy progress could not be loaded just now.
The medicines are shown without it.") or `openLabRequests.ownProgress`
("Laboratory progress could not be loaded just now. The lab requests are
shown without it."), reason `unavailable`. A laboratory that is down never
fails the answer.

### Consent and audit

One consent check for the whole call, the same as every EHR read: Identity
decides `read_records` for this patient, member, facility and purpose, and
the database applies its own row checks as well. Without consent the answer
is `403 CONSENT_REQUIRED`, audited as `ehr.chart-summary.read` with outcome
`denied`, and nothing is read. A read writes one EHR success audit row,
`ehr.chart-summary.read` (resource `chart-summary`, the patient's UUID), with
the sections asked for and a count per EHR section; never a value, a name, a
Health ID or a NIN. The route is marked to audit failures only, as the
emergency read and the staff record chat are, so the request's own row is
written only when the request fails.

The patient card and the results are read after that, from Identity and Lab,
through the reads the staff record chat already uses. Identity and Lab check
access themselves, and record these reads under the staff record chat's
action names: Identity writes `identity.staff.chat.profile.read` once per
chart open, and Lab writes `lab.staff.chat.released-results.read` once per
page of results (up to 5 per chart open, each page with its own Identity
access check). So an auditor sees them as staff record chat reads, not chart
reads; chart-specific action names in Identity and Lab are a follow-up. The
pharmacy and laboratory progress is read the same way the per-visit lists
read it.

### Emergency (break-glass)

With `X-Purpose-Of-Use: emergency`, the summary shows exactly what the
emergency read (`GET /ehr/patients/:patientId/emergency-records`) shows
today, under the same rules: the caller needs both `ehr.encounter.read` and
`ehr.note.read` (else `403 PERMISSION_DENIED`), and an active break-glass
grant (else `403 CONSENT_REQUIRED`, audited as denied). It answers
`allergies` and `recentVisits` (completed visits at this facility, with the
emergency read's columns: no chief complaint); every other section is in
`leftOut` with reason `permission`. The audit row is the same action with
purpose `emergency`.

### Screen change needed (Akos frontend branch)

"Open chart" calls this route once per patient and shows each section in
`sections`. For each entry in `leftOut`, show its `message` where that
section would be. Re-read after a drawer closes, as the per-section lists
are.





## 55. The PIN-use notice and the named requester (0128, provisional)

Port of `main` 0091 sections 4 and 5 (NOTIF-PIN-NOTICE, CONSENT-GRANTEE),
written on this branch's bodies; coordinator's tasks of 17 November 2026 on
hid-system#258, where the number is booked. It releases after 0124-0127.

### The PIN-use notice

Every time a health worker opens a patient's records with the patient's
Access PIN (`POST /api/v1/identity/standard-access/pin`, a first use, not a
replay of the active grant), the patient's in-app inbox (`GET
/api/v1/identity/me/notifications`, as for every 0037 item) gains one item:

```text
notification_code: PATIENT_ACCESS_PIN_USED
resource_type:     consent-grant
resource_id:       <the grant the PIN created>
metadata:          { consentGrantId, reviewRequired: true, scope,
                     clinicianName, clinicianRole, facilityName }
```

`scope` is the grant's (`write_records` since 0122, which also reads).
`clinicianName` is the verified staff record's full name, as the access
history's `clinicianName` for a share; `clinicianRole` is the clinician's
membership role at that facility (`doctor`, `nurse`, `clinician`, ...);
`facilityName` is the facility's name. The values are a snapshot at the moment
of use; one that cannot be read is left out, never invented. A wrong PIN, a
lock-out and a replay write no outbox event, so no item; a patient without an
active account gets none. The `PatientAccessPinVerified` outbox event, its
payload and the EventBridge rule are unchanged. The website shows an unknown
code as a general account update until it has its own words.

### The named requester

`GET /api/v1/identity/me/access-requests` items gain `requesterName` and
`requesterRole`: the requesting clinician's staff name and their membership
role at the request's facility (each `null` when it cannot be read), from the
thirteenth and fourteenth columns `requester_name` and `requester_role` of
`identity.list_my_access_requests()`. The function was dropped and recreated
with the same owner and EXECUTE for `hid_identity_runtime` only. On a
database before 0128 both fields are left out and the list still answers; an
earlier Identity image ignores the two columns.

## 56. A staff member's chosen facility, kept per sign-in (0129, provisional)

A port of `main` 0089 (hid-system#73), written on this branch's Identity code
and tables. The coordinator's tasks of 17 November 2026 on hid-system#258
booked the number. The design note and the decisions on it are on #258. 0129
is unsigned until the owner signs its declaration. It needs 0001-0127, the
base it is proved on, and checks that in its section 0 as 0125-0127 check the
migrations before them; it uses nothing 0124-0128 add, and releases after 0128
because the ledger needs every number. The section number is provisional: §54
went to #262 (single sign-on, 0127) and #264 (0128) has not merged yet, so
this section takes the next free number when it merges.

What changes for staff, once the setting is on: a staff member with two or
more facilities on one site who chooses one with "Working at" or "Switch
facility" keeps that choice for the sign-in. A reload, a new tab, a restored
browser, or a refresh after the 15-minute access token, opens at the chosen
facility instead of silently moving back to the primary one. If that facility
is no longer theirs (the membership ended or is held, the facility closed, or
it is no longer admitted on the site, for example a doctor's or nurse's
membership on lab. since Q97, §53), the website asks "Where are you working?".

### The setting

`STAFF_FACILITY_SELECTION_MODE` in identity-api:

| Value | Effect |
| --- | --- |
| `off` (the default; empty is `off`) | Every answer is exactly as before. Nothing is read or stored. |
| `keep` | The choice is stored and reported. A sign-in that has made no choice gets no field, which is today's answer. |
| `ask` | As `keep`, and a staff sign-in that has made no choice is answered `default`, so the website asks every multi-facility staff member at every sign-in. This is `main`'s behaviour and a product change. |

Any other value refuses to boot. `infra/aws` passes it to identity-api only,
from `HID_STAFF_FACILITY_SELECTION_MODE` at synth: `off` unless that is
`keep` or `ask`; any other value (an empty one, another case, `true`)
refuses to synthesize. The launch mode is #258's question 1.

Switch it on only once 0129 is applied. With `keep` or `ask`, Identity
refuses to start while `auth.session_facility_selection` is missing, or while
its runtime lacks any one of SELECT, INSERT and UPDATE on it (each asked with
its own `has_table_privilege` call). It refuses only on a definite answer: a
database it cannot reach at boot is left to `GET /health/ready`. The ECS
deploy then fails its health checks and rolls back. To withdraw the feature,
set it to `off`. 0129 has no down migration: the table stays and nothing reads
it. Do not drop it: 0129 stays recorded, so the runner does not re-create it,
and runtime-grants.sql's 0129 block would then stop `db:bootstrap`.

### Who keeps a choice

A staff session of an Identity sign-in (it has a session id) with at least one
facility on its site. That includes a sign-in a product site issued after
single sign-on (§54, 0127): it is the same staff sign-in, so it keeps, reads
and loses its choice exactly as a password sign-in on that site does. Its
callback answers with a redirect, so in `ask` the website first sees
`default` on its next `GET /api/v1/auth/session`. A back-channel logout of its
provider session, or product sign-out everywhere (both end sign-ins with
`sso_logout`), ends its reads as today's sign-out does, and
`GET /api/v1/auth/session` on that host then also clears the cookies (§54).
These get no read and no `facilitySelection` field in any mode:

- patients;
- account-only outreach sessions (§53, Q88-2);
- staff with no facility on the site, such as a platform administrator;
- OIDC bearer callers (`AUTH_MODE=oidc`), which have no session;
- `GET` and `POST /api/v1/auth/service-session`, which answer exactly as
  before. EHR, Lab, Pharmacy, OCR and Outreach act on the `X-Facility-ID` the
  website sends, so they never see the choice.

The provider-enrollment activation, the staff invitation acceptance and the
outreach organiser sign-ins answer as before.

### `facilitySelection`

A top-level member of the session answer, beside `actor`:

| Value | `actor.facility` | When |
| --- | --- | --- |
| `selected` | the chosen facility, with that facility's roles and permissions | the stored facility is still one of the actor's facilities on this site |
| `default` | the default (the primary facility, else the first by name) | `ask` only: no choice yet |
| `reselect` | the default | the stored facility is no longer one of the actor's facilities on this site; the row is kept until a new choice replaces it |
| `unavailable` | the default | the choice could not be read; never treated as "no choice" |
| (absent) | the default | `off`; `keep` with no choice yet; every sign-in in the list above |

A valid `X-Facility-ID` on `GET /api/v1/auth/session` still decides the
facility reported, whatever the state.

The stored facility is matched by facility id only, against `actor.facilities`
as Identity resolved them for this request under the session's own product
(the access token's product claim; the refresh token's product for a refresh),
never the request's `Origin`. Those are the memberships §53's gate admits on
that site: Q88's permission rule, Q97's own-job rule and, for an
administrator, its organisation's recorded kinds (Q90, Q91; 0126) together
(`facilityAdmittedOnProduct`). So when Q97 or an organisation's kinds narrow
what a login holds on a site, a stored facility that is no longer admitted
there is reported as `reselect` at the default and never used; if no facility
is left on the site, the session ends with `401`, as §53 says, before any
read. It takes the first match, the rule `SecurityGuard` uses to bind
`X-Facility-ID`, so the roles reported are the roles every later request at
that facility gets. The stored membership is used only by the database guard
and its foreign key. Every answer keeps §53's `actor.products` as Identity
resolved it.

### Routes

`POST /api/v1/auth/facility` `{ facilityId }` (no new route). §53's filter by
the product of the request's `Origin` (Q88-1 with Q97's own-job rule) is
unchanged and runs before anything is stored. With `off`, or for an
OIDC bearer caller, it answers `200 { actor }` and stores nothing, as before.
With `keep` or `ask`, it stores the choice for the sign-in and writes its
`auth.facility.select` audit row in the same transaction, and answers
`200 { actor, facilitySelection: "selected" }` with the actor at that
facility. A new choice replaces the old.

| Answer | When | Stored |
| --- | --- | --- |
| `400 VALIDATION_FAILED` | `facilityId` is not a UUID (unchanged) | nothing |
| `403 PATIENT_SCOPE_DENIED` | a patient session (unchanged) | nothing |
| `403 FACILITY_ACCESS_DENIED` | not one of the actor's facilities for the `Origin`'s site (unchanged); or the database guard refused the row because the membership, facility, account or sign-in ended after the request was authorized | nothing |
| `401 AUTHENTICATION_REQUIRED` | the sign-in ended (signed out, rotated or revoked) while the choice waited at its session row | nothing |
| `503 DEPENDENCY_UNAVAILABLE` | the store or its audit row failed | nothing |

Known gap, outside 0129 (#258 question 3): today every refusal of this route
reaches the browser as `503 DEPENDENCY_UNAVAILABLE` when the request carries
no `X-Facility-ID`, and the website sends none. The audit interceptor's
failure row then has no facility, and `AuditService` refuses a staff row
without one, so its error replaces the handler's answer. This already holds
on staging before 0129, for the `403`, and for a malformed id's `400`. With a
valid `X-Facility-ID`, the handler's own answer comes through. The fix is a
separate change; until it lands, the website sees `503` where this table says
`400`, `401` or `403`.

`GET /api/v1/auth/session` answers `200 { actor, facilitySelection? }`. It
writes `auth.session.read` at the facility it reports and echoes the CSRF
token, as before. A failed read answers `200` with `unavailable` at the
default, never a 5xx (#258 question 2; `main` answers `503`).

`POST /api/v1/auth/refresh` answers `200 { actor, expiresAt,
facilitySelection? }` with the same states. The choice is read after the
rotation commits, through the new session of the same sign-in, and
`auth.refresh` is written at the facility reported. A failed read still
answers `200` with the rotated cookies and `unavailable`. A refresh from
another site is `401` with the cookies cleared, as §53 says, before any read.

`POST /api/v1/auth/login` and the staff Google sign-in answer `default` in
`ask` only, for a staff sign-in with a facility; in `keep` they answer as
before.

One log event, `auth.facility_selection.unavailable`, is written per failed
read or store. It carries only the operation (`read` or `store`): no
session, account, facility or correlation id, and no SQL diagnostic.

### What the choice does not do

It grants nothing. Every facility-scoped request still carries
`X-Facility-ID`, which Identity checks against the actor's active
memberships; the access token has no facility claim; nothing new is stored in
the browser. Because every read re-checks the stored facility against the
facilities resolved for that request, an ended or held membership, a closed
facility or a disabled account is never reported.

### Database (0129)

`auth.session_facility_selection`, one row per sign-in:

| Column | |
| --- | --- |
| `family_id` | primary key: the sign-in's session family (the id of its first session; a refresh keeps the family) |
| `account_id` | the account |
| `facility_id` | the chosen facility |
| `membership_id` | the membership it was chosen under |
| `selected_at` | when |
| `row_version` | `1`, then one more per change |

Four foreign keys, all `ON DELETE RESTRICT`: `auth.sessions`, `auth.accounts`,
`identity.facilities`, and the membership by `(id, facility_id, account_id)`,
so the demo and QA seals (0098, 0123) hold through it. No row-level security,
like `auth.sessions`: access is by grant only. SELECT, INSERT and UPDATE go to
`hid_identity_runtime` (its API login inherits them), in the migration and in
runtime-grants.sql; no DELETE or TRUNCATE, nothing to anyone else. Nothing
deletes rows.

The guard `auth.guard_session_facility_selection_change()` (SECURITY INVOKER,
`search_path pg_catalog, pg_temp`, revoked from PUBLIC) fires before every row
insert, update and delete. It refuses a delete, or a move to another sign-in
or account, with `55000 SESSION_FACILITY_SELECTION_IMMUTABLE`. It admits a row
only for the first session of a staff sign-in of that account with a live
session at the account's current token version, an active account that is not
disabled, and an active, unheld membership of the account at that facility
with an active, verified staff record, an active organisation and an active
facility; anything else is `23514 SESSION_FACILITY_SELECTION_INVALID`.

Identity writes with the presented session locked `FOR SHARE` while it is a
live staff session of the account (this branch has no account lock), so a
sign-out, rotation or reuse revocation either waits for the write or ends the
sign-in first; then nothing is written and the answer is `401`. It reads the
facility id through a live staff session joined on the family and the account,
so a signed-out sign-in never reads its choice again. The guard is a
write-time check: account-level ends and workforce changes are not serialised
with it, so a row can outlive its sign-in or membership; every read re-checks.

### Websites

health already reads `facilitySelection`
(`apps/patient-web/src/staff/facilitySelection.ts`): absent or `selected` asks
nothing; `default` asks when there are two or more facilities; `reselect`
asks; any other value, including `unavailable`, asks as unconfirmed. No
website change is needed.
hid-system's own frontends ignore the field and adopt `actor.facility`, as
today: with the setting on they open at the chosen facility, and on
`reselect` or `unavailable` they fall back to the default, as now.

### Checks

- The suite `services/ehr-api/test/database/session-facility-selection.integration.sql`
  runs as the Identity runtimes.
- The jest specs are `services/identity-api/src/auth/facility-selection*.spec.ts`.
  `facility-selection-sso.spec.ts` runs with single sign-on (0127) on, through
  the real single sign-on controller, service and session-end filter: a
  single sign-on staff sign-in answers every step as a password sign-in on
  the same site does (Q97 and 0126 narrowing included); a back-channel logout
  or product sign-out ends the reads as sign-out does; service-session
  answers byte for byte as with the setting off. The suite's section 9 proves
  the same on the database.
- Runtime check: `services/identity-api/scripts/verify-facility-selection-runtime.mjs`.
  It runs in the TUF migration rehearsal (`scripts/tuf-staging-migration-rehearsal.mjs`,
  `checks.facility_selection_runtime`, after the prescription-details check,
  the last of the others).
  It calls the real table, grants and guard through Identity's full request
  pipeline as `hid_identity_api_runtime`, with the setting `off`, `keep` and
  `ask`.
  - It fails when a choice is not stored as exactly one row with its audit
    row, or is not kept across a reload and a refresh.
  - It fails when another sign-in or another site sees it, or when a refusal
    stores anything.
  - It fails when a membership ended through the facility's own staff route
    does not give `reselect`, when service-session changes, or when a failed
    read is not `200 unavailable`.
  - It fails when Q97 narrows the lab. site after a choice (the chosen
    laboratory membership becomes a nurse's, which fits lab. by the
    permission rule alone) and the stored facility is still reported, or a
    new choice of it is stored.
  - It fails when the start-up check misses a grant, or when the server log
    shows an unexpected error.
  - It asserts the `503` of the known gap above and lists each case with
    the answer it gets after the fix.

## ID-2. Registration at the front desk without a NIN (0130, owner Q106 of 18 November 2026)

Owner, 18 November 2026 (Q106, recommended answer accepted): "Phone required except for children. The same desk
person creates the record when there are no possible duplicates. An approver decides when there are possible
duplicates, and always for link-existing." Screens say "NIN Verified" or "NIN Not Verified"; no answer uses the word
the owner ruled out. The NIN route and outreach and patient self sign-up are unchanged.

`GET identity/registration-capabilities` now answers
`withoutNin: { enabled: true, phoneRequiredUnlessChild: true, reasons: [...] }` and
`newPatientRegistrationRequiresNin: false`. No new setting or platform control.

`POST identity/registration-cases/without-nin` (permission `identity.registration.write`, `Idempotency-Key` required)

| Field | Rule |
|---|---|
| `firstName`, `lastName` | 1-100 characters |
| `dateOfBirth` | `YYYY-MM-DD`, not after today (Lagos) |
| `gender` | optional: female, male, intersex, other, unknown |
| `noNinReason` | `nin_service_unavailable`, `no_nin`, `not_carried`, `child`, `foreign_national` |
| `phone`, `addressLine`, `city`, `stateCode`, `lga` | required together, unless `noNinReason` is `child` (then all or none); `child` needs a date of birth under 18 |
| `hasExistingHealthId`, `existingHealthId` | the Health ID the patient says they have, only when `hasExistingHealthId` is true |
| `purpose` | `healthcare-operations` |

Answer 201, the outcome only, never who might be the same person:

```json
{ "caseId": "...", "status": "approved_new_identity", "version": 1, "outcome": "registered",
  "message": "Patient registered. Their NIN is not verified yet.", "identityEvidence": "none",
  "ninStatus": "not_verified", "replayed": false, "patient": { "patientId": "...", "hid": "HID-..." } }
```

or `"status": "review_required", "outcome": "sent_for_review"` with the message "This may be someone who is already
registered. An approver will review it before a record is made." and no `patient`.

Possible duplicates (any one sends the case for review): an active patient with the same date of birth and the same
last name (or the first and last names swapped); the same phone (a patient's sign-in phone, or a phone a desk recorded
for a registration without a NIN, compared by the contact lookup HMAC); the stated Health ID; an open registration
without a NIN with the same date of birth and last name or the same phone. Sealed demo and QA patients are never
candidates, and registration without a NIN is refused at a sealed facility.

Refusals (problem details, plain words): 400 `PHONE_REQUIRED`, `NOT_A_CHILD`, `REGISTRATION_WITHOUT_NIN_INVALID`,
`VALIDATION_FAILED`; 403 `REGISTRATION_WITHOUT_NIN_DENIED`, `REGISTRATION_WITHOUT_NIN_NOT_AVAILABLE` (sealed facility);
409 `IDEMPOTENCY_KEY_REUSED`. There is no daily limit for a member or a facility (owner Q109), so a busy day, or a day
QoreID is down, is never refused; every registration is audited and waits as a case until a NIN check or an approver
decides it. At 50 in a day at one facility Identity logs `identity.registration.without_nin.facility_daily_high` (facility id and count
only). Each answer and refusal is audited (`identity.registration.without-nin`): criteria kinds, counts and candidate
patient ids, never a name, date of birth or phone.

The approver's decision, for a case sent for review, by an approver (`identity.registration.approve`) who did not start
it:

- `POST identity/registration-cases/:caseId/approve-new` creates a new patient (no NIN identifier);
- `POST identity/registration-cases/:caseId/link-existing` `{ patientId, expectedVersion, reason, purpose }` links to
  one of the case's candidates;
- `POST identity/registration-cases/:caseId/reject` `{ expectedVersion, reason, purpose }` (cases without a NIN only;
  a NIN case answers 409 `REGISTRATION_CASE_HAS_NIN`).

Refusals: 403 `REGISTRATION_REVIEW_SECOND_PERSON_REQUIRED` (the approver started the case), 403
`REGISTRATION_REVIEW_DENIED`, 404 `REGISTRATION_CASE_NOT_FOUND`, 409 `PATIENT_NOT_A_REVIEW_CANDIDATE`,
`REGISTRATION_CASE_ALREADY_DECIDED`, 412 `VERSION_CONFLICT`.

`GET identity/registration-cases/:caseId` and the list answer `identityEvidence` (`nin` or `none`); for a case without a
NIN, `candidates` is empty unless the reader is an approver who did not start it (minimal cards: patient id, full name,
date of birth). `GET identity/registration-cases?evidence=none` lists only registrations without a NIN: every one of
them is a possible duplicate for the later merge review (ID-8a).

Screen change (Akos's frontend branch): "Register without a NIN" from an empty search, with the reason list; show
"NIN Not Verified"; show "Sent for review" without any other person's details; approvers' review screen gains Reject.

Suites: `services/ehr-api/test/database/desk-registration-without-nin.integration.sql`;
`collect-signup-fields.integration.sql` (a resolved case's patient holds its NIN) and
`registration-case-list.integration.sql` (the evidence filter) changed. Runtime:
`services/identity-api/scripts/verify-desk-registration-own-facility-runtime.mjs`.

## ID-4. Opening this facility's own patient without a PIN (0131, owner Q101 of 18 November 2026)

Owner, 18 November 2026 (Q101, recommended answer accepted): a patient is this facility's when registered at its desk,
or after a consented visit there in the last 24 months; doctors, nurses and clinicians only; 24 hours; every opening in
the patient's access history; check-in-only and emergency-only visits do not count. Lab and pharmacy staff and the front
desk never get it.

`POST identity/own-facility-access` (permission `identity.patient.open-own-facility`, held by doctor, clinician and
nurse only; `X-Purpose-Of-Use: direct-care`). Body: exactly one of `{ "hid": "HID-..." }` or `{ "patientId": "<uuid>" }`.
No Health ID in a URL.

Answer 200:

```json
{ "consentGrantId": "...", "patientId": "...", "status": "active", "expiresAt": "...", "existingGrant": false,
  "authorization": { "basis": "own-facility", "scope": "write_records", "purpose": "direct-care" } }
```

The grant is 24 hours of read and write for direct care (`authorization_method` `own_facility`, no access request, so
it never gives OCR or Migrate records-processing cover); a second opening by the same member while it lasts answers
the same grant with `existingGrant: true`. After it the usual record reads (`identity/authorization/check`) allow the
member and write the "Your records were opened" notice (access kind `own_facility`).

"Registered here": a registration case at this facility that created the patient (with its checked NIN, or without a
NIN), that resolved to the patient's own checked NIN, or that attached its checked NIN to the patient; or a
registration without a NIN linked to the patient and then confirmed by the patient (their approval or Access PIN to
this facility after the link). "Visit here": a visit at this facility started in the last 24 months, not cancelled,
entered in error or imported paper records, started under a grant the patient gave (approval or Access PIN) to the
member who started it. A visit started under an own-facility grant, records processing or nothing the patient gave (a
check-in, EHR-C7) does not count.

Refusals: 404 `PATIENT_NOT_FOUND` "No such patient. Check the Health ID and try again." for a Health ID or id with no
active patient this facility may see (owner Q100 B); 403 `OWN_FACILITY_ACCESS_REFUSED` "You cannot open this
patient's records without their consent. Ask for their Access PIN or send an access request." for no basis, a deny
directive, or a patient's revocation of an own-facility opening here in the last 24 hours (one answer for all three);
403 `PERMISSION_DENIED` (no permission); 400 `PURPOSE_OF_USE_REQUIRED`, `PATIENT_IDENTIFIER_REQUIRED`. Every answer
and refusal writes an audit row (`identity.patient.open-own-facility`, with the basis or the refusal kind).

The patient's side: `GET identity/me/access-history` items gain `basis` (`own-facility`, `pin`, `share`, `approval`,
`emergency`, `other`); an own-facility opening has `patientRevocable: true` and the patient may revoke it
(`POST identity/me/consent-grants/:grantId/revoke`). Screen change: label `basis: 'own-facility'` "Opened as this
facility's patient"; the staff frontend handles `basis: 'own-facility'` and offers the PIN or an access request on 403.

Suites: `services/ehr-api/test/database/own-facility-access.integration.sql`;
`patient-grant-revocation.integration.sql` (the history's keys) changed.

## 0132. Staff patient search and emergency search (ID-3a, ID-3b; Akos Release A, migration 0132)

Owner decisions of 18 November 2026: YES to search by name, phone, date of
birth and Health ID with the strong and weak key rule; YES to emergency
search by name and date of birth; Q104 YES (an emergency search shows in the
patient's own access history); Q100 B (a Health ID nobody has answers "No
such patient" distinctly). Needs 0001-0127, 0130 and 0131 (it uses 0131's
own-facility basis for "this facility's patients").

Keys go in the body, never in the URL. Answers never carry a Health ID or a
patient id: each card carries a `matchRef` instead.

### `POST /api/v1/identity/patient-search`

Permission `identity.registration.write` (front desk, approvers, doctors,
nurses, clinicians), `X-Facility-Id`, `X-Purpose-Of-Use: direct-care`.

```json
{ "firstName": "Amaka", "lastName": "Okafor", "dateOfBirth": "1990-05-01",
  "healthId": "HID-QSAA22", "phone": "0803 000 0001" }
```

Every field is optional; every key given must match. Names match ignoring
case and extra spaces; the date of birth exactly (`YYYY-MM-DD`); the Health
ID exactly (any case); the phone in any form it may be stored in (E.164, or a
Nigerian number starting with 0).

| Keys | Finds |
|---|---|
| first name + last name + date of birth | any active patient |
| Health ID + (last name or date of birth) | any active patient |
| phone + last name | any active patient |
| last name + date of birth | only this facility's patients |
| phone | only this facility's patients |
| Health ID | only this facility's patients |
| anything else | 400 `PATIENT_SEARCH_TOO_BROAD` |

"This facility's patients" are 0131's: registered at this desk, or a
consented visit here in the last 24 months. Inactive, merged and sealed
(demo or QA tenant) patients are never found; a sealed facility finds only
its own sealed patients.

Answer `200`:

```json
{ "mode": "standard", "outcome": "found", "reach": "everywhere", "message": null,
  "patients": [ { "matchRef": "psr_...", "matchRefExpiresAt": "2026-11-18T10:10:00.000Z",
    "fullName": "Amaka Okafor", "sex": "female", "dateOfBirth": "1990-05-01",
    "healthIdLast4": "AA22", "ninStatus": "not_verified" } ] }
```

- `outcome`: `found` (1-10 cards), `no_match`, `no_such_patient` (a Health ID
  was given and no patient record of any status has it: "No patient has this
  Health ID."), `too_many` (more than 10: "Too many matches. Add the date of
  birth or phone.", no card).
- `reach`: `everywhere` or `here`. A `no_match` that reached only here says
  "No patient of this facility matches. To search every facility, add the
  full name and date of birth."
- `ninStatus` is ID-0's: `verified` or `not_verified` ("NIN Verified" /
  "NIN Not Verified" on screen).
- Registration roles can tell whether a Health ID exists from
  `no_such_patient`; this is the owner's Q100 B.

Refusals: 400 `PATIENT_SEARCH_TOO_BROAD`, `PATIENT_SEARCH_PHONE_INVALID`,
`PATIENT_SEARCH_DATE_INVALID`, `VALIDATION_FAILED` (unknown field, malformed
Health ID, a name over 100 characters), `PURPOSE_OF_USE_REQUIRED`; 403
(permission); 429 `PATIENT_SEARCH_LIMITED` ("Too many searches. Please wait a
few minutes and try again."); 503 `PATIENT_SEARCH_UNAVAILABLE`.

### `POST /api/v1/identity/patient-search/emergency`

Permission `identity.break-glass.write` (doctors, nurses, clinicians),
`X-Purpose-Of-Use: emergency`, the platform's emergency access
(`break_glass_enabled`) on.

```json
{ "firstName": "Amaka", "lastName": "Okafor", "dateOfBirth": "1990-05-01",
  "reason": "Unconscious patient brought in by ambulance" }
```

Exactly these four fields; the reason (8-500 characters) is required before
any result. Exact first name, last name and date of birth, any active
patient, at most 5 cards (`too_many` above 5: "More than 5 people match. Ask
for a phone number or the Health ID."). The answer has the same shape with
`mode: "emergency"`. The cards give no access: break-glass still needs its
own reason. Refusals as above, plus 400 `EMERGENCY_SEARCH_REASON_REQUIRED`
and 423 `BREAK_GLASS_DISABLED`.

### matchRef

`psr_` and 43 characters, random, made by the database; only its SHA-256 is
stored (`identity.patient_search_refs`), bound to the patient, the member's
account, membership and facility and the purpose (`direct-care`, or
`emergency` for an emergency search), for 10 minutes. No key or setting is
involved. Identity code resolves it with
`services/identity-api/src/patient-search/match-ref.ts`
(`resolvePatientMatchRef`, over `identity.resolve_patient_search_ref`): the
patient id only for the same member, facility and purpose, unexpired, while
the patient is active and the seal allows it; null otherwise. Break-glass by
matchRef (ID-5) and check-in (EHR-C7) use it; they do not change it.

### Break-glass by matchRef (ID-5)

`POST /api/v1/identity/break-glass` takes the patient as exactly one of
`hid` (a Health ID) or `matchRef` (a card's matchRef from this member's own
emergency search in the last 10 minutes):
`{ "matchRef": "psr_...", "reason": "...", "durationMinutes": 60 }`. Both at
once, or neither, is `400 VALIDATION_FAILED`. The database resolves the ref
(`identity.activate_break_glass_by_match_ref`, 0132) and runs the same
activation as for a Health ID: every check, the hourly limit, the replay, the
grant, the event and the audit are unchanged, and so is the answer. A ref that
does not resolve (another member's, another facility's, a direct-care
search's, expired, malformed, or a patient no longer active) answers as an
unknown Health ID does: `404 CONSENT_RESOURCE_NOT_FOUND`, the same for every
reason. The emergency card never carries a Health ID, so the screen sends the
card's `matchRef`.

### Limits and alert

Counted before each search (`auth.otp_rate_limits`, HMAC buckets with the
existing OTP key): 30 searches per member in 10 minutes and 300 per facility
in an hour; 5 emergency searches per member in an hour. A limit answers 429
and writes one warning log line `event: "identity.patient_search.limited"`
with the mode, which limit, the facility id and the correlation id; never
what was searched for.

### Audit

- Each search that runs: one `identity.patient.search` or
  `identity.patient.emergency-search` row (success; denied when too broad)
  with `details.criteria` (the kinds of keys given), `details.criteriaHash`
  (HMAC-SHA-256 of the values with the OTP key, so a repeated search can be
  recognised), `reach`, `outcome`, `resultCount` and `patientIds` shown. Never
  a name, date of birth, Health ID or phone. The emergency reason is kept in
  the row's `reason`.
- Each patient shown: one `identity.patient.search.shown` or
  `identity.patient.emergency-search.shown` row naming the patient.
- Each refusal (too broad, invalid phone or date, limited, a database
  refusal, unavailable): one denied (or failure) search row with
  `details.refusal` and the key kinds. The request interceptor's
  `api.identity.patient.search.request` rows are written as for every route.

### The patient's access log (owner Q104)

`GET /api/v1/identity/me/access-log` gains the action
`found_in_emergency_search`, with `facilityName` and `actorName`, for each
emergency search that showed the patient. The screen says "Found in an
emergency search at <facility>". A standard search is not listed there (it
is audited).

### Screen change (Akos's frontend branch)

Desk search form with the five keys; show `message` when there is no card;
offer "Register new patient" from an empty search (`no_match` or
`no_such_patient`), not from an error. Emergency search behind the
break-glass flow, reason first. Keep the `matchRef` (never a Health ID) for
the next step: break-glass sends it as `matchRef` (ID-5, above). Patient's access history: the new action's words above.

### Tests

`services/ehr-api/test/database/staff-patient-search.integration.sql`
(strong and weak keys, here against everywhere, Health ID outcomes,
exclusions and seals, the 10 and 5 limits, cards, matchRefs, refusals,
emergency gate and reason, audit rows without values, the patient's access
log, structure); `services/identity-api/src/patient-search/patient-search.http.spec.ts`
and `services/identity-api/src/auth/patient-access-log.spec.ts`.

## EHR-C5: one-call consultation

Akos N-5 ("Start consultation" saves only the complaint; "Save the rest" is
needed for the diagnosis and the notes). ehr-api only; no migration, no new
grant, no new setting. It uses only tables, functions and grants that exist
today (`ehr.encounters`, `ehr.clinical_notes`, `ehr.clinical_note_revisions`,
`ehr.vitals`, `ehr.diagnoses`, `ehr.idempotency_keys`, `audit.events`).
Prescriptions and lab requests are not part of this call; they keep their own
routes. Draft auto-save (EHR-C6, 0141) is separate.

### `POST /ehr/patients/:patientId/consultations`

`patientId` is the UUID (never a Health ID or NIN). Headers as for every
clinical write: `X-Facility-ID`, `X-Purpose-Of-Use: direct-care` and an
`Idempotency-Key` (16 to 128 URL-safe characters, otherwise `400
IDEMPOTENCY_KEY_REQUIRED`).

Body (each part is exactly the body of its own route, with the same
validation; an unknown field is `400 VALIDATION_FAILED`):

```json
{
  "visit": { "encounterType": "ambulatory", "status": "in_progress", "startedAt": "2026-11-18T09:30:00.000Z",
             "chiefComplaint": "Fever for two days" },
  "note": { "noteType": "consultation", "title": "Consultation", "status": "signed", "content": "..." },
  "vitals": { "recordedAt": "2026-11-18T09:35:00.000Z", "temperatureC": 38.4, "systolicMmhg": 120, "diastolicMmhg": 80 },
  "diagnoses": [ { "codeSystem": "ICD-10", "code": "B50.9", "display": "Malaria", "clinicalStatus": "active",
                   "verificationStatus": "provisional" } ]
}
```

- `visit` (required): the body of `POST .../encounters`. A consultation is
  always saved on the open visit today (EHR-C1): `reuseOpenVisit` may be
  left out or be `true`; `false` is `400 CONSULTATION_USES_OPEN_VISIT` ("A
  consultation is saved on the open visit today. Leave out reuseOpenVisit or
  set it to true."). The EHR-C1 rules apply unchanged: `status` `planned` or
  `in_progress` (`400 REUSE_OPEN_VISIT_NEEDS_OPEN_STATUS`), `startedAt` on
  today's Lagos day (`400 REUSE_OPEN_VISIT_STARTED_AT_NOT_TODAY`), and the
  same transaction lock for this patient at this facility, taken before the
  lookup. If the patient has an open visit today it is used and nothing new
  is created; otherwise the visit is created.
- When the open visit today is used (`encounter.reusedOpenVisit: true`), the
  `visit` fields sent (`chiefComplaint`, `encounterType`, `startedAt` and the
  rest) are not saved: the open visit keeps the values it already has, and
  the answer shows those. The complaint the doctor typed is then not on the
  visit. Put it in the note, or save it as a visit edit (`PATCH
  .../encounters/:encounterId`, which needs a typed reason for a complaint
  change) after this call. This is the EHR-C1 rule;
  the call does not refuse or warn about it.
- `note` (optional): the body of `POST .../clinical-notes`, `draft` or
  `signed`. A note signed here needs no reason (FR-1: a first signature never
  does).
- `vitals` (optional): the body of `POST .../vitals`, with the same checks
  (`400 VITAL_MEASUREMENT_REQUIRED`, `400 BLOOD_PRESSURE_INCOMPLETE`).
- `diagnoses` (optional): up to 20 bodies of `POST .../diagnoses`. A code is
  still required (Wave 0 R-1).

### All or nothing

Every part is saved in ONE database transaction. If any part is refused (a
diagnosis the database refuses, the visit entered in error, and so on), no
part is saved: no visit, note, vitals, diagnosis, Idempotency-Key row or
part's audit row. The request's own failure audit row is still written, as
for any refused request, and a consent refusal
writes its `denied` rows (Audit, below). The answer is the refused part's
own error (for example `400 INVALID_CLINICAL_DATA`, `409
VISIT_ENTERED_IN_ERROR`). It does not always say which part was refused: a
database refusal such as `400 INVALID_CLINICAL_DATA` names no part, and a
validation error inside a part names only that part's top-level field
(`visit`, `note`, `vitals` or `diagnoses`), not the field within it. The
same Idempotency-Key can then be sent again with the corrected body.

### Permissions and consent

Permission `ehr.encounter.write` always, plus the write permission of each
part sent: `ehr.note.write` for `note`, `ehr.vital.write` for `vitals`,
`ehr.diagnosis.write` for a non-empty `diagnoses`. If one is missing, the
whole call is `403 PERMISSION_DENIED` ("Required permission is missing")
before the body is validated and before anything is read or saved. The
refusal is audited as a missing permission on the part's own route is: one
`security.authorization.denied` row (`http-request`, outcome `denied`, the
method and route), and no other row
(`services/ehr-api/src/ehr/consultation/consultations.controller.ts`,
`ConsultationPartsGuard`). Consent is checked once, as for each
part's own route (`write_records` for this patient; `403 CONSENT_REQUIRED`
otherwise). The checks each part's own route makes before the database
(above) also run before the consent check, except the `startedAt` day
check, which runs after it (Idempotency-Key, below).

### Answer

`201`:

```json
{
  "encounter": { "...visit...": "...", "reusedOpenVisit": true },
  "note": { "...note, as POST .../clinical-notes answers...": "..." },
  "vitals": { "...vitals, as POST .../vitals answers...": "..." },
  "diagnoses": [ { "...diagnosis, as POST .../diagnoses answers...": "..." } ]
}
```

`note` and `vitals` are `null` and `diagnoses` is `[]` when not sent.
`encounter.reusedOpenVisit` is `true` when the open visit today was used and
`false` when this call created the visit (EHR-C1).

### Idempotency-Key

Required. The same key with the same body answers the saved consultation
again (`201`, the same visit, note, vitals and diagnoses, as they are now;
`reusedOpenVisit` as first answered) and saves nothing new. A body that
differs only by `reuseOpenVisit: true` is the same body. The same key with
another body is `409 IDEMPOTENCY_KEY_REUSED`; while the first request with
the key is still running, the second waits for it, as on every clinical
create. A retry after Lagos midnight, when `startedAt` is no longer today,
is answered the same way from its key; only a consultation not yet saved
under its key gets `400 REUSE_OPEN_VISIT_STARTED_AT_NOT_TODAY`. That check
now runs after the consent check, so without consent such a request is
`403 CONSENT_REQUIRED`. A key, once used, keeps answering this consultation
(or `409` for another body) for as long as its row exists: the rows are
never deleted and the check does not look at their expiry time. Use a fresh
key for each new consultation. The key is stored once for the
whole call (operation `consultation.create`) and once per part
(`consultation.encounter`, `consultation.clinical-note`,
`consultation.vital`, `consultation.diagnosis.1` to `.20`), so a key used on
a single route never clashes with a consultation.

### Audit

Each part writes the audit row its own route writes, in the same
transaction: `ehr.encounter.create` (with `reusedOpenVisit`, `day` and
`idempotentReplay`), `ehr.note.create`, `ehr.vital.create`, and one
`ehr.diagnosis.create` per diagnosis (each with `idempotentReplay`). A replay
writes the same rows with `idempotentReplay: true`. A consent refusal writes
one `denied` row per part sent (reason `identity_authorization`). No row
carries a Health ID, a NIN or clinical text.

### Screen change needed (Akos frontend branch)

"Start consultation" sends the visit, note, vitals and diagnoses in this one
call with a fresh Idempotency-Key per consultation (kept for a retry of the
same save), instead of creating the visit first and asking for "Save the
rest". On an error, nothing was saved. Show the error's message; when it
names a part (`visit`, `note`, `vitals` or `diagnoses`), show it with that
section. After a `201` with `encounter.reusedOpenVisit: true`, the complaint
typed in "Start consultation" is not on the visit (above): save it as a
visit edit, or put it in the note before sending.

## ORD-6: several tests in one lab request (0169, behind LAB_REQUEST_GROUPS_ENABLED)

Planned, not live: 0169 (booked as 0158; numbered at integration, release J,
after 0166's release) and its ehr-api and lab-api images. The route, its
body, its answer and its errors are in
`docs/EHR_PLANNED_CONTRACT.md`, ORD-6; this section records what the
backend does with the key, the audit and Lab's answers, beside EHR-C5's.

- **The setting.** ehr-api's `LAB_REQUEST_GROUPS_ENABLED`, off by default,
  stops new groups only (the clinical owner's addendum, 7223408785):
  - **The website reads it from the catalogue status:** `GET
    /api/v1/ehr/catalog/status` answers `labRequestGroups` (boolean) beside
    `labTestNameOnly`, and the website offers the multi-test form only when
    it is true (`@hid/api-client`'s `EhrCatalogStatus`). A backend before
    ORD-6 sends no such field: read it as false.
  - **A new group while off:** `POST
    /ehr/patients/:patientId/encounters/:encounterId/lab-request-groups`
    checks the body and the Idempotency-Key (present, 16-128 URL-safe
    characters) as when on, then the service reads the caller's own
    `lab-request-group.create` row for the key (one read, in its own
    read-only transaction, which sees committed rows only). With none it
    answers `503 LAB_REQUEST_GROUPS_UNAVAILABLE` before the consent check:
    no lab request, group or key row is written (the usual `http-request`
    failure audit row is, as for any refusal) and Lab is not called. Only a
    direct caller sees that code: the gateway replaces it with its own `503
    UPSTREAM_UNAVAILABLE`, as it does every ehr-api 502, 503 and 504, so it
    is a backstop, not the way the website learns that groups are off. A
    page that read the status before a switch-off (once per load; a reload
    may be answered from the browser's cache for up to 60 s) still offers
    a group; the planned contract's screen notes say how it falls back
    (resend with the same key first, then re-read the status past the
    cache).
  - **A same-key retry while off** (the row exists) is answered as any
    replay: it writes no new group, answers the stored one, and sends its
    active tests with the routed check below. Another body under the key is
    `409 IDEMPOTENCY_KEY_REUSED`, as when on. So a retry never leads a
    clinician to order twice.
  - **ORD-8:** the service's `createInTransaction` (ORD-8's way in) writes a
    null group while off (option (b)).
  - **Groups already written are always answered:** `requestGroupId` on
    every lab request answer, and the list's `?requestGroupId=<uuid>`, which
    a cursor binds (a cursor of one group pages no other list: `400
    INVALID_CURSOR`).
  - **Switch it off,** and `ORDER_SETS_ENABLED` off, before an ehr-api image
    rollback or 0169's undo.
- **Idempotency-Key**, as EHR-C5's: one key covers the group. It is stored
  once for the whole call (operation `lab-request-group.create`, whose
  result names the group, not a table row, so a replay re-runs the parts)
  and once per test (`lab-request-group.test.1` to `.20`), each of which
  replays the request it saved. A key used on the single create
  (`lab-request.create`) never clashes with a group. The same key and body
  answers the group as it is now and sends its active tests to Lab again
  (Lab replays the ones it holds); another body is `409
  IDEMPOTENCY_KEY_REUSED`. In `createInTransaction` the caller's whole-call
  digest must cover every test: a key whose part rows replay some tests
  while others would be new is `409 IDEMPOTENCY_KEY_REUSED` and the
  caller's transaction keeps nothing, so a group is never split across two
  ids. That refusal catches a key reused with more tests than the stored
  group, not with fewer: the first tests of a stored group, under its key,
  all replay and are answered as a smaller set. The group route's
  whole-call digest refuses that first, and ORD-8's must too. The caller
  sends after its own commit with `sendGroup` (public, for ORD-8).
- **ORD-8's hand-off (0180; Rahman's review of #350).** `createInTransaction`
  enforces none of the group route's body checks
  (`CreateLabRequestGroupBodyPipe`): 1-20 tests, each test's code pair both
  or neither, tests by name only only while
  `LAB_REQUEST_NAME_ONLY_ENABLED` is on, and the repeat rule
  (`repeatedTests`). ORD-8 applies them before it calls it, with
  `repeatedTests`, not per-code or per-name unique indexes, which would
  refuse one test on two specimens (a group allows it) and accept `MCS`
  beside `mcs` (a group refuses it). Only ehr-api keeps a group to one
  visit of one patient: one `randomUUID` per `createInTransaction` call,
  which saves every test on the one encounter and patient it is given, and
  the key's digest covers both. The database does not tie
  `request_group_id` to a visit or a patient, so ORD-8 keeps one call to
  one visit.
- **Audit**, in the same transaction: each test writes the single
  create's `ehr.lab-request.create` row (with `idempotentReplay`), and the
  group writes one `ehr.lab-request-group.create` row (`lab-request-group`,
  the group's id) with `{ labRequestIds, count, status, idempotentReplay }`
  and no test name or code. No group row is written when no group is
  (ORD-8 while the setting is off). A consent refusal writes one `denied`
  row per test and one for the group; a visit that is not found, one
  `failure` row each (reason `not_found`), and `404
  CLINICAL_RESOURCE_NOT_FOUND`.
- **Sending to Lab.** After the commit, each active test is sent with the
  single create's order (no group: Lab's validator copies it from the EHR
  row), in order and one at a time, until 25 s after the request reached
  ehr-api. The deadline covers Lab's whole answer: `@hid/api-client`'s
  `fetchWithTimeout` keeps its timer and the caller's abort until the body
  has been read, so a Lab (or anything in between) that sends its headers
  and then stalls is cut off too (Rahman's review of #350, 7231133313,
  item 1). A send cut off then is `labHandoff: { state: "failed", status:
  503, code: "LAB_SERVICE_UNAVAILABLE" }`; one not tried, `"LAB_HANDOFF_NOT_TRIED"`.
  A member without `lab.work-item.accept` gets `{ state: "not_sent", code:
  "LAB_PERMISSION_ABSENT" }`. On a same-key retry the tests' routes are read
  in the transaction, as PATCH reads them, and a test with a route to
  another facility in force is `{ state: "not_sent", code: "ORDER_ROUTED" }`
  and is not sent. The group answers `201` whatever Lab says.
- **A client never sets the group.** `requestGroupId` in the group body, in
  a test, in the single create or in a PATCH is `400 VALIDATION_FAILED`.
  The group's `VALIDATION_FAILED` names a field inside a test as
  `tests.<n>.<field>` (from 0), and a test that is not an object as
  `tests.<n>`; `LAB_TEST_CODE_INCOMPLETE` and `LAB_REQUEST_TEST_REPEATED`
  name every such test.
- **The repeat rule includes the specimen** (the clinical owner's calls,
  addendum 7223408785 and 27 Nov). `LAB_REQUEST_TEST_REPEATED` refuses a
  test as a likely double entry when an earlier test is the same test, by
  code system and code or by name, and their specimens are the same or
  either is missing. The code system, the code and `specimenTypeCode`
  (trimmed) are compared without case, and the name without case or extra
  spaces (`Widal test` and `Widaltest` stay two tests). Case is folded with
  the `en` locale, codes and specimens to upper case and names to lower, so
  `ß` matches `SS` in a code but not in a name, and nothing is
  Unicode-normalised: an accent typed as a combining mark and the accented
  letter typed as one stay different. A missing or blank specimen matches any specimen of the same
  test: a row with no specimen beside the same test with one is most
  likely the same sample entered twice. So the check is pair by pair (at
  most 190 pairs for 20 tests), and it names every test that repeats an
  earlier one. One culture on blood and on urine goes in one Save. A
  second blood-culture set from another site has the same specimen, so it
  goes as its own request, with its site in that request's
  `clinicalInformation` (the planned contract's screen notes). The refusal
  says the ways on ("This test is already in the request for this
  specimen, or with no specimen. If it is for another specimen, choose the
  specimen on each. To order it again, save this request, then add it on
  its own.").

## SX-1: modules map per facility

Akos N-2b, N-2e and P1-5 (wave 1, no migration, no new setting). The session
answer already lists each facility's `roles` (every active role of the
membership) and `permissions`. Each facility now also carries `modules`: the
product areas the screens should show at that facility, so the website can
hide what a role cannot use. The server still checks every route on its own;
`modules` changes no permission and refuses nothing.

### Where it appears

`actor.facilities[*].modules` and, when a facility is selected,
`actor.facility.modules`, in these `{ actor, ... }` session answers of
identity-api: `POST /api/v1/auth/login`, `POST /api/v1/auth/oidc/exchange`
(Google sign-in), `POST /api/v1/auth/refresh`, `GET /api/v1/auth/session`,
`POST /api/v1/auth/facility` and the workload
read of the same answer (`GET` and `POST /api/v1/auth/service-session`).

- `modules` is added after every existing field of the facility. Every
  other field is unchanged, `roles[0]` (and so `actor.role`) included, and
  so is the order of the actor's fields.
- A patient session and an account-only outreach session have no facility,
  so their answers are unchanged, byte for byte.
- It is not an access-token claim and is not stored: it is worked out from
  the facility's `permissions` each time the answer is built.
- `POST /api/v1/auth/google/link` answers `{ linked: true }` to a patient
  session, with no actor, so it has no `modules`.
- Three routes that sign staff in answer an `actor` without `modules`,
  unchanged: `POST /api/v1/identity/provider-enrollments/activate` (a new
  administrator), `POST /api/v1/identity/outreach-organisers/activate` and
  `POST /api/v1/identity/outreach-invitations/accept` (outreach
  memberships). After them the website reads `GET /api/v1/auth/session`,
  which carries `modules`.

### The map

Every key is always present, `true` (show the area) or `false` (hide it), in
this order. Each area is shown when the facility's `permissions` hold every
code in the "Shown when the facility holds" column. These are the codes the
area's routes already require.

```json
{
  "patients": true, "registration": false, "accessRequests": true, "emergencyAccess": true,
  "triage": true, "consultation": true, "orders": true, "lab": false, "labResults": true,
  "pharmacy": false, "prescriptions": true, "migrate": true, "outreach": true,
  "admin": false, "audit": false
}
```

| Key | Akos's row | Shown when the facility holds |
| --- | --- | --- |
| `patients` | Find patient | `identity.patient.read` |
| `registration` | Register and check in | `identity.registration.write` |
| `accessRequests` | Access requests and PIN | `identity.consent.write` |
| `emergencyAccess` | Emergency access | `identity.consent.write` and `identity.break-glass.write` |
| `triage` | Triage and vitals (and Nursing observations) | `ehr.vital.read` |
| `consultation` | Consultation and diagnosis | `ehr.diagnosis.read` |
| `orders` | Order labs and prescribe | `ehr.lab-request.write` and `ehr.prescription.write` |
| `lab` | Lab queue and results entry | `lab.result.enter` |
| `labResults` | Lab results | `lab.result.released.read` |
| `pharmacy` | Dispense medicines | `pharmacy.dispensing.create` |
| `prescriptions` | Prescriptions | `ehr.prescription.read` |
| `migrate` | Scan paper records | `ocr.job.read` and `ocr.publication.write` |
| `outreach` | Outreach | `outreach.campaign.read` |
| `admin` | Facility profile and staff | `workforce.manage` |
| `audit` | The "View (audit)" cells | `audit.read` |

- The map is a pure function of the facility's own `permissions`
  (`services/identity-api/src/auth/facility-modules.ts`): the same codes
  always give the same map, whatever their order. A membership with two
  roles shows what either role shows.
- Akos's row "Nursing observations" has no key: no permission tells it apart
  from "Triage and vitals" today, so the screens use `triage` for both.
- P1-5: doctor, clinician, nurse, receptionist, lab and pharmacist never hold
  `workforce.manage` or `audit.read`, so `admin` and `audit` are `false` for
  them. A facility administrator (admin, org_admin, and the administrator
  awaiting review) sees both.
- The map shows what today's role rows allow, not Akos's proposed table. For
  example a doctor's `registration` is `true`, because the doctor role holds
  `identity.registration.write` today. The role rows change only in a later
  migration that the owner picks from the matrix below (0136).

Example answers for today's seeded roles (fictional facility):

| Role | Areas shown (`true`) |
| --- | --- |
| receptionist | patients, registration, accessRequests, outreach |
| nurse | patients, registration, accessRequests, emergencyAccess, triage, consultation, labResults, prescriptions, migrate, outreach |
| doctor, clinician | the nurse's areas and orders |
| lab | patients, accessRequests, lab, labResults |
| pharmacist | patients, accessRequests, pharmacy, prescriptions |
| admin | registration, labResults, outreach, admin, audit |
| org_admin | registration, outreach, admin, audit |
| outreach organiser or volunteer | outreach |

### The role matrix (Akos's table against today's role rows)

`services/identity-api/test/role-matrix.json` is Akos's proposed table,
checked in. The jest test `src/auth/role-matrix.spec.ts` compares each role's
seeded permissions (every `insert into auth.role_permissions` in
`services/ehr-api/database/migrations`, read the same way as the product gate
tests) with the table, one row at a time through the areas above, and names
each difference: **wider** (today gives more than the table) or **narrower**
(today gives less). Today's middle level is written "shown, without" the
area's missing codes, not "view only": an area is shown when its show codes
are held, and some of those are writes (`identity.consent.write` for access
requests). Today there are 20, recorded in the fixture's `todayDifferences`,
for example:

- `receptionist (Front desk), Access requests and PIN: narrower. Today shown, without identity.patient-access-pin.verify; Akos's table full.`
  (the front desk can already make access requests, a write, but cannot check a patient's PIN)
- `doctor (Doctor), Register and check in: wider. Today full; Akos's table hidden.`
- `lab (Lab), Find patient: wider. Today full; Akos's table with lab orders only.`

The test passes today. It fails when a migration adds or removes a
`role_permissions` row for a role of the table (`todayRolePermissions` pins
every seeded code of receptionist, nurse, doctor, clinician, lab, pharmacist,
admin and org_admin) or when the differences change, until the same pull
request updates the fixture. Packages that add role rows (0131, 0133, 0134,
0136) update it.

Clinician is compared with Akos's Doctor column (it holds the same codes
today); admin and org_admin with the Facility admin column.

### Audit

No new audit row. The session reads are audited as before
(`auth.session.read`, `auth.facility.select`, `auth.login`, `auth.refresh`),
with nothing added. No patient is read.

### Website (Akos frontend branch, not changed here)

Read `actor.facility.modules` (or the chosen facility's entry in
`actor.facilities`) and hide each menu item and home tile whose key is
`false`; P1-5 hides Facility settings when `admin` is `false`. Treat a
missing `modules` (an older backend) as today: show what is shown now.

## EHR-C7. The waiting list: check-in, stage and assignee (0135, owner decisions of 18 November 2026)

Owner, 18 November 2026: YES to patient names on the waiting list before consent. A check-in is never a basis for
opening the chart without a PIN (Q101: check-in-only visits do not count). Defaults the owner did not object to: five
triage levels; a patient with a deny directive stays on the list, marked "Chart cannot be opened".

Who: members holding both `ehr.encounter.read` and `ehr.encounter.write` at the session facility (front desk, nurse,
clinician, doctor). Lab and pharmacy staff hold read only and are refused (403 `VISIT_QUEUE_NOT_PERMITTED`, "Only the
front desk, nurses, clinicians and doctors of this facility can use the waiting list."). `X-Purpose-Of-Use:
direct-care` on every route. No Health ID in any path, query, body or answer. No new setting or platform control.

The card (every answer):

```json
{ "entryId": "uuid", "patientId": "uuid", "fullName": "Amaka Queueone", "sex": "female", "dateOfBirth": "1990-01-02",
  "healthIdLast4": "AA22", "stage": "waiting", "triageLevel": null, "assignedMembershipId": null,
  "checkInBasis": "search", "checkedInAt": "2026-11-18T09:00:00.000Z", "checkInDay": "2026-11-18",
  "stageChangedAt": "2026-11-18T09:00:00.000Z", "closedAt": null, "rowVersion": 1, "chartBlocked": false }
```

- `stage`: `waiting`, `triage`, `ready`, `with_clinician` (open); `finished`, `left`, `cancelled` (closed).
- `triageLevel`: 1 (most urgent) to 5, or null. `checkInBasis`: `search` or `own-facility`; with APPT-1 (0155) also
  `appointment` (checked in from this facility's appointment on its own day, see APPT-1 below); with ED-1 (0163) also
  `emergency` (put on the emergency board from an emergency search, see ED-1 below).
- `edAttendanceId` (ED-1, 0163): the open or decided emergency department record of the row, or null (also null on a
  database without 0163). Show the row as "Emergency department" and link to the board.
- `checkInDay`: the Lagos calendar day of the check-in. `chartBlocked`: an active deny directive covers this facility.
- No clinical content. `patientId` opens the chart only through the usual consent check (PIN, approval or 0131's
  own-facility rule); the card itself gives no access.

`POST ehr/visit-queue/check-in`, body exactly one of:

| Field | Rule |
|---|---|
| `matchRef` | a match reference from this member's own staff patient search (`POST identity/patient-search`, direct care, 0132) made in the last 10 minutes at this facility |
| `patientId` | the UUID of a patient who is already this facility's own (0131: registered at this desk, or a consented visit here in the last 24 months) |

Never a bare patient id: an unknown, inactive, merged or sealed patient, a patient who is not this facility's own, and
a matchRef that is another member's, another facility's, expired, from an emergency search or made up all get the one
answer 403 `CHECK_IN_NEEDS_SEARCH`, "Search for the patient first, then check them in. A search result can be used for
10 minutes." Both or neither: 400 `CHECK_IN_NEEDS_ONE_PATIENT`. Answer 200
`{ "outcome": "checked_in" | "already_on_list", "entry": card }` (a patient already on this facility's open list gets
that row back). No visit is written.

`GET ehr/visit-queue[?includeClosedToday=true]`: this facility's open rows, most urgent first (triage level 1-5, then
no level; then the earliest check-in), and with the flag also the rows closed today (after the open ones). Answer
`{ "items": [card], "hasMore": false, "limit": 200 }`; at most 200 cards, `hasMore` when there are more.

`PATCH ehr/visit-queue/:entryId`, body `{ "expectedRowVersion": 1, "stage"?, "triageLevel"? (null clears),
"assignedMembershipId"? (null clears) }`, at least one change. The assignee is a nurse, clinician or doctor of this
facility (`ehr.encounter.write` and `ehr.note.write`). Answer 200 with the card. Refusals: 400
`VISIT_QUEUE_NOTHING_TO_CHANGE`, `VISIT_QUEUE_UPDATE_INVALID`, `VISIT_QUEUE_ASSIGNEE_INVALID` ("Choose a nurse,
clinician or doctor who works at this facility."); 404 `VISIT_QUEUE_ENTRY_NOT_FOUND` (also another facility's row);
409 `VISIT_QUEUE_ENTRY_CHANGED` ("Someone else changed this patient's place on the waiting list. Reload the list and
try again."), `VISIT_QUEUE_ENTRY_CLOSED` ("This patient is no longer on the waiting list. Check them in again if they
are back."), `VISIT_QUEUE_ON_ED_BOARD` (once 0163 is applied and while `ED_BOARD_ENABLED` is on: the row's patient is
on the emergency department board, whose own routes change it; see ED-1). 503 `VISIT_QUEUE_UNAVAILABLE` on a database without 0135.

Audit, written by the database functions in the request's transaction (refusals included): `ehr.visit-queue.check-in`
(success with the patient; denied with the internal refusal kind, naming the patient only when one was found and is
not this facility's own), `ehr.visit-queue.list` (one collection row: count, `hasMore`, the patient ids shown) plus
`ehr.visit-queue.list.shown` (one row per patient shown, on every read), `ehr.visit-queue.update` (success, denied
with the outcome, or failure for not found). No name, date of birth or Health ID in any audit row.

Shared function contract with 0132 (lane B owns it; 0135 only calls it, as its owner):
`identity.resolve_patient_search_ref(requested_ref text, requested_purpose text) returns uuid` (SECURITY DEFINER,
STABLE): the patient id of an unexpired matchRef made by a search of the session's account, membership and facility
for that purpose (which must be the session's), while the patient is active and the facility's seal allows them;
null otherwise; writes nothing. 0135 checks its signature and return type before applying and calls it with
`'direct-care'`. 0131's `identity.own_facility_basis(patient uuid, facility uuid) returns text` (null when not this
facility's own) is used the same way.

Screen change (Akos frontend branch): "Check in" on a search card sends that card's `matchRef`; on a patient of this
facility (from the registration-case list, a just-registered patient, or this facility's own patient) it may send
`patientId`. The waiting list polls `GET ehr/visit-queue`, shows name, sex, date of birth, `•••• healthIdLast4`, stage
and triage level, marks `chartBlocked` as "Chart cannot be opened", and sends `expectedRowVersion` with every change.
On 403 `CHECK_IN_NEEDS_SEARCH` show the message and the search box.

## 0136. Who can do what: role-table changes (Release A, owner decisions Q103 A, Q111 A, Q112 A, Q113 A)

Owner decisions, verbatim: "Q103 A" (the five changes; the admin's "approve
new patient" and the nurse's note writing unchanged), then "Q111 A, Q112 A,
Q113 A":

- **Q111 A**: doctors keep checking a scanned paper record and confirming its
  patient; only starting a new scan (a reading) moves from doctors to the
  front desk.
- **Q112 A**: the front desk uploads scans and sees its own uploads, but does
  not open other stored documents or read the text taken from them (and still
  reads no note, diagnosis, prescription or lab request).
- **Q113 A**: no real (non-sealed) staff are active yet, so 0136 may touch
  none. Its maximums are 0 at real facilities on every line, written in the
  file; nothing is filled in at signing. At apply the release prints the
  counts and stops, changing nothing, if any real staff would be affected.

Migration `0136_role_permission_changes.sql` adds three permission codes,
changes rows of `auth.role_permissions` and closes the open records-processing
requests that the change makes useless (see "Open records-processing requests"
below). ehr-api and ocr-api change with it (see "What the services check"); no
function, policy, grant or table changes, so `runtime-grants.sql` is
unchanged. Permissions are read on every request, so each change applies from
a staff member's next request; nobody is signed out. Pharmacists and
`org_admin` are not changed; nurses and clinicians only gain the new
`ocr.job.start`, which keeps them starting readings as today.

### The three new permission codes

| Code | Gives | Held by |
| --- | --- | --- |
| `ocr.job.start` | starting or retrying a reading (`POST /ocr/jobs`, `POST /ocr/jobs/:jobId/retry`), together with `ocr.job.write` | receptionist, nurse, clinician (0147 adds `reading_starter`; 0150, Q141 B, gives it to every doctor again) |
| `ocr.job.read-own` | following the readings of documents this login uploaded at the facility (`GET /ocr/jobs/:jobId`, `GET /ocr/jobs?documentId=`, `GET /ocr/job-list`, which then lists only the readings it started), and letting ocr-api read such a document to start its reading. Never the text: extractions, validations and publications still need `ocr.job.read` | receptionist |
| `ehr.document.read-own` | listing and opening only the documents this login uploaded at the facility (`GET /ehr/documents`, `GET /ehr/documents/:id/download`) | receptionist |

A login that holds the full code (`ehr.document.read`, `ocr.job.read`)
through any role keeps the full read; the "-own" codes narrow nobody.

**Why a new code for Q111 A.** Checking a reading and confirming its patient
run under records processing, and records processing needs `ocr.job.write` at
each use (0104 D8, 0108, 0113), so the doctor's `ocr.job.write` row has to
stay. Starting a reading therefore needs a second code that doctors do not
hold (until 0150, Q141 B, gives it back to every doctor). A permission row (rather than a check on the role's name in ocr-api) is
read the same way by every service and screen, shows in the role table the
owner reviews, applies to a doctor who is also a nurse exactly as to anyone
else (the nurse role gives `ocr.job.start`), and is undone by a row.

### Permission keys before and after, per role (only the codes 0136 touches)

| Role | Before 0136 | After 0136 |
| --- | --- | --- |
| `receptionist` (front desk) | none of these | `ehr.document.write`, `ehr.document.read-own`, `ocr.job.write`, `ocr.job.start`, `ocr.job.read-own`, `ehr.vital.read`. Not `ehr.document.read`, `ocr.job.read`, `ocr.validation.write`, `ocr.patient.confirm`, `ocr.publication.write` |
| `doctor` | `ocr.job.write`, `ocr.job.read`, `ocr.validation.write`, `ocr.patient.confirm`, `ocr.publication.write`; `outreach.campaign.read`, `outreach.campaign.write`, `outreach.registration.read`, `outreach.registration.write`; `lab.work-item.read`, `pharmacy.work-item.read` | `ocr.job.write`, `ocr.job.read`, `ocr.validation.write`, `ocr.patient.confirm`, `ocr.publication.write` (all kept, Q111 A); no `ocr.job.start`; no Outreach code; neither work list (0150, Q141 B, gives every doctor `ocr.job.start` again) |
| `nurse` | `ocr.job.write`, `ocr.job.read`, `ocr.validation.write`, `ocr.patient.confirm`, `ocr.publication.write` | the same, plus `ocr.job.start` |
| `clinician` | the same as the nurse | the same, plus `ocr.job.start` |
| `lab` | `ehr.encounter.read`, `ocr.job.read`, `ocr.job.write`, `ocr.validation.write` | none of these |
| `admin` (hospital administrator) | `lab.work-item.read`, `pharmacy.work-item.read`, `ocr.job.read` | `ocr.job.read` only |

Rows: twelve removed (doctor's four Outreach codes and two work lists; lab's
`ehr.encounter.read`, `ocr.job.read`, `ocr.job.write`,
`ocr.validation.write`; admin's two work lists), eight added (the six
front-desk rows, nurse and clinician `ocr.job.start`). Kept on purpose and
asserted: `admin` `identity.registration.approve`, `workforce.manage`,
`organization.manage`, `audit.read`; `nurse` `ehr.note.write`; `doctor`
`ocr.job.write`, `ocr.validation.write`, `ocr.patient.confirm`.

### What the services check (same release)

- ocr-api: `POST /ocr/jobs` and `POST /ocr/jobs/:jobId/retry` need
  `ocr.job.write` and `ocr.job.start`. `GET /ocr/jobs/:jobId`, `GET
  /ocr/jobs?documentId=` and `GET /ocr/job-list` need `ocr.job.read` or
  `ocr.job.read-own` (a new any-of check in ocr-api's guard, as ehr-api
  already has). With `ocr.job.read-own` only, the job list shows only the
  readings this member started (as `mine=true`), and a job whose document
  this login did not upload answers 404 `OCR_JOB_NOT_FOUND`.
  `GET /ocr/jobs/:jobId/extractions`, `GET /ocr/jobs/:jobId/validations` and
  `GET /ocr/validations/:validationId/publications` still need
  `ocr.job.read`.
- ehr-api: `GET /ehr/documents` and `GET /ehr/documents/:id/download` need
  `ehr.document.read` or `ehr.document.read-own`; with the "-own" code only,
  the list holds only the documents this login uploaded here (bound in the
  query), and any other document answers 404 "Document not found", as an
  unknown one does, before Identity is asked about its patient. ocr-api's
  source read (`GET /ehr/internal/ocr/documents/:id/source`) needs
  `ocr.job.read` or `ocr.job.read-own`, with the same "own uploads only"
  rule for the "-own" code. Uploading (`ehr.document.write`) is unchanged:
  only the uploader completes an upload.
- Every refusal is audited as today (`security.authorization.denied` for a
  403, the request row with outcome failure for a 404). The release applies
  migrations before it starts the new service images, so the new checks
  never run against the old role table. If a release stopped after the
  migration and before the new images, the old images would be narrower for
  the desk (no full read) and doctors could still start readings until the
  new images run.

### What answers 403 PERMISSION_DENIED from now on

| Who | Routes (under `/api/v1`) |
| --- | --- |
| Doctor | `POST /ocr/jobs`, `POST /ocr/jobs/:jobId/retry` (no `ocr.job.start`; from 0150, Q141 B, doctors hold `ocr.job.start` again and these two routes answer them as for a nurse); every Outreach route of outreach-api (campaigns, registrations, screening, exports, Health ID steps) and `GET`/`POST /identity/outreach-invitations` and its revoke; `GET /lab/work-items`, `GET /lab/work-items/:id`; `GET /pharmacy/work-items`, `GET /pharmacy/work-items/:id` |
| Laboratory staff | `GET /ehr/patients/:patientId/encounters`, `.../encounters/open-today`, `.../encounters/:encounterId`; every `ocr/*` route (`ocr/jobs`, `ocr/job-list`, validations, extractions) |
| Hospital administrator | `GET /lab/work-items`, `GET /lab/work-items/:id`; `GET /pharmacy/work-items`, `GET /pharmacy/work-items/:id` |
| Front desk | `GET /ocr/jobs/:jobId/extractions`, `GET /ocr/jobs/:jobId/validations`, `GET /ocr/validations/:validationId/publications`, `POST /ocr/jobs/:jobId/validation(s)`, `POST /ocr/jobs/:jobId/patient-confirmation`, `POST /ocr/validations/:validationId/publications`, and every note, diagnosis, prescription and lab-request read |

The front desk now passes the permission check on `POST
/ehr/documents/upload-intents`, `POST /ehr/documents/:id/complete`, `GET
/ehr/documents` and `GET /ehr/documents/:id/download` (its own uploads only),
`POST /ocr/jobs`, `POST /ocr/jobs/:jobId/retry`, `GET /ocr/jobs`, `GET
/ocr/jobs/:jobId` (readings of its own uploads), `GET /ocr/job-list` (SX-9:
its "Who" is now doctor, clinician, nurse, admin and, for its own readings,
receptionist; no longer lab), and the vitals reads (`GET
/ehr/patients/:patientId/vitals/latest`, `GET
.../encounters/:encounterId/vitals`, `/:vitalId`, `/:vitalId/corrections`).
Every one of these still needs the patient's access exactly as for anyone
else (a consent grant, or the records-processing cover of 0104/0108/0113),
and is audited as today, refusals included.

### What still works (checked route by route)

- Doctors check readings (`POST /ocr/jobs/:jobId/validation`), confirm their
  patient and ask a patient for records processing (`POST
  /identity/access-requests`, purpose `healthcare-operations`), as before
  (Q111 A); they read jobs and publish a checked reading into the chart.
- A doctor's own orders' progress (ORD-3): `POST /lab/work-items/progress`
  and `POST /pharmacy/work-items/progress` (and their `/batch` forms) need
  `ehr.lab-request.read` / `ehr.prescription.read`, which doctors keep.
- Activating a lab request still sends it to the hospital's own laboratory:
  that hand-off needs `lab.work-item.accept`, which doctors keep. 0133's
  automatic send to the own pharmacy uses its definer function and adds no
  doctor row, as planned.
- Released results: `lab.result.released.read`, kept by doctors.
- Laboratory staff keep their whole own job: work list, accept, accessions,
  specimens, runs, results, verification, release, receiving from other
  facilities, and `ehr.lab-request.read`/`write`.
- Nurses and clinicians start, check, confirm and publish readings as today.
  Pharmacists are unchanged. Administrators keep staff, settings, audit,
  approving new patients and reading jobs (`ocr.job.read`, unchanged by
  Q112 A). Sign-in sites (Q97's product gate) are unchanged: the lab site
  admits lab staff by `lab.work-item.read`/`accept`, which they keep, and
  administrators by `organization.manage`.

**Facilities left with nobody who can check a reading.** Doctors keep
checking, so a clinic with doctors still checks its readings. A laboratory
loses checking for readings its staff already started, and a facility whose
only staff with paper readings are the front desk can start a reading (it
uses the facility's paid OCR pages, 0107) that nobody there can check or
confirm, so it is never put into the chart and its scan is deleted after 7
days (0112). The counts' lines 22 to 26 show how many facilities and
readings this touches.

**Open records-processing requests.** 0104's trigger checks `ocr.job.write`
only when a request is made, and 0104 D8, 0108 and 0113 check it again at
each use. A request a laboratory member made before 0136 that the patient has
not answered would, if approved, show in the patient's access history but
never work. 0136 closes those requests (status `expired`, as 0086 and 0096
do), writing one audit row each (`identity.access-request.close`, system
actor, reason "This staff member can no longer process records", ids only).
Doctors keep `ocr.job.write`, so their requests stay open. A request whose
staff member keeps `ocr.job.write` through another role, a direct-care
request and an answered request are left as they are. The undo does not
reopen them. Locks: 0136 takes SHARE ROW EXCLUSIVE on `auth.permissions`,
`auth.role_permissions` and `identity.access_requests`, so a new access
request or a patient's answer waits for the few seconds 0136 runs.

### Staff counts and the stop (Q113 A: no real staff affected)

In plain words: the owner says no real (non-sealed) staff are active yet,
so 0136 may touch none of them. When the release applies 0136 it counts how
many staff each change would touch; if any real staff member (or, for lines
22-24, any real facility) would be affected, 0136 stops and changes nothing,
and the owner decides again with the printed counts. The sealed QA and demo
tenants' fictional staff are counted apart and never stop it.

`docs/rollback/0136_affected_staff_counts.sql` is the counts file. It is read
only (its first statement makes the session read only, and it holds no write
statement), prints numbers only (no name, email or id), takes a few seconds
and stops nobody's work. It prints a short header saying what each line
means, then:

- **Table 1**, 26 lines, each with a number at real facilities, the distinct
  staff logins behind it (lines 1-21) and the same number at the sealed QA
  and demo tenants (fictional staff, printed only):
  1-8 what the front desk, nurses and clinicians gain; 9-20 what doctors,
  laboratory staff and administrators lose (a membership that keeps the code
  through another role is not counted); 21 doctors who can start a reading
  today and cannot after 0136; 22 facilities where someone can check a
  reading today and nobody can after; 23 facilities where after 0136 someone
  can start a reading and nobody can check it; 24 the same for confirming its
  patient; 25 open records-processing requests 0136 closes; 26 readings not
  yet checked at the facilities of line 22.
- **Table 2**, lines 1-24 in the exact form the owner writes into 0136:
  `(line, at real facilities, staff logins)`, with `null` for staff logins on
  lines 22-24 (they count facilities).

DevOps runs it once, with the database owner's login (the one the migrations
use) in a read-only session (row security hides rows from any other login;
the file then stops with a plain message instead of printing numbers that are
too low):

    psql "<production, database owner's login, read-only session>" -v ON_ERROR_STOP=1 \
      -f docs/rollback/0136_affected_staff_counts.sql

and sends both tables to the owner. If 0136 has already run on that
database, the file says so and counts nothing.

**Nothing is filled in at signing.** In 0136, section "1. THE OWNER'S
MAXIMUMS" holds the 24 rows `( 1, 0, 0),` to `(21, 0, 0),` and `(22, 0, null),`
to `(24, 0, null)` (lines 22-24 count facilities). DevOps may run the counts
file against production before signing to see that lines 1-24 are 0 at real
facilities; if any is not, 0136 would stop, and the owner decides first. A
changed number changes the file and needs a new signature. An ehr-api test
checks the 24 rows' shape and that 0136's count block is the counts file's
block, character for character.

**What happens at apply.** Before changing anything, 0136 runs the same count
block (the same text as the counts file) and prints each line as a NOTICE
`0136 count n: ...: N at real facilities (M staff logins), S at the sealed QA
and demo tenants; the owner's maximum: ...`, in the release's dry-run and apply
logs. Then, for lines 1-24, if a number at real facilities (or its staff
logins) is above the owner's 0, 0136 stops with error 55000 "0136 stopped,
nothing was changed: real staff would be affected, and the owner approved
0136 only while none are active (Q113 A): line N (...) is now ..., more than
the owner's 0 (0)". The release's dry run runs
first, so the stop shows there and the apply never starts; the release stops
before starting new service images. The sealed tenants and lines 25-26
(requests and readings, which change by the hour) are printed, not compared.
A fresh database (tests, rehearsals) has only the sealed tenants' fictional
staff, so 0136 applies there; in production it applies while no real staff
would be affected.

### Undo

`docs/rollback/0136_rollback.sql` (not in the ledger) gives doctors,
laboratory staff and administrators back exactly what they could do before
0136: it puts back the twelve removed rows and adds `ocr.job.start` for
doctors and laboratory staff (from this release on, starting a reading needs
it). It leaves the three codes, the nurse's and clinician's `ocr.job.start`
and the six front-desk rows (the desk keeps scanning with its own uploads
only; the file shows the delete that would take those back too). It can run
twice safely. It becomes a migration (next free number, ledger entry, owner
signature) only if needed.

Screen change (Akos frontend branch): show the scan steps (upload, "Extract
with OCR", the job list) and vitals to the front desk, with the document and
reading lists showing its own uploads only (`ehr.document.read-own`,
`ocr.job.read-own`) and no extracted text, checking or publishing; show "start
reading" only to staff holding `ocr.job.start` (front desk, nurses,
clinicians; from 0150, Q141 B, doctors too), and keep doctors' "check reading" and "confirm patient" (they
hold `ocr.job.write` and `ocr.validation.write`); hide the Laboratory and
Pharmacy department pages (work list, results, prescriptions) from doctors
and administrators; hide Outreach from doctors; hide visits and the Migrate
desk from laboratory staff. Screens already follow the permissions list in the
session, so most of this happens by itself.

## 0147. Q137 B: two narrow roles for exactly the staff 0136 counted (migration 0147; not live until signed)

Owner decision, verbatim (coordinator, 13:30 UTC 23 November 2026, on
hid-system#258): "Q137 B: the restore gives access back only to the 9 admins
and 1 doctor the guard counted, through narrow roles. Q103 A and Q111 A hold
for everyone else." The stop at 0, 0 and 0 as well as 9, 1 and 1 is the
amendment on #258, for the owner to confirm at signing.

| Role code | Label | Permissions | Given to |
| --- | --- | --- | --- |
| `work_list_reader` | Lab and pharmacy work lists | `lab.work-item.read`, `pharmacy.work-item.read` | each administrator (0136's lines 19/20) and doctor (lines 13/14) 0136 counted |
| `reading_starter` | Start a paper reading | `ocr.job.start` | the doctor of 0136's line 21 |

- **Who:** active memberships at real facilities (not the sealed demo or QA
  tenants) holding `admin` or `doctor` through an assignment granted before
  0136 was applied and still not revoked, whom 0136's own rules count today:
  no other role they hold gives the work list (or, for the reading, they
  could start one before 0136 and cannot now). A membership in both work-list
  counts gets one row.
- **The stop:** 0147 applies only at exactly 9, 1 and 1 (administrators and
  doctors for the work lists, doctors for the reading start), or at 0, 0 and
  0 (a database without them: the two roles are created and given to nobody).
  Any other counts: 55000 "0147 stopped, nothing was changed: the counts are
  a, d and r ...", numbers only, nothing applied.
- **Rows:** one `auth.account_roles` row per membership and role (grant
  reason "Owner decision Q137 B (23 November 2026): access 0136 removed",
  `granted_by` null) and one `identity.facility-staff.role-add` audit row each
  (system actor; the facility and the membership only, with the role codes
  before and after). No other role's row changes and no policy or grant
  changes, so `runtime-grants.sql` is unchanged. One function is replaced:
  SX-4's change (`identity.staff_role_change_apply`, see "SX-4 after 0147").
- **What the members see:** from their next request, the counted
  administrators and doctor pass `GET /lab/work-items`, `GET
  /lab/work-items/:id`, `GET /pharmacy/work-items` and `GET
  /pharmacy/work-items/:id` again, and the doctor `POST /ocr/jobs` and `POST
  /ocr/jobs/:jobId/retry` (with the `ocr.job.write` doctors kept). Their sites
  do not change: a doctor stays on ehr. and migrate. (Q97). Everyone else is
  as 0136 left them.
- **Not a staff role:** the codes are never offered for invitation, never
  granted at support's review and never added or removed through SX-4
  (`STAFF_ROLES` and 0139's lists stay the five hospital roles; requests
  naming them answer 400 `VALIDATION_FAILED`). A staff profile (the Staff
  page's `members[].roles`, support's staff view) lists them, and the
  website shows the labels above. Neither ever becomes the membership's own
  role columns, which the session's `roles` list; the session's
  `permissions` include their codes.
- **SX-4 after 0147.** 0147 replaces SX-4's change function as 0139 replaced
  the openers: pinned to Release B's body, only lines marked `0147 (Q137 B)`
  added (its post-check proves that taking them out gives Release B's body
  back), owner, grants, comment and settings kept. With it:
  - what SX-4 counts and checks leaves the two narrow roles out: "already
    held" and "not held", the last role (409 `FACILITY_STAFF_LAST_ROLE`), and
    the role that `membership_role` and `app_role` move to after a remove
    (409 `FACILITY_STAFF_ROLE_COLUMN_CONFLICT` when none can) are among the
    other roles only. So removing `doctor` from the counted doctor who holds
    no other staff role is refused as the last role: end the membership
    instead;
  - naming either narrow role is refused in the database too (400
    `STAFF_INVITATION_INVALID`), besides the DTOs' 400 `VALIDATION_FAILED`;
  - removing `doctor` also revokes that membership's `reading_starter`, and
    its `work_list_reader` unless it still holds `admin` (an administrator
    who loses `doctor` keeps the work lists): revoked with `doctor`, by the
    caller, with the remove's reason, and one
    `identity.facility-staff.role-remove` audit row each (the administrator
    as the staff actor, support as the system actor; the membership, the
    narrow role, the role codes before and after, `cause` `role-removed`,
    `removedRole` `doctor`). Adding `doctor` back does not give them back;
  - `roles` in SX-4's answer (and `previousRoles` and `roles` in its audit
    rows) still lists every active role, the narrow ones too, as SX-4's
    "Answers" says; after a remove of `doctor` it no longer lists the ones
    revoked with it.
  Nothing else in SX-4 changes. Administrators are not otherwise affected
  (SX-4 never removes `admin`).
- **Ending:** the rows end with the membership, as every role does, or with
  `doctor` as above. SX-4 cannot add or remove them by name.
  - Two of 0086's commands also end them: the facility administrator's
    "Change role", which counts every role held, and support's self-service
    administrator role (S12), which compares only the latest role granted
    other than `org_admin` (a narrow role after 0147). For a counted member
    "Change role" revokes
    every role held, and S12 every role but `org_admin`, the narrow roles with
    them, and each grants the requested role again. Access is never widened.
    But the same role and licence no longer answer "unchanged": S12 then makes
    the change, so it also signs the member out (as every S12 grant does),
    and its audit row names the latest narrow role as `previousRole`. Leaving
    them out there is a follow-up.
- **Undo:** mark both roles inactive (`auth.roles.active = false`); every
  member is back where 0136 left them from their next request.

## 0150. Q141 B: every doctor starts paper readings again (migration 0150; not live until signed)

Owner decision, verbatim (24 November 2026): "Q141 B and add front-desk or
nurse login". 0150 is the "Q141 B" part only. It reverses one part of
Q111 A as 0136 applied it: 0136 did not give doctors the new code
`ocr.job.start` (its C4), so since Release A a doctor checks readings and
confirms their patient but cannot start or retry one. 0136's line 21 counted
1 such doctor at real facilities, whom 0147 (Q137 B) gave the narrow role
`reading_starter`. Q141 B gives the code back to the `doctor` role itself.

| Role code | Before 0150 | After 0150 |
| --- | --- | --- |
| `doctor` | `ocr.job.write`, `ocr.job.read`, `ocr.validation.write`, `ocr.patient.confirm`, `ocr.publication.write`; no `ocr.job.start` | the same, plus `ocr.job.start` |

- **Who:** every doctor, at every facility (the sealed demo and QA tenants'
  fictional doctors too), from the doctor's next request; nobody is signed
  out. Every file and reading still needs the patient's access (a consent
  grant, or records processing), as for anyone else.
- **What the doctors see:** `POST /ocr/jobs` and `POST /ocr/jobs/:jobId/retry`
  (which ask for `ocr.job.write` and `ocr.job.start`, unchanged since 0136)
  answer as for a nurse instead of 403, and the session's `permissions` list
  `ocr.job.start`. The websites already offer starting and retrying a reading
  to anyone holding `ocr.job.write` (the EHR's scanned-record workspace, the
  OCR app), so for doctors those actions, which answered 403 since Release A,
  work again. No route, answer shape, website or service image changes.
- **Unchanged:** everything else 0136 left doctors (no Outreach code, neither
  work list; they keep `lab.work-item.accept`, the order reads and the OCR
  checking codes); every other role's rows; 0147's two narrow roles, their
  rows and their assignments (the counted doctor holds the code through both
  roles, which changes nothing; SX-4 still revokes `reading_starter` with
  `doctor`). No function, policy or grant changes, so `runtime-grants.sql` is
  unchanged.
- **Rows:** one `auth.role_permissions` row (`doctor`, `ocr.job.start`) and
  one audit row: system actor, `auth.role-permission.add`, resource
  `role-permission` `doctor/ocr.job.start`, reason "Owner decision Q141 B (24
  November 2026): every doctor starts paper readings again", no account,
  membership, facility or patient.
- **Safety:** locks first, NOWAIT (SHARE ROW EXCLUSIVE on
  `auth.role_permissions`, ROW EXCLUSIVE on `audit.events`, ROW SHARE on the
  tables the two rows' foreign keys reference), retried for about 5 seconds,
  or refused at once inside the runner's dry run when an earlier file holds
  locks; both busy refusals are 55P03 starting `0150: `, which the dry run
  retries (#306). Preconditions (55000, nothing applied): 0001-0149 applied;
  the doctor's 35 codes exactly as Release C leaves them (md5-pinned);
  `ocr.job.start` held by exactly `clinician`, `nurse`, `reading_starter` and
  `receptionist`; `auth.membership_has_permission` as Release C leaves it
  (md5-pinned). A second run answers `0150: already applied`. Post-checks:
  the doctor's codes are the pinned ones plus `ocr.job.start`, no other row
  changed, one audit row.
- **Undo:** take the one row back out of `auth.role_permissions` (a
  migration only if the owner signs it); doctors are then back where 0136 and
  0147 left them from their next request.
- **Not in 0150:** the front-desk and nurse logins at QA Hospital (the second
  half of the owner's message) are a separate change.

## ORD-2. This facility's own pharmacy and lab work; prescriptions sent to the hospital's own pharmacy (Akos Release A, migration 0133)

Owner decisions of 18 November 2026: activated prescriptions go
automatically to the hospital's own pharmacy (YES); pharmacy and lab staff
get their own facility's work items only, never the chart. Needs 0001-0127;
in Release A, 0128-0132 run before it and none of them creates, replaces or
alters a function it replaces or relies on, a table it locks or gives a
policy, or a column it reads (0133's header). It fixes finding F2 of the plan:
before 0133 a pharmacist or lab scientist without a personal consent grant
saw "To dispense 0" and a card with no name for their own facility's work.

### Who works on this facility's own work

A member works on this facility's own pharmacy (or lab) work items, those
with no order route from another facility, when all hold: direct care (an
emergency session keeps break-glass and does not use this rule); the item is
at the session's facility; the member holds there `pharmacy.work-item.read`
and `pharmacy.order-route.receive` (or `lab.work-item.read` and
`lab.order-route.receive`), which today means the pharmacist and lab roles
only, so doctors, nurses, clinicians, receptionists and admins gain nothing;
the patient is active; and no deny directive of the patient covers the
member. It gives the work item, its patient card (name, sex, date of birth,
last 4 of the Health ID), its events, accessions, specimens, executions,
results, dispensings and reversals at that facility, never the chart: no
EHR table, no version snapshot, none of the patient's imported Lab or
Pharmacy evidence (OCR-imported outside records, which keep needing the
member's consent), and the 0125 prescription details still need the
member's consent. It is decided item by item: a row of the work chain is
given only when it belongs to an own work item (no order route) of that
patient at that facility, so the rows of another facility's order (a
route-backed item) stay as that route allows, even for the same patient.
It gives reads of the work item and reads and writes of its chain; accepting
a new item into the pharmacy or the lab still needs the member's consent
(own prescriptions arrive by the automatic send below). Every read and write
is audited as before, with `basis: 'own-work'` unless the member holds its
own consent grant for that action (then the row is a consent row, as
before).

The database keeps an owner-only list of the patients with own work at each
facility, one list for pharmacy work and one for lab work (owner's Q122 A,
19 November). A patient is listed with each own item of that kind there (one
row per item) and stays listed. The rule answers only for a listed patient,
and the lab and pharmacy runtimes can each ask only about their own kind, so
outside the list a runtime's own SQL learns nothing about a patient through
the own-work test.

### Only the new images (owner's Q120 B, 19 November)

The rule above answers only a staff session whose transaction sets
`app.own_facility_work` to `'0133'`. The new lab-api, pharmacy-api and
ehr-api images set it in every staff transaction (always; it is not a
setting anyone configures). In ehr-api it is used only by the order-route
send and the route's `resendAllowed`, which then follow the rule for
sending to an outside pharmacy below (owner's Q121 A). ehr-api's runtime
holds no grant on a pharmacy or lab table, so in a pharmacist's or lab
scientist's ehr-api session the value reaches only reads the database
owner runs: the readers of prescriptions in 0133's header (D5), among them
`ehr.order_belongs_to`, which the route readers
`ehr.list_order_routes_for_order` and `ehr.order_route_summaries` call; and
the reads of the lab and pharmacy work items inside `ehr.send_order_route`
and `ehr.order_route_resend_allowed`. Nothing new is exposed. Each of those
reads comes after the session's own consent test (read consent in the route
readers, write consent and `ehr.order-route.send` in the send) or the own
pharmacy send's prescription write permission and prescriber test, and the
session reads what passes them without the value too. A membership that
holds both a doctor's and a pharmacist's role learns at most that a source
prescription exists whose own pharmacy item it already reads in
pharmacy-api (0133 D5). Today's images never set it, so
on a database with 0133 they list, read, write and record exactly what they
do without 0133: their pharmacy and lab staff still need a consent grant,
and the patient cards and audit rows stay as 0124 gives them. Each image can
be rolled back alone after 0133. It then works as it did before 0133 until
it is deployed again, with the exceptions below. A session that sets the
value still needs everything the rule asks; the value only narrows. The
withdrawal below is the database's and does not depend on it. Nor does the
refusal to dispense an item sent elsewhere.

The automatic send below is the new ehr-api's and does not wait for the new
pharmacy-api. While today's pharmacy-api serves (a rollback of it alone, or
a rollout in which the new ehr-api serves first), a prescription sent that
way is answered as sent. It reaches the pharmacists only through a consent
grant, as any prescription did before 0133.

Sending to an outside pharmacy (below) is the new ehr-api's too. While
today's pharmacy-api serves, an own item the new ehr-api sent to an outside
pharmacy, however the pharmacy got it (the automatic send, or a
pharmacist's acceptance, including items accepted before 0133):
- stays on today's list as open work, unmarked, at the top for good;
- is answered by today's `GET /pharmacy/work-items/:id` without `withdrawn`
  or `withdrawnReason`, so the screen still offers Dispense;
- answers Dispense with 409 `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` ("This
  prescription can no longer be dispensed here"): the database refuses it
  for every image;
- is answered `received` by its progress (ORD-3), so the prescriber sees
  "received" next to the route to the outside pharmacy.

pharmacy-api therefore goes out with or before ehr-api.

After a rollback of ehr-api alone, today's ehr-api does not set the value.
Its order-route send answers `ORDER_ROUTE_ORDER_IN_WORK`, and the route's
`resendAllowed` is `false`, for any prescription with a pharmacy work item
here, sent elsewhere or not, as without 0133. So a prescription whose item
here was sent elsewhere, and whose route was then declined, lapsed or
withdrawn, can be sent nowhere until the new ehr-api is back. Today's
ehr-api sends no `X-HID-Own-Progress` header, so the new pharmacy-api
answers it only the progress statuses it knows (ORD-3).

For every image: the patient list above holds one row per own item, so two
own items of one patient written at the same moment never wait for each
other on it.

### Pharmacy API and Lab API changes (no new route)

- `GET /pharmacy/work-items`, `GET /lab/work-items`: the facility's own items
  appear for its pharmacy or lab staff. Every own item listed is recorded in
  one audit row per patient (`pharmacy.work-item.list` or
  `lab.work-item.list`, the work item ids only, as 0124's rows), whether or
  not 0124's patient card is shown, with `basis: 'consent'` or
  `basis: 'own-work'` as the database gives it for that member. If the basis
  cannot be read the list fails (no answer without its audit) rather than
  record one it could not read. Without 0133 the list records as 0124 did.
- Every command on an own work item or its chain (pharmacy: read, dispense,
  reverse; lab: read, accession, specimen, execution, result) is allowed on
  the own-work basis without asking Identity; else Identity's consent decides
  as before (403 as before). Audit details gain `basis: 'own-work'`, except
  for a member who holds its own consent grant for that action: the database
  answers the basis with the access (as the list's reader does), and that
  member's rows stay consent rows (no `basis`, as before), so the list and
  the commands record the same basis for the same member and action. A
  grant for reads only covers the list and the reads: that member's list
  and read rows are consent rows, and its dispensings, reversals and other
  writes carry `basis: 'own-work'` (a write grant covers reads too, not the
  other way round).
- `GET /lab/executions/:executionId` and
  `GET /lab/specimens/:specimenId/executions`, which answer result values
  and every revision, now write one audit row naming the patient in the
  read's transaction (`lab.execution.read`, resource `lab-execution`, with
  the accession, specimen, result id and versions returned;
  `lab.execution.list`, resource `lab-specimen`, with the executions, result
  ids and versions returned), with the basis as above (`own-work`, or the
  order route's `order-route` and `orderRouteId`), whatever the basis. Before
  0133 these reads were recorded only by the request row, which names no
  patient; the patient's access log already lists both actions as views.
- An own pharmacy item that was withdrawn before it was dispensed carries
  `"withdrawn": true` and `"withdrawnReason"`:
  - `"changed"`: its automatic send was withdrawn. The prescription was put
    on hold, cancelled, entered in error, edited or resumed after it was
    sent, by the prescriber or anyone else who may change it. Dispensing it
    answers 409 `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` "This prescription
    can no longer be dispensed here" (0101, unchanged).
  - `"sent_elsewhere"`: the prescription was sent to another facility's
    pharmacy before it was dispensed (owner's Q121 A, below). Dispensing it
    answers 409 `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` "This prescription
    was sent to another pharmacy, so it can no longer be dispensed here",
    with the problem member `"withdrawnReason": "sent_elsewhere"`.

  An item already dispensed never carries either. From Q132 A
  (Release B, 0148) a dispensed item whose prescription changed afterwards
  carries `changedAfterDispensing` instead. `GET /pharmacy/work-items`
  leaves out an item sent elsewhere: it is the outside pharmacy's work now.
  It lists a `changed` item, marked, with the done work (newest first),
  never in the open work at the top, because it can never be dispensed; as
  done work, it is listed only while received within the list's 90 days
  (Q123 A, "Work list order"). `GET /pharmacy/work-items/:id` answers both,
  marked. Without 0133's reader
  (42883) the list answers as before.

### EHR API: `pharmacyHandoff`

Activating a draft prescription (`PATCH .../prescriptions/:prescriptionId`
with `status: "active"`), or creating one as active, sends it to this
hospital's own pharmacy in the same transaction and the answer gains:

```json
{ "pharmacyHandoff": { "status": "sent", "message": "Sent to this hospital's pharmacy." } }
```

| status | reason | message |
|---|---|---|
| `sent` | | Sent to this hospital's pharmacy. / This hospital's pharmacy already has this prescription. |
| `pending` | | Not sent to the pharmacy yet. Use Send to pharmacy to try again. |
| `not_sent` | `no_pharmacy` | Not sent: nobody at this facility works on pharmacy orders on Health ID. |
| `not_sent` | `routed` | Not sent: this prescription has been sent to another pharmacy. |
| `not_sent` | `not_prescriber` | Not sent: only the person who wrote this prescription can send it to the pharmacy. |
| `not_sent` | `changed` | Not sent: this prescription changed. Reload it and try again. (It is not at the version sent, no longer active, or not found.) |
| `not_sent` | `superseded` | Not sent: this hospital's pharmacy has an earlier version of this prescription, which it can no longer dispense. (It was edited or resumed after it was sent, before it was dispensed; reloading cannot change this.) |
| `not_sent` | `not_allowed` | Not sent: your role at this facility does not allow sending prescriptions to the pharmacy. |
| `not_sent` | `unavailable` | Not sent: the pharmacy could not be reached. Use Send to pharmacy to try again. |

Only the prescriber's own activation sends. The pharmacy work item is
accepted by the prescriber (never recorded as a pharmacist's acceptance) with
the fixed reason "Sent automatically when the prescription was activated", and
Pharmacy's `PharmacyWorkItemCreated` event carries the same payload as
pharmacy-api's own acceptance (`workItemId`, `sourceEhrPrescriptionId`,
`sourceEhrPrescriptionVersion`, `status: "accepted"`). A
failed send never undoes the activation. Once sent, the prescription is in
this hospital's pharmacy. Until that pharmacy dispenses it, it can still be
sent to another facility's pharmacy, which withdraws it here (below). After
a dispensing, reversed or not, the order-route send answers
`ORDER_ROUTE_ORDER_IN_WORK`. After a send elsewhere, "Send to pharmacy"
answers the `routed` row, also once that route has ended. Without 0133 in the database the
answer has no `pharmacyHandoff`. `not_allowed` is the database refusing the
session (every prescription route is direct care, so it is the membership:
it no longer holds `ehr.prescription.write` here); trying again cannot help.
A replay of a create as active (the same Idempotency-Key) answers the
prescription as it is now with its `pharmacyHandoff` as the send stands now
(it asks the send again, which sends once: a pending send is tried again); a
create as a draft answers none. Resuming after a hold does not send again (the
pharmacy keeps one own item per prescription). Putting a sent prescription on
hold, cancelling it or entering it in error marks the send withdrawn, and so
does editing it while it stays active (frequency, instructions, end date) or
resuming it: the pharmacy item keeps the version that was sent, which 0101 no
longer dispenses, and "Send to pharmacy" then answers the "earlier version"
row above (reason `superseded`), never "already has"; the edit's or the
resume's own answer (the `PATCH`, still active) carries that row as its
`pharmacyHandoff`, and the prescription's `ownProgress` (ORD-3) answers
`withdrawn` (what follows is S3 below); a hold, a cancellation or an entry
in error answers no `pharmacyHandoff`. Completing a prescription marks
nothing. Once the pharmacy has dispensed the item, a later change is
recorded on the send but reported nowhere: what was sent was dispensed and
nothing is left to dispense, so the `PATCH` answers no `pharmacyHandoff` and
records no `pharmacySendWithdrawn`, "Send to pharmacy" and a replay of the
create as active answer "already has" (`sent`), never the "earlier version"
row, `ownProgress` stays `dispensed` (or `dispensing_reversed`), and the
pharmacy's list does not mark the item withdrawn. From Q132 A
(Release B, 0148) the pharmacy's list and read show it on the item as
`changedAfterDispensing`; the prescriber's side stays as here. The database
marks it on
the change itself (a trigger on the prescription), so a change made by any
ehr-api image (an older one during a rolling deploy or after a rollback
included) marks it too; undoing 0133 by hand must drop that trigger, and the
functions that read the sends table, before the table (the order is in
0133's header), or every later change of a prescription's status or version
fails, and so does the pharmacy's list.
Whether the pharmacy item should follow the new version instead is open for
the owner (review S3 of 18 November). The audit row of the create, the
update and the send records `pharmacyHandoff` (the status) and
`pharmacyHandoffReason` (the reason code), never the message, and the
update's `pharmacySendWithdrawn: true` when the prescription's send stands
withdrawn after the change and its item has not been dispensed. An item sent
elsewhere is not this pharmacy's any more, so a later change records no
`pharmacySendWithdrawn` and answers no `superseded` row.

`GET .../encounters/:encounterId/prescriptions` and
`GET .../prescriptions/:prescriptionId`: each prescription also carries
`ownPharmacyStaffed` (0133): `true` when somebody at this facility works on
pharmacy items on Health ID (an active member holding
`pharmacy.work-item.read` and `pharmacy.order-route.receive` here, the
send's `no_pharmacy` test), `false` when nobody does. It is absent on a
database without 0133 and when it cannot be read (the read never fails
because of it). It names no patient and writes nothing. The test asks the
full permission check only of the members holding a role here that grants
those permissions, so its cost follows the facility's pharmacy staff, not
the number of its members.

### Sending to an outside pharmacy before dispensing (owner's Q121 A, 19 November)

Until this hospital's own pharmacy has dispensed a prescription it holds,
the prescription can still be sent to an outside pharmacy. It does not
matter how the pharmacy got it: by the automatic send or by a pharmacist's
acceptance. The send is the order-route send
(`POST .../prescriptions/:prescriptionId/order-routes`), and who may send is
today's order-route rule: `ehr.order-route.send`, the prescription write
permission and write consent at the facility. The send withdraws this
hospital's item in the same transaction ("sent elsewhere"):
- `GET /pharmacy/work-items` no longer lists the item.
  `GET /pharmacy/work-items/:id` still answers it, with `"withdrawn": true`
  and `"withdrawnReason": "sent_elsewhere"`. Dispensing it answers 409
  `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` (above).
- A prescription has one item of this hospital's own and at most one
  route-backed item. Once it is sent elsewhere, only the route-backed item
  can be dispensed.
- The database allows dispensing at one of the two pharmacies only,
  whichever image asks (with ORD-12, 0154, the hospital's own item may take
  refills after its first fill; a route-backed item takes one fill). It
  refuses to dispense an item sent elsewhere with 23514
  `PRESCRIPTION_SOURCE_NOT_DISPENSABLE`, DETAIL `sent_elsewhere`.
- The item stays withdrawn whatever happens to the route. If the outside
  pharmacy declines it, the route lapses, or the clinician or the patient
  withdraws it, the prescription does not come back to this hospital's
  pharmacy: "Send to pharmacy" answers the `routed` row. It can be sent to
  another outside pharmacy under the usual resend rule (`resendAllowed`),
  or the prescriber writes a new prescription.
- The prescriber sees where it went in the prescription's `orderRoute`, and
  its `ownProgress.status` reads `sent_elsewhere` (ORD-3). The send's answer
  and its audit row are unchanged.
- After a dispensing here, reversed or not, the send answers 409
  `ORDER_ROUTE_ORDER_IN_WORK` ("This order is already being worked on"), as
  before. So does a send after a route an outside pharmacy accepted has
  ended without being completed; while that route stands, or once it is
  completed, the send answers 409 `ORDER_ROUTE_ALREADY_SENT`, as before.
- A "Send to pharmacy" and a send to an outside pharmacy for the same
  prescription that overlap (the outside send's snapshot predates the
  other's commit, for example while it waits for the patient's allergy lock)
  can leave the route sent next to a live item here. "Send to pharmacy", a
  create as active and Activate run READ COMMITTED, so that the allergy
  check (0117) reads the allergies after its lock: a SERIALIZABLE
  transaction would read from the snapshot of its first statement and miss
  an allergy recorded after it. In that race the database refuses the
  outside pharmacy's acceptance: the route is withdrawn with
  `order_in_work`. The prescription is never dispensed twice and stays with
  this hospital's pharmacy.
- The two take the prescription's lock and the patient's allergy lock in
  opposite orders, so they can also deadlock. PostgreSQL then cancels one
  (40P01): a cancelled send to an outside pharmacy is run again, and a
  cancelled "Send to pharmacy" answers an error and can be sent again.
- Only the new ehr-api sends this way (above). Today's ehr-api answers
  `ORDER_ROUTE_ORDER_IN_WORK` for any prescription with a pharmacy work item
  here.
- Lab requests are unchanged: a lab request this hospital's laboratory holds
  still answers `ORDER_ROUTE_ORDER_IN_WORK`. Splitting one prescription
  across several pharmacies is not built.

Screen change (Akos frontend branch): on the pharmacy item's own page, show
`withdrawnReason` `sent_elsewhere` as "Sent to another pharmacy by the
prescribing team", with Dispense disabled.

### `POST /api/v1/ehr/patients/:patientId/encounters/:encounterId/prescriptions/:prescriptionId/own-pharmacy-send`

"Send to pharmacy" for the prescriber: sends their active prescription, or
tries a pending send again. Permission `ehr.prescription.write`. No
Idempotency-Key (sending twice sends once).

```json
{ "expectedRowVersion": 2, "allergyAcknowledgement": { "warningToken": "...", "reason": "..." } }
```

`allergyAcknowledgement` only after the allergy warning, as on the pharmacy
hand-off (0117). Answer `200 { "pharmacyHandoff": { ... } }` as above.
Errors: 412 `PRESCRIPTION_VERSION_CONFLICT`, 409 `PRESCRIPTION_NOT_ELIGIBLE`
(not active), 409 `PRESCRIPTION_ROUTED`, 409 `ALLERGY_ACKNOWLEDGEMENT_REQUIRED`,
503 `OWN_PHARMACY_SEND_UNAVAILABLE` (no 0133 yet), 403 `CONSENT_REQUIRED`, and
as every prescription command 404 `CLINICAL_RESOURCE_NOT_FOUND` and 409
`VISIT_ENTERED_IN_ERROR`. Audit action `ehr.prescription.own-pharmacy-send`
(details: `expectedPrescriptionVersion`, `prescriptionVersion`, the allergy
acknowledgement's flags and counts when one was stored for the `handoff`
stage, `pharmacyHandoff`, `pharmacyHandoffReason`).

Screen change (Akos frontend branch): after Activate, an edit or a resume,
show `pharmacyHandoff.message`; show "Send to pharmacy" when it is `pending`
or `not_sent` with reason `unavailable`, never for any other reason
(`changed`: reload first; `superseded`, `no_pharmacy`, `routed`,
`not_prescriber`, `not_allowed`: trying again cannot help). The send state is
not kept on the prescription and nothing retries a pending send by itself,
so the prescription list and page also show "Send to pharmacy" on a
prescription when all hold: it is active; the signed-in member wrote it
(`createdBy` and `createdByMembershipId` are theirs) and holds
`ehr.prescription.write` here (the session's permissions); no order route is
in force (`orderRoute`); its `ownProgress.status` is `not_received`; and
`ownPharmacyStaffed` is `true` (absent or `false`: never, so a facility with
nobody on pharmacy work is never offered a send that answers `no_pharmacy`).
That covers a send that failed or is pending, the prescriber's own
prescription a colleague activated (that colleague's answer was
`not_prescriber`), and one written before the hospital had pharmacy staff;
the answer then says which. After any answer but `pending` or `unavailable`
(`sent`: the pharmacy has it now, and the reloaded prescription's
`ownProgress` says so; `not_allowed`, when the member's role changed since
sign-in; and the others above), the page does not offer it again for that
prescription until it is reloaded, as after Activate. On the pharmacy list,
show a withdrawn item (`withdrawnReason` `changed`) as "Changed or stopped by
the prescribing team" (the prescriber or a colleague put it on hold,
cancelled, corrected, edited or resumed it) with Dispense disabled.

Runtime proof: `services/ehr-api/scripts/verify-own-facility-work-runtime.mjs`
(run by the TUF staging rehearsal, as `own_facility_work_runtime`) boots
Identity, EHR, Lab and Pharmacy from their own code as their exact runtime
roles: a doctor's active prescription and an activated draft are sent by
themselves; a pharmacist and a lab scientist the patient never approved list,
read, dispense and accession the hospital's own work, each row naming the
patient with `basis: own-work` (the execution reads included); a hold marks
the item withdrawn (`withdrawnReason: changed`) and Dispense answers 409; an
edit answers the "earlier version" row (`superseded`) and `ownProgress`
reads `withdrawn`; the withdrawn items are listed with the done work, after
a new open item; an edit
after the dispensing answers no `pharmacyHandoff`, "Send to pharmacy" then
answers "already has", and the item stays unmarked (`ownProgress` stays
`dispensed`); on a database with 0148 the pharmacy's list and read show
that edit as `changedAfterDispensing` (Q132 A's runtime proof); the list
carries `ownPharmacyStaffed: true`; the lab runtime,
asking the database directly, gets `false` for a patient with no own lab
work there and is refused (42501) the pharmacy question; neither member
reads the chart, each probed with a chart read its role permits (the
encounter for both, prescriptions for the pharmacist, the lab request for
the lab scientist), so the answer, 403 `CONSENT_REQUIRED`, is the patient's
consent and not a missing permission; the patient's access log shows both.
`verify-own-work-patient-cards-runtime.mjs` checks the other side of "their
own facility only": the pharmacy's pharmacist and the laboratory's lab
member, who hold the same two permissions at their own facility, list none
of the hospital's own work, cannot read it by id, and are refused when they
name the hospital as their session's facility; once the doctor sends the
hospital's undispensed prescription to the pharmacy, the hospital's
pharmacist no longer lists it, reads it by id as `sent_elsewhere` (audited
with `basis: own-work`), and Dispense answers 409.
`verify-order-routes-runtime.mjs` sends a prescription the hospital's
pharmacy holds to the outside pharmacy (201): the hospital's list no longer
shows it, its item reads `withdrawnReason: sent_elsewhere`, Dispense answers
409, the outside pharmacy accepts and dispenses it (two items, one
dispensing), and `ownProgress` reads `sent_elsewhere`; a second one, sent
and then declined, keeps `resendAllowed` and "Send to pharmacy" answers
`routed`; after the hospital's dispensing, a send answers
`ORDER_ROUTE_ORDER_IN_WORK`. The prescription details verifier follows
0133's rules where it meets them (the automatic send, own work listed on
the own-work basis) and adds no negative case of its own; the database suite
(`own-facility-pharmacy-lab-work`) holds the full set (another facility's
staff, at their facility and claiming this one, through every reader: the
items, cards, events, dispensings, reversals and the Lab chain, the list's
states and bases and the access checks; other roles, deny directives,
emergency sessions, inactive patients, route-backed items, the imported
evidence).

## ORD-4. The pharmacist accepts a prescription before dispensing (Release B, migration 0144, not live until signed)

Owner decision Q125 B of 19 November 2026: the pharmacy "Accepted" step is
wanted (Akos items N-1 and the pharmacy part of N-8). Built in #<PR, to
come> on Release A (0001-0137, staging `70f92be9`) and Q123 A (#298).
Migration 0144 needs 0001-0137 and checks that in its section 0. Its number
is provisional: Release B's other items hold 0138-0146, and numbers are
given in merge order at the Release B cut-off. Nothing in this section is
live until the owner signs Release B's declaration; until then the screens
follow the "Before this ships" note of the planned contract's ORD-4 section
([EHR_PLANNED_CONTRACT.md](EHR_PLANNED_CONTRACT.md)), whose text is
corrected to match this build.

Since 0133 a prescription the prescriber activates goes to this hospital's
own pharmacy by itself, and its work item records the prescriber as the one
who accepted it (ORD-2). So the item's `status: "accepted"` and `acceptedAt`
mean only that the pharmacy has it. ORD-4 records a pharmacist taking it
on, and the prescriber sees "Accepted" between "Sent to pharmacy" and
"Dispensed".

### The steps

Work item answers gain `pharmacyStep` and `pharmacistAcceptance` (when they
are absent: "Work item answers" below):

| `pharmacyStep` | Meaning | The prescriber's `ownProgress.status` (ORD-3), for an own item that is not withdrawn (below the table) |
| --- | --- | --- |
| `received` | an own item sent to this pharmacy automatically (0133), not accepted by a pharmacist, not dispensed | `received` |
| `accepted` | accepted (below), not dispensed | `accepted` (`received` to an ehr-api that does not send the second progress header) |
| `dispensed` | dispensed | `dispensed` |
| `dispensing_reversed` | dispensed, then the dispensing was reversed | `dispensing_reversed` |

The third column holds only for this hospital's own items, while they are
not withdrawn. An item withdrawn before it was dispensed reads `withdrawn`
or `sent_elsewhere` there, whether its step is `received` or `accepted`
(which status wins: "The prescriber's progress" below). A route-backed item
is always `accepted` here, but it is another facility's prescription: its
prescriber's `ownProgress` reads `not_received`, and its progress is on
`orderRoute`.

`pharmacistAcceptance` is `{ "acceptedAt", "acceptedByMembershipId",
"acceptedWith" }` or `null`. `acceptedWith` says how the item came to be
accepted:

| `acceptedWith` | Which items | Kept in |
| --- | --- | --- |
| `accept` | an own item sent automatically, accepted with the route below | a row of `pharmacy.work_item_acceptances` |
| `dispensing` | an own item sent automatically, accepted by its first dispensing (below) | a row of `pharmacy.work_item_acceptances` |
| `order_route` | a prescription from another facility: its route's Accept (`POST /api/v1/pharmacy/order-routes/:routeId/accept`, 0086) made the work item | the work item's own `accepted_by_membership_id` and `accepted_at` |
| `hand_off` | an own item not sent automatically: a pharmacist brought it in by hand (`POST /api/v1/pharmacy/work-items/accept-ehr-prescription`) | the work item's own `accepted_by_membership_id` and `accepted_at` |

So a route-backed item and a hand-off item are `accepted` from the moment
they are made, and get no row. An own item sent automatically (a `sent` row
of 0133's `pharmacy.own_prescription_sends` names it) is `received` until a
pharmacist accepts it or dispenses it. There is no backfill: an item sent
automatically before 0144 and not dispensed reads `received`; one dispensed
with no acceptance on record (before 0144, or by a Release A pharmacy-api
after it) reads `dispensed` with `pharmacistAcceptance: null`. There is no
"un-accept": a dispensing reversal keeps the acceptance.

`status: "accepted"`, `acceptedAt` and `version` keep their meaning ("the
pharmacy has it", "when it arrived", 1), so no exact-body test of today's
fields changes. `withdrawn` and `withdrawnReason` (ORD-2) stay a separate
flag, on a `received` or an `accepted` item alike: an accepted item put on
hold keeps `pharmacyStep: "accepted"` and its acceptance, and reads
`withdrawn: true`, `withdrawnReason: "changed"`. A hand-off item is never
flagged on a hold, a cancellation, an entry in error or an edit, because
0133 D8 marks automatic sends only; it is flagged only when it is sent to
an outside pharmacy (`sent_elsewhere`, 0133 D14). After a dispensing, a
change shows on every item, a hand-off item included, as Q132 A's
`changedAfterDispensing` (Release B, 0148). The work list's order is
unchanged (Q123 A): an accepted item that is neither dispensed nor withdrawn
stays in the open work at the top.

### `POST /api/v1/pharmacy/work-items/:workItemId/accept`

A pharmacist at the `X-Facility-Id` facility takes the item on. Browser
write (Origin and CSRF checks as for other browser writes). Permission
`pharmacy.work-item.accept` (the pharmacist role only; no role-table
change). The member must be allowed to write the item as for a dispensing:
for this hospital's own work, 0133's own-work basis or the member's own
consent grant; for a prescription from another facility, its order route.
Direct care only. Headers: `X-Facility-Id`, `X-Purpose-Of-Use:
direct-care`, and a required `Idempotency-Key`. The path is a UUID version
4; never a Health ID. Body, exactly:

```json
{ "expectedWorkItemVersion": 1 }
```

A whole number of 1 or more, with no conversion (`"1"` is refused). No typed
reason (FR-1, Q105). The work item's version does not change (an acceptance
is its own row), so dispensings keep binding to version 1.

Answer `201` when this call recorded the acceptance, else `200`:

```json
{
  "workItemId": "uuid",
  "pharmacyStep": "accepted",
  "pharmacistAcceptance": {
    "acceptedAt": "2026-11-20T10:52:00.000Z",
    "acceptedByMembershipId": "uuid",
    "acceptedWith": "accept"
  },
  "alreadyAccepted": false
}
```

On `201`, `pharmacyStep` is `accepted` and `acceptedWith` is `accept`. On
`200` (`alreadyAccepted: true`) the answer is the acceptance on record,
whoever made it and however (`acceptedWith` any of the four), and
`pharmacyStep` is the item's step now (`accepted`, `dispensed` or
`dispensing_reversed`). The same `Idempotency-Key` with the same body, or a
new key, answers that `200` too. The screen shows the name through
`GET /api/v1/identity/facility-staff-names?membershipIds=<id>` (SX-9).

This route's own errors, each message as pharmacy-api sends it (the answers
it shares with every Pharmacy browser write are listed after the table):

| HTTP | `code` | Message | When |
| --- | --- | --- | --- |
| 400 | `BAD_REQUEST` | Validation failed (uuid v 4 is expected) | the path is not a UUID version 4 |
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. | another field, or a version that is not a whole number of 1 or more |
| 400 | `PURPOSE_OF_USE_REQUIRED` | X-Purpose-Of-Use must be direct-care or emergency | |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | Idempotency-Key must contain 16 to 128 URL-safe characters | |
| 403 | `PERMISSION_DENIED` | Required Pharmacy permission is missing | no `pharmacy.work-item.accept` here |
| 403 | `PHARMACY_ACCESS_DENIED` | Pharmacy access is not authorized | no basis to write this item; or 0144's steps reader does not answer this own item for the session, or answers a row that does not read cleanly |
| 403 | `PHARMACY_ACCESS_DENIED` | Break-glass authorization cannot mutate Pharmacy records | an emergency session, whatever the basis (the dispensing's message, reused) |
| 404 | `PHARMACY_WORK_ITEM_NOT_FOUND` | Pharmacy work item was not found | no such item this session can see |
| 409 | `ORDER_ROUTE_CLOSED` | This prescription from another facility is closed: stop work on it | a route-backed item whose route is closed |
| 409 | `IDEMPOTENCY_CONFLICT` | Prescription acceptance conflicts with existing Pharmacy work | this member's key at this facility recorded another request, also one whose acceptance the member can no longer read (step 5 below); the hand-off's message, reused |
| 409 | `PHARMACY_WORK_ITEM_ALREADY_DISPENSED` | A full dispensing is already recorded for this work item; partial dispensing is not supported | dispensed, with no acceptance on record (the dispensing's message, reused) |
| 409 | `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` | This prescription can no longer be dispensed here | withdrawn, with `"withdrawnReason": "changed"`; or refused by the database with no reason, with no `withdrawnReason` |
| 409 | `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` | This prescription was sent to another pharmacy, so it can no longer be dispensed here | sent elsewhere, with `"withdrawnReason": "sent_elsewhere"` |
| 412 | `PHARMACY_WORK_ITEM_VERSION_CONFLICT` | Dispensing must bind to the exact accepted work-item version | the version is not the item's (the dispensing's message, reused) |
| 423 | `CROSS_FACILITY_ORDERS_UNAVAILABLE` | Work on orders from other facilities is paused by Health ID | a route-backed item while work on routes is paused |
| 503 | `ORDER_ROUTE_UNAVAILABLE` | The service could not complete the request. | the order route check answered something unexpected (the code's own text, "The order route could not be checked", is not sent: every 5xx detail is replaced but the one below) |
| 503 | `PHARMACY_ACCEPTANCE_UNAVAILABLE` | Accepting is not available right now. Please try again. | a database without 0144's table (42P01) or reader (42883). The only new code, and the only 5xx whose detail is sent as written |

`withdrawnReason` is a problem member, as on the dispensing's 409 (ORD-2).
The screens branch on the code and `withdrawnReason`, never on the text.

Besides the table, Accept gives the answers every Pharmacy browser write
gives:
- The guard, before the transaction: 401 `AUTHENTICATION_REQUIRED` "Valid
  Identity authentication is required by the Pharmacy service" (no bearer
  token and no cookie); Identity's refusal of the sign-in, the `Origin` or
  the CSRF token, passed on with Identity's status and code; 503
  `IDENTITY_SERVICE_UNAVAILABLE` when Identity cannot be reached; 403
  `FACILITY_ACCESS_DENIED` "Identity did not authorize the actor at this
  facility".
- Identity's consent decision, asked at step 2 below only when neither the
  order route nor 0133's own-work basis allows the write: Identity's refusal
  passed on with its status and code, 503 `IDENTITY_SERVICE_UNAVAILABLE`
  when Identity cannot be reached, or 502 `INVALID_IDENTITY_RESPONSE` when
  its answer is not a well-formed decision for this patient, facility and
  scope.
- Any other failure: 500 `INTERNAL_ERROR`. That includes 0144's steps
  reader failing at step 7 with anything but 42883, and any database
  failure that is none of the answers above. A serialization failure or
  deadlock (40001, 40P01), of the reader or of any other statement, is not
  answered: the whole SERIALIZABLE accept runs again (DatabaseService).

As for `ORDER_ROUTE_UNAVAILABLE`, each 5xx among these is sent with the
detail "The service could not complete the request."; the code says what
failed.

The order of the checks. Before the transaction: the guard (401; Identity's
check of the sign-in, the Origin and the CSRF token; 403
`FACILITY_ACCESS_DENIED`; 403 `PERMISSION_DENIED`), the path and the body
(400), then the purpose and the key (400). Then, in one SERIALIZABLE
transaction, in the order a dispensing uses:
1. The work item, read under row-level security. One this session cannot
   see answers as for a dispensing: 423 or 409 `ORDER_ROUTE_CLOSED` for a
   route-backed item its route hides, else 404.
2. The write: the order route (`allowed`; closed 409, paused 423,
   unexpected 503 `ORDER_ROUTE_UNAVAILABLE`), else 0133's own-work basis,
   else Identity's consent decision; refused 403.
3. Any purpose but direct care: 403 with the break-glass message (0144's
   trigger refuses it too).
4. The version: 412.
5. This member's key, looked up in `pharmacy.work_item_acceptances` by
   facility, account and key: stored for another request, 409
   `IDEMPOTENCY_CONFLICT`. That table also keeps the key of a dispensing
   that accepted an item, so that key sent to Accept answers this 409.
   The lookup reads under row-level security, so it misses an acceptance
   the member can no longer read (that patient's consent grant ended, or
   the patient set a deny directive), which the table's unique key still
   holds: the insert of step 10 meets it (23505). The first time,
   DatabaseService runs the transaction again, because a request with the
   same key may have committed meanwhile, and that run answers it here
   (409) or, for this same request, at step 7 (`200`). When the insert
   meets the key again, the earlier acceptance is another request's (an
   acceptance of this item would already have answered at step 7), and
   the answer is this 409 too, not a 500. Because this step reads the
   table, every accept, a route-backed one included, answers 503 on a
   database without 0144.
6. A route-backed item: `200`, `acceptedWith: "order_route"`, from its work
   item.
7. An own item, through 0144's steps reader (reader missing: 503; no row
   for the session, or one that does not read cleanly: 403; any other
   failure of the reader: 500, except 40001 and 40P01, which run the accept
   again): a stored acceptance answers `200` with it,
   whatever the item's state now (dispensed, reversed, withdrawn); an item
   not sent automatically answers `200`, `acceptedWith: "hand_off"`, from
   its work item.
8. Dispensed with no acceptance on record: 409
   `PHARMACY_WORK_ITEM_ALREADY_DISPENSED`.
9. Withdrawn: 409 `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` with its
   `withdrawnReason`.
10. Otherwise the acceptance (`accepted_with: 'accept'`) and its event are
    written, and the answer is `201`. The database's insert trigger checks
    the item again with its prescription read FOR SHARE (below). Its 23514
    `PRESCRIPTION_SOURCE_NOT_DISPENSABLE` answers 409
    `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE`: DETAIL `changed` or
    `sent_elsewhere` with that `withdrawnReason` and its message, as in
    step 9; DETAIL `not_claimed` (dispensed meanwhile) or none (0101's
    source check: no longer active, or not at the version the pharmacy
    holds, for example completed) with "This prescription can no longer be
    dispensed here" and no `withdrawnReason`.

Steps 6 and 7 write nothing but the audit row. Two accepts at once: the
database keeps one acceptance per work item, so the second is refused
(23505) or cancelled (40001), and DatabaseService runs its transaction
again, which answers `200` `alreadyAccepted: true` with the first one's
acceptance.

Audit: every `200` and `201` writes one row in its transaction,
`pharmacy.work-item.pharmacist-accept`, resource `pharmacy-work-item` (the
work item), naming the patient, with details `outcome` (`accepted` or
`already_accepted`), `acceptedWith`, and the basis always named, as the
work list's rows name it: `basis: 'consent'`, `'own-work'`, or
`'order-route'` with `orderRouteId`. A refusal writes no row of its own
(its transaction is rolled back), as a refused dispensing writes none.

Event: the work item's history gains one `pharmacist_accepted` event
(`event_version` 2) in the acceptance's transaction, for `accept` and
`dispensing` alike: the pharmacist's account and membership as the actor,
the reason "Accepted by the pharmacist". No outbox event and no notice
(ORD-11 notifies only dispensings and reversals).

### Dispensing a `received` item accepts it first

`POST /api/v1/pharmacy/work-items/:workItemId/dispensings` is unchanged for
the caller. After its replay check and before its insert, in its own
transaction and inside a savepoint, it records the acceptance when 0144's
steps reader says the own item was sent automatically, has no acceptance
and is not withdrawn, and the session is in direct care:
`accepted_with: 'dispensing'`, by the dispensing pharmacist, with the
dispensing's `Idempotency-Key` and request digest, and its
`pharmacist_accepted` event. Its `acceptedAt` is a moment before the
dispensing's `dispensedAt` (each takes the clock at its insert). Nothing
else changes:
- A dispensing is never refused because of the acceptance. It skips it
  silently for a route-backed item, a hand-off item, an item already
  accepted, a withdrawn item (the dispensing is then refused as before), a
  database without 0144 (42P01, 42883), and any failure of the reader or of
  the insert (rolled back to the savepoint and logged). A serialization
  failure or deadlock (40001, 40P01) is passed on, and the whole dispensing
  runs again.
- A replayed dispensing answers before this step, so it records no second
  acceptance.
- Its `pharmacy.dispensing.create` audit row gains `acceptedWithDispensing:
  true` only when this dispensing recorded the acceptance.

### Work item answers

`GET /api/v1/pharmacy/work-items`, `GET /api/v1/pharmacy/work-items/:workItemId`
and the replay of `accept-ehr-prescription` gain `pharmacyStep` and
`pharmacistAcceptance`, right after `dispensing`:

```json
{ "pharmacyStep": "received", "pharmacistAcceptance": null }
```

- A route-backed item always carries them (`acceptedWith: "order_route"`,
  from its work item), also on a database without 0144, since they need
  nothing of it.
- An own item carries them only when 0144's steps reader answered it: an
  accepted item with its acceptance; a `received` item, and a dispensed (or
  reversed) one with no acceptance on record, with `null`; a hand-off item with
  `acceptedWith: "hand_off"`.
- They are absent from a Release A pharmacy-api, and for an own item on a
  database without 0144's reader (42883: the list and the read fall back to
  0133's reader in the same savepoint, with no steps), or when the reader
  answers a row that does not read cleanly, or fails (the read then answers
  no `withdrawn` flag either; the list fails on any failure but 42883, as
  with 0133). A step is never guessed.
- The first answer of `accept-ehr-prescription` (a new hand-off item)
  carries neither; its replay carries both.

### The prescriber's progress (ORD-3)

pharmacy-api's `POST /api/v1/pharmacy/work-items/progress` gains the status
`accepted` and the field `acceptedAt`, answered only to a call that carries
both `X-HID-Own-Progress: 0133` and a second header,
`X-HID-Own-Progress-Accepted: ord4`, each value matched exactly. With both,
every item carries `acceptedAt`: when a pharmacist here accepted it, kept
with every later status, or `null`. Without the second header, `accepted` is
answered `received` (times kept) and `acceptedAt` is left out; the second
header without the first changes nothing. Which status wins:
`dispensing_reversed`, `dispensed`, `sent_elsewhere`, `withdrawn`,
`accepted`, `received`. A prescription a pharmacist brought in by hand reads
`accepted`, with `acceptedAt` equal to `receivedAt` (before ORD-4 it read
`received`). The progress query is unchanged: the acceptance comes from the
steps reader, in the statement that already gave the withdrawn flag. ORD-3's
section has the full table. The several-patient form (ORD-3, decision 4)
reads the two headers the same way.

ehr-api sends both headers on the pharmacy call only (always; not a
setting; the lab call is unchanged), knows `accepted`, and parses
`acceptedAt`. `ownProgress` on the prescription list and read, and on the
chart summary's `medications` (EHR-C4), becomes `{ status, receivedAt,
acceptedAt, dispensedAt, reversedAt }`, with `acceptedAt` always present:
`null` when there is none, also from a pharmacy-api that does not send it;
a value that is not a time makes the batch `unknown`, as for the other
times. A route-backed prescription stays `not_received` with
`acceptedAt: null`; its progress is on `orderRoute`.

The second header is why either image may be deployed first. A Release A
pharmacy-api matches `X-HID-Own-Progress` exactly, which stays `0133`, and
ignores the second header, so it never sends `accepted` or `acceptedAt` to
the new ehr-api. A Release A ehr-api sends only the first header, so the new
pharmacy-api answers it `received` and its page never turns `unknown` (it
treats a whole batch as `unknown` when one status is a value it does not
know). This replaces the planned "deploy ehr-api first".

### The database (0144)

- `pharmacy.work_item_acceptances`: `id` (uuid, primary key),
  `work_item_id` (unique: one acceptance per work item), `patient_id`,
  `facility_id`, `accepted_by` (the account, as a dispensing's
  `dispensed_by`), `accepted_by_membership_id`, `accepted_at` (default
  `clock_timestamp()`), `accepted_with` (`accept` or `dispensing`),
  `idempotency_key` (0023's key format), `request_sha256`, `correlation_id`,
  and unique `(facility_id, accepted_by, idempotency_key)`, as every 0023
  command table. No foreign key (0133 D6's pattern: creating it locks
  neither the work items nor the memberships, and the insert trigger checks
  what the keys would). Row-level security enabled and forced. Rows are
  never updated or deleted: `pharmacy_work_item_acceptances_immutable` calls
  0023's `pharmacy.reject_immutable_evidence()` before every UPDATE or
  DELETE (55000 "Pharmacy clinical operational evidence is append-only"),
  and no runtime holds UPDATE or DELETE (42501).
- Four policies, mirroring `pharmacy.dispensings`:
  `pharmacy_work_item_acceptances_read` and
  `pharmacy_work_item_acceptances_insert` ask
  `pharmacy.context_allows(patient_id, facility_id, 'read_records' or
  'write_records')` (the member's own consent, or the order route), and
  `staff_own_work_read` and `staff_own_work_insert` are 0133's own-work
  policies in their exact form for a row anchored on its work item (an own
  item of that patient at that facility). 0133's own-work policies are now
  46.
- The insert trigger `pharmacy_work_item_acceptance_validate` runs
  `pharmacy.validate_work_item_acceptance()` (SECURITY DEFINER, VOLATILE,
  `search_path` `pg_catalog, pg_temp`). It is owned by the owner of
  `pharmacy.validate_dispensing()`: 0133 D5's two `ehr.prescriptions`
  policies name only that role, and without them a pharmacist with no
  consent grant would find no prescription under forced row-level security.
  No role may execute it. In this order it refuses, each with 23514:
  - "Pharmacist acceptance does not match its work item and actor context"
    (no DETAIL): the session is incomplete or its purpose is not
    `direct-care` (an emergency session never accepts, as it never
    dispenses, and neither does any other purpose); the row's facility,
    `accepted_by` or `accepted_by_membership_id` is not the session's, or
    that membership is not that account's at that facility; the work item
    is not found (read as the owner, so under forced row-level security only
    an item the session may read), or its patient or facility is not the
    row's.
  - `PHARMACY_WORK_ITEM_NOT_SENT_AUTOMATICALLY`, DETAIL `order_route` (a
    route-backed item) or `hand_off` (no `sent` row of 0133's sends table
    names the item and its prescription). pharmacy-api never meets it: it
    answers those items from their work item.
  - `PRESCRIPTION_SOURCE_NOT_DISPENSABLE` (0101's message), read after the
    prescription is taken FOR SHARE until commit, as 0101 does for a
    dispensing, and the claim (0133 D14) and the send (D8) after that lock,
    the most specific first: DETAIL `not_claimed` (the claim is dispensed or
    missing), `sent_elsewhere` (the claim was released), `changed` (the send
    was withdrawn), or no DETAIL when 0101's source check fails (not found;
    patient, facility or encounter not the item's; not active; not at the
    version held, for example completed, which D8 does not mark).

  The claim is read, not locked. The acceptance takes the prescription's
  lock as a dispensing does, so the two cannot deadlock on it, and under
  SERIALIZABLE both commit only in an order PostgreSQL can serialize. 0133's
  suite lists the function among the owner-run definer functions that read
  `ehr.prescriptions`, with its proof that it gives a pharmacist nothing
  more.
- `pharmacy.work_item_events` takes `event_type` `pharmacist_accepted` with
  `event_version` 2: its two 0023 CHECKs become `event_type in
  ('prescription_accepted', 'pharmacist_accepted')` and `event_version in
  (1, 2)`, under the same names, each added NOT VALID in place of 0023's and
  then validated. `unique (work_item_id, event_version)` stays, so an item
  has at most one event of each. `pharmacy.validate_work_item_event()` is
  replaced: a version-1 `prescription_accepted` event runs 0077's text
  unchanged; a version-2 `pharmacist_accepted` event needs the session's
  account and membership (0077's rule; not its facility or purpose, which
  the acceptance's trigger already checked), its actor and membership those
  two and the item's acceptance's, its patient and facility the
  acceptance's, the reason exactly "Accepted by the pharmacist", and an
  acceptance on record, else 23514 "Pharmacy work-item event does not match
  its pharmacist acceptance"; any other pair of type and version is refused
  with 0077's 23514 "Pharmacy work-item event does not match its accepted
  prescription". Its attributes, owner and ACL stay 0077's, as the
  `pharmacy-session-guards` suite pins them.
- The reader `pharmacy.own_work_item_steps(requested_work_item_ids uuid[])`
  (SECURITY DEFINER, STABLE, `search_path` `pg_catalog, pg_temp`) returns
  `(work_item_id, basis, withdrawn, withdrawn_reason, sent_automatically,
  accepted_at, accepted_by_membership_id, accepted_with)`, at most 200 ids
  (a null array or more: 22023 `OWN_WORK_ITEM_STEPS_INVALID`; no session
  facility: no rows). The first four columns are exactly 0133's
  `pharmacy.own_work_item_states` (the same text: own items at the
  session's facility that the session reads by its consent or as the
  facility's pharmacy staff, with the same basis and withdrawn rules, in
  work item id order). `sent_automatically`: a `sent` row of 0133's sends
  table names the item. The acceptance columns are its acceptance row's, or
  null. A route-backed item has no row. It exists because no runtime may
  read 0133's sends table (no policy, no grant), so pharmacy-api cannot tell
  `received` from `hand_off` by itself; one call answers that and what
  `own_work_item_states` answers, so the list, a read and the progress still
  make one reader statement.
- Grants, in 0144 and in `runtime-grants.sql`: SELECT and INSERT on the
  table and EXECUTE on the reader to `hid_pharmacy_runtime` and
  `hid_schema_test_runtime` (as `pharmacy.dispensings`), the trigger
  function to nobody, all revoked from PUBLIC. The replaced event validator
  keeps its ACL.
- Locks, measured with `pg_locks` before commit and with blockers held by
  another session: ACCESS SHARE on the seven tables the file opens without
  changing them (`pharmacy.work_items`, `pharmacy.dispensings`,
  `pharmacy.own_prescription_sends`, `pharmacy.prescription_item_claims`,
  `ehr.prescriptions`, whose policies it prints, and
  `identity.staff_facility_memberships` and `auth.accounts`, on which its
  post-checks' probes of the trigger and the validator plan queries), the
  indexes of all of them but `ehr.prescriptions`, and last ACCESS EXCLUSIVE
  on `pharmacy.work_item_events`; no other application table. Section 0, the
  catalog checks, takes no table lock. All are taken in one attempt, NOWAIT
  (an index waits at most 10 ms), tried again every 100 ms for at most 50
  attempts (5 to 5.5 seconds), else 55P03 with nothing applied (one attempt
  only when the transaction already holds an earlier migration's locks, as
  in the runner's dry run). The ACCESS EXCLUSIVE comes last, so an attempt
  that waits never holds it, and nothing after that attempt waits for a
  lock: with another session holding ACCESS EXCLUSIVE on every other
  application table, or a REINDEX of each of their indexes, the file applied
  without waiting; with one of the seven tables or their indexes held, it
  stopped with 55P03 after 5 to 5.5 seconds, and reads of
  `pharmacy.work_item_events` went on meanwhile. A post-check that still
  meets a busy lock stops the file with 55P03 (busy, nothing applied). The
  ACCESS EXCLUSIVE lasts to commit, the CHECKs' validation included, because
  the runner applies each file in one transaction, so every work item event
  read and write waits for it (pharmacy-api's hand-off, 0133's automatic
  send and 0086's route acceptance each insert one; no service reads the
  table). On a copy with 20,000 work items and as many events the file took
  43 to 46 ms, of which the hold was 25 to 29 ms; only the validation grows
  with the data.
- No backfill (above). Undo is by hand only, in the order 0144's header
  gives (0077's validator first, then the reader, then the trigger and its
  function, then the table); the widened CHECKs stay. 0144 is undone in
  full, its table included, before any step of 0133's undo: its two
  own-work policies call 0133's D1 halves, so dropping those is refused
  (2BP01) while the policies stand, and its reader and trigger function
  read 0133's sends table, so with that table dropped first each fails
  (42P01). After the undo the file cannot be applied again (it finds the
  widened CHECKs and refuses, "0144: already applied"), so its row in
  `migration.schema_migrations` stays and the runner counts it as applied;
  a later migration brings the step back.

### Older and newer images

Release A images on a database with 0144: today's pharmacy-api and ehr-api
call none of 0144's functions and never write its table. The version-1
`prescription_accepted` events they cause (pharmacy-api's hand-off, 0133's
automatic send, 0086's route acceptance) are checked with 0077's text, and
dispensings, their triggers, the work list and its readers are unchanged.
Today's pharmacy-api answers no `pharmacyStep` and has no Accept route, its
dispensing of a received item records no acceptance (the new image later
reads that item `dispensed` with `pharmacistAcceptance: null`), and an item
accepted with the new image shows there as before. Its progress never
answers `accepted`; today's ehr-api is answered `received` (above). So each
image can be deployed, or rolled back, on its own after 0144. The base
branch's own services (Release A plus Q123 A) pass
`verify-own-facility-work-runtime.mjs` and `verify-order-routes-runtime.mjs`
on a database with 0144.

New images on a database without 0144: Accept answers 503
`PHARMACY_ACCEPTANCE_UNAVAILABLE`; a dispensing skips the acceptance; the
list and a read answer no `pharmacyStep` for an own item (a route-backed
item still carries its route's acceptance); the progress never answers
`accepted`, and the new ehr-api reads `acceptedAt: null`.

### Runtime proof

`services/ehr-api/scripts/verify-own-facility-work-runtime.mjs` (run by the
TUF staging rehearsal) on a database with 0144: every item sent by itself
lists `pharmacyStep: "received"` with `pharmacistAcceptance: null` and
`status: "accepted"`; the first dispensing of a received item records
`acceptedWith: "dispensing"` (by the dispensing pharmacist, with the
dispensing's key, one version-2 `pharmacist_accepted` event, and
`acceptedWithDispensing: true` on its audit row); the pharmacist without a
grant accepts on the own-work basis (`201`, then `200` `alreadyAccepted`
for the same key and for a new one, each audited with `basis: own-work`);
the list then shows `accepted`, with `status`, `acceptedAt` and `version`
unchanged, still open work at the top (it lists before a newer item that is
still `received`; as done work it would list after it); the doctor's
`ownProgress` reads `accepted` with `acceptedAt`, then `dispensed` with
`acceptedAt` kept, and that dispensing records no second acceptance;
pharmacy-api asked with only one of the two headers answers `received` with
no `acceptedAt`, and `accepted` with both; an accepted item put on hold
reads `withdrawn`, Accept answers it again (`200`) and Dispense answers
409; an item held before anyone accepted it answers Accept with 409 and
`withdrawnReason: "changed"`. `verify-order-routes-runtime.mjs` reads a
routed prescription's `ownProgress` as `not_received` with `acceptedAt:
null`, and the outside pharmacy's route-backed item for it as
`pharmacyStep: "accepted"` with `acceptedWith: "order_route"`, by the
member who accepted the route, at the item's own `acceptedAt`; Accept on
that item answers `200` with exactly that acceptance and `alreadyAccepted:
true`, audited with the patient, `already_accepted` and `basis:
order-route` with the route's id; after its dispensing it reads `dispensed`
with the same acceptance, and `pharmacy.work_item_acceptances` holds no row
for it. The database suite `pharmacy-work-item-acceptance` holds the rest,
through the EHR and Pharmacy runtimes: the table, its policies against the
dispensings', grants, triggers, owners and the widened CHECKs; an
acceptance by a pharmacist with no grant; a second acceptance and a second
event (23505); every refusal, UPDATE and DELETE included, and the trigger's
and the event validator's checks of the row's patient, facility, account
and membership one at a time; the Release A event shapes; a dispensing that
accepts first; and the reader for the own-work pharmacist and the
consenting doctor, with nothing for another facility and more than 200 ids
refused.

Screen change (Akos frontend branch), as the planned contract's screen
notes: on a `received` item that is not withdrawn, Accept is the main
button, then "Accepted by <name> 10:52"; Dispense stays enabled on a
`received` item (a dispensing accepts it too); on `alreadyAccepted: true`,
"Already accepted by <name> 10:52"; on 409
`PHARMACY_PRESCRIPTION_NOT_DISPENSABLE`, its message, then reload; the
prescriber's row shows "Accepted 10:52" for `accepted`, with no name. With
no `pharmacyStep` (an older pharmacy-api, or a database without 0144) show
no step, as on Release A. `packages/api-client` (`PharmacyApiClient`'s work
list and read, and the `PharmacyStep` and `PharmacistAcceptance` types
exported from `@hid/api-client`) keeps `pharmacyStep` and
`pharmacistAcceptance` together, only for a step and an `acceptedWith` it
knows. It leaves both out, and the item reads as on Release A, when
`pharmacyStep` is absent or either value is one it does not know (a newer
pharmacy-api), so one such item never fails the whole list. It refuses with
502 only a wrong type: `pharmacyStep` present but not a string (`null`
included); next to a known step, `pharmacistAcceptance` missing or neither
`null` nor an object; `acceptedWith` not a string; with a known
`acceptedWith`, `acceptedAt` or `acceptedByMembershipId` not a non-empty
string (pharmacy-api always sends both: they come from NOT NULL columns).
pharmacy-api's `pharmacy-client-steps.contract.spec.ts` pins these rules.

## Q132 A. A change after dispensing reaches the pharmacy (Release B, migration 0148, not live until signed)

Owner decision Q132 A of 19 November 2026 (asked in the review of ORD-2,
#280): "it reaches the pharmacy. If a prescription is held, cancelled,
entered in error or edited after the pharmacy dispensed it, the dispensed
item shows a clear notice (for example 'Changed after dispensing: cancelled
by the prescriber'), so the pharmacist can contact the patient. Built in
Release B; it does not change 0133 or block Release A." Its shape is the
coordinator's decision 1 on hid-system#258 of 20 November 2026: the work
item list and read gain `changedAfterDispensing: { change, changedAt,
changeCount }`, the latest change first; the changes shown are on hold,
cancelled, entered in error, edited and resumed; no acknowledgement, no
change on the prescriber's side, and no backfill. Built in #<PR, to come> on
Release B (0001-0146, staging `926b1c58`), where ORD-4 (#303, 0144) and
Q123 A (#298) are live; it was first written on ORD-4's branch over Release
A. Migration 0148 needs 0001-0137 and checks that in its section 0; 0138-0146
changed nothing it pins or reads. Its number is provisional: Release B holds
0138-0146, and later numbers are given in merge order. Nothing in this
section is live until the owner signs Release B's declaration, which names
0148 and `runtime-grants.sql` with their sha256; until then the screens
follow the "Before this ships" note of the planned contract's Q132 A section
([EHR_PLANNED_CONTRACT.md](EHR_PLANNED_CONTRACT.md)), whose text is
corrected to match this build.

Since 0133 a change made after the pharmacy dispensed an item is recorded on
the automatic send but reported nowhere (ORD-2, "EHR API:
`pharmacyHandoff`"): the item stays `dispensed` (ORD-4's `pharmacyStep`) and
is never marked `withdrawn`; an item a pharmacist brought in by hand has no
send at all; and an item from another facility gets a route event
(`order_changed_after_completion`, 0086) whose reason is only
`order_changed` or `entered_in_error`, which no pharmacy screen shows. So a
pharmacist who handed over a medicine that was then cancelled was not told.
Q132 A shows the change on the pharmacy's dispensed item, so the pharmacist
can contact the patient.

### What the pharmacy sees

A dispensed work item gains `changedAfterDispensing` (below) once its
prescription changes after the dispensing. Each recorded change is labelled
by the first of these that holds, so a stop always wins over an edit sent in
the same change (status codes are `ehr.prescriptions.status`):

| Order | `change` | When (status before and after; content) |
| --- | --- | --- |
| 1 | `entered_in_error` | after is `entered_in_error`, before is not |
| 2 | `cancelled` | after is `cancelled`, before is not |
| 3 | `on_hold` | after is `on_hold`, before is not (also when an edit came in the same change) |
| 4 | `edited` | `on_hold` to `active`, and the content now differs from what was dispensed: resumed with new instructions, or resumed after an edit made during the hold or before it |
| 5 | `resumed` | `on_hold` to `active`, and the content is what was dispensed (the coordinator's decision adds `resumed`; the owner named four changes) |
| 6 | `edited` | `active` to `active`, and the content differs from the version just before |

Not shown and not counted: `completed`; a version with no change of content
or status (ehr-api raises the version on a PATCH that sends a value
unchanged); an edit while the prescription stays `on_hold` (it shows at the
resume, as `edited`); a status this build does not know. Not recorded at
all: any change after the prescription was completed, cancelled or entered
in error (ehr-api accepts edits of such a prescription: it checks a
transition only when `status` changes), so a later edit can never hide a
stop.

"Content" is the prescription row without its status, version and two times
(the fingerprint, "The database (0148)" below). "What was dispensed" is the
content before the item's first recorded change. That is the dispensed
version: an own item is dispensed only at the version the pharmacy holds
(0101), and any change of a route-backed item's prescription before its
dispensing cancels the accepted route (0086), so the first version after the
dispensing is the first change recorded. For an item already changed before
0148 ran, the comparison starts from its content just before its first
change after 0148 (no backfill).

- Which items: every dispensed item, however it reached the pharmacy: this
  hospital's own items sent automatically (0133), own items a pharmacist
  brought in by hand, and items from another facility's order route.
  `withdrawn` (ORD-2) marks automatic sends only, and only before a
  dispensing; the two never meet on one item.
- "After dispensing" means the item's first dispensing (0133's claim, its
  `dispensed_at`) committed before the change. The database decides it by
  commit order, which its locks enforce, not by comparing times. An own
  item's dispensing reads the prescription FOR SHARE until it commits (0101)
  and ehr-api's PATCH takes it FOR UPDATE first, so a change made first
  makes the dispensing refuse, and a change made after it waits for it. A
  route-backed item's dispensing holds its route FOR UPDATE, on which the
  change's route sync (`prescriptions_order_routes_sync`, 0086) waits, and
  the recording trigger fires after that trigger. A clock rule would be
  wrong for route-backed items: the version and `updated_at` are stamped
  before that wait, so a change could carry a time earlier than the
  dispensing's. `changedAt` is the time the recording trigger ran, after any
  wait.
- A reversed dispensing still counts: the claim keeps `dispensed_at` after a
  reversal, and the item shows `dispensing.reversed: true` beside the
  notice. A change between the dispensing and its reversal stays shown after
  it.
- No backfill: only changes made after 0148 runs are recorded, for items
  dispensed at any time (0133 gave every work item its claim). No
  acknowledgement: the notice stays on the item, and nobody can mark it
  seen. No audit or outbox row, and no change to the progress call.
- `pharmacyStep` (ORD-4) stays `dispensed` or `dispensing_reversed`;
  `status`, `acceptedAt`, `version` and `dispensing` keep their meaning.
- With ORD-12 (refills, 0154, provisional) "after dispensing" means after
  the first fill, and `resumed` compares with the first fill's content. 0148
  pins `pharmacy.claim_prescription_dispensing()` (md5
  2c7f20d7c0df7c582bccc0291f452fdd), which sets `dispensed_at` only while it
  is null and refuses a second fill (23514
  `PRESCRIPTION_SOURCE_NOT_DISPENSABLE`, DETAIL `not_claimed`), so 0148 runs
  before 0154, which replaces it and keeps `dispensed_at` as the first
  fill's, never cleared. A refills column follows the fingerprint's rule
  (below): a NOT NULL or defaulted one must be left out; a nullable one
  needs nothing. 0154's `refills_allowed` is nullable, so it changes no
  fingerprint and the trigger function is not replaced (an owner's repair
  of the value after dispensing shows as `edited`). After any change, 0101's
  version check refuses the next refill ("ORD-12. Prescription refills"
  below).

### Work item answers

`GET /api/v1/pharmacy/work-items` and `GET
/api/v1/pharmacy/work-items/:workItemId` gain, as the item's last field
(after `withdrawn` and `withdrawnReason`), on a dispensed item (reversed or
not) with at least one shown change (the replay of `accept-ehr-prescription`
answers it too, but almost never carries it in practice: see the last point
of this list):

```json
{ "changedAfterDispensing": { "change": "cancelled", "changedAt": "2026-11-20T09:15:00.000Z", "changeCount": 2 } }
```

- `change` and `changedAt` are the latest shown change's (the highest
  prescription version, which rises strictly under the prescription's row
  lock), not a list. `changedAt` is an ISO time in UTC. `changeCount` is how
  many shown changes the item has (1 or more).
- Absent when the item has no dispensing or no shown change; from a Release
  A pharmacy-api; on a database without 0148 (the reader answers 42883, or
  42P01 on a half-undone one: no warning); when the reader fails in any
  other way (pharmacy-api logs "Changes after dispensing could not be read"
  with the SQLSTATE and the correlation id, and answers the list and the
  read without the field); and on one item whose row does not read cleanly
  (a time that is not a time, or a count that is not a whole number of 1 or
  more: "A change after dispensing could not be read", naming that work item
  id only). A notice is never guessed, and a failure of the reader never
  fails the list or the read. A serialization failure or deadlock (40001,
  40P01) is passed on, not swallowed, so the hand-off's SERIALIZABLE replay
  runs again.
- `change` may be absent from a notice that is present: pharmacy-api keeps
  the notice without `change` when the database answers a code it does not
  know (one warning per call), and `@hid/api-client` does the same for a
  code it does not know. Clients must accept that.
- The list asks once, for its dispensed rows only (own and route-backed),
  after its other readers (the steps and the prescription details) and
  before it builds the items; a read and the replay ask for their one item
  when it is dispensed. 200 ids a statement, in one savepoint
  (`pharmacy_changes_after_dispensing`); when any statement fails, no item
  of the answer carries the field.
- It adds no prescription id, version, encounter or name. A route-backed
  item still carries none of the other facility's ids (PRIV P4.3) and keeps
  its `orderRoute` card.
- No audit row is added: no new person is shown (0125's rule). The list's
  rows and the read's row are unchanged and already name the item and the
  patient. The change itself is audited where it is made: ehr-api's
  `ehr.prescription.update` row and the `ehr.record_versions` row, and for a
  route-backed item also the route event `order_changed_after_completion`
  and the system row `ehr.order-route.order-changed` at the receiving
  facility. What the pharmacy was shown at a time can be rebuilt from 0148's
  append-only table and the reader's text at that time.
- No new error: the list and the read keep theirs.
- The notice reaches the pharmacist on the list and the read. The hand-off
  replay is not a path that carries it in practice. A replay answers the
  stored item only when its request digest matches the first hand-off's,
  and the digest covers the prescription's `row_version`. Any change after
  the dispensing raises that version, and ehr-api's `POST
  .../prescriptions/:prescriptionId/pharmacy-work-item` sends the current
  one, so a hand-off after a change answers 409 `IDEMPOTENCY_CONFLICT`
  before the reader runs. Only `@hid/api-client`'s single immediate retry of
  the same request could see a notice, if a dispensing and a change both
  commit inside it. pharmacy-api's W6 and W8 replay the first hand-off's own
  input to pin where the field sits on that answer and that a 40001 from the
  reader reruns the replay; real traffic does not send that input after a
  change. ehr-api passes pharmacy-api's answer through unchanged (it calls
  it through `@hid/api-client`, whose command checks only `id`).

### Who sees it

Exactly the pharmacy staff who see the item. The reader answers only for
work items at the session's facility that the session may read by
`pharmacy.work_items`' two read policies, repeated in it as conditions:
`pharmacy_work_items_read` (0086: the member's own consent grant, or the
item's order route) and 0133's `staff_own_work_read` (the own-work basis,
for this hospital's own items only). It answers only when the session holds
`pharmacy.work-item.read`: the route checks that first, and the reader
checks it again, as 0125's reader does, because the consent branch of
`pharmacy.work_item_allows` checks no permission. A superuser owner bypasses
row-level security, so these conditions decide; under production's
NOSUPERUSER NOBYPASSRLS owner the table's own policies give the same answer.
So an emergency session, a member with a deny directive, a session without
the own-work switch, a member of another facility (also when it names this
facility) and a session with no facility each read the notices of exactly
the items they may read, and a member without `pharmacy.work-item.read`
reads none. An own-work session never reads a route-backed item's notice.

### Items from another facility (a stated limit)

The receiving pharmacy reads a route-backed item, and so its notice, only
while the route allows reads: until 14 days after the dispensing, and never
more than 45 days after acceptance (0086). Entering the prescription in
error after the dispensing ends that access at once: for a member without a
consent grant of their own, the item leaves the list, a read answers 404
`PHARMACY_WORK_ITEM_NOT_FOUND` (the item is no longer readable), and the
patient is told (`ORDER_ROUTE_CANCELLED`, 0086).
So such a member never sees "entered in error" on that item; a member with a
consent grant of their own still reads the item and the notice. A hold, a
cancellation, an edit or a resume after the dispensing leaves the route
readable, and the route event `order_changed_after_completion` is still
written. This is a limit of Release B: changing it needs a change to 0086's
route rules, which Q132 A does not make.

### Unchanged

- The prescriber's side: `ownProgress` stays `dispensed` (or
  `dispensing_reversed`); ORD-3's progress call, its two headers and
  ehr-api's prescription answers are unchanged (after a dispensing the PATCH
  answers no `pharmacyHandoff` and "Send to pharmacy" answers "already has",
  as ORD-2 says); 0133 D8 still marks the send once. No notice and no outbox
  event is sent (ORD-11 notifies dispensings and reversals only). ehr-api's
  code does not change.
- The work list's order and window (Q123 A): a changed item keeps its place
  in the done work, by the day it was received, and leaves the list 90 days
  after that day; a change does not move it up or bring it back. A read by
  its id still answers it, with the notice.
- The dispensing and its reversal, ORD-4's Accept and steps, the order-route
  routes, and the readers today's pharmacy-api calls
  (`own_work_item_states`, `own_withdrawn_work_items`,
  `own_work_access_for`, the cards, the list queries).

### The database (0148)

- `pharmacy.prescription_changes_after_dispensing`: one row per prescription
  version after a work item's first dispensing, with `work_item_id`,
  `facility_id` (the work item's; for a route-backed item the receiving
  facility), `prescription_version`, `status_before`, `status_after`,
  `prior_content_sha256`, `content_sha256` and `changed_at`, all NOT NULL.
  Primary key `(work_item_id, prescription_version)`: the reader's index,
  and what makes the recording idempotent per version. Facts only: no actor,
  reason, prescription id or field value. No CHECK (a status list here would
  make a later status fail every prescription change), no foreign key, no
  sequence. Rows are never updated or deleted:
  `prescription_changes_after_dispensing_immutable` calls 0023's
  `pharmacy.reject_immutable_evidence()` before every UPDATE or DELETE.
  Row-level security enabled, not forced, no policy and no grant: the
  owner's only, as 0133's claims.
- The trigger `prescriptions_pharmacy_change_after_dispensing`: AFTER UPDATE
  on `ehr.prescriptions`, for each row, `when (old.status in ('active',
  'on_hold'))`, in origin mode (as `prescriptions_versioned` and 0133 D8's).
  So it skips drafts (never dispensed; also `ehr.send_order_route`'s
  SERIALIZABLE activation) and every change after completed, cancelled or
  entered in error, and a change made in replica mode is not recorded (it
  writes no `ehr.record_versions` row either). AFTER triggers on one event
  fire in name order (C collation): its name sorts after
  `prescriptions_order_routes_sync` (0086) and
  `prescriptions_own_pharmacy_send_withdrawn` (0133 D8), so it fires after
  the route sync has waited for a dispensing in flight. 0148 checks that no
  trigger on `ehr.prescriptions`, internal ones included, sorts after it.
- Its function `pharmacy.prescription_change_after_dispensing()` (plpgsql,
  VOLATILE, SECURITY DEFINER, `search_path` `pg_catalog, pg_temp`, owned by
  the owner of `pharmacy.work_items` and of
  `pharmacy.validate_dispensing()`, executed by no role) is one statement:
  for each claim of the prescription (0133 D14: one per work item, own or
  route-backed) whose `dispensed_at` is set, it inserts a row, `on conflict
  do nothing`. It reads only 0133's claims and writes only the new table;
  both have row-level security on and not forced, so the owner is never
  filtered in the prescriber's session, whether the owner is a superuser or
  production's NOSUPERUSER NOBYPASSRLS role. It never reads
  `pharmacy.work_items` or `pharmacy.dispensings` (forced: under such an
  owner they would show only what the prescriber's session may read). It
  never refuses the change it follows: no CHECK, no foreign key, a key
  already there ignored, every value NOT NULL from a NOT NULL source, and
  the owner owns both tables. Each UPDATE from active or on hold costs one
  call and one probe of the claims'
  `prescription_item_claims_prescription_idx`; the two SHA-256s and the
  insert run only when the prescription has a dispensed item. `changed_at`
  is `clock_timestamp()` taken in the trigger, never `updated_at` or
  `ehr.record_versions.recorded_at` (both stamped before the route sync's
  wait).
- The fingerprint (`prior_content_sha256`, `content_sha256`) is SHA-256 of
  the row as jsonb without `status`, `row_version`, `created_at` and
  `updated_at`, with null-valued keys removed. It names no column, so a
  later DROP or RENAME COLUMN cannot break prescription writes. jsonb prints
  dates and numbers the same whatever DateStyle or locale is, and the two
  `timestamptz` columns, whose text depends on the session's TimeZone, are
  left out. SHA-256, not MD5, because MD5 is refused where FIPS mode is on,
  and in a trigger that would fail every prescription change. A later
  nullable column (null in old rows) changes no fingerprint. A later column
  that is NOT NULL or has a default changes every later fingerprint, so the
  first resume after that migration reads `edited` (the safe side) unless
  that migration adds the column's name to the left-out keys by replacing
  the function (CREATE OR REPLACE FUNCTION takes no lock on
  `ehr.prescriptions`); a later `timestamptz` or `interval` column must be
  left out. A later ALTER COLUMN TYPE that changes a column's jsonb text
  (`numeric(12,4)` to `numeric(14,6)` turns `1.0000` into `1.000000`), or a
  RENAME or DROP of a column that holds values, also changes every later
  fingerprint, so the first resume after it reads `edited` too (the safe
  side). The database suite pins `ehr.prescriptions`' columns and their
  types, so such a migration meets a failing case.
- The reader
  `pharmacy.work_item_changes_after_dispensing(requested_work_item_ids
  uuid[])` returns `(work_item_id, change, changed_at, change_count)`
  (plpgsql, STABLE, SECURITY DEFINER, `search_path` `pg_catalog, pg_temp`,
  the same owner). At most 200 ids: a null array or more answers 22023
  `WORK_ITEM_CHANGES_AFTER_DISPENSING_INVALID`. With no session facility, or
  without `pharmacy.work-item.read`, it answers no rows. It starts from the
  recorded rows of the requested items at the session's facility (usually
  none), keeps the items the session may read ("Who sees it"), labels each
  row by the table above, and answers for each item the latest shown row's
  label and time and the number of shown rows. The labels are set here, from
  the recorded facts, not when a row is written: a later rule (a replaced
  reader) then applies to rows already recorded, and an edit made during a
  hold can show at the resume, which a label fixed when the edit was written
  could not. Lock cost is not the reason: replacing the trigger function's
  body takes no lock on `ehr.prescriptions` either; only a change to the
  trigger itself does. The reader never reads `ehr.prescriptions`,
  `ehr.record_versions`, `pharmacy.own_prescription_sends` or
  `pharmacy.dispensings`. No 0148 function body names `ehr.prescriptions` or
  the sends table, so 0133's list of owner-run functions that read
  prescriptions is unchanged and 0133 D5's two prescription policies are not
  widened.
- Grants, in 0148 and in `runtime-grants.sql` (a block after 0144's):
  EXECUTE on the reader to `hid_pharmacy_runtime` and
  `hid_schema_test_runtime` only, and the trigger function to nobody; both
  functions and the table are revoked from PUBLIC; no runtime holds any
  privilege on the table.
- Isolation: pharmacy-api's list and read run READ COMMITTED. The
  hand-off's replay runs SERIALIZABLE, but the table's rows are written by
  READ COMMITTED transactions (ehr-api's PATCH), and PostgreSQL tracks
  read-write conflicts only between SERIALIZABLE transactions, so these
  rows cause no 40001. A prescription UPDATE in a REPEATABLE READ or
  SERIALIZABLE transaction would see an older snapshot of the claims; no
  path makes one after a dispensing (the PATCH is READ COMMITTED, and
  `ehr.send_order_route` activates drafts only, which the trigger skips).
- Before anything is applied, section 0 reads the catalog (55000; 42501 for
  the owner and the applier): 0001-0137 applied (0144's markers; "0148:
  0001-0137 must be applied first"); not applied yet ("0148: already
  applied"); every column it reads, by name and type, and a btree index on
  the claims led by `prescription_id`; the md5 of every function it relies
  on (0133's two claim functions, 0086's route sync, 0101's
  `pharmacy.validate_dispensing()`, the version bump, the work items'
  read-policy functions and the functions they call, the permission test,
  the immutability function and the six session readers); 0133's two claim
  triggers enabled always; one owner of `pharmacy.work_items`,
  `ehr.prescriptions`, the claims, `pharmacy.validate_dispensing()` and the
  policy functions, whom the applier is or may become and of whom no `hid_`
  role is a member; the claims' row-level security enabled and not forced,
  and `ehr.prescriptions`' and the work items' forced. Under its locks it
  checks the claims' CHECK (a dispensed claim is never released), the
  claims' two triggers, `prescriptions_order_routes_sync` exactly as 0086
  made it, that no trigger on `ehr.prescriptions` sorts after the new one,
  and that `pharmacy.work_items`' read policies are exactly the two the
  reader repeats. Its post-checks pin both functions (md5, owner,
  attributes, ACL), the table (columns, key, no other constraint, row-level
  security, ACL, its one trigger), the new trigger (definition, origin mode,
  last of the AFTER UPDATE row triggers), and 0133's definer list and
  policies unchanged; they probe the reader (more than 200 ids and null
  refused; no session, and a synthetic session facility, answer no row) and
  leave the table empty.
- Locks, measured with `pg_locks` before commit, with a superuser applier and
  with a NOSUPERUSER NOBYPASSRLS one: ACCESS SHARE on `pharmacy.work_items`
  and `pharmacy.prescription_item_claims`, and on the nine tables on which the
  post-check probe of the reader plans queries through
  `auth.membership_has_permission(...)` (`auth.accounts`,
  `auth.account_roles`, `auth.roles`, `auth.role_permissions`,
  `auth.permissions`, `identity.staff_facility_memberships`, `identity.staff`,
  `identity.facilities` and `identity.organizations`), and on the indexes of
  all eleven; then, last, SHARE ROW EXCLUSIVE on `ehr.prescriptions` (what
  CREATE TRIGGER needs; no policy is added, so not ACCESS EXCLUSIVE), held to
  commit; no other application table but the new one. Section 0 takes no table
  lock. They are taken in one attempt, NOWAIT (an index waits at most 10 ms),
  tried again every 100 ms for at most 50 attempts (5 to 5.5 seconds), else
  55P03 with nothing applied; only one attempt when the transaction already
  holds an earlier migration's locks, as in the runner's dry run (with an
  earlier file pending first there, 0148 takes one attempt). A post-check
  probe that meets a busy lock stops the file with 55P03 in the same wording
  ("... is busy (...), so it does not wait; nothing applied; run the release
  again at a quieter time"), so the dry run's retry (`isBusyRefusal`) treats
  it as busy, as it does section 1's refusals; `npm run db:test-runner` reads
  all five of 0148's busy texts from the file and checks each. From the SHARE
  ROW EXCLUSIVE to commit every prescription INSERT and UPDATE waits
  (ehr-api's create and PATCH, `ehr.send_order_route`'s activation, the
  owner-only installs); reads, `FOR UPDATE` and `FOR SHARE` (0101's
  dispensing, 0144's acceptance) are not blocked, and nothing fails. An
  autovacuum or ANALYZE of `ehr.prescriptions` (SHARE UPDATE EXCLUSIVE) makes
  an attempt fail, so one still running after the last attempt stops the file,
  nothing applied. In the dry run the lock lasts until the dry run ends. On
  Release B (0001-0146 with its runtime roles) with 20,000 prescriptions, work
  items and claims, the file took 32 to 60 ms to commit, of which the hold
  from the SHARE ROW EXCLUSIVE to commit was 15 to 31 ms, in ten runs with
  each applier (on the earlier base, 0001-0137 and 0144, 44 to 78 ms and 20 to
  26 ms).
- Undo is by hand only, in the order 0148's header gives, each step leaving
  every image working. (1) `set lock_timeout = '100ms'; drop trigger
  prescriptions_pharmacy_change_after_dispensing on ehr.prescriptions;`,
  repeated until it succeeds: DROP TRIGGER takes ACCESS EXCLUSIVE on
  `ehr.prescriptions`, so while it waits every read of the table queues
  behind it (0101's FOR SHARE included), and the 100 ms bound limits that.
  If it keeps timing out, `alter table ehr.prescriptions disable trigger
  prescriptions_pharmacy_change_after_dispensing;` (SHARE ROW EXCLUSIVE:
  writes wait, reads do not), then steps 2 and 4, and the trigger and its
  function are dropped later in a quiet window. (2) Drop the reader
  (pharmacy-api then reads 42883 and answers no field). (3) Drop the trigger
  function. (4) Drop the table (the recorded changes go with it; export them
  first if the owner wants them). The trigger comes first: plpgsql records
  no dependency on the table, so with the table dropped under a live trigger
  every change of an active or on-hold prescription fails (42P01) for every
  image. 0148's undo does not depend on 0144's and comes before any step of
  0133's undo: the reader calls 0133's own-work functions (D1), and the
  trigger function reads 0133's claims, which 0133's own undo keeps. Its row
  in `migration.schema_migrations` stays, so the runner counts it as
  applied; while any of its objects remain the file refuses to apply again
  ("0148: already applied"), and a later migration brings the objects back.

### Older and newer images

Release B images (the live ones) on a database with 0148: each change of an
active or on-hold prescription by today's ehr-api fires the trigger, which
finds no dispensed claim (one index probe) or records a row; nothing ehr-api
reads or answers changes (its PATCH audit and 0133 D8's marking of the send
are unchanged). Today's pharmacy-api calls nothing new, and 0148 replaces no
function it calls; changes recorded meanwhile show once the new pharmacy-api
serves. New pharmacy-api on a database without 0148: the reader answers 42883
and no item carries the field; every ORD-4 field answers as before. No header
is needed: the list and the read are browser calls and the field is optional,
ehr-api never reads them (it only passes the hand-off's replay through), and
Release B's `@hid/api-client` builds the item from the fields it knows and
drops this one. Either image may be deployed, or rolled back, first.

### Runtime proof

`services/ehr-api/scripts/verify-own-facility-work-runtime.mjs` (run by the
TUF staging rehearsal) on a database with 0148: 0148's table and two
functions are present next to 0144's; after the doctor edits rx1 after its
dispensing, the pharmacist without a consent grant lists and reads
`changedAfterDispensing` with `change: "edited"` and `changeCount: 1`, and
after the doctor then holds rx1, `on_hold` and 2, while the prescriber's
side stays as ORD-2 says (no `pharmacyHandoff`, "already has", `ownProgress`
`dispensed`): the change is shown on the pharmacy's item, not on the
prescriber's side; a second dispensed item whose prescription did not
change (rx4's) carries no notice beside rx1's; a hand-off item put on hold
before any dispensing is not flagged `withdrawn` (0133 D8 marks automatic
sends only); a hand-off item dispensed by a pharmacist without a grant
and then cancelled by the doctor reads `cancelled`, 1; and a change racing a
dispensing (the dispensing inserted and held uncommitted on one connection,
the PATCH's UPDATE run on another until `pg_stat_activity` shows it waiting
on a lock, then the dispensing committed) records one row, with `changed_at`
after `dispensed_at` and a version above the item's.
`verify-order-routes-runtime.mjs`: after the outside pharmacy dispenses rx9,
the hospital's doctor holds it, and the outside pharmacist reads `on_hold`,
1, with `orderRoute.orderingFacilityName`, while rx2's item, dispensed
(and reversed) at the same outside pharmacy for the same patient and never
changed, carries no notice on the same list; entered in error, the item
leaves the outside pharmacy's list
and its read answers 404 `PHARMACY_WORK_ITEM_NOT_FOUND`; the same race through the
route (the PATCH waiting in `prescriptions_order_routes_sync`) records one
row; and, on the disposable database only, with the trigger renamed to sort
before the route sync, the race records none (the name order matters), after
which its name is put back.

The database suite `prescription-changes-after-dispensing` holds the rest,
through the EHR and Pharmacy runtimes with their exact statements and
settings, under a superuser owner and a NOSUPERUSER NOBYPASSRLS one: the
structure (the table, the trigger and its place, both functions, the grants,
no 0148 body naming `ehr.prescriptions`, `ehr.prescriptions`' columns, the
work items' read policies); the recording (nothing before a dispensing; one
row per version after it, with no actor, reason, id or value, and
`changed_at` after `dispensed_at`); every label and count in the table
above, the latest by version and not by time; a hand-off item; route-backed
items (the outside pharmacy reads them and the hospital's own pharmacy does
not; past `access_ends_at` nothing; after an entry in error only a member
with a grant); the reader's items equal to the items the same session
selects from `pharmacy.work_items` for nine kinds of session, nothing
without `pharmacy.work-item.read`, and 22023 for 201 ids and for null; never
refusing a change (every transition, a row already at the version, a draft's
activation, replica mode, an owner's update of a 0125 column, a status it
does not know); Release A's readers and D8 unchanged; the undo order; the
fingerprint under other DateStyles and time zones and with a new nullable
column; reversed and released items; and a last check that every recorded
version is above its item's version. Each clause of the trigger function and
of the reader is shown to matter: a copy lacking it, applied in a savepoint,
fails a named case. 0133's suite undoes 0148 first in its undo case, and
shows that 0133's header undo order, with 0148 left in place, still lets a
prescription change go through. pharmacy-api's
`changes-after-dispensing.spec.ts` and
`pharmacy-changes-after-dispensing.spec.ts` pin the reader's savepoint,
batches, errors and warnings, and where the field sits on the list, a read
and the replay.

Screen change (Akos frontend branch), as the planned contract's screen
notes. The API answers codes; the screen builds the words, keeps them in its
strings file, and never shows the code, a version or an id:

| `change` | Own item | Item from another facility |
| --- | --- | --- |
| `on_hold` | Changed after dispensing: put on hold by the prescribing team | Changed after dispensing: put on hold by {orderingFacilityName} |
| `cancelled` | Changed after dispensing: cancelled by the prescribing team | Changed after dispensing: cancelled by {orderingFacilityName} |
| `entered_in_error` | Changed after dispensing: entered in error by the prescribing team | Changed after dispensing: entered in error by {orderingFacilityName} |
| `edited` | Changed after dispensing: edited by the prescribing team | Changed after dispensing: edited by {orderingFacilityName} |
| `resumed` | Changed after dispensing: resumed by the prescribing team | Changed after dispensing: resumed by {orderingFacilityName} |
| absent | Changed after dispensing by the prescribing team | Changed after dispensing by {orderingFacilityName} |

`{orderingFacilityName}` is the item's `orderRoute.orderingFacilityName`;
with no card or no name, "the ordering facility". With `changeCount` above 1
add " (changed n times)". Then the time in Lagos time ("Last change: 20 Nov
2026, 09:15" for a `changedAt` of `2026-11-20T08:15:00.000Z`) and the next
step, "Contact the patient." "By the prescribing team", not "by the
prescriber": any member with `ehr.prescription.write` and write consent at
the prescribing facility may change the prescription; the owner's "cancelled
by the prescriber" is an example of the notice, not its words. No "Dismiss"
or "Seen". With no field, show nothing, as on Release A. `withdrawn` keeps
ORD-2's words; the two never meet.

`packages/api-client`: `PharmacyWorkItem` gains `changedAfterDispensing?:
PharmacyChangedAfterDispensing` (`{ change?, changedAt, changeCount }`),
after `pharmacistAcceptance`; `PharmacyChangeAfterDispensing` and
`PharmacyChangedAfterDispensing` are exported from `@hid/api-client`. It is
lenient for a value and strict for a type: an absent field is left out; a
value that is not an object (`null` and arrays included), a `changedAt` that
is not a non-empty string, a `changeCount` that is not a whole number of 1
or more, or a `change` that is present and not a string answers 502
(`malformedField('changedAfterDispensing')`); a `change` it does not know
keeps the notice without `change` (unlike ORD-4's steps, which are dropped:
a safety notice is better shown without its reason than not at all); other
keys are dropped. pharmacy-api's `pharmacy-client-changes.contract.spec.ts`
pins these rules for own items and for a route-backed item (no source ids,
its `orderRoute` card built by pharmacy-api's own `orderRouteCard()`): the
client accepts route-backed items since `2a9aa2f3`, which is in Release B.

## QA-1. QA Hospital pharmacist and lab scientist (sealed QA only; Akos Release A, migration 0134)

Owner decision Q102 of 18 November 2026. No new login, address or password:
0123's fictional "QA Pharmacist" (pharmacy@) and "QA Lab Scientist" (lab@)
gain a second membership, at QA Hospital (pharmacist and lab roles; not
primary). Pick QA Hospital when signing in. Written only where 0123 installed
the sealed QA tenant (Amazon RDS: production and staging); on every other
database (CI, acceptance, rehearsals) nothing is written. No API change.

## QA-2. QA Hospital front desk and nurse logins (sealed QA only; migration 0151; not live until signed)

Owner decision of 24 November 2026, verbatim: "Q141 B and add front-desk or
nurse login" (0150 is the Q141 B part), then "yes both receive mail" for
`frontdesk@healthidentitydirectory.com` and `nurse@healthidentitydirectory.com`,
then "go ahead". A QA facility administrator cannot invite a new login
(section 52's known limits), so 0151
(`0151_sealed_qa_front_desk_and_nurse_logins.sql`) seeds both exactly as 0123
seeded its seven staff logins:

| Login | Name | Role | Account, staff record, membership |
| --- | --- | --- | --- |
| `frontdesk@healthidentitydirectory.com` | QA Front Desk | receptionist at QA Hospital | `c0a00003-…0008`, `c0a00004-…0008`, `c0a00005-…0081` |
| `nurse@healthidentitydirectory.com` | QA Nurse | nurse at QA Hospital | `c0a00003-…0009`, `c0a00004-…0009`, `c0a00005-…0091` |

- Each is a sealed QA account (`identity.sealed_qa_members`), `pending_reset`
  with no password (none is in any file), its email verified, with a verified
  staff record and exactly one membership (QA Hospital, primary) and one
  facility role (the membership's id, as 0123's). No platform role.
- What each can do is its role's codes, unchanged: the receptionist's 17 as
  0136 C1 leaves them (scan paper records and start and follow its own
  readings, vitals read, registration, consent, encounters, outreach) and the
  nurse's 38 as Release C and 0150 leave them. 0151 pins both lists (md5) and
  refuses if either differs. Both sign in on `ehr.` (and `migrate.`), like
  every hospital role (section 53).
- The seal (section 52) holds: neither can be given a membership at a real or
  demo facility (42501 `SEALED_QA_MEMBERSHIP_REFUSED`) or a platform role
  (42501 `SEALED_QA_PLATFORM_ROLE_REFUSED`); at QA Hospital they read QA
  patients only.
- Written only where 0123 installed the sealed QA tenant (QA Hospital is a QA
  facility: Amazon RDS, production and staging). On every other database (CI,
  acceptance, rehearsals) nothing is written, not even an audit row, and a
  NOTICE says so.
- Refused (55000, nothing written, the release stops) when either address
  belongs to another account (not deleted) or staff record, is the first
  administrator of an open organization application or the invitee of a
  pending staff invitation, any case (`0151: SEALED_QA_ADDRESS_TAKEN`, 0123's
  rule), or when a fixed id is held by another row
  (`0151: SEALED_QA_ID_TAKEN`). A second run answers `0151: already applied`.
- One audit row per login: `identity.sealed-qa.staff-login-add`, the system
  actor, resource `staff-membership` (the membership id), facility QA
  Hospital, correlation id `0151-sealed-qa-front-desk-nurse`; no account,
  address, name, organization or patient.
- Activation, by the owner, for each address: on `ehr.healthidentitydirectory.com`
  (staging: `ehr.staging.healthidentitydirectory.com`) choose Forgot password,
  enter the address, enter the code from the reset email that arrives in that
  mailbox and choose a password; sign in and pick QA Hospital. The live
  recovery hold applies as for any login (section 52).
- No function, policy, grant, role or table changes; `runtime-grants.sql` is
  unchanged. No API change.


## ID-6. Verify a NIN later and link it (Release B, migration 0138; not live until signed)

Akos P0-1. Owner decisions applied: Q109 (no limit per staff member or
facility), Q115 (the keep rule, through 0137's guard), Q117 (the words when a
NIN cannot be verified), Q110 (a NIN a Health ID holds is never sent again)
and Q100 B (404 `PATIENT_NOT_FOUND`). The planned contract's "ID-6" is the
spec; this section is what is built.

A patient registered without a NIN (ID-2, 0130) gets a NIN checked with QoreID
at this facility's desk and attached to their record. On success ID-0's rule
reads `ninStatus: "verified"` (a verified, unrevoked `nin` row). Names, date of
birth, Health ID, the assurance state and who has access do not change.

### `POST /api/v1/identity/patients/:patientId/nin`

- `:patientId` is the patient's UUID. The NIN goes only in the body.
- Permission `identity.registration.write` (front desk, approvers, doctors,
  nurses, clinicians), `X-Facility-Id`, `Idempotency-Key` required.
- Only this facility's own patients (0131's `identity.own_facility_basis`). A
  consent grant does not allow it. Linking a NIN never creates or extends an
  own-facility basis.

Body, exactly these fields:

```json
{ "nin": "<11-digit-NIN>", "purpose": "healthcare-operations" }
```

`nin` is 11 digits once spaces (and hyphens) are removed.

The order of checks. A NIN that is not this patient's never says whether anyone
else holds it, and nothing is charged for a refusal the database gives first:

1. The patient: active, this side of the seals, this facility's own patient
   (else 404 or 403).
2. The patient's own verified NIN: the same NIN answers `already_linked` (no
   QoreID call); another answers 409 `PATIENT_ALREADY_HAS_NIN`.
2a. The legacy NIN crosswalk (0057), kept as the patient's own check keeps it
   (0058, 0092). Until the legacy records' NIN inventory is complete (no
   legacy run `running` or `staged`, and every legacy run's NIN dispositions
   attested: `identity.legacy_nin_crosswalk_ready()`), the answer is 409
   `NIN_LINK_TRY_LATER`. A patient promoted from the legacy system whose
   earlier records attest a different NIN gets 409 `PATIENT_ALREADY_HAS_NIN`
   ("This patient's earlier records hold a different NIN. Ask Health ID
   support to review it."): a different NIN goes to governed review and never
   replaces the attested one. Both are answered before QoreID is asked. If the
   crosswalk changes between that check and the link, the link (step 5) gives
   the same answer after QoreID's match.
3. The NIN check, with the name and date of birth on the patient's record:
   the desk's check (deferred or switched off, the sealed tenants, Q110's
   record, the NIN service behind ID-0's breaker, 0137's guard as path
   `desk`). The record's names are compared in the record's order and then the
   other way round; the second comparison is answered from what the first
   kept, never charged again. "No record" and "does not match" give one
   answer, 422 `NIN_VERIFICATION_FAILED`.
4. Only after a match: a NIN another record holds answers 409
   `NIN_ON_ANOTHER_RECORD`. Nothing changes and the other record is never
   named. Under Q110 this is a NIN a Health ID holds whose record matched.
   It is also a NIN the legacy crosswalk attests for another patient, so a
   migrated patient's NIN never goes on a duplicate record. The attested NIN
   itself links to its own patient.
5. The link, in one transaction (`identity.link_patient_nin`): the checks
   again under the NIN's and the patient's locks, the evidence
   (`identity.patient_nin_links`), the verified `nin` identifier (source
   `hid-desk-nin-link`) and the patient's `row_version` + 1.

Answer `200`:

```json
{ "patientId": "uuid", "outcome": "nin_linked", "ninStatus": "verified",
  "message": "NIN Verified. It is now on this patient's record.", "replayed": false }
```

- `outcome` is `nin_linked` or `already_linked` ("NIN Verified. It is already
  on this patient's record.").
- The same key with the same body replays a link with `replayed: true`. The
  same key with another body is 409 `IDEMPOTENCY_KEY_REUSED`.
- The answer never carries the NIN, its last 4 digits or anything from the NIN
  record.

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | "Enter the 11-digit NIN." (also another purpose or an extra field) |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | existing |
| 403 | `PERMISSION_DENIED` | existing |
| 403 | `NIN_LINK_NOT_PERMITTED` | "You can add a NIN only for this facility's own patients." |
| 404 | `PATIENT_NOT_FOUND` | "No such patient." (unknown, inactive, merged, or across the seals) |
| 409 | `PATIENT_ALREADY_HAS_NIN` | "This patient already has a verified NIN.", or for a migrated patient whose earlier records hold another NIN, "This patient's earlier records hold a different NIN. Ask Health ID support to review it." |
| 409 | `NIN_ON_ANOTHER_RECORD` | "This NIN is already on another patient record. Ask an approver to review the two records." |
| 409 | `IDEMPOTENCY_KEY_REUSED` | "This request key was already used for a different request." |
| 409 | `NIN_LINK_TRY_LATER` | "A NIN cannot be added until the earlier records' NIN check is complete. Please try again later." (the legacy records' NIN inventory is not complete; no QoreID call at the precheck. Not a 503: the gateway replaces an upstream 503's body.) |
| 409 | `NIN_CHECK_IN_PROGRESS`, `NIN_CHECK_HELD` | as 0137, with `retryAfterSeconds` |
| 422 | `NIN_VERIFICATION_FAILED` | "This NIN could not be verified. Check the number and try again." (Q117; an answer, not a breaker failure) |
| 502 | `QOREID_PROVIDER_RESPONSE_INVALID` | as 0137 |
| 503 | `NIN_PROVIDER_UNAVAILABLE` | NIN checks off here, a sealed tenant's desk, or the breaker open (nothing sent) |
| 503 | `NIN_PROVIDER_DEFERRED` | staging with NIN checks deferred |
| 504 | `QOREID_TIMEOUT` | as 0137 |

Audit: one `identity.patient.nin-link` row for each answer and each refusal:
the patient (none for `PATIENT_NOT_FOUND`), `outcome` (`nin_linked`,
`already_linked`) or `refusal` (`not_found`, `not_permitted`,
`already_has_nin`, `no_record`, `details_mismatch`, `on_another_record` with
`otherPatientId`, `key_reused`, `source_nin_differs`, `legacy_records_pending`),
and `qoreidCalled`. A replayed answer writes `outcome` `replayed` with
`replayed: true`, so the patient's access log still shows the link once. Never
the NIN or its HMAC. The desk's NIN check writes its own `identity.nin.verify` and
`identity.qoreid.nin-check` rows as for registration.

The patient's access log (`GET /api/v1/identity/me/access-log`) gains the
action `nin_added` with `facilityName` ("NIN added at <facility>") for each
link; an `already_linked` answer or a replay adds nothing.

A desk link leaves the patient's assurance state as it is: the desk confirms
the person in front of it against the record, while the assurance state is
about the patient's own login. The patient can still raise it: after a desk
link, the patient's own NIN check finds their verified row for that NIN
(0092's `bound_exact`) and moves them to `NIN_VERIFIED` as today.

Screen notes: show "Verify NIN" on a patient whose `ninStatus` is
`not_verified`, to staff with `identity.registration.write`, for this
facility's own patients, while `registration-capabilities` answers
`nin.available: true`. Show the Q117 words exactly on 422; on 409
`NIN_CHECK_*` or 504 offer to try again after `retryAfterSeconds`, never
automatically. Never echo the NIN after sending it.

## SX-4. Add or remove one role for a staff member (Release B, migration 0139; not live until signed)

Akos N-2a and N-2c. Owner decision Q129 A (19 November 2026): facility
administrators add and remove roles for their own staff; at governed
facilities (QA Hospital included) Health ID support does it, with a licence
check. The planned contract's "SX-4" is the spec; this section is what is
built.

One membership may hold several roles (`auth.account_roles`). Today's
`POST /identity/facility-staff/:membershipId/role` replaces them with one
role and is unchanged. SX-4 adds two narrower commands beside it, for the
facility administrator and for support. Membership ids are UUIDs; no Health
ID or NIN appears in these routes.

### The facility administrator

Both routes need a staff session at the `X-Facility-ID` facility with
`workforce.manage`, at a self-signed-up facility that support has reviewed
(403 `STAFF_MANAGEMENT_NOT_AVAILABLE` at governed and legacy facilities, 409
`FACILITY_REVIEW_PENDING` before review), the Origin and CSRF checks of every
cookie POST, and the password re-entered.

**`POST /api/v1/identity/facility-staff/:membershipId/roles/add`**

Headers: `Idempotency-Key` (required, 16-128 URL-safe characters). Body,
exactly these fields:

```json
{ "role": "nurse", "licenceBody": "NMCN", "licenceNumber": "NMCN-12345",
  "attested": true, "reason": "Also covers night triage", "currentPassword": "…", "expectedVersion": 4 }
```

| Field | Rule |
|---|---|
| `role` | `doctor`, `nurse`, `lab`, `pharmacist` or `receptionist`, and one of the facility's invitable roles (`inviteOptions.roles` of `GET /identity/facility-staff`). |
| `licenceBody`, `licenceNumber` | The role's own licence: MDCN (doctor), NMCN (nurse), MLSCN (lab), PCN (pharmacist), with a number of 3-100 characters. The front desk sends neither. Today's invitation rule. |
| `attested` | `true`: the administrator vouches for the licence. |
| `reason` | 8-500 characters. |
| `currentPassword` | 1-256 characters. |
| `expectedVersion` | The member's `version` from `GET /identity/facility-staff`. |

- Closed while staff invitations are closed (423 `STAFF_INVITATIONS_UNAVAILABLE`),
  as today's role change is.
- Refused 403 `STAFF_RECENT_RECOVERY_HOLD` if the administrator's account was
  recovered with a verification code in the last 24 hours.
- `201` for a new grant. The same `Idempotency-Key` with the same request
  answers `200` with `replayed: true` and changes nothing; with another
  request, 409 `IDEMPOTENCY_KEY_REUSED`. The password is not part of the
  request compared.

**`POST /api/v1/identity/facility-staff/:membershipId/roles/remove`**

```json
{ "role": "lab", "reason": "Moved to the ward full time", "currentPassword": "…", "expectedVersion": 5 }
```

- No licence fields and no `Idempotency-Key`. Not closed with staff
  invitations, and allowed during the recovery hold (as removing a member).
- `200`. A retry after success answers 409 `FACILITY_STAFF_ROLE_NOT_HELD`
  (before any version check); the screen reloads the list.

### Health ID support

**`POST /api/v1/admin/facilities/:facilityId/staff/:membershipId/roles/add`**
and **`.../roles/remove`**: `platform.facility-staff.manage` (new; given to
every platform role that holds `platform.principal.manage`: today
`platform_admin` and `platform_super_admin`), facility optional (a standalone
platform administrator works).

- Headers: `If-Match: "<version>"` (the member's version; a weak tag or no
  quotes are accepted too) and `Idempotency-Key`, both required: 428
  `IF_MATCH_REQUIRED` and 400 `IDEMPOTENCY_KEY_REQUIRED`.
- Bodies as the administrator's, with no `currentPassword` and no
  `expectedVersion`. Add also needs `verificationMethod` for a licensed role:
  `regulator_register`, `in_person`, `officer_match`, `cac_registered_contact`
  or `other`. The front desk sends none.
- Any facility. The roles allowed are those of the organisation's recorded
  kinds (a hospital or clinic: all five; a laboratory: `lab` and
  `receptionist`; a pharmacy: `pharmacist` and `receptionist`; none
  recorded: a hospital). None at an outreach group's facility.
- Support may change a governed facility's administrator's membership (never
  the administrator roles themselves). At a self-signed-up facility the
  administrator's role is changed with
  `POST /api/v1/admin/self-service-facilities/:applicationId/administrator-role`
  (which keeps the facility's record of it and signs the administrator out),
  so these routes answer 409 `FACILITY_STAFF_ADMINISTRATOR` for that
  membership. Before review that route answers 404 (support's review sets the
  administrator's role), so the detail says which applies. A self-signed-up
  facility still under review has no other member. Its own account and
  platform accounts are refused.
- QA Hospital's seal (0123) holds: a membership of the QA facility belongs
  to one of the QA tenant's fictional accounts.
- Add answers `201`, or `200` with `replayed: true`; remove answers `200`,
  and a replay `200` with `replayed: true`.

### Answers

```json
{ "membershipId": "uuid", "version": 6, "roles": ["doctor", "nurse"], "replayed": false }
```

`roles` is every active role of the membership, sorted. A remove (and its
replay) also carries `grantsRevoked`: how many of the member's own-facility
and break-glass grants it revoked (see below), usually `0`.

### What happens

- **Add** grants the one role. For a licensed role it records one licence
  attestation tied to that grant: the administrator's (`facility_attestation`)
  or support's, whose method is how support checked the licence.
- **Remove** revokes the one role ("Role removed by the facility
  administrator" or "Role removed by Health ID support"). Other roles are
  untouched. A member always keeps one role: 409 `FACILITY_STAFF_LAST_ROLE`.
  To end someone's access, use `POST /identity/facility-staff/:membershipId/end`.
- The membership's version goes up by one.
- **Grants the roles left no longer allow are revoked now.** A remove revokes
  the member's unexpired, active grants here that no role still held allows:
  own-facility openings (ID-4, 0131) when no role left has
  `identity.patient.open-own-facility` (doctor, nurse, clinician), and
  break-glass grants when none has `identity.break-glass.write`. So a doctor
  who is also a pharmacist and loses doctor cannot keep reading a chart they
  opened as a doctor. Status `revoked`, by the caller, with the remove's
  reason, and one `identity.consent-grant.close` audit row each with the
  patient (the patient's access log shows "access ended" for the
  administrator's). Grants the patient approved, or gave with the PIN, stay.
  Such a revocation is not the patient's, so it does not set off ID-4's
  24-hour refusal: the facility's other clinicians still open the patient as
  before (0139 replaces 0131's opener so that only the patient's own
  revocation refuses; this also covers 0086's end of a membership).
- An open or a break-glass activation by the member waits for a remove in
  flight on their membership and is then answered under the roles left, so no
  grant is made after the remove has read the member's grants.
- Other permissions are read on every request, so the rest of the change
  applies from the member's next request; nobody is signed out. Sign-in sites
  follow section 53's gate (adding `lab` to a hospital doctor also admits
  them on `lab.`).
- A remove closes the member's open records-processing requests that can no
  longer be used (pending, `healthcare-operations`, and the member no longer
  holds `ocr.job.write` here): status `expired`, one
  `identity.access-request.close` audit row each, as 0136 did.
- **The session's `roles`.** The staff session lists the membership's two role
  columns as `roles`, not every grant, and the first is the role a patient
  sees on an access request and a PIN-use notice. An add leaves them as they
  are. A remove of the role either column names moves that column to the
  first role still held, alphabetically. In the rare case that the first
  column names the role removed and every role left would collide with an
  ended membership of the same person here, the remove is refused: 409
  `FACILITY_STAFF_ROLE_COLUMN_CONFLICT` (remove the person from the facility
  and invite them again). Access, `modules` and the sign-in gate all read the
  grants. Listing every role in the session is a follow-up.

### Audit

- The administrator: one `identity.facility-staff.role-add` or
  `identity.facility-staff.role-remove` row at the facility for each success
  (written by the database: the membership, role, licence body, roles before
  and after, closed requests, revoked grants, and the reason) and each refusal (outcome
  `denied`: the membership, role, reason and code), besides the request row
  every route writes.
- Support: `admin.facility-staff.role-add.request` or
  `admin.facility-staff.role-remove.request` for every request, and one
  `admin.facility-staff.role-add` or `.role-remove` row for each success, in
  the command's transaction (the facility, membership, role, licence body,
  method, roles before and after, closed requests, revoked grants, and the
  reason).
- Each grant a remove revokes: one `identity.consent-grant.close` row with the
  patient and facility, written by the database. The administrator's is a
  staff row; support's is a system row (a platform row may not name a
  patient), and support's own row above names the change.
- No row ever holds a licence number or the password.

### Reads

In `GET /identity/facility-staff` and support's `GET /admin/facilities/:facilityId/staff`,
each member gains `licences`, one per active licensed role:

```json
"licences": [{ "role": "nurse", "body": "NMCN", "numberHint": "2345", "vouchedBy": "Ada Obi",
  "vouchedAt": "2026-11-20T09:00:00.000Z", "method": "facility_attestation" }]
```

- `numberHint` is the last 4 letters or digits, for support too.
- A licensed role with no attestation (a role granted before attestations)
  has `numberHint`, `vouchedBy`, `vouchedAt` and `method` null.
- `licence` stays as it was for older screens.
- On a database without 0139, `licences` is absent.

### Errors

| HTTP | Code | Detail |
|---|---|---|
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. |
| 400 | `STAFF_INVITATION_INVALID` | The licence does not match the role |
| 400 | `STAFF_INVITATION_ROLE_NOT_ALLOWED` | This facility cannot invite that role |
| 400 | `FACILITY_STAFF_REASON_INVALID` | Enter a reason of 8 to 500 characters |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | (header missing) Idempotency-Key must contain 16 to 128 URL-safe characters |
| 403 | `PERMISSION_DENIED` | Staff management is not permitted |
| 403 | `STAFF_MANAGEMENT_NOT_AVAILABLE` | Staff management is not available at this facility |
| 403 | `STAFF_REAUTHENTICATION_FAILED` | (today's) |
| 403 | `STAFF_RECENT_RECOVERY_HOLD` | (today's; add only) |
| 404 | `FACILITY_STAFF_NOT_FOUND` | Staff member was not found |
| 404 | `ADMIN_FACILITY_NOT_FOUND` | Facility was not found (support) |
| 409 | `FACILITY_REVIEW_PENDING` | (today's) |
| 409 | `FACILITY_STAFF_SELF` | You cannot change your own membership |
| 409 | `FACILITY_STAFF_ADMINISTRATOR` | (today's) on the administrator's routes; on support's, a self-signed-up facility's administrator: This is a self-signed-up facility's administrator. Before review, set their role in the facility's review; after review, change it with the facility's administrator role |
| 409 | `FACILITY_STAFF_ALREADY_ENDED` | This person no longer works at the facility |
| 409 | `FACILITY_STAFF_PLATFORM_ACCOUNT` | This account's access is managed by Health ID |
| 409 | `FACILITY_STAFF_ROLE_ALREADY_HELD` | This person already has that role |
| 409 | `FACILITY_STAFF_ROLE_NOT_HELD` | This person does not have that role |
| 409 | `FACILITY_STAFF_LAST_ROLE` | This is the person's only role. To stop their access, remove them from the facility |
| 409 | `FACILITY_STAFF_ROLE_COLUMN_CONFLICT` | This role cannot be removed here. To change this person's roles, remove them from the facility and invite them again |
| 409 | `VERSION_CONFLICT` | This changed meanwhile; reload before retrying |
| 409 | `IDEMPOTENCY_KEY_REUSED` | This request was already used for a different change. Please reload and try again |
| 423 | `STAFF_INVITATIONS_UNAVAILABLE` | Staff invitations are not open (the administrator's add) |
| 428 | `IF_MATCH_REQUIRED` | Reload the staff list and try again (support) |
| 503 | `STAFF_MANAGEMENT_UNAVAILABLE` | Staff management is temporarily unavailable |

### Database (0139)

`identity.add_facility_staff_role`, `identity.remove_facility_staff_role`,
`identity.admin_add_facility_staff_role`,
`identity.admin_remove_facility_staff_role`,
`identity.list_facility_staff_licences()` and
`identity.admin_list_facility_staff_licences(uuid)`: SECURITY DEFINER,
EXECUTE to the Identity runtime only. The idempotency keys are kept in
`auth.admin_command_idempotency` under the operations
`identity.facility-staff.role-add`, `admin.facility-staff.role-add` and
`admin.facility-staff.role-remove`. `identity.staff_licence_attestations`
accepts support's methods (with no attesting membership, review or
invitation) and a new attestation text, `platform-staff-role-v1`.

## SX-8. Keep the open patient across a reload (Release B, migration 0140; not live until signed)

Akos P1-2. The owner's default "Open patient remembered for 8 hours" applies.
The planned contract's "SX-8" is the spec; this section is what is built. It
follows section 56 (0129): the same per-sign-in row, read only through a live
session of the sign-in.

Health IDs stay out of page addresses and the app stores nothing on the
device, so only the server can remember which patient a staff sign-in had
open: for one sign-in, at one facility, for at most 8 hours (the staff
sign-in's own longest life). The row grants nothing. Every chart read still
carries `X-Facility-ID` and goes through `authorization/check`, which sends
the patient's "Your records were opened" notice as today.

### Setting

`STAFF_OPEN_PATIENT_ENABLED` (Identity; `true` or `false`, default `false`;
any other value refuses to boot). In AWS it is `HID_STAFF_OPEN_PATIENT_ENABLED`
at synth time (identity-api only). While it is `false`:

- `POST /auth/open-patient` and `POST /auth/open-patient/clear` answer a plain
  404 before any guard (as an Identity without the routes);
- `GET /auth/session` never carries `openPatient`;
- a move to another facility clears nothing.

With it `true`, Identity starts only on a definite answer that
`auth.session_open_patient`, the runtime's SELECT, INSERT, UPDATE and DELETE on
it, and its EXECUTE on `auth.session_open_patient_target_exists(uuid)` are all
there, so a deploy made before 0140 rolls back. A start-up read that fails is
tried 5 times, 2 seconds apart; with still no answer Identity refuses to start
as well (unlike 0129's check, which leaves an unreachable database to
`GET /health/ready`).

### `POST /api/v1/auth/open-patient`

A staff session of an Identity sign-in at its `X-Facility-ID` facility, with
the Origin and CSRF checks of every cookie POST. No permission beyond the
membership. Body, exactly these fields:

```json
{ "patientId": "uuid", "purpose": "direct-care" }
```

- `patientId`: the canonical UUID the chart's routes use.
- `purpose`: `direct-care`, or `emergency` for a patient opened through
  break-glass.

`200`:

```json
{ "openPatient": { "state": "kept", "patientId": "uuid", "expiresAt": "2026-11-20T17:00:00.000Z" } }
```

- Before storing anything, Identity runs the decision of
  `POST /identity/authorization/check` for `read_records`, at this facility,
  with this purpose, for this member, in its no-notice form (`precheck`: no
  second "Your records were opened" notice, no access-history entry; an
  `identity.authorization.precheck` audit row).
- A refused and an unknown patient get the same 403 status and body, and
  nothing is stored for either. The timing can differ: Identity first asks 0140's
  `auth.session_open_patient_target_exists`: a UUID that is no patient gets no
  access check (so no `identity.authorization.precheck` row, whose patient key
  admits only a real patient), so its answer can come back a little faster.
  Its denied `auth.open-patient.set` row names the id in
  `details.requestedPatientId`, not as the row's patient. The caller must
  already hold the UUID, and every attempt leaves a denied audit row.
- A new set replaces the old one (one row per sign-in).
- `expiresAt` is the earlier of the set time plus 8 hours and the sign-in's
  own end.

### `POST /api/v1/auth/open-patient/clear`

The same caller; the body is `{}` and is not read. `200 { "openPatient": null }`.
Safe to repeat.

### On `GET /api/v1/auth/session`

`openPatient` is added beside `actor` and `facilitySelection`.
`POST /auth/refresh` and the service-session routes never carry it.

```json
{ "openPatient": { "state": "restored", "patientId": "uuid", "purpose": "direct-care",
    "expiresAt": "2026-11-20T17:00:00.000Z", "card": { "fullName": "Amaka Okafor", "sex": "female",
    "dateOfBirth": "1990-05-01", "healthIdLast4": "AA22", "ninStatus": "verified" } } }
```

The card has a 0132 search card's fields, with no full Health ID and no
`matchRef`. It is shown only after the access check allows the patient, and it
is read as the member at the reported facility with the stored purpose, only
while `identity.has_active_consent_grant` allows it for `read_records`: the
access check's own test, so the card and the decision agree (0131's
own-facility opening holds such a grant). Row-level security alone would not
be enough: 0011's registration read shows every unsealed patient to a member
with `identity.registration.write` or `.approve`, doctors, clinicians and
nurses among them.

| `state` | When |
|---|---|
| `restored` | A patient is stored for this sign-in at the facility being reported, it is under 8 hours old, and the access check (`precheck`, `read_records`, the stored purpose) still allows it. |
| `ended` | The access check no longer allows it (the grant ended or was revoked, a deny directive applies), or the patient is no longer active. No card; the row read is cleared. |
| `expired` | 8 hours have passed. No check, no card; the row read is cleared. |
| `unavailable` | The row, the check, the card or the audit row could not be read or written. No card. The session read still answers `200`. |
| (absent) | Nothing is stored; it was kept at a different facility (the row stays); the setting is off; or the caller is a patient, an account-only outreach session or an OIDC bearer caller. |

An `ended` or `expired` read clears only the version it read, so a set from
another tab in between is kept. Since there is one open patient per sign-in,
the patient opened last in any tab is the one restored.

### What clears it

- The user's clear, or a new set.
- `POST /auth/facility` to a different facility: the row kept at any other
  facility is deleted in the transaction that stores 0129's choice (`keep`,
  `ask`), or, with 0129 `off`, in one transaction with the move's
  `auth.facility.select` audit row (a failure answers 503
  `DEPENDENCY_UNAVAILABLE` and the move is not recorded). The delete runs
  under a savepoint: a missing 0140 table or grant (42P01, 42501) clears
  nothing, logs `auth.open_patient.unavailable` with operation
  `clear_elsewhere`, and never rolls back the move (nothing could have been
  stored without the table).
- An `ended` or `expired` read.
- Sign-out, sign-out everywhere or the sign-in ending: the row is read only
  through a live staff session of the sign-in, so it is never read again. It
  is not deleted at sign-out (see Open points).

### Errors

| HTTP | Code | When |
|---|---|---|
| 400 | `VALIDATION_FAILED` | A missing, extra (`hid`, `healthId`, `matchRef`, `nin`, any other) or non-UUID field. |
| 400 | `FACILITY_REQUIRED` | No valid `X-Facility-ID`. |
| 400 | `PURPOSE_OF_USE_REQUIRED` | "Choose why you are opening this record." (`purpose` missing, or not `direct-care` or `emergency`.) |
| 401 | `AUTHENTICATION_REQUIRED` | "Please sign in again." (Also when the sign-in ended between the check and the store.) |
| 403 | `PATIENT_SCOPE_DENIED` | A patient session. |
| 403 | `FACILITY_ACCESS_DENIED` | "You are not working at this facility." (Also 0140's guard refusing the row: the membership or facility ended after the request was authorized.) |
| 403 | `OPEN_PATIENT_NOT_ALLOWED` | "You don't have access to this patient's records now. Ask for their Access PIN or send an access request." |
| 404 | (plain) | The setting is off, or the caller has no Identity sign-in (an OIDC bearer caller). |
| 503 | `DEPENDENCY_UNAVAILABLE` | "Something went wrong on our side. Please try again." |

### Audit

- `auth.open-patient.set`: the patient and purpose, outcome `success` (in the
  store's transaction, with `expiresAt`), `denied` (`not_allowed`,
  `facility_access_denied`) or `failure`. For a UUID that is no patient the
  row has no patient and carries `requestedPatientId` and `patientFound: false`
  in its details.
- `auth.open-patient.clear`: the patient when a row was cleared, and
  `cleared` true or false.
- `auth.open-patient.restore`: each session read that checks a stored patient,
  naming the patient, with the state. A card is never sent without its row.
- The patient's access history is unchanged: restoring is not an opening.
- The service logs one event, `auth.open_patient.unavailable`, with only the
  operation that failed (`read`, `check`, `store`, `clear`, `clear_elsewhere`,
  `audit`), and `auth.open_patient.startup_check_unavailable` with the
  attempt number for each failed start-up read.

### Database (0140)

`auth.session_open_patient`: one row per sign-in family (`family_id`, the id of
the sign-in's first session, as 0129's), with `account_id`, `facility_id`,
`membership_id`, `patient_id`, `purpose` (`direct-care` or `emergency`),
`set_at`, `expires_at` (after `set_at`, at most 8 hours later) and
`row_version`. Five ON DELETE RESTRICT keys (the sign-in, the account, the
facility, the patient, and the membership by its id, facility and account). No
row-level security, as 0129's table: access by grant only, SELECT, INSERT,
UPDATE and DELETE to the Identity runtime. The guard
`auth.guard_session_open_patient_change()` admits a row only for a live staff
sign-in of an active account at its current token version, and an active,
unheld membership of that account at that facility (0129's admission), else
23514 `SESSION_OPEN_PATIENT_INVALID`; an update cannot move a row to another
sign-in or account (55000 `SESSION_OPEN_PATIENT_IMMUTABLE`). The patient is the
access check's: the guard reads patients only through row-level security.
Sign-out deletes nothing: the row stays, unread, until a sweep (see Open
points). `auth.session_open_patient_target_exists(uuid)` (SQL, STABLE,
SECURITY DEFINER owned by `identity.patients`' owner, EXECUTE to the Identity
runtime only) answers whether a patient row with that id exists, whatever its
status; it is never sent to the caller.

Old services on this schema never read or write the table.

### Screen notes

- After the chart opens (after any read the access check allowed), call
  `POST /auth/open-patient`; when the patient is closed, call `.../clear`.
- On reload, read `GET /auth/session`: `restored` reopens that patient's chart
  with the card as its header while the chart loads; `ended` shows "Your
  access to this patient has ended", then Find patient; `expired` or no field
  opens Home; `unavailable` opens Home and says nothing.
- On `restored`, use the returned `purpose` for every chart read.
  `direct-care` reopens the normal chart. `emergency` reopens the read-only
  break-glass view, with no write controls, never the direct-care chart (its
  reads would be refused). An emergency restore lasts only as long as the
  break-glass grant: once it ends, the next session read answers `ended`.
- A 404 from either route means "not served": keep today's behaviour (a reload
  opens Home) and show no "restore" control.
- Never put the patient id in the address.

### Open points

- Rows of signed-out or ended sign-ins stay (unreadable) until the next set
  for that sign-in, which cannot come. A sweep deleting rows past their
  `expires_at` can follow if the owner wants the table kept small; nothing
  reads them meanwhile.

## EHR-C6. Consultation drafts saved on the server (Release B, migration 0141; not live until signed)

Akos N-5 and the auto-save part of P1-13. Owner decision Q126 A (19 November
2026): author only; deleted 7 days after the last save. The planned
contract's "EHR-C6" is the spec; this section is what is built.

A draft is the unfinished consultation form, saved while the clinician types.
It is not part of the patient's record: no version history, no clinical
check, never in the chart, the patient's own record, chat, the record
evidence, Migrate or OCR. Drafts can be deleted.

All routes: `X-Facility-Id`, `X-Purpose-Of-Use: direct-care`, permission
`ehr.note.write`. UUIDs only; no Health ID. GET, POST and PATCH only.

| Method and path | Consent |
|---|---|
| `POST /api/v1/ehr/patients/:patientId/consultation-drafts` (`Idempotency-Key`) | `write_records` |
| `GET /api/v1/ehr/patients/:patientId/consultation-drafts` | `read_records` |
| `GET /api/v1/ehr/patients/:patientId/consultation-drafts/:draftId` | `read_records` |
| `PATCH /api/v1/ehr/patients/:patientId/consultation-drafts/:draftId` | `write_records` |
| `POST /api/v1/ehr/patients/:patientId/consultation-drafts/:draftId/discard` | none (authorship only) |
| `GET /api/v1/ehr/my-consultation-drafts` | per patient (below) |

Consent is checked by ehr-api and again by the database (row-level security),
as for notes: once the patient's grant ends, the draft is hidden from list,
read and save at once (404 below). Discard still works.

**Create** body: `{ "encounterId"?: uuid, "formVersion": 1-1000, "content": { … } }`.
`encounterId` is optional: any visit of this patient here that was not
entered in error, as for notes (open, completed or cancelled); another is 404
`CLINICAL_RESOURCE_NOT_FOUND`, one entered in error 409
`VISIT_ENTERED_IN_ERROR`. `content` is a JSON object of at most 20 levels and
262,144 bytes, never read. It is stored as a JSON object (jsonb): key order is
not kept, and the size is measured as stored, on the JSON text the database
keeps (a space after each colon and comma); `sizeBytes` is that size. A NUL
character or an unpaired surrogate anywhere in it is 400 `VALIDATION_FAILED`
on `content`. Any other field, or `null`, is 400. `201` (and the same on a
replay):

```json
{ "draftId": "uuid", "encounterId": "uuid", "formVersion": 1, "rowVersion": 1,
  "sizeBytes": 1834, "createdAt": "…", "savedAt": "…", "expiresAt": "…" }
```

`expiresAt` is `savedAt` + 7 days. One draft per author per visit, and one per
author per patient with no visit: a second is 409
`CONSULTATION_DRAFT_EXISTS`, and the problem carries the existing `draftId`.
The author's own draft for that visit that has expired but is not yet removed
is cleared first (audited as `.expire`) and the create goes through, unless a
legal hold keeps it (then 409 with no `draftId`).

**Save** (`PATCH`): `{ "expectedRowVersion", "formVersion", "content" }`,
replacing the whole content; `200` with the create answer's shape and the new
`rowVersion`, `savedAt` and `expiresAt`. No reason is asked. Another version
is 409 `CONSULTATION_DRAFT_CHANGED`; a retry of a save that already went
through (same content and form version, stored `rowVersion` one higher)
answers the stored draft. At most 60 saves per member per minute (429,
counted per ehr-api task).

**List for this patient**: `{ "items": [draft without content] }`, newest
save first, at most 20. **Read one**: the draft with `content`. **Discard**:
`204`, safe to repeat; the database deletes the author's own draft (expired
or not) and audits it.

**My drafts** (all patients, this facility):

```json
{ "items": [ { "draftId": "uuid", "encounterId": null, "savedAt": "…", "expiresAt": "…",
    "patient": { "patientId": "uuid", "fullName": "…", "sex": "female", "dateOfBirth": "1990-05-01",
                 "healthIdLast4": "AA22" } } ],
  "hiddenCount": 1 }
```

A draft for a patient the author can no longer read for direct care is not
listed; it is counted in `hiddenCount` (and still deleted on time). At most
50, newest save first.

Drafts are deleted 7 days after the last save, except while a legal hold
(0096) names the patient or the author (owner decision Q138 A, 23 November
2026): a hold overrides lifecycle deletion
(DATABASE.md), so the draft is kept, unreadable once expired, until the hold
is released.

Another member's draft, an expired one, a discarded one and one whose
patient's grant has ended all answer 404 `CONSULTATION_DRAFT_NOT_FOUND`: the
database shows the author only their own unexpired drafts of patients they
may read now. A read or save refused so is audited as other clinical reads
are (`failure`, reason `not_found`).

Audit (never the content): `ehr.consultation-draft.create`, `.update`,
`.read` and `.list`, naming the patient, with `sizeBytes` as stored;
`.discard` by the database (`success`, or `failure` with reason `not_found`
when nothing was deleted, naming the patient only if it exists);
`my-consultation-drafts` writes one `.list` row and one `.list.shown` row per
patient shown (the database); `.expire` per draft by the sweeper (system
actor, the run's correlation id) or by a create that clears the author's own
expired draft (the author as actor).

## MY-1. "Ordered by me" (Release B, migration 0143; not live until signed)

Akos P1-4. The planned contract's "MY-1" is the spec; this section is what is
built. One list of the lab requests and prescriptions this member ordered at
this facility (`created_by_membership_id` is the session's membership), so
doctors stop using the lab and pharmacy work queues.

### `GET /api/v1/ehr/my-orders`

`X-Facility-Id`, `X-Purpose-Of-Use: direct-care`. No single permission: lab
rows need `ehr.lab-request.read` and prescription rows
`ehr.prescription.read`; `kind=all` lists what the member may read; neither,
or a kind asked without its permission, is 403 `PERMISSION_DENIED`. No patient
in the path or query. `Cache-Control: no-store`.

| Parameter | Values | Default |
|---|---|---|
| `kind` | `all`, `lab`, `prescription` | `all` |
| `state` | `open` (draft, active, on hold) or `all` | `all` |
| `since` | `YYYY-MM-DD` (a Lagos day), today or earlier, at most 2 years back | 90 days ago |
| `limit` | 1-50 | 25 |
| `cursor` | from the last answer | none |

The reach: open orders of any age, plus ended ones (completed or cancelled)
created on or after `since` (Q123 A). Orders entered in error are never
listed. Newest first. A cursor is valid only for the member, facility and
filters it was issued with. It carries the first page's `since`: a later page
sent without `since` uses it (so "Load more" after Lagos midnight still
works), and one sent with a different `since` is 400 `INVALID_CURSOR`.

```json
{ "items": [
    { "kind": "lab_request", "orderId": "uuid", "encounterId": "uuid",
      "patient": { "patientId": "uuid", "fullName": "Amaka Okafor", "sex": "female",
                   "dateOfBirth": "1990-05-01", "healthIdLast4": "AA22" },
      "display": "Full blood count", "status": "active", "priority": "urgent",
      "createdAt": "…", "updatedAt": "…",
      "ownProgress": { "status": "results_ready", "receivedAt": "…", "collectedAt": "…", "lastResultAt": "…" },
      "orderRoute": null } ],
  "hiddenCount": 2, "hiddenCountComplete": true, "since": "2026-08-22", "nextCursor": null }
```

- `display`: the stored test or medicine name. `priority`: the lab request's;
  a prescription's 0125 priority when set, else `null`.
- `ownProgress`: ORD-3's shapes and statuses, asked once per kind for the
  page with ORD-3's several-patient form (both kinds at once; audited per
  patient by ORD-3), all within 4 seconds; a patient Identity refused or
  could not check, and whatever has not answered by then, is `unknown`.
  Against a pharmacy-api or lab-api without that form (`404`), ehr-api asks
  once per patient and kind, at most 6 at once across the page, within the
  same 4 seconds; each patient that answered by then keeps its answer, so
  one slow or stalled patient is `unknown` alone. A draft is `not_received`.
- `orderRoute`: the order's route summary (sections 21-24), `null` when it
  was read and there is none, and left out when it could not be read.
- `patient`: the waiting-list card (EHR-C7); never a full Health ID.
- **Access ended:** a row is listed only while the member may read that
  patient's records now for direct care (a consent grant, 0131's own-facility
  opening included; never break-glass). Other matching orders are counted in
  `hiddenCount` and never shown. An empty page still carries `hiddenCount`.
- **The count:** worked out on the first page and carried by the cursor to
  later pages. It counts over at most the newest 20,000 matching orders and
  asks about at most 1,000 more patients (newest order first); past either,
  `hiddenCountComplete` is `false` and `hiddenCount` is a lower bound ("at
  least N").
- **Bounded pages:** a page stops after 1,000 patients asked or 5,000 orders
  read, whichever comes first, so a page may hold fewer rows than `limit`, or
  none, while `nextCursor` is set. Keep loading while `nextCursor` is not
  null; never treat a short page as the end.

Audit (by the database): one `ehr.my-orders.list` row (kinds, open only,
since, count, `hiddenCount` and `hiddenCountComplete` on the first page,
`hasMore`, patients asked, patient ids shown) and one
`ehr.my-orders.list.shown` row per patient shown, on every read.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. (also content with a NUL character or an unpaired surrogate) |
| 400 | `CONSULTATION_DRAFT_TOO_LARGE` | This draft is too large to save (limit 256 KB). Remove pasted text or split the note. |
| 400 | `IDEMPOTENCY_KEY_REQUIRED`, `PURPOSE_OF_USE_REQUIRED` | as today |
| 403 | `CONSENT_REQUIRED`, `PERMISSION_DENIED` | as today |
| 404 | `CONSULTATION_DRAFT_NOT_FOUND` | This draft was not found. It may have been finished, discarded or kept for more than 7 days. |
| 404 | `CLINICAL_RESOURCE_NOT_FOUND` | as today (the visit) |
| 409 | `CONSULTATION_DRAFT_EXISTS` | You already have a saved draft for this visit. Open it to carry on. (with `draftId`) |
| 409 | `CONSULTATION_DRAFT_CHANGED` | This draft was saved from another tab or device. Reload it before you carry on. |
| 409 | `VISIT_ENTERED_IN_ERROR`, `IDEMPOTENCY_KEY_REUSED` | as today |
| 409 | `REQUEST_IN_PROGRESS` | An operation with this Idempotency-Key is already in progress (create) |
| 409 | `IDEMPOTENCY_RESULT_UNAVAILABLE` | The prior operation result is unavailable (a create replayed after its draft was discarded or expired) |
| 429 | `CONSULTATION_DRAFT_SAVE_LIMITED` | Saving too often. Your draft will save again in a few seconds. |
| 503 | `CONSULTATION_DRAFTS_UNAVAILABLE` | Drafts cannot be saved right now. Keep this page open and try again. (also on a database without 0141) |

### Database (0141)

- `ehr.consultation_drafts`, under forced row-level security. The author's
  policies (select, insert, update) call `ehr.is_consultation_draft_author`
  (SECURITY DEFINER): the session's own account, membership and facility, an
  active membership with `ehr.note.write`; reads and saves also need an
  unexpired draft. They check the patient's consent too
  (`ehr.context_allows`): read needs `read_records`, insert and update
  `write_records`. The EHR runtime has no DELETE; the owner may read and
  delete, for 0141's functions only.
- A guard sets the times, the size and the version, and refuses a move to
  another patient, author or visit.
- Content is stored as jsonb (key order not kept; size measured as stored),
  protected as note bodies are, by row-level security and the database's
  encryption at rest (no application-level encryption in ehr-api).
- SECURITY DEFINER, EHR runtime: `ehr.list_my_consultation_drafts()`,
  `ehr.sweep_consultation_drafts(batch)` (ehr-api runs it every 10 minutes),
  `ehr.discard_consultation_draft(draft, patient)` and
  `ehr.expire_my_consultation_draft(patient, visit)`. The sweeper and the
  on-demand expiry skip drafts under a legal hold through
  `ehr.consultation_draft_held(patient, account)`, which is
  `platform.legal_holds`' owner's (its policy alone reads the holds) and run
  only by 0141's own functions.

## EHR-C8b. Vitals marked entered in error (Release B, migration 0142; not live until signed)

Akos P1-14 and the QA question "mark the QA test vitals record entered in
error". The planned contract's "EHR-C8b" is the spec; this section is what is
built. One vitals reading can be withdrawn for good, without entering the
whole visit in error (EHR-C8a). It cannot be undone: to fix a mistake, record
the vitals again.

### `PATCH /api/v1/ehr/patients/:patientId/encounters/:encounterId/vitals/:vitalId`

`X-Facility-Id`, `X-Purpose-Of-Use: direct-care`, permission `ehr.vital.write`
and the patient's `write_records` consent, as a correction. UUIDs only. No
Idempotency-Key: the row version protects it. Body, exactly these fields:

```json
{ "expectedRowVersion": 2, "status": "entered_in_error", "changeReason": "Recorded on the wrong patient" }
```

- `expectedRowVersion`: whole number, 1 or more (the reading's `rowVersion`).
- `status`: only `entered_in_error`.
- `changeReason`: required, trimmed, 3 to 500 characters.

The reading is locked (`FOR UPDATE`) before the checks. `200`: the reading as
`GET .../vitals/:vitalId` answers it, with `status: "entered_in_error"`,
`statusChangedAt` and the new `rowVersion`.

Audit: `ehr.vital.update`, naming the patient and the reading, with
`enteredInError: true`; never the typed reason or the values. The reason, who
and when, and the prior row are kept in `ehr.record_versions` (0004's version
trigger). A refusal is audited as today: a reading of another visit, patient
or facility (or none) writes a `failure` row with `reason: not_found`, as a
correction does, and answers 404 `VITAL_NOT_FOUND`.

### `status` on every vitals answer

Every answer that returns a reading (the list, the read, a create and its
replay, the one-call consultation's vitals, this PATCH) carries `status`
(`recorded` or `entered_in_error`) and `statusChangedAt` (null while
recorded). A correction answers the correction, as today: it can only be made
on a recorded reading.

| Read | Readings entered in error |
|---|---|
| `GET .../encounters/:encounterId/vitals` | Left out by default. `?includeEnteredInError=true` lists them with their status (`true` or `false` only; a cursor is valid only for the choice it was issued with). |
| `GET .../vitals/:vitalId` | Still answered, with `status`. |
| `GET .../vitals/:vitalId/corrections` | Still answered, as today (no `status`: read it on `GET .../vitals/:vitalId`). |
| `GET /ehr/patients/:patientId/vitals/latest` (EHR-C3) and the chart summary (EHR-C4) | Left out: the next newest reading is used. |
| The patient's own record and patient chat; staff record evidence and staff chat | Left out (and their search chunks drop out at the next refresh). The patient's own read policy leaves them out in the database too. |
| `POST .../vitals/:vitalId/corrections` | Refused: 409 `VITAL_ENTERED_IN_ERROR`. |

On a database without 0142 every reading reads as `recorded`, and the PATCH
answers 503 `VITALS_STATUS_UNAVAILABLE`.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. (another status, a reason under 3 or over 500 characters or of only spaces, an unknown field) |
| 400 | `CHANGE_REASON_REQUIRED` | Please say why you are changing this. (no `changeReason`) |
| 400 | `PURPOSE_OF_USE_REQUIRED` | as today |
| 403 | `CONSENT_REQUIRED`, `PERMISSION_DENIED` | as today |
| 404 | `VITAL_NOT_FOUND` | These vitals were not found. |
| 409 | `VITAL_ALREADY_ENTERED_IN_ERROR` | These vitals are already marked as entered in error. |
| 409 | `VITAL_ENTERED_IN_ERROR` | These vitals were marked as entered in error. Record new vitals instead. (on a correction) |
| 412 | `VERSION_CONFLICT` | Someone else changed these vitals. Reload them and try again. (also on a correction) |
| 503 | `VITALS_STATUS_UNAVAILABLE` | This cannot be done right now. Please try again. |

### Database (0142)

- `ehr.vitals.status` (`recorded`, the default and every existing row, or
  `entered_in_error`) and `status_changed_at` (null exactly while recorded).
- `ehr.guard_vital_status()`, before `vitals_versioned`: a new reading is
  recorded (else 23514 `VITAL_STATUS_INVALID`); the one change is recorded to
  entered in error, changing nothing else, with the time set by the guard;
  after it the row never changes again (55000 `VITAL_ENTERED_IN_ERROR`), so it
  cannot be undone or corrected. Rows still cannot be deleted.
- `vitals_patient_self_read` (0067) gains `status = 'recorded'`.
- `vitals_entered_in_error_hidden`, a restrictive read policy: a reading
  entered in error is seen only by a session that sets `app.vitals_status`
  to `0142`, which this release's ehr-api does in every staff transaction.
  An older ehr-api image on this schema (during the rolling deploy, or after
  a rollback) never sees one: it drops out of that image's latest vitals,
  chart summary, lists, reads, staff chat and evidence, and that image's
  correction of it answers not found instead of failing.
- No index is added: every reader tests the status through `to_jsonb` (so it
  also runs on a schema without 0142), which no partial index could serve.
  Latest vitals use today's indexes.
- No grant change. Old ehr-api images keep working: they never name the
  columns and write only recorded readings.
- Rollout: this release's ehr-api before 0142 (it runs on a schema without
  it) or right after it. An older image's staff record evidence hashes each
  vitals row as a whole, which gains the two columns, so an older image that
  refreshes vitals evidence on the new schema embeds those chunks again (and
  this image, which leaves both columns out, once more).

### Screen notes

- Offer "Entered in error" on each vitals row of a visit. Ask for the reason
  (required), send `expectedRowVersion`, then read the list and "Latest
  vitals" again.
- History may show withdrawn readings struck through, labelled "Entered in
  error", with `includeEnteredInError=true`.
- On `VITAL_ALREADY_ENTERED_IN_ERROR`, treat it as done. On
  `VERSION_CONFLICT`, reload and ask again.

## VIT-1. Soft "abnormal" vitals warnings (Release B, no migration)

Akos P1-11. The planned contract's "VIT-1" is the spec; this section is what
is built. It needs EHR-C8b (readings entered in error get no warnings and are
not in latest vitals). Warnings come from a fixed adult table in ehr-api
(`vitals/usual-ranges.ts`), version `2026-11-adult-1`, worked out each time
and never stored. They never block a save. `approvedBy` stays `null` until
Health ID's named clinical lead signs the table off (owner decision Q124 A).

### New hard rule

On a vitals create, the one-call consultation's vitals, and a correction:
the diastolic must be lower than the systolic, else 400
`BLOOD_PRESSURE_ORDER_INVALID` "The lower blood pressure number (diastolic)
must be less than the upper one (systolic). Check the reading." Rows already
stored are not touched. The hard limits of today (`VALIDATION_FAILED`,
`BLOOD_PRESSURE_INCOMPLETE`) are unchanged and checked first.

The rule is checked only for a new write, after the `Idempotency-Key` is
looked up: a retry of a create, a correction or a consultation that an older
image saved (when a diastolic equal to the systolic was allowed) replays the
saved answer instead of answering 400.

### `GET /api/v1/ehr/vitals/usual-ranges`

`ehr.vital.read`, `X-Facility-Id`; no patient, no consent check, no patient
audit; `Cache-Control: private, max-age=3600`.

```json
{ "version": "2026-11-adult-1", "appliesTo": "adults (18 and over)", "approvedBy": null,
  "ranges": [ { "measure": "pulseBpm", "level": "far_outside_usual", "atOrBelow": 40 }, … ] }
```

Each band names its bounds: `from` and `to`, `atOrBelow` and `atOrAbove`
(inclusive), or `below` and `above` (exclusive). Where bands overlap, the most
serious level applies (`check_entry`, then `far_outside_usual`, then
`outside_usual`).

| Measure | `outside_usual` | `far_outside_usual` | `check_entry` |
|---|---|---|---|
| Breathing rate | 9-11, 21-24 | 8 or below, 25 or above | 61 or above |
| Oxygen % | 92 up to (not including) 96 | below 92 | below 50 |
| Systolic | 91-100, 180-219 | 90 or below, 220 or above | above 300 |
| Diastolic | 40 or below, 110 or above | | above 200 |
| Pulse | 41-50, 111-130 | 40 or below, 131 or above | above 250 |
| Temperature °C | 38.1-39.0 | 35.0 or below, 39.1 or above | below 30, above 44 |
| Height, weight | none | none | none |

For the clinical lead's sign-off (Ola's review of #297): NEWS2 also scores
35.1-36.0 °C, which this draft table leaves without an `outside_usual` band
(35.4 °C gives no warning, and the low-temperature message says "Usual for
adults: 35.1 to 38"). Either add that band (and make 36.1 the usual low), or
keep the table and record why (for example, axillary or infrared readings run
low). The table is the agreed draft until then.

### Warnings on answers

The vitals create answer (`201`, and its replay) and the correction answer
gain `warnings` and `usualRangesVersion`. A correction's warnings are for the
values after it (its values over the reading's own). A replay of either, once
the reading is marked entered in error, carries `warnings: []`:

```json
{ "warnings": [
    { "measure": "pulseBpm", "value": 135, "level": "far_outside_usual",
      "code": "VITAL_FAR_OUTSIDE_USUAL_RANGE",
      "message": "Pulse is very high: 135 a minute. Usual for adults: 51 to 110." } ],
  "usualRangesVersion": "2026-11-adult-1" }
```

`warnings` is `[]` when nothing is outside the usual range. Codes:
`VITAL_OUTSIDE_USUAL_RANGE`, `VITAL_FAR_OUTSIDE_USUAL_RANGE`,
`VITAL_CHECK_ENTRY` ("Check this entry: a temperature of 45 °C is very
unlikely."). `GET /ehr/patients/:patientId/vitals/latest` gains
`usualRangesVersion`, and each measure gains `warning` (the same object, or
`null`; for `bloodPressure`, the more serious of the two halves; `null` for
height and weight). The chart summary (EHR-C4) and the one-call consultation
answer are unchanged. Warnings are worked out for every patient from the
adult table; the screen shows them only for patients 18 and over. Nothing is
stored and no audit field changes.

| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. (bad `kind`, `state`, `since`, `limit`, or a day after today, by the service's clock or the database's) |
| 400 | `MY_ORDERS_SINCE_TOO_OLD` | You can look back up to 2 years. Choose a later date. |
| 400 | `INVALID_CURSOR` | Pagination cursor is invalid |
| 400 | `PURPOSE_OF_USE_REQUIRED` | as today |
| 403 | `PERMISSION_DENIED` | as today |
| 503 | `MY_ORDERS_UNAVAILABLE` | Your orders cannot be listed right now. Please try again. (also on a database without 0143) |

### Database (0143)

- `ehr.list_my_orders(kinds, open_only, since, cursor…, limit)`, SECURITY
  DEFINER, EXECUTE for the EHR runtime only. It checks the session (an
  active, unheld membership here, direct care, the per-kind read permission),
  walks the member's orders newest first, asking the session's own rule once
  per patient (`ehr.context_allows(patient, facility, 'read_records')`), until
  the page is full or its bounds are reached, and says where the next page
  resumes; on the first page it counts the rest (bounded); it returns the
  cards and writes the audit rows.
- Indexes on `(facility_id, created_by_membership_id, created_at desc, id
  desc)` for `ehr.prescriptions` and `ehr.lab_requests`.
- `prescriptions_scan_my_orders` and `lab_requests_scan_my_orders`: the
  tables' owner may read them only while the function runs (its walk, count,
  audit rows and cards), so it can count orders of patients the member can
  no longer read. The function writes an owner-only marker for its own
  transaction (`ehr.my_orders_scans`) just before its walk and deletes it
  just before it returns (0130's marker pattern); the cards are read under
  it, so a consent that ends during the call never drops a row the audit
  names as shown. Every other owner-run function and trigger that reads
  these tables sees exactly what it saw before 0143 (0133's own-pharmacy send
  and withdrawal included, in the suite), and the owner without a session
  sees nothing. Each policy asks the marker once per statement, and is named
  to sort after the tables' other read policies, which PostgreSQL asks in
  reverse name order: inside the function, 0005's consent test is never
  asked per row (0143's post-check held the order when 0143 was applied).
  Since 0154 (ORD-12, below), `prescriptions_scan_refills` sorts after
  `prescriptions_scan_my_orders` on `ehr.prescriptions`, so it is asked
  first there and 0143's policy second: outside 0154's two refill readers
  it is one InitPlan per statement that answers false, so inside this
  function the consent test is still never asked per row (measured on the
  refills suite's fixture under a NOSUPERUSER NOBYPASSRLS owner, in another
  facility's pharmacist's session with 0143's marker held: all 262
  prescriptions read, the consent test asked 0 times, each marker's test
  once). 0154's post-check and the refills
  suite (case 1l) hold that no other read policy of `ehr.prescriptions`
  sorts between the two. No `hid_` role but the owner is a member of either
  table's owner (a post-check). The runtime roles' own reads of these tables
  are unchanged.

### Screen notes

- Tabs All, Lab, Prescriptions, and "Open only" (`state=open`). Show the
  name, sex, date of birth, `•••• healthIdLast4`, the test or medicine,
  status, priority and ORD-3's progress words.
- "Showing the last 90 days and everything still open", with "Look further
  back" (sets `since`).
- When `hiddenCount` is above 0: "N more orders are for patients whose records
  you can no longer open." When `hiddenCountComplete` is `false`: "At least N
  more orders …".
- A row opens the visit's order by `patientId`, `encounterId` and `orderId`,
  through the usual consent check.

## ID-7. Unknown patient record (Release B, migration 0145; not live until signed)

Akos P0-4 and P0-1. The planned contract's "ID-7" is the spec; this section is
what is built, and lists where it differs. Owner decisions applied: Q100 B (404
`PATIENT_NOT_FOUND`), Q109 (no daily limit) and Q127 A (the record stays a merge
source while unknown; the merge itself is ID-8, Release C). The open point on
the sealed QA facility is built as recommended: it may make unknown records,
and each is a sealed QA patient. A sealed demo facility is refused.

A record for a person who cannot say who they are. It is a real patient with
a Health ID, so visits, vitals, notes, orders and lab and pharmacy work attach
to it as usual. It is marked `recordKind: "unknown"`, has no login, no NIN and
no phone, and is found only at the facility that made it.

### What 0145 changes

- **Differs from the plan:** `identity.patients` gains no column. The record
  (the facility that made it, the label `U-0001` and up per facility, the
  reason, the status, the encrypted arrival note, who identified it, the held
  details and candidates, the approver's decision) is on a new owner-only
  table, `identity.unknown_patients`. Only this migration's functions read or
  write it.
- The record kind is derived: `unknown` while the record is open, in review or
  cancelled (or merged, ID-8), `standard` once identified or confirmed
  separate. `dateOfBirthEstimated` is true while it is unknown and has a date
  of birth. `identity.patient_record_kind(patientId)` answers the kind for the
  Identity runtime. So no identity table is locked against its readers when
  0145 is applied.
- An unknown record never has a login: a trigger on `identity.patients`
  refuses an account on it (`PATIENT_RECORD_UNKNOWN`).
- 0131's `identity.own_facility_basis` gains `created_here`: made as unknown
  at this facility, not cancelled or merged. It lasts after identify and
  confirm-separate, so doctors keep the PIN-free opening and ID-6 can add the
  NIN afterwards.
- 0132's `identity.staff_patient_search` adds `record_kind` to its answer. An
  unknown record is never found by search everywhere or by emergency search;
  at its facility a Health ID alone finds it (the wristband).
- A NIN is never attached to a record that is still unknown (a trigger on
  `identity.patient_identifiers`). ID-6's route answers such a record 409
  `PATIENT_NOT_IDENTIFIED` ("Identify this patient before adding a NIN.")
  before QoreID is asked.
- Placeholder names ("Unknown", the label) fill `first_name` and `last_name`
  while the record is unknown; screens show `displayName`, never those.

### Routes

All under `/api/v1/identity/unknown-patients`, with `X-Facility-Id`. POST
bodies carry `purpose: "healthcare-operations"`; GETs send
`X-Purpose-Of-Use: healthcare-operations` (else 400
`PURPOSE_OF_USE_REQUIRED`). Every POST needs `Idempotency-Key`; the same key
with the same body replays the answer with `replayed: true`, with another body
409 `IDEMPOTENCY_KEY_REUSED`. Each route sees only this facility's unknown
records: another facility's record, or a missing one, answers 404
`PATIENT_NOT_FOUND`, with the reason (`no_such_patient`, `other_facility`,
`not_unknown_record`) in the audit row. GETs answer `Cache-Control: no-store`.

| Route | Permission |
|---|---|
| `POST /` (make one) | `identity.registration.write` |
| `GET /?status=open\|all&limit=1..100&cursor=` | `identity.registration.write` |
| `GET /:patientId` | `identity.registration.write` |
| `POST /:patientId/identify` | `identity.registration.write` |
| `GET /:patientId/review` | `identity.registration.approve`, not the member who identified it |
| `POST /:patientId/confirm-separate` | `identity.registration.approve`, not the member who identified it |
| `POST /:patientId/cancel` | `identity.registration.approve` |

**Make one.** Body exactly as the plan: `gender` (required; `female`, `male`,
`intersex`, `other`, `unknown`), `estimatedAgeYears` (optional, 0-120, stored
as 1 July of this Lagos year minus the age, with `dateOfBirthEstimated: true`),
`unknownReason` (`unconscious`, `confused`, `unaccompanied_child`,
`cannot_communicate`, `other`), `arrivalNote` (optional, 1-1000 characters,
encrypted; never in a list, log or audit row). Answer `201` (`200` on a
replay):

```json
{ "patientId": "uuid", "recordKind": "unknown", "label": "U-0007",
  "displayName": "Unknown patient U-0007", "sex": "male", "dateOfBirth": "1991-07-01",
  "dateOfBirthEstimated": true, "ninStatus": "not_verified", "status": "open",
  "createdAt": "2026-11-19T14:05:00.000Z", "openDays": 0, "overdue": false, "version": 1,
  "hid": "HID-...", "replayed": false }
```

`hid` is in this answer only, for the wristband. No duplicate check runs at
creation. At 20 records in one Lagos day at one facility, Identity logs
`identity.unknown_patient.facility_daily_high` with the facility id and the
count only.

**List.** Newest first, default `status=open`, default `limit` 25, `nextCursor`
for the next page. Cards: `patientId`, `recordKind`, `label`, `displayName`,
`sex`, `dateOfBirth`, `dateOfBirthEstimated`, `healthIdLast4`,
`unknownReason`, `ninStatus`, `status` (`open`, `sent_for_review`,
`identified`, `cancelled`; `merged` is kept for ID-8), `createdAt`,
`openDays`, `overdue` (open or in review for more than 30 days) and `version`.
Never the arrival note.

**Read one.** The card plus `arrivalNote` (or `null`).

**Identify.** ID-2's fields (`firstName`, `lastName`, `dateOfBirth`,
optional `gender`, and `phone`, `addressLine`, `city`, `stateCode`, `lga`
together, required unless the person is under 18 on today's Lagos date) plus
`expectedVersion`. A `gender` left out keeps the sex recorded when the record
was made. ID-2's possible-duplicate rule runs (the same date of birth and last
name or swapped names, the same phone; among active standard patients the
facility's seal allows, identified unknown records' held phones, and open
registrations without a NIN and other unknown records in review, at
facilities of the same seal only: a QA record never counts a real one, or the
reverse). Answer `200`, the card plus:

- `outcome: "identified"`, "Patient identified. Their NIN is not verified
  yet.": no candidate; the record is now `standard`, with the given names and
  date of birth, and search finds it as any ID-2 patient.
- `outcome: "sent_for_review"`, "This may be someone who is already
  registered. An approver will review it.": the details are held and the
  record stays unknown and hidden. The caller never sees a candidate.

**Differs from the plan (the clinical owner's recommendation, Ola on #302):**
the phone and address are kept, encrypted, on the unknown record's row (with
the phone's lookup hash), facility-held and unverified as ID-2 keeps a desk's
contact, never copied to the patient's own contact (the sign-in and
enrolment match key). So an identified patient is not found by phone search
until someone records the phone through the usual patient routes. That
contact is covered:

- an NDPA erasure or account deletion erases it (0114's eraser, replaced in
  0145);
- a cancel nulls it, with the held details;
- ID-2's registration counts an identified record's held phone as a phone
  match, and a record in review whose held details match as an open
  registration.

Moving it into ID-2's contact tables comes with ID-8.

**Review (the approver).** `GET /:patientId/review`, for a record in review,
by an approver who did not identify it. Answer `200`:

```json
{ "patientId": "uuid", "label": "U-0007", "status": "sent_for_review", "version": 3,
  "identifiedAt": "2026-11-20T08:00:00.000Z",
  "heldDetails": { "firstName": "Ada", "lastName": "Obi", "dateOfBirth": "1990-05-01", "sex": "female" },
  "openRegistrationCount": 1,
  "candidates": [ { "position": 1, "fullName": "Ada Obi", "dateOfBirth": "1990-05-01", "sex": "female",
    "healthIdLast4": "4K2M", "matchReasons": ["date_of_birth", "first_name", "last_name"], "active": true } ] }
```

Each candidate is shown as it is now, never with its patient id or full
Health ID, and only if the facility's seal allows it. The database writes
`identity.unknown-patient.review` and one `identity.unknown-patient.review.shown`
per candidate, naming that candidate. Not in review: 409
`UNKNOWN_PATIENT_NOT_IN_REVIEW`; the member who identified it: 403
`UNKNOWN_PATIENT_SECOND_PERSON_REQUIRED` ("Another approver must review this.
You identified this patient.").

**Confirm separate.** `{ "expectedVersion": 3, "reason": "8-500 characters",
"purpose": "healthcare-operations" }`. Only for a record in review; read the
review first. The held details are applied (a sex not held keeps the one
recorded at creation) and the record becomes `standard` (status
`identified`).
`outcome: "identified"`, "Confirmed as a separate patient."

**Cancel.** The same body. Only while open or in review and nothing clinical
is attached (no visit that is not cancelled or entered in error; no note,
vitals, prescription, lab request, diagnosis, allergy or document). The
patient becomes `inactive`; an open waiting-list entry for it is closed as
`cancelled` (its own `ehr.visit-queue.update` audit row); the held details and
contact are nulled. `outcome: "cancelled"`, "Unknown patient record
cancelled."

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | "Check the highlighted fields." |
| 400 | `PHONE_REQUIRED` | "Enter the patient's phone number and address. Only a child can be identified without them." |
| 400 | `PURPOSE_OF_USE_REQUIRED`, `IDEMPOTENCY_KEY_REQUIRED` | existing |
| 403 | `PERMISSION_DENIED` | "You do not have permission to do this." |
| 403 | `UNKNOWN_PATIENT_NOT_AVAILABLE` | "Unknown patient records cannot be made at this facility." (a sealed demo facility) |
| 403 | `UNKNOWN_PATIENT_SECOND_PERSON_REQUIRED` | "Another approver must confirm this. You identified this patient." |
| 404 | `PATIENT_NOT_FOUND` | "No such patient." |
| 409 | `UNKNOWN_PATIENT_ALREADY_IDENTIFIED` | "This patient has already been identified." |
| 409 | `UNKNOWN_PATIENT_NOT_IN_REVIEW` | "This record is not waiting for review." |
| 409 | `UNKNOWN_PATIENT_HAS_RECORDS` | "This record already has clinical records, so it cannot be cancelled. Merge it into the right record instead." |
| 409 | `UNKNOWN_PATIENT_CANCELLED` | "This record was cancelled." (not in the plan) |
| 409 | `IDEMPOTENCY_KEY_REUSED` | existing |
| 412 | `VERSION_CONFLICT` | "Someone else changed this record. Reload it and try again." |
| 503 | `UNKNOWN_PATIENT_UNAVAILABLE` | "Unknown patient records are not available right now." (a database without 0145) |

Audit: the database writes one row per success and per not-found
(`identity.unknown-patient.create`, `.list` plus one `.list.shown` per card,
`.read`, `.identify` with candidate counts and ids, `.review` plus one
`.review.shown` per candidate, `.confirm-separate`, `.cancel`), and one per
replay of create, identify and the decisions (`replayed: true`, since a
replay answers the card again). An identify replayed after the record was
cancelled answers 409 `UNKNOWN_PATIENT_CANCELLED`, as a fresh identify does.
Identity writes a `denied` row with the
refusal's code for every other refusal. No row holds a name, date of birth,
phone, Health ID or the arrival note.

### Elsewhere

- **Own facility (0131):** at the facility that made it, doctors, nurses and
  clinicians open the record with `POST /api/v1/identity/own-facility-access`
  and no PIN, before and after it is identified. Another facility has no
  basis and uses break-glass.
- **Search, `patient-lookup`, the staff patient profile (staff chat) and the
  waiting list** gain `recordKind` (`standard` or `unknown`); Identity reads it
  through `identity.patient_record_kind` where 0145 is applied. The
  waiting-list cards (EHR-C7) also gain
  `dateOfBirthEstimated`; ehr-api reads both from
  `ehr.visit_queue_record_kinds` where 0145 is applied, and leaves them out
  where it is not.
- **ID-2 (0130's registration, replaced in 0145):** a record that is still
  unknown is never a candidate. A stated Health ID that is this facility's
  unknown record answers 409 `PATIENT_RECORD_UNKNOWN` ("This Health ID belongs
  to an unknown patient record at this facility. Identify that record
  instead."). At another facility it is not a candidate, since that facility
  can neither identify nor link it before ID-8, but it sends the case to an
  approver (`review_required`, duplicate kind `stated_health_id`, no
  candidate), and the audit row keeps the record's patient id
  (`statedUnknownRecordPatientId`) for ID-8. A sealed QA or demo record never
  counts. No
  registration case can resolve to a record that is still unknown (a trigger);
  the approver's link answers 409 `PATIENT_RECORD_UNKNOWN` ("This record is not
  identified yet, so it cannot be linked. Identify it first."). A replay of a
  registration is audited (`replayed: true`). Accepted exception: a replay of
  the approver's ID-2 decision answers the case again without an audit row;
  only the same approver with the same key and body can make it.
- **ID-6's NIN link:** another facility asking about this facility's unknown
  record gets the usual 403 `NIN_LINK_NOT_PERMITTED` first, as for any patient
  that is not its own.
- **Cancel's check** reads the clinical tables as their owner, through
  policies that open only while `identity.decide_unknown_patient` holds its
  marker (0130's pattern), so no other owner-run function reads more than
  before.

### Decided (the clinical owner's recommendations, Ola on #302)

- **The daily `identity.unknown_patient.overdue` log line:** built in the next
  migration after Release B (a small owner definer and a sweeper, like
  `outreach-retention.sweeper.ts`), live within 30 days of go-live, before it
  could first fire. Until then `overdue` is on every card; nothing is closed
  automatically.
- **`PatientRegistered`: decided, not emitted**, at creation or at
  identification. Its only consumer addresses the patient, and an unknown or
  just-identified record has no one to notify. Revisit only if a real
  consumer appears (for example ID-8's merge).

Screen notes: as the plan. Show `displayName` and the label, "Estimated age"
when `dateOfBirthEstimated`, and "NIN Not Verified". On `sent_for_review`
show the message and nobody else's details. After `identified`, offer
"Verify NIN" (ID-6). Never show `firstName`/`lastName` of a record whose
`recordKind` is `unknown`.

## ORD-12. Prescription refills (migration 0154, provisional; not live until signed)

Owner decision Q131 A of 19 November 2026 ("yes to refills"), built to the
clinical owner's design note on hid-system#258 (Ola, 23 November 2026),
Rahman's review of it and Ola's answers (both 23 November 2026; the answers
win where they differ from the note), and to the clinical owner's decisions
of 24 November 2026: D8 (the two refill readers read the prescriptions under
a scan marker, "The refill scan marker" below), D9 (an expiry for refills:
their last day, `ehr.prescription_refills_end_on` below) and D10
(confirmations: with refills the duration is how long one fill lasts;
refills need 0125's setting on; the open refills' 3-second limit stays as a
guard). The planned contract's ORD-12 section is the spec. Migration 0154
needs 0001-0146 and 0148 applied and checks that in its section 0; its
number is provisional (the next after 0148-0153), and nothing here is live
until the owner signs the declaration that names it. The services' part
(ehr-api's `refillsAllowed`, pharmacy-api's fill number, refusals, refills
and one row per item, the event-dispatcher's `fillNumber`,
`@hid/api-client`) is "The services" below. Recording a fill above 1 sits
behind `PRESCRIPTION_REFILLS_ENABLED`, off by default and separate from
0125's setting; with it off no refill is recorded.

Release order: 0147, 0148, 0149-0153, then 0154; then the event-dispatcher
that accepts `fillNumber` on `MedicationDispensed` (an older one fails such
an event for good); then pharmacy-api; then ehr-api and the staff front
ends; the setting on last (pharmacy-api's, then ehr-api's, never ehr-api's
first, so no prescriber sets refills the pharmacy cannot record), and only
once both staff front ends (health and `apps/pharmacy`) handle more than one
fill per item. The first
refills-aware pharmacy-api gives one row per item whatever the setting (the
latest fill, its fill number, and 0154's readers), so it needs 0154: on a
database without 0154's `pharmacy.dispensings.fill_number` it answers
`GET /api/v1/health/ready` 503 `PHARMACY_SCHEMA_NOT_READY` (still live), so a
deploy that reaches such a database fails its health check and the running
tasks stay, instead of every work-item request answering 500. This
pharmacy-api, and any pharmacy-api built from a staging commit that contains
it, ships only after 0154 is applied.
Rollback floor: once any refill is recorded, pharmacy-api must not roll
back below that image (an older one joins dispensings one row per fill and
shows the item twice, with an arbitrary fill's ids). Turning the setting
off again stops new refills; recorded fills stay.
Grants files: after 0154 only the union may run, Release E's
`runtime-grants.sql` (49b378f5...) followed by 0154's block, byte for byte
(57e06a12...). The role bootstrap revokes every runtime grant before it
applies a file, so Release E's file alone, or Release C's (1c10c2e0...),
run after 0154 drops six grants: the two readers' EXECUTE from
`hid_pharmacy_runtime` and `hid_schema_test_runtime`, and the last-day
function's from `hid_ehr_runtime` and `hid_schema_test_runtime`. Once a
prescription with refills exists, ehr-api then cannot create one or make a
non-HOT update to one (the open refills' partial index runs the last-day
function as the writer: 42501), the work list says `refillsUnavailable`,
and the bootstrap still reports "provisioned and verified" (Rahman's
review of 25 November 2026).

What staff get: the prescriber sets refills 0-11 when writing the
prescription (left out: none) and never edits it afterwards; this
hospital's own pharmacy records up to 1 + refills fills on the one work item,
and a reversed fill still counts; a refill needs the prescription still
active, unchanged since the item was accepted, and the refills' last day
(the Lagos day) not past: the earliest of the prescription's end date, the
Lagos day it was written plus (refills + 2) times one fill's duration (one
fill's length after the course should have finished), and that day plus 365
(the clinical owner's decision D9, 24 November 2026; "Refills until <date>"),
and opens on the Lagos day of the item's latest fill not
reversed plus 3/4 of the prescription's duration in days, rounded up (the
refill interval: a new safety rule set by the clinical owner on 24 November
2026, with no override; for an earlier supply a clinician writes a new
prescription), so a prescription with refills needs a duration, and with
refills that duration is how long one fill lasts (one supply, not the whole
course: a 30-day supply is refilled from day 23; a 90-day course entered
there would hold each refill back until day 68), which the prescribe form
and the refusal say ("Duration of each fill"; confirmed by the clinical
owner, D10, 24 November 2026: decision 1 meant exactly that); a
prescription sent to another facility's pharmacy gets one fill, as today. Any change after the first fill, a hold then resume
included, ends the remaining refills (0101's version check, the owner
decision at 0101:48-54). The prescriber sees the refills allowed; the
prescriber is not told that a change ended the remaining refills (0154
leaves `ehr.withdraw_own_pharmacy_send` and 0133's and 0144's states and
steps as they are: a change after the first fill is the prescriber's own);
the pharmacy sees 0148's notice and the reader's closed reason, and a
refused refill with its reason. An owner's repair made in replica mode
writes no version, so it records nothing and ends no refill.

### The database (0154)

- `ehr.prescriptions.refills_allowed smallint`, nullable, no default, with
  the CHECK `prescriptions_refills_allowed_ck`: null, or 0-11, and 1-11 only
  with 0125's `duration_value` and `duration_unit` (the refill interval comes
  from the duration). A CHECK on the table, not a test in the dispensing
  check, because it fits 0125's model (the duration, like this column, is
  fixed at creation), so the prescription is refused when it is written,
  not at the pharmacy counter; ehr-api refuses it first (400
  `REFILLS_NEED_DURATION`). The coupling this brings (refills above 0 need
  0125's duration, so `PRESCRIPTION_REFILLS_ENABLED` needs
  `PRESCRIPTION_DISPENSING_DETAILS_ENABLED` on) is accepted by the clinical
  owner (D10). Null means none: every row written
  before 0154 and every row an image without ORD-12 writes (they name their
  columns). ehr-api sets it at creation only; its PATCH never names it. It is
  nullable so that 0148's fingerprint (`jsonb_strip_nulls`, "The database
  (0148)" above) changes for no existing prescription: a resume of an item
  whose hold 0148 recorded before 0154 still reads `resumed` (proved on a
  database taken from 0148 to 0154 by the runner), 0148's trigger function
  is not replaced (its md5 f61173d77be391a9e9c96db494827e82 is checked
  unchanged), and an owner's repair that sets the value after dispensing,
  in origin mode, shows as a change (`edited`). The EHR runtime's
  table-wide SELECT, INSERT and UPDATE cover the column.
- `pharmacy.dispensings.fill_number smallint not null default 1`, with the
  CHECK `dispensings_fill_number_ck` (1-12): 1 is the first fill, 2 and above
  refills. Every row recorded before 0154 reads 1 (0023's key allowed one
  per item, and the rows are immutable); an INSERT that names no fill number
  (Release A and B pharmacy-api, 0102's demo install) records fill 1, as
  today. The Pharmacy runtime's table-wide SELECT and INSERT cover it.
- `UNIQUE (work_item_id, fill_number)`, `dispensings_work_item_fill_number_key`,
  replaces 0023's unnamed `UNIQUE (work_item_id)`. One row per fill number:
  a second fill 1 (today's INSERT again) or two refills of one item with the
  same number recorded at once meet it. Two refills at once both pass the
  dispensing check (each holds the prescription FOR SHARE, which does not
  wait for the other); the second waits on the key and, once the first
  commits, fails 23505 under READ COMMITTED and 40001 under SERIALIZABLE
  (pharmacy-api's isolation, after its read of the item's dispensings);
  either way one fill is recorded. In origin mode a refill's number must be
  the next one (the dispensing check below), so two refills at once carry
  the same number at any isolation level; in replica mode (no check) the
  bound is on how many rows an item can have.
- `pharmacy.validate_dispensing()` (BEFORE INSERT, origin mode) is 0101's
  text with one block before its RETURN (md5
  69015652de60b9cb4ece428acba88eb2; the body without the block is 0101's
  17f7e8897bd2ab240332e4d2c9f757b7). The order-route branch, 0077's actor
  and work-item check and 0101's prescription check answer first, as
  before. Then, for `fill_number > 1`: a route-backed item, or an own
  item past `1 + coalesce(refills_allowed, 0)` fills, is refused 23514
  `NO_REFILLS_LEFT`; a refill whose number is not the next, 1 + every fill
  of the item (a reversed one included), is refused 23514
  `REFILL_NOT_NEXT_FILL`, DETAIL that count (so no number is skipped: a gap
  would leave pharmacy-api answering `PHARMACY_FILL_NUMBER_CHANGED` for
  good); a refill whose `dispensed_at` is after now (`clock_timestamp()`)
  is refused 23514 `DISPENSED_IN_FUTURE` (Rahman's review of 25
  November 2026, R4's two hardenings, and the clinical owner's calls of 26
  November 2026; pharmacy-api sends fills so far + 1 and never names
  `dispensed_at`, whose default is the time of the INSERT, so neither
  reaches it); an own item whose refills' last day,
  `ehr.prescription_refills_end_on` (the earliest of `ends_on`, the Lagos
  day written plus `(refills_allowed + 2)` fills' durations, and that day
  plus 365; the clinical owner's D9, 24 November 2026), is before today in
  Lagos (`(clock_timestamp() at time zone 'Africa/Lagos')::date`, whatever
  the session's time zone; the last day itself counts) is refused 23514
  `REFILL_PRESCRIPTION_ENDED`, DETAIL that day (`YYYY-MM-DD`); then the
  refill interval: a refill before the Lagos day of the item's latest fill
  not reversed (by `dispensed_at`) plus
  `ceil(0.75 × the duration in days)` (a day 1, a week 7, a month 30; at
  least 1), judged on today in Lagos, is refused 23514 `REFILL_TOO_SOON`,
  DETAIL that day (`YYYY-MM-DD`); with every fill reversed there is no
  wait. A backdated refill (entered later at its real time, after an
  offline period) stays allowed (the clinical owner, 26 November 2026), and
  the interval rule treats it as any refill: it is judged on the day it is
  entered, not on its `dispensed_at`, so it is recorded whenever a refill
  entered now would be (even if dated before its day), and its own
  `dispensed_at` then times the next refill (the reader says so too). The
  refills' last day is judged on today as well. A refill whose
  day would come after the refills' last day (a late fill: the interval
  from the latest fill runs past the last day) can never be recorded, so it
  is refused `REFILL_PRESCRIPTION_ENDED` at once, DETAIL the last day (today
  or later), never `REFILL_TOO_SOON` with a day on which it would be
  refused. The fills and
  their reversals are read as the owner, matched on the item. A first fill
  is not checked against `ends_on`, the refills' last day or the interval.
  On an own item whose prescription allows refills (`refills_allowed`
  above 0) a first fill whose `dispensed_at` is after now
  (`clock_timestamp()`) is refused 23514 `DISPENSED_IN_FUTURE`, as a refill
  is (the clinical owner's call on #258, 26 November 2026: its time starts
  the refill interval, so a future one would hold every refill back, and
  could have each refused as ended); a backdated one stays allowed. Any
  other first fill (a route-backed item, or `refills_allowed` null or 0) is
  checked as before (its `dispensed_at` not at all). The code is
  fill-neutral, for a first fill and a refill alike. The database suite's
  case 18 pins all of this. The values are those of the prescription
  row 0101 reads FOR SHARE, which must be active at the version the item
  was accepted at, so a refill after any change is refused 23514
  `PRESCRIPTION_SOURCE_NOT_DISPENSABLE`, as a first fill is. On a
  route-backed item, a fill after the first is refused `ORDER_ROUTE_CLOSED`
  first (the first fill completed the route).
- `pharmacy.claim_prescription_dispensing()` (0133 D14, AFTER INSERT,
  enabled always; md5 1a50612f5330a36c9b64d0d831c77812): fill 1 exactly as
  0133 made it (the item's live, undispensed claim is marked dispensed);
  fill 2 and above need the item's claim live, dispensed and its own (no
  order route) and change nothing; else 23514
  `PRESCRIPTION_SOURCE_NOT_DISPENSABLE` with DETAIL `sent_elsewhere` (the
  claim was released by a send elsewhere) or `not_claimed`. `dispensed_at`
  stays the first fill's for good, so 0133's and 0144's readers and 0148's
  "after dispensing" mean after the first fill; an acceptance (0144) after
  any fill is still refused `not_claimed` (refills need none). It reads only
  the claims, never `ehr.prescriptions`.
- `pharmacy.work_item_refills(uuid[])`, new (plpgsql, VOLATILE: it writes
  0154's refill scan marker, D8; SECURITY DEFINER, the owner's,
  `search_path` `pg_catalog, pg_temp`, every name schema-qualified; md5
  1563ae61481d70df74c493a497260d44). EXECUTE to `hid_pharmacy_runtime` and
  `hid_schema_test_runtime` only, here and in `runtime-grants.sql` (0154's
  block); PUBLIC has none. 0125's reader is not replaced. For at most 200
  requested work items (201, or a null array: 22023
  `WORK_ITEM_REFILLS_INVALID`), one row per own item (no order route) the
  session may read:

  | Column | Meaning |
  |---|---|
  | `work_item_id` | the item |
  | `refills_allowed` | the prescription's refills, null read as 0 |
  | `fills_recorded` | every fill row of the item, a reversed fill included |
  | `refill_open` | a fill is recorded, fewer than `1 + refills_allowed`, the prescription active at the version the item was accepted at (and for its encounter), `refills_end_on` not before today in Lagos, and `next_fill_on` today or past |
  | `closed_reason` | null while open and before the first fill; else the first that holds: `none_left`, `stopped` (on hold, completed, cancelled or entered in error), `changed` (active again but not at the accepted version: an edit, or a hold then resume), `ended` (no refill can be collected any more: the refills' last day has passed, or the next refill would open only after it, a late fill), `not_yet` (the refill interval is running; it opens on or before the last day) |
  | `next_fill_on` | the Lagos day the next fill may be recorded (the dispensing check's interval; with every fill reversed, the latest reversal's day): a later day while `not_yet`, today or earlier while open; null before the first fill and once closed for another reason |
  | `refills_end_on` | the refills' last day, the last Lagos day a refill can be collected (`ehr.prescription_refills_end_on`, below), whatever the item's state; null when the prescription allows no refill |

  A refill whose day would come after the last day (a late fill) can never
  be collected: it reads `ended` at once, with `next_fill_on` null and
  `refills_end_on` still ahead, as the dispensing check refuses it and the
  open refills leave it out; a refill whose day is the last day itself
  reads `not_yet` until that day and then opens (refills suite, case 17g:
  both, at the Lagos boundary, under far session time zones).

  A stop comes before a change because every status change is a new
  version too. `refill_open` is exactly what the dispensing check and the
  claim function ask of the next fill (the suite tries each item's next
  fill); it knows nothing of `PRESCRIPTION_REFILLS_ENABLED`, which
  pharmacy-api adds. "May read" is 0148's rule: the session's facility,
  `pharmacy.work-item.read`, and `pharmacy.work_items`' two read policies
  repeated as conditions (0133's own-work half first, about 0.1 ms a call,
  then the consent test, about 2 ms, so a pharmacist on the own-work basis
  never runs the consent test). It
  reads in three steps: the items, under the work items' own row-level
  security; their prescriptions, by id, in its one statement that reads
  `ehr.prescriptions`, under the refill scan marker (below: the owner then
  reads every row, so the function's own conditions decide, as they do
  under a superuser owner, who bypasses row-level security); and the answer,
  from those rows and the items' fills and reversals (whose own policies let
  the owner read them for an own item the session may read). Each
  prescription, fill and reversal is matched on the item's patient and
  facility, so a superuser owner and a NOSUPERUSER NOBYPASSRLS owner answer
  alike. A route-backed item, another facility's item, an item read without
  `pharmacy.work-item.read`, and a session without a facility give no row.
  Its text names `ehr.prescriptions`, so it joins 0133 D5's list of
  owner-run definer functions that read prescriptions (0133's suite's S7
  list, eleven with it); the suites that pin that list name it. VOLATILE,
  because it writes the marker: a READ ONLY transaction is refused (25006);
  pharmacy-api calls it only in its work list and its single read, both
  READ COMMITTED and read-write (no caller is read-only), and under READ
  COMMITTED each of its steps reads the latest committed rows, as each
  statement of pharmacy-api's request does. Cost, the 200 own rows a list
  shows, read by a pharmacist on the own-work basis (20,000 items in the
  facility, each filled once; 200 to 10,000 of them allowing 2 refills of
  30 days with a refill open), 3 calls in each of six runs, as the Pharmacy
  runtime: 0.053-0.072 seconds under the NOSUPERUSER NOBYPASSRLS owner and
  0.016-0.023 seconds under a superuser owner. Before the marker it took
  2.2-2.5 s under the NOSUPERUSER NOBYPASSRLS owner (the row-level security
  of `ehr.prescriptions` on those rows: 0133 D5's source read and 0005's
  consent test, per row); with the marker and the consent test asked first
  in its own conditions, 0.37-0.42 s (that test, about 2 ms a row, was
  nearly all of it); with the own-work half first, as now, the figures
  above. pharmacy-api asks it only for the own rows a list or a read shows
  (once per list, at most 200 ids); the list finds the items with a refill
  open through the next reader.
- `pharmacy.open_refill_work_items()`, new (plpgsql, VOLATILE, as the
  reader; SECURITY DEFINER, the owner's, `search_path` `pg_catalog,
  pg_temp`, every name schema-qualified; md5
  928d4e14fe8d7bff9ce717ef757a6974; EXECUTE as the reader's, here and in
  `runtime-grants.sql`), with its index
  `ehr.prescriptions_refills_facility_idx` on `ehr.prescriptions
  (facility_id, created_at, ehr.prescription_refills_end_on(created_at,
  refills_allowed, duration_value, duration_unit, ends_on)) WHERE
  refills_allowed > 0` (built empty under the file's
  lock: the column is new). No ids: the ids (`work_item_id`) of the
  session's own items whose refill is open now, by the reader's rule exactly
  (the same session tests and read policies; `refill_open` as above, the
  refill interval included), the refill that opened first first (by its
  day, then the item id), at most 200. Its one statement that reads
  `ehr.prescriptions` runs under the refill scan marker (below) and keeps
  the session facility's active prescriptions that allow refills, written
  in the last 365 Lagos days, whose refills have not ended: it
  range-scans the index by facility and by the time written, from the Lagos
  day 365 days ago (the last day's rule (c), stated as a range every
  condition of which is leakproof), and keeps those whose last day is today
  or later. PostgreSQL applies a table's row-level security before any
  condition that is not leakproof, and only a superuser can mark a function
  leakproof, so under a NOSUPERUSER NOBYPASSRLS owner (production's kind)
  the last-day function cannot bound the index scan: there the read is
  every prescription of the facility that allows refills and was written in
  the last 365 days, ended or not, the last day checked on each under the
  marker (about 10 microseconds a row: with 19,800 such prescriptions, all
  ended, and 200 live, the open refills took 0.18-0.21 s in all; when they
  are most of the table the planner reads the table instead, at the same
  cost); under an owner that bypasses row-level security the index's third
  column leaves the ended ones out inside the index as well (the same
  facility: 0.016-0.029 s). This is narrower than the clinical owner's D9
  asked ("only the facility's prescriptions whose refills have not ended
  are read"), and the clinical owner accepted it (24 November 2026), with
  no stored column: a stored column for the last day would make the bound
  exact under production's owner kind, but adding one rewrites
  `ehr.prescriptions` under its lock. Either way a prescription
  leaves the set on its refills' last day at the latest (one fill's length
  after its course should have finished, or a year), however its refills
  ended (used up, changed, never collected), so the read no longer grows
  with the facility's history. It then finds their own items by the list
  of what the step before found, and each item's fills and reversals by the
  item (an index probe, so the work grows with the items, not with their
  square), each step materialized, and keeps the items with a fill left
  whose day has come, in its order; only then does it ask the work items'
  two read policies (the own-work half first), one item at a time in that
  order, until 200 pass (the sort is a fence, `OFFSET 0`, so the policies
  are asked of the items it answers and of those refused before them, not
  of every due item; the answer is the one a filter before the sort would
  give). So its cost grows with the live prescriptions that allow refills,
  never with the facility's work items or with how many refills are open at
  once, and no plan the planner picks from stale statistics multiplies the
  policy work (a first version that joined without the lists ran a suite
  step for minutes on a fresh database). A session without a facility or
  without `pharmacy.work-item.read`, another facility, and a pharmacist
  neither read policy lets read get no row; a route-backed item is never
  named. Its text names `ehr.prescriptions`, so
  0133's S7 list is twelve with the two readers. A session without a
  facility or without `pharmacy.work-item.read` writes no marker. Cost, a
  pharmacist on the own-work basis, 20,000 own items in the facility (each
  filled once), K of them allowing 2 refills of 30 days, written 24 to 60
  days ago and filled once, so all K have a refill open at once, 3 calls at
  each K as the Pharmacy runtime, under the NOSUPERUSER NOBYPASSRLS owner:
  0.057-0.109 s at 200, 0.095-0.123 s at 500, 0.17-0.20 s at 1,000,
  0.30-0.40 s at 2,000, 0.78-0.82 s at 5,000 and 1.44-1.51 s at 10,000:
  about 0.15 ms for each live refill prescription (the work items' and the
  fills' own row-level security on them; as the clinical owner decided, D8,
  no marker is added on those tables), so pharmacy-api's 3-second limit for
  it would be reached at about 20,000 at once. Under a superuser owner:
  0.014-0.030 s at 200, 0.031-0.051 s at 2,000, 0.085-0.110 s at 10,000.
  Those figures hold for sessions on the own-work basis only (a pharmacist:
  each table's own-work policy holds before the consent test is asked). A
  session that may read only on consent (a clinician or a nurse: it holds
  `pharmacy.work-item.read`, which lets it list `GET /pharmacy/work-items`,
  but not `pharmacy.order-route.receive`, so it has no own-work
  membership) pays the consent test, about 1.5-2 ms a call, instead: under
  the NOSUPERUSER NOBYPASSRLS owner the work items' own policy asks it of
  every live refill prescription's item and the fills' asks it again of
  each item the session may read; under a superuser owner only R7's own
  check asks it, of the due items until 200 pass. Measured the same way as
  a clinician (the review of 24 November 2026, fifth round), under the
  NOSUPERUSER NOBYPASSRLS owner: with no consent grant (it may read none;
  no row) 0.29-0.31 s at 200, 0.75-0.78 s at 500, 1.41-1.51 s at 1,000 and
  3.12-3.67 s at 2,000, about 1.5-1.9 ms for each live refill prescription;
  with a read grant for every patient (it may read them all; 200 rows)
  0.89-0.94 s, 1.85-1.92 s, 3.45-3.94 s and 6.79-6.88 s, about 3.4-3.9 ms
  for each. So such a session's open refills reach the 3-second limit at about
  1,800 live refill prescriptions it may not read, or about 800 it may, and
  from then on its list says `refillsUnavailable` (the answer stays
  correct). Under a superuser owner: 0.29-0.37 s, 0.71-0.85 s, 1.41-1.59 s
  and 3.23-3.47 s with no grant, 0.33-0.51 s at each K with grants for all.
  Before this (the review of 24 November 2026), it asked the read
  policies of every due item before the sort, with the consent test (about
  2 ms a call) first: about 2 ms for each refill open at once, 0.38-0.43 s
  at 200, 1.95-2.36 s at 1,000 and 3.81-4.32 s at 2,000 under the
  NOSUPERUSER NOBYPASSRLS owner (1.81-1.85 s and 3.63-3.76 s at 1,000 and
  2,000 under a superuser owner), so the 3-second limit was reached at
  about 1,400-1,500 open at once and from then on every list load would
  have said `refillsUnavailable`: refills left uncollected (open until
  their last day, up to a year) were enough to reach it.
- `ehr.prescription_refills_end_on(written_at timestamptz, refills_allowed
  smallint, duration_value integer, duration_unit text, ends_on date)`, new
  (SQL, IMMUTABLE, PARALLEL SAFE, not SECURITY DEFINER, `search_path`
  `pg_catalog, pg_temp`, the owner's; md5
  90de746d4d8377b6dfecabb5d323dc31): the refills' last day, the last Lagos
  day a refill can be collected (the clinical owner's decision D9, 24
  November 2026), the earliest of (a) the prescription's `ends_on`; (b) the
  Lagos day it was written plus `(refills_allowed + 2)` times one fill's
  duration in days (a day 1, a week 7, a month 30): one fill's length after
  the course should have finished; (c) that day plus 365. Null when it
  allows no refill (null or 0). "Written" is `created_at`:
  `ehr.prescriptions` has no column that records when a prescription was
  issued (`starts_on` is the course's start as the prescriber enters it,
  optional, and may lie ahead), and `created_at` is set at creation (its
  default) and never named by ehr-api's update; any change bumps the
  version, which ends the refills anyway (0101's check). A draft activated
  later counts from when it was written. After that day the refills are
  closed: the dispensing check refuses `REFILL_PRESCRIPTION_ENDED` with the
  day as DETAIL, the reader says `ended`, and the open refills leave the
  item out. The limit this sets (Rahman's review of 25 November 2026): a
  prescription whose first refill could open only after that day is
  accepted when it is written, but none of its refills can ever be
  collected: one fill longer than 486 days (3/4 of it, rounded up, is more
  than 365), or an `ends_on` before the Lagos day written plus the refill
  interval. The database accepts it (the late-fill rule closes it at fill
  1: the reader `ended`, the dispensing check `REFILL_PRESCRIPTION_ENDED`,
  the open refills leave it out, so nothing unsafe is recorded), and
  ehr-api refuses it at create, 400 `REFILLS_CANNOT_BE_COLLECTED` (the
  clinical owner's call, 26 November 2026; see "ehr-api, setting on"),
  asking this function on the row it has just inserted. The day is
  computed in this one place: the
  dispensing check, both readers and the open refills' index call it. It
  is IMMUTABLE because
  it reads no table and `timezone(text, timestamptz)` and `timestamp::date`
  are immutable in PostgreSQL 16 (Africa/Lagos has had one offset since
  1919; a change of that zone's rules would need the index rebuilt).
  EXECUTE: the owner, `hid_ehr_runtime` and `hid_schema_test_runtime`
  (here and in `runtime-grants.sql`), because PostgreSQL evaluates an index
  expression as the role that writes the row (without it, writing a
  prescription with refills is refused, 42501); nothing to PUBLIC.
- The refill scan marker (the clinical owner's decision D8, 24 November
  2026; 0143's form for "Ordered by me", above, and 0133's THE COST). Under
  the production owner kind (NOSUPERUSER NOBYPASSRLS) every
  `ehr.prescriptions` row the two readers read paid the table's OR'd read
  policies (0005's consent test, about 0.6 ms; 0133 D5's
  `prescriptions_own_pharmacy_source_read`, `pharmacy.own_work_source_prescription`,
  most of the rest): about 10 ms a row. Now:
  - `pharmacy.refill_scans (backend_pid integer, transaction_started_at
    timestamptz, primary key both)`, the owner's only (no grant, no
    row-level security);
  - `pharmacy.refill_scan_open()` (SQL, STABLE, SECURITY DEFINER, cost 1,
    `search_path` `pg_catalog, pg_temp`, the owner's; md5
    c06a06f770a690e456409803cc51b309; EXECUTE to PUBLIC, because PostgreSQL
    checks EXECUTE on every function of a plan when it starts it, and every
    role that reads `ehr.prescriptions` plans the policy below): whether a
    marker row carries this backend's pid and this transaction's start time
    (`transaction_timestamp()`), and nothing else. That key (0130's, 0143's
    and 0145's) does not single out one transaction (transactions begun
    within one simple-protocol message share their start time); it is
    enough because the two readers never commit a marker, so no other
    transaction can see one. A later file that holds a marker longer should
    key it on `pg_current_xact_id_if_assigned()`;
  - the policy `prescriptions_scan_refills` on `ehr.prescriptions`
    (permissive, SELECT, PUBLIC), `((select case when pg_has_role(<the
    table's owner, looked up in pg_class>, 'USAGE') then
    pharmacy.refill_scan_open() else false end))` (md5 of its printed
    expression 98487317d1007ee3de2a0b8b5055f317): one scalar subquery, so
    one InitPlan, run once per statement, the owner's membership tested
    first, so a runtime role's read never depends on the marker. PostgreSQL
    joins a table's permissive policies with OR in reverse order of their
    names and stops at the first that holds, so its name sorts after every
    other read policy of the table (after 0143's
    `prescriptions_scan_my_orders`) and it is asked first.

  The two readers write the marker just before their one statement that
  reads `ehr.prescriptions` and delete it just after, keeping what they need
  from it in local arrays; that statement calls only the last-day function,
  which reads no table, so nothing else runs while the marker is held and
  nothing reads `ehr.prescriptions` under it for another purpose. Their own
  conditions (the session's facility, `pharmacy.work-item.read`, the work
  items' two read policies repeated, the patient and facility matched) stay
  the access rule, as a superuser owner runs them, and both answer exactly
  as before under both owner kinds. Every other owner-run reader of
  `ehr.prescriptions` (the dispensing check, 0100's and 0144's checks,
  0133's sends, 0143's list, the rest of the S7 list) sees what it saw
  before (one more InitPlan, false), and so does a later statement of the
  same transaction; the owner without a session still sees nothing. The
  marker is transactional: an error in that statement rolls it back with
  the statement's transaction or savepoint, so no row survives a return or
  an error. No `hid_` role but the owner is a member of the table's owner (a
  post-check in 0133's form), so no runtime can pass the policy's first
  test, write a marker or read under one; the runtimes can neither read nor
  write `pharmacy.refill_scans`.

  Serializable transactions: every owner-run read of `ehr.prescriptions`
  now reads `pharmacy.refill_scans` in the policy, the dispensing check in
  pharmacy-api's SERIALIZABLE dispensings and 0144's acceptance among them,
  while the marker's only writers, the two readers, run in pharmacy-api's
  READ COMMITTED work list and single read; PostgreSQL's serializable checks
  track serializable transactions only. Measured on real PostgreSQL 16, on
  the cost fixture's facility with 400 more prescriptions allowing 11
  one-day refills, 60 seconds, twice each way: 8 sessions running the work
  list's two readers as pharmacy-api does (READ COMMITTED, read-write) and 4
  each recording a refill of its own items and then reversing it as
  pharmacy-api's `dispense()` and `reverse()` do (SERIALIZABLE, each 40001
  or 40P01 run again as `DatabaseService` does). Under the NOSUPERUSER
  NOBYPASSRLS owner, 452 and 488 serialization failures (40001) for 394 and
  397 refills recorded and reversed with the marker, against 476 and 494 for
  393 and 403 without it; under a superuser owner, 699 and 700 for 585 and
  645 with it, against 641 and 663 for 521 and 576 without. No 40P01 in any
  run, no list load failed and no marker row was left: the failures are the
  dispensings' and reversals' own, as many with the marker as without it.
  Run once more on the readers as they now are (the read policies asked
  only of the items answered), 60 seconds each way: under the NOSUPERUSER
  NOBYPASSRLS owner 311 for 126 refills with the marker (2.47 a refill)
  against 338 for 136 without it (2.49); under a superuser owner 495 for
  242 (2.05) against 525 for 235 (2.23); no 40P01, no marker row left.
- Replica mode skips the dispensing check (origin mode), so the refill
  count, the end date and the refill interval are not enforced there (the
  clinical owner's call: no replica-mode writer records refills). What holds
  in every mode: the claim
  function (no refill of an item never dispensed, sent elsewhere or
  route-backed), the CHECK (at most 12 fills) and the key.
- A reversal is unchanged (one per dispensing, by its id); the reversed fill
  keeps its number, so it still counts.
- Nothing else changes: no trigger, row-level security setting or other
  function, and no policy but the marker's. The readers 0133 and 0144 give
  pharmacy-api test whether a dispensing exists, so they answer one row per
  item after refills.
- Before anything is applied, section 0 reads the catalog only (55000;
  42501 for the owner and the applier): 0001-0148 applied; not applied yet
  ("0154: already applied" when the six bodies (the four, the last-day
  function and the marker's test), both columns, the new key, the
  open-refills index and the marker's table and policy are there; a run of
  the file on such a database changes nothing; it checks names and bodies,
  not grants, owners or the policy's expression, so drift after apply still
  reads "already applied", as for 0143 and 0148: out of the file's scope);
  no column, constraint,
  index or function of its names; the columns the bodies read,
  by name and type; the md5, attributes and ACL of the two bodies it
  replaces (0101's 17f7e8897bd2ab240332e4d2c9f757b7 and 0133's
  2c7f20d7c0df7c582bccc0291f452fdd), 0133's work-item claim and 0148's
  recorder (f61173d77be391a9e9c96db494827e82); by md5, every function the
  new bodies call and every function the policies of `ehr.prescriptions`,
  `pharmacy.dispensings`, `pharmacy.dispensing_reversals` (the interval reads
  it) and `pharmacy.work_items` call (the five session
  readers, the consent tests and the consent grant, 0133 D5's source read,
  the own-work halves, the patient's own read, 0143's and 0145's scans, the
  route tests, the permission test), as 0101 pinned what its FOR SHARE
  relies on; exactly one key on `pharmacy.dispensings` over `work_item_id`
  alone; the five triggers on `pharmacy.dispensings` with their modes
  (origin: the dispensing check, the immutability guard, 0086's route
  return; always: 0133's claim and key guard), and no other but, exactly,
  Billing's `zz_billing_stock_and_gate` (`commercial.hook_dispensing()`,
  BEFORE INSERT FOR EACH ROW, origin), which may be there as a sixth should
  Billing's 0162 be released first (Rahman's release-order review of 25
  November 2026); 0148's owner checks for a
  NOSUPERUSER NOBYPASSRLS owner (one owner of the four tables, the claims,
  the replaced functions, the policy functions the reader repeats and 0133
  D5's source read, who owns or may execute every other function above;
  the applier is that owner, or inherits it and may SET ROLE to it; the
  schemas); row-level security as 0133 left it; 0133 D5's premise (no
  `hid_` role a member of the owner; the marker rests on it too). Then,
  under the locks (printing a key, a CHECK or a policy opens its table):
  0023's key by its definition; 0133 D14's claims CHECK (a dispensed claim
  is never released); every policy of the four tables, exactly (by md5 of
  its command, roles and printed expressions: none restrictive, no other);
  0148's order of the AFTER UPDATE triggers on `ehr.prescriptions`. Each
  of 27 tamperings of a copy of Release B + 0148 (a pinned function's body,
  a policy changed, dropped or added, the claims CHECK dropped, a second key,
  a trigger's mode, an owner, an applier without SET, a forced flag, a hid_
  role made a member of the owner, a function of the reader's name) stops
  the file with its own message, nothing applied, with either applier (the
  owner's EXECUTE check bites only for a NOSUPERUSER owner, as it should).
  Post-checks pin the four bodies (md5, owner, attributes, result, ACL;
  the two readers' EXECUTE exactly), that the claim function names no
  prescriptions and the two readers do, that no other owner-run definer
  function changed, both columns, both CHECKs (validated), the keys, the
  open-refills index (the only index calling the last-day function), the
  last-day function exactly (md5, owner, SQL, IMMUTABLE, PARALLEL SAFE, not
  a definer, `search_path`, EXECUTE for the owner and the two runtimes
  only), the marker as 0143's post-checks pin theirs (the table's columns,
  key, owner, no row-level security and no grant; the test's md5, owner,
  SQL, STABLE, definer, cost 1, `search_path`, EXECUTE for PUBLIC only; the
  policy's exact expression by md5, permissive, SELECT, PUBLIC; no
  permissive read policy of `ehr.prescriptions` sorting after it; no `hid_`
  role but the owner a member of the table's owner), the triggers on
  `pharmacy.dispensings` exactly as section 0 found them, 0148's order of the AFTER UPDATE triggers, and the two tables' owner,
  row-level security and ACL; the reader refuses 201 ids and a null array
  (a probe that opens no table and writes no marker); and no marker row is
  left.
- Locks: one attempt takes ACCESS SHARE NOWAIT on `pharmacy.work_items`,
  `ehr.order_routes`, 0133's claims and `pharmacy.dispensing_reversals`
  (compiling the dispensing check resolves the first two's row types; the
  checks under the locks print the claims' CHECK and the policies of the
  work items and of the reversals, and printing a policy opens its table:
  Rahman's review of 25 November 2026 found the reversals read there
  unlocked, so behind DDL on them the file waited the runner's 5 s
  `lock_timeout` while it held the two ACCESS EXCLUSIVE locks, then failed
  with the server's message, which the dry run does not retry), then ACCESS
  EXCLUSIVE NOWAIT on `pharmacy.dispensings` and `ehr.prescriptions`; a busy
  table fails the attempt at once, tried again every 100 ms for 5 seconds,
  then 55P03 "0154: pharmacy.dispensings, ehr.prescriptions or a table 0154
  reads (the Pharmacy work items, the order routes, 0133's claims or the
  dispensing reversals) stayed busy for 5 seconds; nothing applied; run the
  release again at a quieter time"; one
  attempt only, with "... is busy, and this transaction already holds an
  earlier migration's locks, so it does not wait; nothing applied; ...",
  when the transaction already holds an earlier migration's locks (the
  runner's dry run). Both are texts the runner's dry run retries
  (`dry-run-attempts.test.mjs` feeds it the file's own). While held, the two
  ACCESS EXCLUSIVE locks make every reader and writer of `ehr.prescriptions`
  and `pharmacy.dispensings` wait: prescription reads, creates and changes
  (ehr-api, the chart, "Ordered by me", the sends and the route sync), the
  FOR SHARE reads of 0100's and 0144's acceptances and of the dispensing
  check, every pharmacy-api read that joins dispensings, every dispensing
  and reversal, and the Pharmacy runtime's own-work outbox inserts, whose
  `staff_own_work_insert` policy on `pharmacy.outbox_events` reads
  dispensings (proved: with 0154's transaction held open, each of those
  waits, while reads of the work items, the routes and the claims and writes
  of the work items and the claims run). Nothing fails unless its own
  timeout is shorter than the hold. Measured on 20,000 prescriptions, own
  work items and dispensings, ten runs with a superuser applier and ten
  with a NOSUPERUSER NOBYPASSRLS one (the file with the marker and the
  last-day function): the file takes 69-116 ms to commit and the hold
  48-74 ms (the checks under the locks 3.1-4.9 ms; the last-day function,
  the dispensing check and the claim function 2.0-3.4 ms; the
  prescriptions' column, CHECK and scan 4.7-6.7 ms; the open-refills index
  5.4-22.1 ms; on `pharmacy.dispensings` the column 0.7-1.2 ms, its CHECK's
  scan 4.0-7.2 ms, the new key's index build 9.2-16.5 ms and 0023's key
  dropped 0.4-0.7 ms; the marker's table, test and policy 1.6-3.5 ms; the
  two readers and their grants 1.6-4.6 ms; the post-checks 12.7-32.3 ms);
  behind an open reader, a writer, a SHARE UPDATE EXCLUSIVE holder or DDL
  on either altered table, or DDL on the work items, the routes or the
  claims, it stops after 4.99-5.03 seconds (22 runs, both appliers),
  nothing applied, and blocks nobody; through the runner,
  a dry run refused that way passed on its next attempt, and an apply
  refused that way recorded nothing and applied once the table was free.
- Undo is by hand only, in 0154's header's order: the setting off; then,
  to stop refills in the database for every image, 0101's and 0133's bodies
  put back (0133's claim function refuses any dispensing of an item already
  dispensed; recorded fills stay; the reader stays, so the setting stays
  off); 0023's one-fill key comes back only when no row has
  `fill_number > 1` (counted with FORCE ROW LEVEL SECURITY lifted for that
  transaction); the two readers are dropped only when no running
  pharmacy-api calls them; then, in a quiet window, the marker's policy and
  the open-refills index (each takes ACCESS EXCLUSIVE on
  `ehr.prescriptions`), then the marker's test and table and the last-day
  function, with their lines in `runtime-grants.sql` (every other
  owner-run reader of `ehr.prescriptions` then plans one InitPlan fewer and
  sees what it sees now); `refills_allowed` can stay. The database suite
  shows the first step: refills refused, first fills recorded, nothing
  lost.

### The services

Each of ehr-api and pharmacy-api reads its own `PRESCRIPTION_REFILLS_ENABLED`
(`true` or `false`, default `false`; any other value stops the service at
start), as each reads 0125's setting, and separately from it. The
event-dispatcher and `@hid/api-client` have no setting. Neither setting is
wired into `infra/aws` yet (0125's is, as
`HID_PRESCRIPTION_DISPENSING_DETAILS_ENABLED`): until that is added, with the
switch-on, both stay at their default, off.

**pharmacy-api, whatever the setting** (from its first refills-aware image,
which needs 0154's `fill_number`):

- One row per work item, whatever its number of fills: on the work list, a
  single read, the hand-off replay (accept-ehr-prescription), the accept route
  and the dispensing route's read of the item. `dispensing` is the item's
  latest fill (the highest fill number) and `reversed` that fill's, so
  `pharmacyStep` keeps its meaning (`dispensed`, or `dispensing_reversed` when
  the latest fill is reversed; the same row carries `refills.recorded` and
  `dispensing.fillNumber`, so the pharmacy reads it as the latest fill's).
  The progress calls ehr-api makes (ORD-3, for one patient and for several)
  also read each item once: `dispensedAt` is the first fill's time (0133's
  claim time, unchanged); the status is `dispensed` while any fill of the
  item stands (is not reversed), and `dispensing_reversed`, with
  `reversedAt` (the latest fill's reversal), only once every fill is
  reversed. So the prescriber never reads "reversed" for an item whose
  earlier fill still stands (a reversed refill), and an item filled again
  after a reversed fill reads `dispensed`. Every row read runs the
  clinician's read policies (the consent test), so the statement reads as
  few fills as it can, whatever their number (Rahman's review of 25
  November 2026: reading every fill and reversal grew about 1.5 ms per fill
  per item): first the latest fill and its reversal; fill 1 by its number
  only when the latest is not fill 1; and only when the latest fill is
  reversed, whether an earlier fill stands. Measured on a throwaway
  production-kind copy, as the Pharmacy runtime in a doctor's session on
  consent, 100 ids, medians of 5 (Release E's statement / the one before /
  this one): 1 fill 190 / 190 / 188 ms; 2 fills 281 / 282 / 283 ms; 6 fills
  651 / 658 / 283 ms; 12 fills 1,207 / 1,211 / 284 ms; 12 fills with 1-11
  reversed 2,238 / 2,232 / 285 ms; 12 with the 12th reversed 1,301 / 1,318
  / 478 ms. An item whose every fill is reversed is the one case that still
  reads each fill and its reversal: 12 fills, all reversed, 2,356 / 2,352 /
  2,442 ms at 100 such items. The answers are the earlier statement's, row
  for row (random reversal sets and fills hidden by row-level security
  included).
- `GET /api/v1/health/ready` is 503 `PHARMACY_SCHEMA_NOT_READY` on a database
  without 0154's `pharmacy.dispensings.fill_number` (a catalog read; `live`
  stays 200), since every work-item statement names it.
- A dispensing replays by this member's Idempotency-Key, or by the work item
  and the fill asked for, against the request's digest: the same request
  answers the recorded fill (201) and writes nothing, whatever the key. A
  first fill's digest is today's, with or without `fillNumber: 1`, so a fill
  recorded by an older image replays. Another request is 409: for a first fill
  `PHARMACY_WORK_ITEM_ALREADY_DISPENSED` (as today), for a refill
  `PHARMACY_FILL_NUMBER_CHANGED` (the fill) or `IDEMPOTENCY_CONFLICT` (this
  member's key used for another request).
- Only an item's latest fill can be reversed; a reversal of an earlier one is
  409 `PHARMACY_DISPENSING_NOT_LATEST_FILL` (after its own replay, which is
  unchanged). A reversal and a refill of one item at once make one of the two
  SERIALIZABLE transactions fail, and it runs again.
- 0154's refusals answer plain 409s, never a 500: `NO_REFILLS_LEFT` as
  `PHARMACY_NO_REFILLS_LEFT`, `REFILL_PRESCRIPTION_ENDED` as
  `PHARMACY_REFILL_PRESCRIPTION_ENDED` with `refillsEndedOn` (the refills'
  last day, the refusal's DETAIL, `YYYY-MM-DD`; left out if the DETAIL is
  not a day; "The refills on this prescription ended on <date>. Ask the
  prescriber for a new one.", or, when that day is today or later in Lagos
  (a late fill: the refill would open only after it), "The refills on this
  prescription end on <date>, before this refill would be due. Ask the
  prescriber for a new one."), `REFILL_TOO_SOON` as
  `PHARMACY_REFILL_TOO_SOON` with `refillOpensOn` (the refusal's day,
  `YYYY-MM-DD`; left out if the DETAIL is not a day), `DISPENSED_IN_FUTURE`
  (a first fill or a refill) as `PHARMACY_DISPENSED_IN_FUTURE` ("The
  dispensing time is later than now, so it was not recorded. Record it
  again."; pharmacy-api never names `dispensed_at`, whose default is the
  time of the INSERT, so it does not meet it) (and 0101's and 0133's as
  before). Two
  requests for one fill at once: the loser meets 0154's key or a
  serialization failure, runs again, and is answered by the replay rule; a
  second 23505 on either key (the winner hidden from this member) is the 409
  the replay would give.
- Off, that is all: the answers carry today's fields only, a dispensing body
  carrying `fillNumber` is refused 400 `VALIDATION_FAILED` ("property
  fillNumber should not exist", as today), no fill above the first is
  recorded, and nothing reads 0154's readers. An item whose refills were
  recorded while the setting was on stays one row.

**pharmacy-api, setting on:**

| Where | What |
|---|---|
| Dispensing body | optional `fillNumber`, a whole number 1-12 (null refused); left out, fill 1. It must be the fills recorded plus one, else 409 `PHARMACY_FILL_NUMBER_CHANGED` with `fillsRecorded` (also when 0154's dispensing check refuses it, `REFILL_NOT_NEXT_FILL`, with the database's count). A refill of an item from another facility's order route is 409 `PHARMACY_NO_REFILLS_LEFT` before the insert. Only a first fill accepts a received item (ORD-4). |
| Dispensing answer (create, replay, read) | `fillNumber` |
| Work item (list, read; hand-off answers) | `dispensing.fillNumber`; `lastFilledAt` (the latest fill's time) once dispensed; on the list and a read, `refills: { allowed, recorded, open, closedReason, nextFillOn, endsOn }` after the other fields and before `changedAfterDispensing` |
| Work list (the answer itself) | `refillsUnavailable: true` when the open refills or the per-item reader could not be read (left out otherwise) |
| Progress (ehr-api's ORD-3 calls: one patient, and each item of an answered entry of the several-patient call, alike) | `lastFilledAt` after the other fields (today's ehr-api drops it) |
| `MedicationDispensed` | written for every fill; its payload names `fillNumber` on a refill only (a first fill's is today's) |
| Audit `pharmacy.dispensing.create` | `fillNumber` on a refill |

`refills` on an own item is 0154's reader's answer for it (`allowed` the
refills allowed, null as 0; `recorded` every fill, a reversed one included;
`open` and `closedReason`: `none_left`, `stopped`, `changed`, `ended`,
`not_yet`, null while open and before the first fill; a reason the image
does not know is null; `nextFillOn`, the Lagos day the next fill may be
recorded, `YYYY-MM-DD`, a later day while `not_yet`, null before the first
fill and once closed for another reason; `endsOn`, the refills' last day,
the last Lagos day a refill can be collected, `YYYY-MM-DD` (the reader's
`refills_end_on`), whatever the item's state, null when the prescription
allows no refill: "Refills until <date>" while refills remain; once
`closedReason` is `ended`, "Refills ended on <date>" when that day has passed
and "Refills end on <date>, before the next one is due" when it has not (a
late fill: the next refill would open only after the last day)). A
route-backed item answers
`allowed: 0`, `recorded` 0 or 1, `open: false`, `none_left` once filled,
`nextFillOn: null` and `endsOn: null`, without asking the reader (its
prescription is the other facility's). When the reader cannot be read (a
schema without it, a refusal, a timeout) `refills` is left out, no item is
kept open for a refill, a warning is logged, and the answer is otherwise
whole, as with 0125's details; on the work list the answer then also says
`refillsUnavailable: true` (below). Both readers write 0154's refill scan
marker, so pharmacy-api asks them only in read-write transactions: its work
list and its single read, both READ COMMITTED (`DatabaseService`'s default;
neither passes `readOnly`, and a READ ONLY transaction would refuse them,
25006). No other pharmacy-api call asks them: the progress calls ehr-api
makes (one patient and several), a dispensing, a reversal and an acceptance
read the fills themselves.

The work list's open rule: an own item is open while it has no fill, or while
a refill is open. Before the list chooses its 200 rows it asks 0154's open
refills (`pharmacy.open_refill_work_items()`, one statement, no ids) which own
items have a refill open now: at most 200, the refill that opened first first,
found from the facility's prescriptions that allow refills, so an item whose
refill is open is found however many items were filled after it. Those are
open work of any age; among the open work, items waiting for their first fill
come first (oldest received first), then items with a refill open (in the
open-refills reader's order: the refill that opened first first), then done
work (newest first, the 90-day window of Q123 A). A refill not yet due
(`not_yet`) is done work until its day, and open work from it. So open items
are always listed (the clinical owner's answer of 23 November 2026), up to
the list's 200 rows, and done items keep the 90-day window; only beyond 200
items with a refill open at once does the open-refills reader leave the
latest opened out. That holds only while the open refills can be read within
their limit (below): past it the list says so instead. With the scan marker,
the refills' last day (D8 and D9) and the read policies asked only of the
items answered, their cost grows with the facility's live prescriptions that
allow refills (under production's owner kind, every one written in the last
365 days is read and its last day checked), not with its history or with how
many refills are open at once (the cost paragraphs below). An item whose
refills ended is done work. The list
then asks the per-item reader once, for the own rows it shows,
so each own row carries `refills`. The open refills run under their own
time limit, 3 seconds (`OPEN_REFILLS_TIMEOUT_MS`, set with `set_config(...,
true)` inside their savepoint and undone by rolling back to it, so no other
statement of the request runs under it; the reader's scan marker is deleted
before it returns, and a failure's is undone with the savepoint), below the
pool's 15-second `statement_timeout`, kept as a guard (the clinical owner's
D10): past the limit the list answers without them instead of holding every
row past the staff client's 10-second timeout. A
failure of either reader (that limit included) opens no item for a refill and
leaves `refills` out; the list still answers, and says
`refillsUnavailable: true` at its top level (after the other fields), so the
front ends say "Refills could not be loaded" instead of showing a due refill
as done work without a word. The per-item reader runs the same way: in its
own savepoint, under the same 3-second limit, undone by rolling back to the
savepoint once its rows are read (the clinical owner's call, 26 November
2026, after Rahman's review of 25 November: for a session on consent alone
it asks the consent test about 3 times an item). Either reader's failure is
logged as an error. Off, the list never carries the
field. The single read asks the per-item reader for its one item, the same
way (no flag: `refills` is simply left out).

Cost of one list load with the setting on, measured on 20,000 own items in
the facility, each filled once, K of them allowing 2 refills of 30 days,
written 24 to 60 days ago and filled once, so all K have a refill open at
once and the list shows 200 of them as open work, as a pharmacist on the
own-work basis (PostgreSQL 16 on a shared machine; fictional data).

The whole request, measured with pharmacy-api's own list code
(`PharmacyService.listWorkItems` with every reader on: 0124's patient cards,
0125's details, 0133's states, 0148's changes and both refill readers, the
audit rows, through the Pharmacy API's runtime and the pool's 15-second
`statement_timeout`), with 0154 as built (the scan marker, the refills' last
day, and the read policies asked only of the items answered), 11 loads at
each K, under a NOSUPERUSER NOBYPASSRLS owner (production's kind):

| Refills open at once (K) | Whole request | Open refills | Per-item reader (200 rows) |
|---|---|---|---|
| 200 | 3.7-4.3 s (median 4.0 s) | 0.07-0.10 s | 0.06-0.08 s |
| 2,000 | 3.9-4.3 s (median 4.0 s) | 0.32-0.37 s | 0.06-0.08 s |
| 10,000 | 5.0-5.5 s (median 5.3 s) | 1.49-1.67 s | 0.06-0.08 s |

Of the rest, the list statement takes 2.8-3.4 s, 0133's states 0.37-0.51 s,
the audit rows 0.11-0.20 s, 0124's cards 0.03-0.05 s, 0125's details and
0148's changes under 0.02 s each. Under a superuser owner: 3.0-3.4 s, 2.9-3.4
s and 3.0-3.3 s, the open refills 0.02-0.04 s, 0.03-0.05 s and 0.08-0.11 s.
Before the scan marker the request took 8.2-9.8 s at 200; with the marker
but the read policies asked of every due item (this section's earlier text),
4.1-4.9 s at 200, and at 2,000 open at once the open refills stopped at
their 3-second limit on every load and the request took 7.0-7.7 s with
`refillsUnavailable`. This fixture understates two readers: its pharmacist
works on the own-work basis with no consent grant, and it holds no 0125
prescription snapshots, so 0124's cards and 0125's details had almost
nothing to answer; at a hospital where they do, section 46's figures apply
(0.6-1.0 s and 1.0-1.7 s for 200 own rows under a NOBYPASSRLS owner), which
at these numbers would add about 1.6-2.7 s.

The open refills' share grows with the facility's live prescriptions that
allow refills (each with an own item accepted at its version), about 0.15
ms each under the NOSUPERUSER NOBYPASSRLS owner for a pharmacist on the
own-work basis (the work items' and the fills' own row-level security; no
marker on those tables, as the clinical owner decided), so their 3-second
limit would be reached at about 20,000 at once. A session that may read
only on consent (a clinician or a nurse) pays the consent test there
instead: about 1.5-1.9 ms for each live refill prescription it may not
read and about 3.4-3.9 ms for each it may, so its open refills reach the
limit at about 1,800 or about 800 of them (see R7 above). The share no longer grows
with how many refills are open at once (the read policies are asked only of
the items answered, at most 200 passing), nor with the
facility's history: a prescription leaves the set on its refills' last day
at the latest. Under production's owner kind the open refills also read
every prescription that allows refills written in the last 365 days, ended
or not, about 10 microseconds each (19,800 ended and 200 live: 0.18-0.21 s
in all). Before the review of 24 November 2026 the open refills
grew about 2 ms for each refill open at once (the consent test, about 2 ms,
asked of every due item before the sort): 1.95-2.36 s at 1,000 and
3.81-4.32 s at 2,000, so at about 1,400-1,500 refills left uncollected at
once (each open until its last day, up to a year) every list load would
have said `refillsUnavailable`. The per-item reader's share grows with the
own rows shown (at most 200), and with nothing else. Off, the list asks
neither reader. The setting goes on only after the whole list request has
been measured this way at the hospital's expected numbers and the cost
accepted in writing (see "Before the setting goes on").

**ehr-api, setting on:** a prescription create may carry `refillsAllowed`, a
whole number 0-11 (null, fractions and anything else refused 400 naming it),
stored in `refills_allowed` (left out: null, none). Above 0 it needs a
duration (0125's `durationValue` and `durationUnit`), else 400
`REFILLS_NEED_DURATION` before anything is written (0154's CHECK refuses it
too), whose words say what the duration means with refills: "A prescription
with refills needs the duration of each fill: how long one supply lasts, not
the whole course. Add it, or set refills to 0."; a create carries a duration only while 0125's
`PRESCRIPTION_DISPENSING_DETAILS_ENABLED` is on as well, so with that off
only 0 refills can be written. Refills none of which could ever be collected
are refused 400 `REFILLS_CANNOT_BE_COLLECTED` (Rahman's review of 25
November 2026; the clinical owner's call, 26 November 2026): the limit is
that the first refill must be able to open on or before the refills' last
day, so one fill may last at most 486 days (3/4 of it, rounded up, must
not pass 365), and an end date must be no earlier than the Lagos day
written plus the refill interval. ehr-api asks the database's own rule,
in the create's transaction, on the row it has just inserted and before
the send to the pharmacy: 0154's `ehr.prescription_refills_end_on` and
the dispensing check's interval on the Lagos day written (the earliest
first fill); the refusal rolls the whole create back, Idempotency-Key
included, and names both days as `refillsEndOn` and `firstRefillOn`, in
the words "No refill of this prescription could ever be collected: refills
end on <day>, before the first refill would be due (<day> at the
earliest). Use a shorter duration of each fill or a later end date, or
set refills to 0." Every answer of the
prescriptions routes (list, read, create, its replay, update) carries
`refillsAllowed` (null as 0) after the other fields (after 0125's details when
they are on); the list says `refills: true`; the update body never takes it.
The create's Idempotency-Key digest of a body without it is today's. Off,
everything is as before: `refillsAllowed` is refused 400 as any unknown field,
and no statement names the column. `ownProgress` is unchanged. ehr-api
answers no field for the refills' last day and checks nothing more for it
(no new validation is needed: the day follows from what the create already
checks). The prescribe form works the day out from what it sends and says
"Refills can be collected until <date>": the earliest of the end date
entered, today's Lagos date plus (refills + 2) times the duration of each
fill in days (a week 7, a month 30), and today plus 365 (0154's
`ehr.prescription_refills_end_on` on the stored row, the one place the
database computes it, gives the same day; pharmacy-api answers it as
`refills.endsOn`). The EHR runtime may execute that function, which the
open refills' index needs when it writes a prescription with refills. The
prescriber sees the refills allowed; nothing tells the prescriber that a change after
the first fill ended the remaining refills (0154 leaves
`ehr.withdraw_own_pharmacy_send` and 0133's and 0144's steps as they are,
and the change is the prescriber's own); the pharmacy sees 0148's notice,
`refills.closedReason` and a refused refill's reason. An owner's repair in
replica mode records nothing and ends no refill. The pharmacist hand-off
(accept-ehr-prescription) sends no refills: pharmacy-api reads them from 0154.

**event-dispatcher:** `MedicationDispensed` may carry `fillNumber`, a whole
number 1-12, on that event only; any other value, or the key on any other
event, is terminal (`EVENT_PAYLOAD_POLICY_REJECTED` or
`INVALID_EVENT_ENVELOPE`), as before. Released before pharmacy-api: an older
dispatcher fails a refill's event for good.

**notification-worker** (unchanged): it claims each event by its id and sends
one notice per event (the inbox key and Novu's idempotency key are the event
id, the workflow `patient-update-v1`), and never groups by work item, so each
fill sends one notice and none is dropped or doubled.

**`@hid/api-client`:** `PharmacyWorkItem.dispensing.fillNumber`,
`lastFilledAt` and `refills` (`PharmacyWorkItemRefills` with `nextFillOn` and
`endsOn`, `PharmacyRefillsClosedReason` with `not_yet` and `ended`),
`PharmacyDispensing.fillNumber` and `CreatePharmacyDispensingInput.fillNumber`
(its refusals documented, `PHARMACY_REFILL_TOO_SOON` with `refillOpensOn` and
`PHARMACY_REFILL_PRESCRIPTION_ENDED` with `refillsEndedOn` among them), and
`listWorkQueue()`, which answers `PharmacyWorkQueue` (`items`, as
`listWorkItems()` answers them, and `refillsUnavailable`, true only when the
list says exactly true). The parsers are
lenient: absent or malformed, each is left out and the item reads as before
(never a 502); an unknown closed reason reads as null, and a `nextFillOn` or
`endsOn` that is not a day, or absent (an older pharmacy-api), as null.

**Front ends:** pharmacy-api's setting goes on only once both staff front ends
(health and `apps/pharmacy`) take the latest fill as `dispensing`, offer
Dispense again only while `refills.open` (sending `fillNumber:
refills.recorded + 1`), show "Refill from <date>" (`nextFillOn`) while
`closedReason` is `not_yet` (never after `endsOn`), show "Refills until
<date>" (`endsOn`) while refills remain and, once `closedReason` is `ended`,
"Refills ended on <date>" when that day has passed or "Refills end on <date>,
before the next one is due" when it has not (a late fill; the reading and
the words confirmed by the clinical owner, 24 November 2026),
offer Reverse on the latest fill only, say "Fill
2 of 3" (`fillNumber` of `allowed + 1`), word each new 409 by its code
(`PHARMACY_REFILL_TOO_SOON` and `PHARMACY_REFILL_PRESCRIPTION_ENDED` with
their days), and read the list through
`listWorkQueue()` and, while it says `refillsUnavailable`, show above it
"Refills could not be loaded. Some refills that are due may not be listed.
Reload the list; if this keeps happening, tell your administrator."; once the
prescribe form in health labels the duration "Duration of each fill" when
refills are above 0, with "Each refill can be collected from <3/4 of it>
after the last one" and "Refills can be collected until <date>" (the
refills' last day, worked out as in "ehr-api, setting on" above); and
once the prescriber's edit dialog in health (a prescription with
`refillsAllowed` above 0 whose `ownProgress` is dispensed) says, before the
change is saved: "Changing this prescription ends its remaining refills. To
extend a course, write a new prescription." The same sentence goes in the
screen notes. A change after the first fill (an end date moved later
included) ends the remaining refills (0101's version check), and nothing
else tells the prescriber so: the prescription still answers
`refillsAllowed`, and ehr-api has no refill state to show. The website also
shows the refills as closed ("Refills ended" in place of "N refills
allowed") once the pharmacy's item is closed by what the prescriber's page
already knows: the prescription held, stopped, past its end date or past
the refills' last day, or changed after the first fill. That is the
website slice's; no backend change in this one (the clinical owner's decision, 24 November 2026).

**Before the setting goes on** (pharmacy-api's `PRESCRIPTION_REFILLS_ENABLED`):
1. **Both staff front ends are ready** (health and `apps/pharmacy`, everything
   in "Front ends" above).
2. **The whole list request is measured at the hospital's numbers and the
   cost accepted in writing**, against the two limits it runs under: the
   staff client's 10-second timeout (`@hid/api-client`'s default, which
   `apps/pharmacy` uses) for the whole request, and pharmacy-api's
   15-second `statement_timeout` for each statement (3 seconds for the open
   refills). Measured as above, every reader on, at the hospital's expected
   numbers of own items, of prescriptions that allow refills written in the
   last 365 days, and of refills open at once (due and not yet collected,
   each open until its last day, up to a year), with the hospital's 0124
   and 0125 settings and data (the fixture above had almost nothing for
   those two readers): at 20,000 items, 3.7-4.3 s a load with 200 refills
   open at once, 3.9-4.3 s with 2,000 and 5.0-5.5 s with 10,000 under a
   NOSUPERUSER NOBYPASSRLS owner (2.9-3.4 s under a superuser owner); the
   open refills grow about 0.15 ms for each live prescription with refills
   and would reach their 3-second limit at about 20,000. Those are a
   pharmacist's figures, on the own-work basis; a clinician or a nurse who
   opens the work list on consent alone pays about 1.5-3.9 ms for each live
   prescription with refills, so its open refills reach the limit at about
   800-1,800 (its list then says `refillsUnavailable`; see R7), and the
   per-item reader on the rows it shows costs it about 0.8-0.9 s for 200 own
   items it may read (the consent test about 3 times an item; about 40 ms
   for a pharmacist on the own-work basis; Rahman's review of 25 November
   2026), which the measured request includes. The per-item reader runs
   under the open refills' 3-second limit, in its own savepoint, with the
   same fallback (the clinical owner's call, 26 November 2026): past it the
   list answers without `refills` and says `refillsUnavailable`, and an
   item read answers without them. If the measured
   request does not fit, the owner chooses between a longer client timeout
   for the work list, fewer readers on it, or cheaper readers.

Accepted by the clinical owner (D10, 24 November 2026) and stated here:
refills above 0 need 0125's duration, which a create carries only while
0125's `PRESCRIPTION_DISPENSING_DETAILS_ENABLED` is on, so ehr-api's
`PRESCRIPTION_REFILLS_ENABLED` needs that setting on (with it off only 0
refills can be written); and `OPEN_REFILLS_TIMEOUT_MS` stays 3 seconds, as a
guard. Decided and built (24 November 2026): the refill interval, and the
expiry for refills (D9, the refills' last day), which was a condition here
before.

**Rollback floor and undo:** once any refill is recorded, pharmacy-api must
not roll back below its first refills-aware image (an older one joins
dispensings one row per fill: the item twice, with an arbitrary fill's ids),
and the event-dispatcher must not roll back below its image while a refill's
event may be undelivered. Turning pharmacy-api's setting off stops new
refills; recorded fills stay, one row per item. ehr-api may roll back: its
older image names no `refills_allowed`, and the stored values stay.

### Runtime proof

The database suite `prescription-refills` holds the cases, through the EHR
and Pharmacy runtimes with their exact statements and settings, under a
superuser owner and a NOSUPERUSER NOBYPASSRLS one: the structure (the
reader's md5, attributes, result and EXECUTE among it, and the open
refills' comment giving their cost for own-work sessions and for sessions
on consent alone); fills 1 to 1 + N for
N = 0, 1, 2 and 11 and the next refused; null as one fill; `dispensed_at` the
first fill's; the end date on its last day and the day after (a first fill
after it still recorded), under far time zones; a route-backed item's one
fill and its released own item; a refill after an edit, a hold then
resume, and a completion; the key and the CHECKs; replica mode; a reversed
fill; 0148's fingerprint before and after 0154 and an owner's repair;
0144's acceptance and 0133's and 0144's readers after refills; the undo's
first step; the reader (case 13): every item of the cases before it,
each closed reason, one item from no fill to none left, open then held
(stopped) then resumed (changed), a cancel, the Lagos day under far time
zones, `refill_open` against each item's next fill, own items only, the
session's facility, `pharmacy.work-item.read`, each of the work items' two
read policies alone (the reader answering exactly the items and fills the
Pharmacy runtime itself may select), 200 ids, and ids that are not work
items; and the open refills (case 14): exactly the items the reader calls
open, an item filled 29 days ago with a refill open answered though 210
items were filled after it (the earlier candidates statement, run in the
suite, missed it), an ended prescription and an item with none left not
answered, the refill that opened first first and 200 at most, and the
same session and policy rules as the reader; and the refill interval (case
15): days, weeks and months, the Lagos day at its boundaries (23:59 on one
day and 00:01 on the next, under far time zones), the validator and the
reader agreeing on each item's next fill, `REFILL_TOO_SOON` with its day,
the open refills leaving out a refill not yet due, a reversed latest fill
(the wait runs from the latest fill standing), every fill reversed (no
wait), and the CHECK refusing refills without a duration; and (case 1j)
the comments on `refills_allowed` and its CHECK saying that with refills the
duration is how long one fill lasts; and the scan marker (cases 1l and 16):
the table, its test and the policy exactly; the runtimes can neither read
nor write the table; the owner with a session but no marker, and the EHR
runtime, read what they read before; no marker row after either reader
returns or fails; both readers answer exactly as they did without the
marker, under both owner kinds; a later statement of the same transaction
reads `ehr.prescriptions` as before; and EXPLAIN shows the policy asked once
per statement, first (an InitPlan); and the refills' last day (cases 1k and
17): the function exactly, with EXECUTE for the runtimes that may write
prescriptions only; the boundaries of rules (a), (b) and (c) at Lagos
midnight (written at 00:00 Lagos and one microsecond before; ends_on today
and yesterday; days, weeks and months; 11 monthly refills, so rule (c))
under far time zones (UTC+14 and UTC-12); the per-item reader open on the
last day and `ended` the day after with `refills_end_on`, the dispensing
check passing on the last day and refusing `REFILL_PRESCRIPTION_ENDED`
(DETAIL the day) after it, and the open refills listing exactly those whose
last day is today or later (the three agree); an edit, a hold and resume and
a later end date leaving the day unmoved; and the open refills' statement
range-scanning its index by facility and time written (EXPLAIN). Each
clause of the functions and each constraint is shown to matter:
a copy without it, applied after the suite's structure case, fails a named
case (the clauses that restate what others enforce are listed in the
commit messages). The suites that pin the old bodies, the old key or 0133's
S7 list (`pharmacy-dispensing-source`, `prescription-dispensing-details`,
`own-facility-pharmacy-lab-work`, `prescription-changes-after-dispensing`
and the schema suite) pin 0154's; `own-facility-pharmacy-lab-work`'s case 8
shows the EHR runtime may run neither reader and that the reader answers
nothing for prescription ids.

The services' unit tests: pharmacy-api's `prescription-refills.spec.ts` (one
row per item with several fills, setting off and on; today's fields only
while off; the refills field, own and route-backed, and a failing reader; the
open rule on the list beyond 90 days and through the open refills (a refill
open 30 days after its fill listed first among 251 filled items; the
per-item reader asked once, for the rows shown; a refill not yet due as done
work with `not_yet` and `nextFillOn`; the open refills after the first fills,
in the reader's order; the open refills and the per-item reader each under
the 3-second limit, set inside their savepoint and undone with it; either
reader failing, a timeout included: the list whole and
`refillsUnavailable: true`, logged as an error; the flag absent off, on success and on
a single read; `endsOn` from the reader as the Lagos day whatever the
state, null when it is not a day and on a route-backed item; an item whose
refills ended read `ended` with `endsOn` and listed as done work, and one on
its last day still open; both readers asked only in a read-write READ
COMMITTED transaction); recording, numbering,
replaying and refusing fills (`PHARMACY_REFILL_TOO_SOON` with
`refillOpensOn` and `PHARMACY_REFILL_PRESCRIPTION_ENDED` with
`refillsEndedOn` among them), the races and a second 23505; every fill's
event; the latest-fill reversal; the body pipe; the setting's wiring),
`work-item-progress.spec.ts` (ORD-12 block: a reversed refill with an
earlier fill standing reads dispensed), `work-item-progress-batch.spec.ts`
(A18: with refills on, each answered entry of the several-patient call is
exactly the one-patient answer, `lastFilledAt` included; off, neither
carries it), `health.controller.spec.ts` and
`database.service.spec.ts` (not ready without 0154's column), and
`pharmacy-client-refills.contract.spec.ts` (`@hid/api-client`'s types and
parsers, `not_yet`, `nextFillOn` and `endsOn` among them, and
`listWorkQueue`'s `refillsUnavailable`); ehr-api's
`prescription-refills.spec.ts` (`REFILLS_NEED_DURATION` and its words;
`REFILLS_CANNOT_BE_COLLECTED` and its words, asked after the INSERT and
before any send, its rule 0154's text, and, against a scratch PostgreSQL
with 0154's own last-day function, 486 days, 69 weeks and 16 months
collectable and 487 days, 70 weeks and 17 months not, an end date on the
first refill's day collectable and the day before not, whatever the session's
time zone); the runner's `prescription-refills-busy.test.mjs` (against a
disposable server: behind ACCESS EXCLUSIVE on the reversals the apply
refuses with 0154's own text after about 5 s, a read of the dispensings
meanwhile is not held up, and the dry run retries it; then it applies);
the role bootstrap's runtime-roles suite (after 0154, the grants of 0154's
block, so an older `runtime-grants.sql` fails the bootstrap); the event-dispatcher's
`event-contracts.spec.ts`. pharmacy-api's statements were also run against
PostgreSQL 16 with 0154 (both owners) through the Pharmacy runtime, and the
runtime verifiers that dispense (own-facility work, order routes, own-work
patient cards, prescription details) pass against such a database. The
own-facility work verifier runs twice: with `PRESCRIPTION_REFILLS_ENABLED`
on in ehr-api and pharmacy-api (its ORD-12 steps: refills need a duration,
each refill refused before its day with `PHARMACY_REFILL_TOO_SOON` and
recorded on it, the clock moved on by moving the fill back as the owner, in
replica mode; pharmacy-api's progress after fill 3 and after its reversal,
for one patient and in the several-patient form alike: `dispensed` at the
first fill's time, `lastFilledAt` the latest, no `reversedAt`; every item's
`refills.endsOn`; the expiry: a prescription with
1 refill and a 1-day duration, filled once, reads `endsOn` 3 days after it
was written, and once that day has passed (the clock moved on by moving its
writing and its fill back 4 days as the owner, in replica mode, which writes
no version and records no change) reads `ended` with that day, lists as done
work, and its refill is refused 409 `PHARMACY_REFILL_PRESCRIPTION_ENDED` with
`refillsEndedOn`, the database's own day, in the words "...ended on
<date>..."; a late fill: a prescription with 1 refill of 10-day fills,
filled once, its writing moved back 25 days and its fill 3, so its refill
opens on its last day, reads `not_yet` with `nextFillOn` equal to `endsOn`
and is refused `PHARMACY_REFILL_TOO_SOON` with that day; its writing moved
back one more day, so its refill would open the day after its last day,
it reads `ended` with `nextFillOn` null and `endsOn` today + 4, lists as
done work, and its refill is refused 409
`PHARMACY_REFILL_PRESCRIPTION_ENDED` with `refillsEndedOn` that day, in the
words "...end on <date>, before this refill would be due..." (the words
of both refusals checked), no fill recorded; then the restart with the
setting off (the progress, one patient and several alike, without
`lastFilledAt`); no list it reads says `refillsUnavailable`), and with it off in
both from the start (every step before ORD-12's unchanged; nothing of
refills shown; `fillNumber` and `refillsAllowed` unknown fields). pharmacy-api
booted from source against a database without 0154 answers `live` 200 and
`ready` 503 `PHARMACY_SCHEMA_NOT_READY`, and `ready` 200 once 0154 is applied.

## APPT-1. Appointments, with check-in to the waiting list (Release D, migrations 0155 and 0156, renumbered from 0160 and 0161; not live until signed)

Built exactly as `docs/EHR_PLANNED_CONTRACT.md` APPT-1 says, at the recommended option of every open question (not
yet answered by the owner; the owner can still change them): Q-APPT-1 A (check-in opens the waiting-list row in the
same transaction), Q-APPT-2 A (timed bookings, server clash check, clinician optional), Q-APPT-3 A (inbox, web push,
email and the printable call list; SMS built but off), Q-APPT-4 A (staff book; the portal is read only), Q-APPT-5 A
(who books, table below), Q-APPT-6 A (the appointment is a check-in-only basis on its own day), Q-APPT-7 A (the call
list shows only the phone this facility recorded). Numbers 0155 and 0156 were given at integration, after 0154
(Backend release H; built as 0160 and 0161); neither file reads anything 0152-0154 create or change.

Two service flags, `APPOINTMENTS_ENABLED` in ehr-api and in identity-api, both off by default. While off, every route
below answers 503 `APPOINTMENTS_NOT_AVAILABLE` ("Appointments are not available yet."), the reminder sweep does not
run and Identity sends no appointment email or SMS. On in staging and at the sealed demo and QA facilities; in
production only after the clinical lead's checklist and the owner's go-live. A database without 0155 or 0156 also
answers 503 `APPOINTMENTS_NOT_AVAILABLE`.

Staff routes need `X-Facility-Id` and `X-Purpose-Of-Use: direct-care`; every write needs an `Idempotency-Key` (a
replay with the same body answers the first answer with `"replayed": true`; another body 409 `IDEMPOTENCY_KEY_REUSED`).
No Health ID or NIN in any path, query, body or answer: patients by UUID, appointments by UUID, new bookings by a
search card's `matchRef`.

**Who** (two new codes; clinic and default-length changes reuse `organization.manage`):

| Backend role | `ehr.appointment.read` | `ehr.appointment.write` |
|---|---|---|
| `receptionist`, `doctor`, `clinician` | yes | yes |
| `nurse` | yes | no |
| `admin`, `org_admin`, `lab`, `pharmacist`, others | no | no |

Check-in also needs 0135's pair `ehr.encounter.read` and `ehr.encounter.write`. A member without the code gets 403
`APPOINTMENT_NOT_ALLOWED` in plain words (reads: "Only the front desk, nurses, clinicians and doctors of this facility
can see appointments."; writes: "Only the front desk, clinicians and doctors of this facility can book or change
appointments."; clinics and length: "Only the hospital administrator can change the clinics and the default
appointment length."). Staff screens never show the word "permission".

**The staff card** (every staff answer), exactly as the planned contract:
`{ appointmentId, patientId, fullName, sex, dateOfBirth, healthIdLast4, chartBlocked, departmentCode, clinicId,
clinicName, clinicianMembershipId, startsAt, endsAt, lengthMinutes, appointmentDay, visitType, reason, status,
bookingBasis ("search" | "own-facility"), visitQueueEntryId, bookedAt, bookedByMembershipId, statusChangedAt,
reminderSentAt, rowVersion }`. `appointmentDay` is the Lagos day of `startsAt`. `visitType`: `new_visit`, `follow_up`,
`results_review`, `antenatal`, `procedure`, `other`. `status`: `booked`, `checked_in`, `cancelled`, `no_show`.

| # | Route | Body or query | Answer |
|---|---|---|---|
| 1 | `POST /ehr/appointments` | `{ matchRef | patientId (exactly one), departmentCode, clinicId?, clinicianMembershipId?, startsAt (5-minute step, at most 15 minutes back, at most 366 days ahead), lengthMinutes? (5-240, steps of 5; else the clinic's, the facility's, 30), visitType, reason? (0-200) }` | 201 `{ appointment, replayed }` |
| 2 | `GET /ehr/appointments` | `?day=YYYY-MM-DD (Lagos) [&clinicId][&clinicianMembershipId][&status=booked,checked_in,cancelled,no_show][&limit=1..200][&cursor]` | `{ items, nextCursor }`, by start time then booking time |
| 3 | `GET /ehr/appointments/:appointmentId` | | `{ appointment, history: [{ kind, at, byMembershipId, fromStartsAt, toStartsAt, fromClinicianMembershipId, toClinicianMembershipId, reason }] }` |
| 4 | `GET /ehr/patients/:patientId/appointments` | | `{ items }`: this facility's, upcoming and the last 90 days |
| 5 | `POST /ehr/appointments/:id/reschedule` | `{ expectedRowVersion, startsAt, lengthMinutes?, clinicianMembershipId? (null removes), reason (8-500) }` | `{ appointment, replayed }` |
| 6 | `POST /ehr/appointments/:id/cancel` | `{ expectedRowVersion, reason (8-500) }` | `{ appointment, replayed }` |
| 7 | `POST /ehr/appointments/:id/no-show` | `{ expectedRowVersion }` (only after the start time) | `{ appointment, replayed }` |
| 8 | `POST /ehr/appointments/:id/check-in` | `{ expectedRowVersion, identityConfirmed: true, matchRef? }` | `{ outcome: "checked_in" | "already_on_list", appointment, entry (EHR-C7 card), replayed }` |
| 9 | `GET /ehr/appointment-clinics[?includeInactive=true]`, `POST /ehr/appointment-clinics`, `PATCH /ehr/appointment-clinics/:clinicId`, `GET /ehr/appointment-settings`, `PATCH /ehr/appointment-settings` | as planned; the settings write is **PATCH** `{ expectedRowVersion, defaultLengthMinutes }` (the planned PUT: ehr-api's CORS allows GET, POST and PATCH only) | `{ items: [{ clinicId, name, departmentCode, defaultLengthMinutes, active, rowVersion }] }`; `{ clinic, replayed }`; `{ defaultLengthMinutes, rowVersion }` |
| 10 | `GET /ehr/appointments/bookable-staff` | | `{ items: [{ membershipId }] }` (names from SX-9) |
| 11 | `GET /identity/appointment-call-list` (identity-api) | `?day=YYYY-MM-DD[&clinicId][&clinicianMembershipId]`, `ehr.appointment.write` here | `{ items: [{ appointmentId, startsAt, clinicName, clinicianMembershipId, fullName, healthIdLast4, phone (E.164 or null), phoneSource ("facility_contact" or null) }] }`, booked only, active patients only (never one who has died or is inactive, merged or deleted), at most 500 |
| 12 | `GET /ehr/me/appointments` (patient session) | `?when=upcoming|past[&limit=1..50][&cursor]` | `{ items: [{ appointmentId, facilityName, clinicName, departmentCode, clinicianName, startsAt, endsAt, lengthMinutes, visitType, reason, status }], nextCursor }`; a staff session 403 `PATIENT_SESSION_REQUIRED` |

Errors, exactly the planned table: 400 `VALIDATION_FAILED`, `APPOINTMENT_NEEDS_ONE_PATIENT`,
`APPOINTMENT_TIME_INVALID`, `APPOINTMENT_CLINICIAN_INVALID`, `APPOINTMENT_CLINIC_INVALID`,
`APPOINTMENT_IDENTITY_NOT_CONFIRMED`, `PURPOSE_OF_USE_REQUIRED`, `IDEMPOTENCY_KEY_REQUIRED`; 403
`APPOINTMENT_NOT_ALLOWED`, `APPOINTMENT_NEEDS_SEARCH` (the same answer for every reason), `APPOINTMENT_CHECK_IN_NEEDS_SEARCH`,
`PATIENT_SESSION_REQUIRED`; 404 `APPOINTMENT_NOT_FOUND` (also another facility's); 409 `APPOINTMENT_CLINICIAN_CLASH`,
`APPOINTMENT_PATIENT_CLASH`, `APPOINTMENT_NOT_BOOKED`, `APPOINTMENT_NO_SHOW_TOO_EARLY`, `APPOINTMENT_CHECK_IN_WRONG_DAY`,
`IDEMPOTENCY_KEY_REUSED`; 412 `APPOINTMENT_VERSION_CONFLICT`; 503 `APPOINTMENTS_NOT_AVAILABLE`. Added for route 9:
404 `APPOINTMENT_CLINIC_NOT_FOUND`, 409 `APPOINTMENT_CLINIC_NAME_TAKEN` ("This facility already has a clinic with
this name."), 412 `APPOINTMENT_CLINIC_VERSION_CONFLICT`, 412 `APPOINTMENT_SETTINGS_VERSION_CONFLICT`; 400
`INVALID_CURSOR` for a cursor of another day or list.

**Check-in without a 10-minute search (Q-APPT-6 A, the challenger correction).** 0135's check-in takes only a fresh
matchRef or a patient already this facility's own (0131). A booking made days ahead from a search therefore stores
its basis (`search` or `own_facility`) and its facility, and the appointment itself is the basis for **one check-in
only**: at the facility that booked it, by a member with `ehr.appointment.write` and 0135's pair, on the appointment's
own Lagos day, from `booked` (or `no_show` marked that day, undone and recorded), while the patient is active, not
merged and allowed by the facility's seal, with `identityConfirmed: true` ("Confirm the patient's name and date of
birth with them before checking them in."). The waiting-list row gets `checkInBasis: "appointment"` and shows only what
the appointment list already shows. A booking never makes the patient this facility's own: 0131 is unchanged, and no
booking or check-in opens the chart without a PIN, approval or 0131. With a `matchRef`, the ref must name the
appointment's patient and the check-in goes through 0135's own function (basis `search`). Otherwise 403
`APPOINTMENT_CHECK_IN_NEEDS_SEARCH` ("Search for the patient to check them in.") and the screen offers the search.
Option B (if Rahman or the DPO choose it): check-in without a `matchRef` refused unless the patient is this facility's
own.

**Notices (0156).** A booking, a reschedule and a cancel write one inbox item each in the same transaction
(`APPOINTMENT_BOOKED`, `APPOINTMENT_RESCHEDULED`, `APPOINTMENT_CANCELLED`; resource `appointment`; metadata
`facilityName` and `startsAt` only), and the reminder sweep writes `APPOINTMENT_REMINDER` about a day before (booked,
starting within 24 hours, booked at least 12 hours before, 07:00-21:00 Lagos, once). Web push follows by 0097's poll.
Each inbox item also queues one email in `ehr.appointment_email_outbox`, which identity-api sends to a verified email
only (0063's rule, checked when each row is leased: a row without such a recipient is never leased or sent; at most 5
attempts, and a row whose attempts are spent with its last lease lapsed is closed as failed, `attempts_exhausted`) with the generic text "There is an update to your appointments. Sign in to Health ID and open My
appointments to see it." through notification-api's new `POST /api/v1/notifications/appointment-notice`. No notice
for check-in or no-show; a patient with no account gets nothing. SMS: the Platform control
`appointment_sms_reminders_enabled` (seeded off, switchable in the Platform console) gates both the queue and the
sender; the text is "Reminder: you have an appointment at {facility} on {day} at {time}." to the phone this facility
recorded (the newest unerased one, read when the sender claims the SMS, as the call list shows it), never the clinic
or reason, and only to an active patient with notices on (the email's rule, 0063), checked
when the sweep queues it and again when the sender claims it. The sender claims only between 07:00 and 21:00 Lagos,
only an SMS whose appointment is still booked, was reminded by the sweep since its last move and starts within the
next 24 hours (an unsent SMS kept by a move further ahead waits), and only one it can send; each lease is held by one
sender, and only that sender records the outcome (any other record answers `stale` and changes nothing). An SMS that
can never be sent is closed unsent: `APPOINTMENT_NOT_BOOKED` (moved away, cancelled, checked in),
`APPOINTMENT_STARTED`, `PATIENT_NOT_REACHABLE` (the patient has since become inactive, merged, deceased or deleted, or
turned notices off), `CONTACT_ERASED` (no unerased phone of the patient at the facility is left) or
`ATTEMPTS_EXHAUSTED` (5 attempts). At most one unsent SMS per appointment: a rescheduled appointment keeps its unsent
one (the sender reads the new time when it claims it), and gets a new one only after the earlier one was sent or
failed; an appointment moved while its SMS is being sent, or after that SMS spent its 5 attempts, waits for the next
sweep, which then sends the new time. The reminder audit row names `sms` only
when the sweep queued the SMS.

Deviation from the planned contract, for the reviewers: the planned email path was a producer `ehr` on
`integration.outbox_envelopes` for the event-dispatcher and notification-worker. The worker's claim functions are
owned by the private command owner `hid_event_delivery_commands`, so a migration run by the NOSUPERUSER migrator cannot
replace them. 0156 instead keeps its own email outbox, drained by identity-api the way the "records were opened"
emails are (0095); no integration object, dispatcher or worker changes. The email text is the same generic one.

Audit (in the request's transaction, refusals included; never a name, date of birth, Health ID, phone, reason text or
clinic name): `ehr.appointment.book`, `.read`, `.list` (+ `.list.shown` per patient), `.patient-list` (+ `.shown`),
`.reschedule`, `.cancel`, `.no-show`, `.check-in` (plus 0135's `ehr.visit-queue.check-in` with `by: "appointment"`),
`.clinic.save`, `.settings.save`; `ehr.appointment.patient-read` (patient actor); `identity.appointment-call-list.read`
(+ `.shown` per patient); system rows `ehr.appointment.reminder` (with the channels), `notification.appointment-email.send`,
`notification.appointment-sms.send`. 0155 writes seven `auth.role-permission.add` rows and 0156 one
`platform.control.add` row, as the system actor.

Old images on this schema: nothing calls the new functions; today's ehr-api shows an appointment check-in's basis as
`search` until the new image ships (no access depends on it); an old identity-api sends no appointment email (they
wait); its Platform controls read the 11 keys as before.

Database release: 0155 and 0156 apply after Release E (0001-0153) and 0154. Release D ships one department per release,
in the fixed order 0154 (prescription refills), Appointments, Billing, Emergency (hid-system#258), and the numbers are
closed up at integration (Appointments' 0160 and 0161 became 0155 and 0156 after 0154). They accept what Billing (0157-0162) and Emergency
(0163-0164) add to the shared role table and to the waiting-list basis CHECK, so they apply before or after either lane
(after Emergency's 0163 the CHECK is `search`, `own_facility`, `appointment`, `emergency`, whichever file runs
first). A role bootstrap after them uses this release's `runtime-grants.sql`, never Release E's or 0154's alone, and the
new images ship only after that (`docs/MIGRATION_RUNBOOK.md`, Appointments). The appointment history cannot be
updated, deleted or truncated, even by its owner, and no runtime role may read or advance its sequence.

## BILL-1. Patient billing release 1, with pharmacy point-of-care stock (Release D, migrations 0157-0162, renumbered from 0162-0167; not live until signed)

The backend of `docs/EHR_PLANNED_CONTRACT.md` section "BILL-1" (its routes,
shapes, errors, codes and roles are the contract; this section records what is
built and how it is switched). Owner sprint approval of 25 November 2026; the
decisions BILL-7 to BILL-16 are built at their recommended options and are not
yet answered. Billing ships in Backend release I with the Emergency board, after
release H (0001-0156: 0154 ORD-12, 0155-0156 Appointments); its files were
booked as 0162-0167 and are closed up at integration as 0157-0162 (#258: numbers
are given in release order). Only the numbers changed. They also apply on
0001-0153 alone and before the Emergency board's 0163-0164, and before or after
ORD-11's file (booked as 0159, not yet released): 0162 accepts, both or neither,
the Emergency board's two triggers on `ehr.visit_queue` and ORD-11's
`zz_order_notice` on `pharmacy.dispensings` and `pharmacy.dispensing_reversals`.

**Owner decisions of 26 November 2026 (on Rahman's check of #336).**
- Item 6: there is no upper bound on a till day's opening or counted cash (0
  kobo or more), in the table and in `day_open` and `day_close`.
- Item 7: only staff who hold `pharmacy.walk-in.create` or the front desk's
  `identity.registration.write` (with `billing.bill.create`) put a counter sale
  on a Health ID (`POST .../bills/:billId/patient`); anyone else, a cashier
  included, gets 403 `BILLING_NOT_ALLOWED`, checked by the service and again by
  the database. The pharmacy's walk-in finds the patient as the walk-in does
  (0161). The front desk finds, by a Health ID alone, only this facility's own
  patients (registered at its desk, or a consented visit here; 0132's desk
  rule), so another facility's patient answers 404 `PATIENT_NOT_FOUND` and is
  never named. A cashier sees only what a bill shows.
- Item 8: each HMO cover and each waiver is recorded against its bill line:
  `POST .../payments` with method `hmo` or `waiver` needs `billLineId`, a live
  line of the bill (400 `VALIDATION_FAILED` with `field: billLineId` when it is
  missing or not a UUID; 404 `BILL_NOT_FOUND` for another bill's line or a
  cancelled one; 409 `OVERPAYMENT` when it is more than the line's total less
  its other cover and waivers); no other method takes one. A bill's lines answer
  `hmoCoveredKobo` and `waivedKobo`, and its payments and `hmoCovers` answer
  `billLineId`. When a dispensing reversal takes a line off, that line's cover
  and waivers are `coverOverKobo` (to cancel; never a refund and never credit
  for another line), and `refundDueKobo` is only the patient's money beyond
  what the patient owes for the live lines, so at most what the patient paid
  for that line. A line that holds a cover or a waiver cannot be cancelled by
  hand (409 `LINE_CANCEL_BELOW_PAID`). The HMO receivables mark a cover whose
  line was reversed as `overBill`.
- BILL-17: the QA `cashier@` and `billing@` logins stay (the owner activates
  them with Forgot password).

**Switches (environment, default `false`).** `COMMERCIAL_BILLING_ENABLED`
(ehr-api, pharmacy-api): every route below answers 404 `BILLING_NOT_AVAILABLE`
at a real facility while it is false; the sealed QA and the four demo
facilities are on regardless (`commercial.billing_switched_on`).
`COMMERCIAL_PAY_BEFORE_ENABLED` (ehr-api): saving pay-before is refused
`PAY_BEFORE_NOT_AVAILABLE` until the clinical lead signs BILL-3.
`COMMERCIAL_ONLINE_PAYMENT_ENABLED` (ehr-api): the online-payment link and the
Paystack webhook answer 404 `ONLINE_PAYMENT_NOT_AVAILABLE`; with it on, a link
still needs the facility's Paystack secret, which release 1 has no reader for
(the Secrets Manager reader is the step before switching it on).

**Routes.** ehr-api `/api/v1/commercial/`: `payment-settings` (GET, PUT),
`catalogue-items` (GET, POST, PATCH `:itemId`, GET `unpriced-codes`), `bills`
(GET, GET `summary`, POST, GET `:billId`, POST `:billId/lines`,
`lines/:lineId/cancel`, `payments`, `payments/:paymentId/confirm`,
`payments/:paymentId/void`, `hmo-covers/:coverId/cancel`, `defer`, `patient`,
`void`, `online-payment-links`, GET `:billId/receipt`), `outstanding`,
`hmo-receivables`, `shifts` (GET, POST, GET `current`, POST `:shiftId/close`),
`paystack/webhook`. pharmacy-api `/api/v1/pharmacy/`: `stock` (GET),
`stock/receipts`, `stock/adjustments`, `stock/:catalogueItemId/movements`,
`stock/:catalogueItemId/settings` (PUT), `walk-in-orders` (counter sales only),
`sales/:billId/hand-over`. The gateway sends the seven billing prefixes to
ehr-api; `pricing` and `demo-requests` stay on identity-api.

- Every route is one SECURITY DEFINER function of the `commercial` (or, for
  stock, `pharmacy`) schema in one transaction with the request's context. The
  function checks the member's code at the session facility, locks, writes and
  writes its audit row; the service checks the code first too, so a missing
  code answers 403 `BILLING_NOT_ALLOWED` ("Your role here does not include
  this. Ask a billing officer or administrator."), never "permission" words.
  A refusal rolls back and is then audited (`commercial.audit_refusal`: the
  action, the code and the resource id only).
- Writes need `Idempotency-Key`; a replay answers the same resource with
  `replayed: true`; the same key with another body is 409
  `IDEMPOTENCY_KEY_REUSED`. Routes that show patients need
  `X-Purpose-Of-Use: healthcare-operations` (or `purpose` in the body).
- `q` shaped like a Health ID or an 11-digit NIN is refused 400
  `BILLING_SEARCH_TEXT_NOT_ALLOWED` before any search, by the service and again
  by the database; `q` is never logged or audited. A patient on a bill or
  receipt carries `healthIdLast4` only.
- A database without 0157-0162, or any other database failure: 503
  `BILLING_UNAVAILABLE`, logged with its SQLSTATE only.

**Changed routes.** `POST /pharmacy/work-items/:workItemId/dispensings` takes
an optional `batchId`; a stock-kept item is taken expiry-first (409
`OUT_OF_STOCK` with `onHand`, `unit`, `expiredOnHand`; 409
`STOCK_UNIT_MISMATCH`), and with pay-before on, 409 `PAYMENT_REQUIRED` or
`PAYMENT_PENDING_CHECK`; an ORD-12 refill of a work item with a line on a
bill, 409 `REFILL_BILLING_NOT_AVAILABLE` until refills are billed (each
audited as the dispensing's denied row); the
dispensing's audit row gains `stockTaken` (batch ids and counts). When that
dispensing would have accepted the item (ORD-4), the acceptance is recorded on
its own after the pay-before refusal (audited `pharmacy.work-item.pharmacist-accept`
with `forPayment: true`), so its bill line stays for the cashier and the next
Dispense after payment goes through. A dispensing reversal moves no stock; the
line that bills the reversed dispensing (its work item's first) is always
cancelled ("Dispensing reversed"), unpaid, part paid or paid, so its unpaid
balance is never asked for; a reversal of another dispensing changes no bill. The
reversed line's own HMO cover and waivers are the bill's `coverOverKobo` (to
cancel), and the patient's money beyond what the live lines still need is its
`refundDueKobo` (at most what the patient paid for that line);
while a refund is due the work item's `bill` keeps `dispensingReversed: true`
with `refundDueKobo` ("Refund due"). Own pharmacy
work items (list and read) gain `bill` and `stock` when the facility uses
billing (nothing otherwise, as before). Lab specimen collection answers 409
`PAYMENT_REQUIRED` or `PAYMENT_PENDING_CHECK` with pay-before on for lab. The
check-in answer is unchanged (0162 opens the visit bill with the check-in
charge when one is set).

**Database (0157-0162).** 0157: the 17 codes, roles `cashier` and
`billing_officer` (no licence; invitable at hospitals and clinics, `cashier` at
laboratories and pharmacies; given and removed through SX-4), the role rows of
the planned contract's table, schema `commercial`, and the two sealed QA logins
(BILL-17; only where 0123 installed the QA tenant). 0158: payment settings,
HMOs, tills, the one item master `commercial.catalogue_items` (BILL-7) with
prices, events, gap-free number counters, commands and unpriced codes. 0159:
bills, lines, payments, HMO covers (BILL-8: owed, never paid) and bill events.
0160: till days (BILL-10) and the money commands (a payment, void or online
payment locks its open day FOR SHARE, so one taken while the day closes is
refused `TILL_DAY_NOT_OPEN` and a closed day's expected cash counts every
payment in it). 0161: pharmacy stock (batches, receipts, adjustments, the
append-only movement ledger, `pharmacy.take_stock_expiry_first`) and counter
sales (the outside prescriber kept on the bill; the hand-over refuses a
prescription-only line without one, 422 `PRESCRIPTION_REQUIRED`). On a counter
sale, `POST /commercial/bills` and `POST .../lines` take no prescription-only
medicine (422 `PRESCRIPTION_REQUIRED`) and no line after the hand-over (409
`ALREADY_HANDED_OVER`). A bill whose live lines leave nothing to pay is `paid`
(a sale of free programme medicines is handed over at once). 0162: seven triggers
(`zz_billing_*`) on the waiting list, the pharmacist acceptance, own lab work
items, dispensings, reversals and specimen collection; each returns at once
where the facility does not use billing. Every new table: `facility_id` on
every row, RLS forced (the owner at the session's facility), no privilege for
any runtime, no DELETE or TRUNCATE. Each file takes its locks first, NOWAIT
(busy refusals begin with its number), checks its preconditions, re-runs as
"016n: already applied", post-checks its objects (md5 pinned) and has an undo
in `docs/rollback/`. `runtime-grants.sql` gains the same grants (signed with
the files).

**SX-1 areas.** `billing` (Payments and receipts: show `billing.bill.read`,
act `billing.payment.record`), `priceList` (show `billing.catalogue.read`,
act `billing.catalogue.manage`), `endOfDay` (`billing.shift.own`),
`pharmacyStock` (show `pharmacy.stock.read`, act `pharmacy.stock.manage`).
The role-matrix fixture gains the Cashier and Billing officer columns and the
four rows (derived: not rows of Akos's table).

Tests: `services/ehr-api/test/database/patient-billing.integration.sql` (334
cases), `services/ehr-api/scripts/test-patient-billing-migrations.mjs` (each
file's precondition, busy and re-run refusals; other lanes' codes and triggers
first, the Emergency board's and ORD-11's; two sessions paying at once;
numbers without gaps; a payment while the day closes), ehr-api
`src/commercial/commercial.spec.ts`, pharmacy-api
`src/pharmacy/stock/stock.spec.ts` and `src/pharmacy/pharmacist-acceptance.spec.ts`
(the acceptance kept after a pay-before refusal), lab-api
`src/lab/lab-pay-before.spec.ts`, and the role-matrix and facility-module
specs.

## ED-1. Emergency department board and triage (Release D, migrations 0163 and 0164, renumbered from 0168 and 0169; not live until signed)

Built exactly as `docs/EHR_PLANNED_CONTRACT.md` ED-1 says, at the recommended option of every open question (not yet
answered by the owner; the owner can still change them): Q-ED-1 A (an ED patient is a row of the live waiting list
plus an ED record), Q-ED-2 A (who uses the board, table below), Q-ED-3 A (a patient found by this member's emergency
search, while the member holds an active break-glass grant for them here, may be put on the board), Q-ED-4 A (a short
presenting complaint, never shown to the front desk), Q-ED-5 A (two-step disposition), Q-ED-6 A (an admission request
is kept on the ED record until wards ship), Q-ED-7 A (no new write basis: break-glass stays read only). The files
were booked as 0168 and 0169 and are closed up at integration as 0163 and 0164, in Backend release I with Billing
(0157-0162), after release H (0001-0156); only the numbers changed. Neither file reads anything 0152-0162 create or
change. 0163 applies on 0135's waiting-list basis CHECK and on APPT-1's (0155). Release order (Rahman, #258
7175579690, accepted in 7177085826): 0154, APPT-1, BILL-1, then ED-1 (the owner, 1 December 2026: "approve several
departments per release", so BILL-1 and ED-1 ship together, in that order); 0163 and 0164 are proved on 0001-0153
alone, after APPT-1's 0155-0156 and after BILL-1's 0157-0162 as well.

**The triage scale.** The board uses the waiting list's live `triageLevel` (0135: 1 most urgent to 5) and its words
("Level 1: most urgent" to "Level 5: not urgent"). There is no second scale. The clinical lead must sign off the
five-level scale before real patients use the board. The Triage & Vitals page's sample priority (Routine, Urgent,
Emergency) is replaced by the same five levels, not mapped onto them.

One service flag, `ED_BOARD_ENABLED` in ehr-api, off by default. While off, every route below answers 503
`ED_BOARD_NOT_AVAILABLE`. It is one switch for the whole ehr-api and does not look at the facility: production is
the one deployment and serves the sealed demo and QA facilities beside the real ones (0098), so the demo and QA
facilities get the board at the go-live with every other facility, not before. Off in production until the clinical
lead's checklist (the triage scale first) and the owner's go-live; on only for local development and tests. A
database without 0163 also answers 503
`ED_BOARD_NOT_AVAILABLE`. (A 503 answer's `detail` is the service's generic text; screens show their own words for
the code: "The emergency board is not available yet.")

Staff routes need `X-Facility-Id` and `X-Purpose-Of-Use: direct-care`; the one exception is route 1 with an emergency
search's `matchRef`, which sends `emergency`. Every write needs an `Idempotency-Key` (a replay with the same body
answers the first answer with `"replayed": true`; another body 409 `IDEMPOTENCY_KEY_REUSED`). No Health ID or NIN in
any path, query, body or answer: patients by UUID, ED records by UUID, new arrivals by a search card's `matchRef`.

**Who** (four new codes, 0164; every ED route also needs 0135's pair `ehr.encounter.read` and `ehr.encounter.write`):

| Backend role | `ehr.ed.read` | `ehr.ed.arrive` | `ehr.ed.triage` | `ehr.ed.disposition` |
|---|---|---|---|---|
| `receptionist` | yes | yes | no | no |
| `nurse` | yes | yes | yes | no |
| `clinician`, `doctor` | yes | yes | yes | yes |
| `admin`, `org_admin`, `lab`, `pharmacist`, others | no | no | no | no |

Refusals in plain words, never "permission": 403 `ED_BOARD_NOT_ALLOWED` ("Only the front desk, nurses, clinicians and
doctors of this facility can use the emergency board."), 403 `ED_TRIAGE_NOT_ALLOWED` ("Only nurses, clinicians and
doctors can triage, record a complaint or move patients on the board.") for triage, the complaint, move, the visit
link and "Left the department", 403 `ED_DISPOSITION_NOT_ALLOWED` ("Only clinicians and doctors can record where the
patient goes next."). Session areas (SX-1): `emergencyBoard`, "Emergency department board", shown with `ehr.ed.read`,
used in full with `ehr.ed.arrive`, `ehr.ed.triage` and `ehr.ed.disposition` (front desk and nurses: view; clinicians
and doctors: full).

**The board card** (every answer):

```json
{ "attendanceId": "uuid", "entryId": "uuid", "patientId": "uuid", "fullName": "Tunde Boardone",
  "recordKind": "standard", "unknownLabel": null, "sex": "male", "dateOfBirth": "1984-03-09",
  "dateOfBirthEstimated": false, "healthIdLast4": "BB33", "chartBlocked": false,
  "arrivalBasis": "search", "arrivalMode": "ambulance", "arrivedAt": "2026-12-03T08:10:00.000Z",
  "minutesInDepartment": 42, "column": "waiting", "stage": "ready", "triageLevel": 2,
  "triagedAt": "2026-12-03T08:16:00.000Z", "triagedByMembershipId": "uuid",
  "presentingComplaint": "Fall from motorcycle, left leg pain", "complaintHidden": false,
  "assignedMembershipId": null, "encounterId": null, "status": "open", "disposition": null,
  "leftAt": null, "rowVersion": 3 }
```

- `recordKind`: `standard` or `unknown` (0145). For `unknown`, `fullName` is "Unknown patient U-0007" and
  `unknownLabel` "U-0007"; once the record is identified, the real name shows by itself. `dateOfBirthEstimated` as
  0145.
- `arrivalBasis`: `search`, `own-facility` or `emergency`. `arrivalMode`: `walk_in`, `ambulance`, `brought_by_public`,
  `police`, `referred`, `other`.
- `column`: `waiting` (stage `waiting`, `triage` or `ready`), `being_seen` (stage `with_clinician`), `disposition`
  (status `decided`) or `closed`. `stage`, `triageLevel` and `assignedMembershipId` are the waiting-list row's own
  fields (0135). `minutesInDepartment`: from `arrivedAt` to now, or to `leftAt` once closed.
- `presentingComplaint`: `null` with `complaintHidden: true` for a member without `ehr.ed.triage` (the front desk), on
  every answer. Otherwise the text, or `null` with `complaintHidden: false` when none was recorded.
- `status`: `open`, `decided` (a decision is recorded, the patient is still in the department) or `closed`.
- `disposition`: `null`, or `{ "outcome", "decidedAt", "decidedByMembershipId", "admitToDepartmentCode",
  "admittingMembershipId", "referredToFacilityName" }`. `outcome`: `discharged`, `admit_requested`, `referred_out`,
  `sent_to_outpatients`, `left_before_seen`, `left_against_advice` or `died`.
- Staff names come from `GET /identity/facility-staff-names` (SX-9), as on the waiting list.

**1. `POST /api/v1/ehr/ed-attendances`**: put a patient on the board. Body:

| Field | Rule |
|---|---|
| `matchRef` or `patientId` | exactly one. `matchRef`: this member's own direct-care staff search in the last 10 minutes here (basis `search`), or, with `X-Purpose-Of-Use: emergency`, this member's own emergency search while this member holds an active, unexpired break-glass grant for that patient here (basis `emergency`). `patientId`: a patient already this facility's own (0131), including every unknown record made here (0145) (basis `own-facility`). Both or neither: 400 `ED_ARRIVAL_NEEDS_ONE_PATIENT` |
| `arrivalMode` | required, from the list above |
| `arrivedAt` | optional, ISO UTC ending in `Z`. Left out: now. No more than 6 hours in the past and not in the future (up to 2 minutes ahead, a device clock's difference, is taken as now); otherwise 400 `ED_ARRIVAL_TIME_INVALID` |
| `triageLevel` | optional, 1-5 (400 `ED_TRIAGE_INVALID` otherwise). Only with `ehr.ed.triage` |
| `presentingComplaint` | optional, 1-120 characters after trimming, no control characters. Only with `ehr.ed.triage` |

Anything else answers 403 `ED_ARRIVAL_NEEDS_SEARCH` ("Search for the patient first, then add them to the board. A
search result can be used for 10 minutes."), the same for every reason. Answer 201 `{ "outcome": "arrived" |
"moved_from_waiting_list" | "already_on_board", "attendance": card, "replayed": false }`: a new waiting-list row and
ED record; the open outpatient waiting-list row moved to the board (its basis kept); or the record already on the
board (the body's triage fields are not applied). A triage level on arrival moves the row from `waiting` or `triage`
to `ready`. The board stays on after a break-glass grant ends; the chart still needs a grant. An arrival is never a
basis for opening the chart (0131 is unchanged).

**2. `GET /api/v1/ehr/ed-board[?includeClosedToday=true]`**: this facility's open and decided records (with the flag
also the closed ones that left the department today, Lagos day, whenever they arrived), by column (waiting, being seen, disposition, closed), then triage
level (1 first, no level last), then arrival time. Answer `{ "items": [card], "counts": { "waiting", "beingSeen",
"disposition" }, "hasMore": false, "limit": 200 }` (the counts cover every open and decided record). Read it again
every 30 seconds while shown.

**3. `GET /api/v1/ehr/ed-attendances/:attendanceId`**: `{ "attendance": card, "history": [{ "kind", "at",
"byMembershipId", "fromStage", "toStage", "triageLevel", "outcome", "reason", "complaintChanged" }] }`. `kind`:
`arrived`, `moved_from_waiting_list`, `triaged`, `moved`, `visit_linked`, `disposition`, `disposition_changed`,
`left`, `cancelled`, `closed_on_waiting_list`. The complaint's text is never in the history: `complaintChanged` says
only that one was recorded or changed. `reason` (the free text of a cancel or a changed disposition) is shown only to
members who hold `ehr.ed.triage`, as the complaint is; for the front desk it is always `null`, even for its own cancel
(the card's `complaintHidden: true` says both are hidden).

Every write below answers 200 `{ "attendance": card, "replayed": false }` and takes `expectedRowVersion` (the card's
`rowVersion`; another answers 412 `ED_VERSION_CONFLICT`, "Someone else changed this patient's place on the board.
Reload it and try again.").

**4. `POST /api/v1/ehr/ed-attendances/:attendanceId/triage`**: `{ "expectedRowVersion", "triageLevel": 1-5,
"presentingComplaint"? }` (`null` clears the complaint; left out keeps it). `ehr.ed.triage`; only while `open` (a
decided record: 409 `ED_ATTENDANCE_DECIDED`). Sets the waiting-list row's level, moves `waiting` or `triage` to
`ready`, records who triaged and when. Triage again is allowed; every change is in the history.

**5. `POST /api/v1/ehr/ed-attendances/:attendanceId/move`**: `{ "expectedRowVersion", "stage"?: "waiting" | "triage" |
"ready" | "with_clinician", "assignedMembershipId"? }` (`null` clears), at least one (400 `ED_NOTHING_TO_CHANGE`).
`ehr.ed.triage`; only while `open`. The assignee follows 0135's rule (400 `ED_ASSIGNEE_INVALID`). "Start care" sends
`with_clinician` and the member's own membership id.

**6. `POST /api/v1/ehr/ed-attendances/:attendanceId/visit`**: `{ "expectedRowVersion", "encounterId" }`.
`ehr.ed.triage`; while `open` or `decided`; a linked visit can be replaced. The visit must be this patient's, at this
facility, not `cancelled` or `entered_in_error`, and either started no earlier than one hour before `arrivedAt`, or
still open (`planned`, `in_progress` or `on_hold`, not imported from paper) and started earlier on the arrival's Lagos
day (EHR-C1's one open visit of the day, which the screen's request reuses: a patient moved from the outpatient
waiting list, or back in the department later the same day); anything else 400 `ED_VISIT_INVALID`, the same for
every reason. The link reads no clinical content. The screen gets the visit from
EHR-C1 (`encounterType: "emergency"`, `reuseOpenVisit: true`) after the chart opens under the usual access.

**7. `POST /api/v1/ehr/ed-attendances/:attendanceId/disposition`**: `{ "expectedRowVersion", "outcome",
"admitToDepartmentCode"?, "admittingMembershipId"?, "referredToFacilityName"?, "reason"? }`. `ehr.ed.disposition`.
From `open`; from `decided` to change the decision, with `reason` (8-500 characters; 400 `ED_REASON_REQUIRED`).
- `admit_requested` needs `admitToDepartmentCode`, one of this facility's profile departments (0114 codes; any code
  when the facility has no profile) other than `emergency` (400 `ED_ADMIT_DEPARTMENT_INVALID`).
  `admittingMembershipId` is optional: an active clinician or doctor here (400 `VALIDATION_FAILED` otherwise). Both
  only with `admit_requested`; `referredToFacilityName` (2-120) only with `referred_out` (400 `VALIDATION_FAILED`).
- `discharged`, `admit_requested` and `referred_out` make the status `decided`; the patient stays in the Disposition
  column until route 8.
- `left_before_seen` and `left_against_advice` close the record and the waiting-list row (stage `left`); `died` closes
  both (stage `finished`; no death certificate and no notice of any kind); `sent_to_outpatients` closes the ED record
  only and puts the waiting-list row back to `waiting`, with its triage level and nobody down to see the patient (the
  ED clinician has handed over).
- Never completes or changes the visit (EHR-C5 as today).

**8. `POST /api/v1/ehr/ed-attendances/:attendanceId/leave`**: `{ "expectedRowVersion" }`. "Left the department" (for an
admission request, "Handed over to the ward"). `ehr.ed.triage`; only while `decided` (an open record: 409
`ED_ATTENDANCE_NOT_DECIDED`, "Record where the patient goes next first."). Closes the record and the waiting-list row
(stage `finished`).

**9. `POST /api/v1/ehr/ed-attendances/:attendanceId/cancel`**: `{ "expectedRowVersion", "reason" }` (8-500; 400
`ED_REASON_REQUIRED`). For an arrival made in error. `ehr.ed.arrive`; only while `open` with no visit linked and no
decision (409 `ED_CANCEL_NOT_ALLOWED`). Only the ED record closes; the waiting-list row stays open in every case,
because an outpatient check-in may have claimed it since the arrival (0135's check-in answers `already_open` with that
row, APPT-1's `already_on_list`), and one member's cancel must not undo another's check-in. A row moved from the
outpatient waiting list is put back as it was before the move (its stage, triage level, assignee and stage time, kept
on the ED record); the row the arrival made goes back to `waiting` with no triage level and nobody down to see the
patient. So nothing the mistaken arrival wrote stays on the outpatient row. The answer's card shows the row's `stage`;
the screen says "The patient is still on the outpatient waiting list. Cancel them there if they are not waiting." The
record is kept.

Other answers: 404 `ED_ATTENDANCE_NOT_FOUND` ("This patient is not on this facility's emergency board.", also another
facility's record); 409 `ED_ATTENDANCE_CLOSED` ("This patient has left the emergency department. Add them again if they
are back."); 409 `ED_ATTENDANCE_DECIDED`; 400 `VALIDATION_FAILED` for a body outside the rules (the request
validation's own wording); 400 `PURPOSE_OF_USE_REQUIRED`; 400 `IDEMPOTENCY_KEY_REQUIRED`. A close by 0145's cancel of
an unknown record at the same moment as a board write for the same patient answers 412 `ED_VERSION_CONFLICT` (reload
and try again).

**The waiting list.** EHR-C7's routes are unchanged; their card gains `edAttendanceId` (above). While a row has an open
or decided ED record, its stage, triage level, assignee and close belong to the board: EHR-C7's
`PATCH /api/v1/ehr/visit-queue/:entryId` answers 409 `VISIT_QUEUE_ON_ED_BOARD` ("This patient is on the emergency
department board. Make this change on the board.") for it, for every role (0163's guard). So the ED record's
`rowVersion` covers every field the board writes, the triage on the board is the only triage (with who did it in the
history), and the board's roles, reasons and cancel rule cannot be gone around on the waiting list. The one exception
is 0145's cancel of an unknown record, which makes the patient inactive and cancels the row: the guard lets that close
through (and no other change of such a row), and the ED record then closes too (history `closed_on_waiting_list`).

**The board's marker (database interface, stable).** Inside the database, the ED functions get past the guard by
naming the row in the setting `hid.ed_board_closing`. A later file that finishes a board patient's row itself does the
same; ADT-1's 0171 does this to admit a patient from the board. The caller:
- sets `set_config('hid.ed_board_closing', <visit_queue row id>::text, true)`, which lasts only for the transaction,
  immediately before its `UPDATE` of `ehr.visit_queue`, and sets it back to `''` straight after;
- then closes the ED record itself (`status`, `left_at`, `closed_via`, a history event), because the mirror stays out
  under the marker;
- locks the ED record and then the row, `FOR UPDATE`, in that order.

Under the marker the guard checks nothing else: the caller's own rules (who may close the row, and why) are the whole
check. A marker naming any other value, the ED record's id included, opens nothing, and a waiting-list write of a board
patient's row without it is refused (55000 `VISIT_QUEUE_ON_ED_BOARD`). The name and value of this setting change only
together with 0171 (docs/EHR_PLANNED_CONTRACT.md, 0163).

**The board switched off after use (the kill switch).** All of the above holds only while `ED_BOARD_ENABLED` is on.
While it is off, the board's routes answer 503 and the waiting list treats every row as its own: `edAttendanceId` is
always `null` on its cards, and `PATCH /api/v1/ehr/visit-queue/:entryId` goes through 0163's
`ehr.visit_queue_ed_board_off_update` (0135's update under the board's marker). A board patient's row can then be
finished, cancelled, closed or changed like any other row, with 0135's own outcomes and refusals. When the change is
made, the row's open or decided ED record closes (`closed_via` `waiting_list`, history `closed_on_waiting_list`, one
`ehr.ed.closed-on-waiting-list` audit row with `boardOff: true`, as the waiting-list action's actor), so the patient is
off the board when it is switched on again and no later board save can overwrite the waiting list's change. A refused
or stale change leaves the ED record as it was. Switching the flag on again restores the guard at once.

**Runbook** (Rahman, #337 7175564791). Before rolling ehr-api back past this image: switch `ED_BOARD_ENABLED` off on
this image and clear the board's patients through the waiting list, because Release E's image answers 500 for a change
of a board patient's waiting-list row (it has no branch for the guard's 55000). Before switching the board off: list
the decided `admit_requested` records and hand those patients over outside the board, because with the board off any
waiting-list change of their rows closes the record, and a later arrival does not carry the request.

### Audit

Every route writes its rows in the request's transaction, refusals that are answers included (a refusal the database
raises, for example a missing code, is in ehr-api's request audit): `ehr.ed.arrive` (basis, outcome; for basis
`emergency`, `consentGrantId`, the id of the member's break-glass grant it relied on; plus 0135's
`ehr.visit-queue.check-in` with `by: "emergency_department"` when a waiting-list row is made), `ehr.ed.board` (one
collection row) and `ehr.ed.board.shown` (one row per patient shown), `ehr.ed.record-read`, `ehr.ed.triage`,
`ehr.ed.move`, `ehr.ed.link-visit`, `ehr.ed.disposition` (outcome), `ehr.ed.leave`, `ehr.ed.cancel`, and
`ehr.ed.closed-on-waiting-list` (the waiting-list close, as that action's actor). The waiting-list helper writes no row
of its own. No row holds a name, date of birth, Health ID, presenting complaint, referral facility name or reason text.

### Notifications

None: no inbox notice, push or email on arrival, triage or disposition (the patient is in the department); `died`
sends nothing to anyone; break-glass keeps its own emergency-contact alert (0084); no staff notices (gap F2).

### Database (0163, 0164)

0163: `ehr.ed_attendances` (one row per arrival, beside its waiting-list row; one open or decided record per row and
per patient and facility; CHECKs tie the status, the disposition, the admission request and the close together) and
`ehr.ed_attendance_events` (append only; the Idempotency-Key with the request's SHA-256, unique per membership and
key), row-level security on and no privilege for any runtime; the waiting-list basis CHECK gains `emergency` (every
value found kept: 0135's or APPT-1's); the triggers `visit_queue_ed_guard` and `visit_queue_ed_close_mirror` on
`ehr.visit_queue`; SECURITY DEFINER
functions `ehr.ed_arrive`, `ehr.ed_board`, `ehr.ed_read`, `ehr.ed_triage`, `ehr.ed_move`, `ehr.ed_link_visit`,
`ehr.ed_record_disposition`, `ehr.ed_leave`, `ehr.ed_cancel`, `ehr.visit_queue_ed_attendances` and
`ehr.visit_queue_ed_board_off_update`, EXECUTE for `hid_ehr_runtime` only (as `runtime-grants.sql`, which also takes
back the schema-wide sequence grants on the history's identity sequence); helpers no role may execute. Without 0164 no role holds an ED code, so
every function refuses. 0163 writes no audit row. 0164: the four codes, the thirteen role rows of the table above, and
thirteen `auth.role-permission.add` audit rows as the system actor (reason "ED-1 Emergency department board (Release
D, recommended Q-ED-2 A)"); no grant. Both files take their locks first, NOWAIT, with busy refusals that begin with
their own number (the runner's dry-run retry).

### Screen notes

Show times in Lagos whatever the device's zone. Never put a Health ID in a URL: board and record URLs carry the ED
record's UUID only. An unknown patient shows "Unknown patient U-0007" and "Estimated age". Show a level 1 or 2 card in
the critical tone, as the waiting list does; no timer colours until the clinical lead names a target. Say on the
board: "Do not show this board on a screen patients or visitors can see." Show "NIN Verified" / "NIN Not Verified"
where a patient card shows NIN status. Before go-live keep the sample board at the demo facilities only, with its
banner, and send nothing.

## EARN-1. Partner Hub rebuilt in HID (own backend release, five migrations provisionally 0210-0214; planned, not live)

Planned, not live: no environment serves these routes, and nothing here is built yet. The contract is
`docs/PARTNER_HUB_CONTRACT.md` (frozen 2 December 2026): its schema, functions, routes, shapes, problem codes, emails
and decisions are the contract, and this section only points to it. It moves into this file as a live section when
its release is signed.

**Decisions.** Owner Q301 A (native rebuild; host earn.healthidentitydirectory.com, staging
earn.staging.healthidentitydirectory.com) and Q-O1 to Q-O13 at the recommended options, with Q-O10 answered as the
sealed QA partner logins `earn@healthidentitydirectory.com` (master) and `earn2@healthidentitydirectory.com` (field).
The database and release reviewer's Q-R1 to Q-R7 are answered (Rahman, comment 7332181513): all seven recommended
options hold, with corrections that the contract carries (section 2 there). The DPO's Q-D1 to Q-D10 are not answered;
they are built at the recommended options and marked PENDING in the contract.

**What it adds.**
- Schema `partner` (owner-only RLS through an owner-relative policy, no runtime table privilege) with 66 SECURITY
  DEFINER functions granted to `hid_identity_runtime` and `hid_schema_test_runtime`, with USAGE on the schema to the
  same two roles only; refusals use SQLSTATE class `HP`.
- Platform codes `platform.partner.read`, `platform.partner.manage`, `platform.partner.ledger`; grantable platform
  roles `partner_admin` and `partner_finance_admin` (through a replacement of
  `auth.admin_change_platform_role`, md5-pinned; `PlatformRoleCommandDto`'s role regex widened to match); partner
  codes `partner.*` fixed per member type in `partner.role_grants`.
- identity-api routes `/api/v1/commercial/partner/*` (partners, on earn.; site product `partner`, kept out of the staff
  products) and `/api/v1/admin/partners/*` (admin console). No gateway or VEX change. Every partner and invitation
  request is audited as an `audit.events` row with `actor_type 'system'` and no subject, by the interceptor or, for a
  request the guard refuses, by the guard (no `@NoAudit()`); no audit constraint changes.
- notification-api routes `partner-invitation`, `partner-agreement-accepted` and `partner-payment-recorded`.
- Flag `PARTNER_HUB_ENABLED` (identity-api, default `false`): while off, partner routes answer 503
  `PARTNER_UNAVAILABLE` except for sealed QA partners. Through the unchanged gateway a browser receives any of
  identity-api's 503s as the gateway's 503 `UPSTREAM_UNAVAILABLE`, so the screens branch on the status.
- CORS: `earn` (production), `earn.staging` and `earn.development` join `browserSubdomains`, so earn. becomes an
  allowed origin for every API workload (identity-api, ehr-api, lab-api, pharmacy-api, ocr-api, outreach-api).
- Migration numbers: five files, provisionally 0210-0214 (E1-E5) on #258 and renumbered at integration; the owner
  signs the final names and sha256s. E2 and E3 take SHARE ROW EXCLUSIVE NOWAIT on `auth.accounts` and on
  `identity.organizations`, `identity.facilities` and `identity.organization_applications` for their inline foreign
  keys: account creation, password resets, role and email changes wait on `auth.accounts`, ordinary sign-in, refresh
  and logout do not.

## OPS-1. Admin System health and activity figures (monitoring plan of 3 December 2026; migration 0172; not live until signed)

The owner approved the monitoring plan on 3 December 2026 ("approve the monitoring plan"): Sentry keeps crashes only,
everything else is a CloudWatch alarm and/or a card on the admin System health page, which reads only AWS and our
database (never GitHub), and public-site visits come from Cloudflare Web Analytics for healthidentitydirectory.com
only (no PostHog). identity-api serves both routes; the gateway already sends `/api/v1/admin/*` to Identity.

**Who.** Both routes need `platform.dashboard.read`, the code the website already gates the super admin's activity,
service and error cards on (Dashboard.tsx, "Super admin only"). Migration 0172 defines it and gives it to
`platform_super_admin` and `platform_admin` (the two roles the last-super-admin guard counts as super admins) only.
`platform.operations.read` alone (operations admins, security auditors) is refused 403 `PERMISSION_DENIED`; the
existing `operations/services`, `operations/events` and the security scan stay as they are. Every read is audited
(`admin.operations.health.read.request`, `admin.overview.activity.read.request`).

**Migration 0172.** Booked as 0165, then 0170, and renumbered 0172 after the Outreach health checks' 0170-0171: the
next contiguous number on this base, so the release contract (every prefix from 0001 to the last) accepts it. It adds the code, its two role rows with two system audit rows, and three
counting functions, SECURITY DEFINER, search_path `pg_catalog, pg_temp`, owned by
`identity.patients`' owner, EXECUTE for `hid_identity_runtime` and `hid_schema_test_runtime` only (also in
runtime-grants.sql); each refuses 42501 `PLATFORM_DASHBOARD_REQUIRED` unless the session account holds the code,
then 22023 for an argument out of range or NULL. 0172 refuses (55000, nothing applied) unless
`auth.account_has_platform_permission` and `platform.current_account_id` are as 0001-0164 leave them (md5 of their
bodies pinned), and checks after its grants that each function's owner, SECURITY DEFINER, volatility and exact
search_path are as above and that EXECUTE is held by nobody else (55000 otherwise). Each function reads the sealed
demo and QA ids once per call and leaves them out with one anti-join per table, and reads `auth.sessions` once,
bounded to the period:
- `identity.admin_activity_counts(days 1-90)` returns one row per UTC day, zero-filled: patients created
  (signups), facility registrations created that day that ended with a Health ID (approved_new_identity,
  resolved_existing_identity, linked_existing), appointments booked (any status), distinct accounts with a session
  issued that day (service sessions left out). Sealed demo and QA members are left out.
- `identity.admin_message_failures(hours 1-168)` returns failed messages by upper-case code: notification delivery
  attempts with a definitive failure, failed appointment emails and SMS, failed or expired emergency-contact alerts;
  a missing or malformed code is `UNSPECIFIED`.
- `identity.admin_activity_summary(days 1-90)` returns one row of totals for the website's People, Care activity
  and Migrate cards: accounts (patients, not deleted, with a sign-in account) and, of those, NIN verified, profiles
  100% complete and signed in during the period; patients sharing with a facility now (an active, unexpired, unrevoked consent grant that is neither break-glass nor
  the facility's own-patient grant), with an active access PIN, created in the period and in the period before;
  visits (encounters started in the period, leaving out Migrate's "Imported paper records" encounter, 0113's
  `imported_paper_records`, and cancelled and entered-in-error encounters), break-glass grants, Health IDs created at outreach and OCR pages read in the period. Sealed
  demo and QA members are left out. A figure whose table forces row-level security with an owner policy that does
  not admit the function's owner is NULL, never a short count (encounters: `encounters_owner_read`; OCR pages:
  `page_usage_owner`).
No table, column, policy or index changes. `auth.sessions` has no index on `issued_at`, so its one read per function
is still a sequential scan; an index (`CREATE INDEX CONCURRENTLY`, which cannot run inside a migration's
transaction) is a separate release step, not part of 0172. Database suite: `services/ehr-api/test/database/admin-dashboard-counts.integration.sql`.
Until 0172 is applied the activity route answers 503 `ADMIN_DATA_UNAVAILABLE` and the messages card is
`DATABASE_NOT_MIGRATED`.

### GET /api/v1/admin/operations/health

One snapshot, kept 60 seconds server-side (the cost card one hour). Every card is `{"state":"ok","data":{...}}` or
`{"state":"unavailable","reason":"<FIXED_CODE>"}`; one card failing never fails the others or the route. The cards are
read side by side and each has its own 10-second deadline (the alarm read the alarm-based cards wait for included),
well inside the gateway's 30 seconds for `/api/v1/admin/`: a card not answered by then is `TIMEOUT` and its AWS calls
are aborted, so a slow AWS service never turns the route into a 504. Counts and
states only: never rows, patient or account ids, correlation ids, ARNs or upstream messages.

```json
{
  "generatedAt": "2026-12-03T10:00:00.000Z",
  "alarms":   { "state": "ok", "data": { "firingCount": 1, "okCount": 41,
                "firing": [{ "name": "hid-staging-ehr-api-server-errors", "group": "services", "since": "2026-12-03T09:55:00.000Z" }] } },
  "services": { "state": "ok", "data": { "items": [{ "name": "identity-api", "running": 2, "desired": 2 }] } },
  "errors":   { "state": "ok", "data": { "windowHours": 24, "byService": [{ "service": "ehr-api", "serverErrors": 3 }], "gatewayErrorRatePct": 0.12 } },
  "messages": { "state": "ok", "data": { "failed24h": 2, "byCode": [{ "code": "PROVIDER_REJECTED", "count": 2 }] } },
  "abnormalities": { "state": "ok", "data": { "windowHours": 24, "total": 3,
                "byCode": [{ "code": "NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE", "count": 3 }] } },
  "events":   { "state": "ok", "data": { "pending": 0, "retrying": 0, "failedTerminal": 0 } },
  "jobs":     { "state": "ok", "data": { "items": [{ "name": "consultation-draft-sweep", "lastCompletedAt": "2026-12-03T09:58:00.000Z", "state": "ok" },
                { "name": "appointment-reminder-sweep", "lastCompletedAt": null, "state": "off" }] } },
  "database": { "state": "ok", "data": { "cpuPct": 7.4, "freeStorageGiB": 85.2, "connections": 23 } },
  "backups":  { "state": "ok", "data": { "lastJobAt": "2026-12-03T03:12:00.000Z", "lastState": "COMPLETED" } },
  "documentScanning": { "state": "ok", "data": { "pending": 0, "threatsFound": 0, "needsPerson": 0 } },
  "release":  { "state": "ok", "data": {
                "backend": { "releaseId": "backend-123-1-0123456789abcdef", "status": "deployed", "at": "2026-12-01T14:12:00.000Z" },
                "website": { "releaseId": "frontend-456-1-fedcba9876543210", "status": "deployed", "at": "2026-12-02T11:00:00.000Z" } } },
  "securityScan": { "state": "ok", "data": { "status": "clean", "generatedAt": "2026-12-03T04:10:00.000Z", "scannedCount": 13,
                "notScannedCount": 0, "grypeDbBuilt": "2026-12-03T00:00:00.000Z", "approvalsExpireAt": "2026-12-12",
                "findingsHigh": 0, "findingsCritical": 0 } },
  "cost":     { "state": "ok", "data": { "monthToDateUsd": 120.5, "budgetUsd": 400, "forecastUsd": 389.1 } }
}
```

Where each card comes from (identity-api's task role; Terraform `operations-health-read` and `release-receipts-read`):
- `alarms`: CloudWatch DescribeAlarms (metric and composite) for the name prefixes `OPS_HEALTH_ALARM_PREFIXES`
  (default `hid-staging-,hid-production-`; production keeps the legacy names). `group` is one of services, database,
  messages, events, jobs, ocr, documents, edge, other, by the alarm's name; at most 50 firing alarms, newest first.
  A service's `*-server-errors`, `*-server-problems`, `*-running-tasks`, `*-unhealthy-tasks` and `*-healthy-targets`
  alarms are `services` whatever the service (notification-api, notification-worker and ocr-api included); the gateway's are
  `edge`, the OCR worker's `ocr` and the event dispatcher's `events`; the sweeps' and the rescan's are `jobs`.
- `services`: ECS DescribeServices for the services the `*-running-tasks` alarms watch (their ClusterName and
  ServiceName); `name` without the cluster prefix.
- `errors`: GetMetricData over 24 hours: `HTTPCode_Target_5XX_Count` of each `*-server-errors` alarm's target group;
  `gatewayErrorRatePct` = 100 x (gateway target 5xx + load balancer 5xx) / requests, from the
  `*-gateway-server-error-rate` alarm's metrics (null without that alarm or without requests).
- `messages`: `identity.admin_message_failures(24)` (0172). A code is `^[A-Z][A-Z0-9_]{1,79}$` (the website checks
  the same pattern); a row with any other code is added to `UNSPECIFIED`, so `byCode` always adds up to `failed24h`.
- `abnormalities`: the breakdown behind the one `*-abnormalities` alarm (the `hid.abnormality` log line), from
  CloudWatch metrics only; no log is read. Terraform keeps the alarm's dimensionless metric (`Abnormalities`) and adds
  a second metric filter on the same line, `AbnormalitiesByCode` in the same namespace with the dimension `Code` from
  `$.code`. ListMetrics (that namespace and metric name) lists the codes seen in the last two weeks (at most 100 read);
  one GetMetricData call sums, over the last 24 hours, the alarm's metric (`total`) and each code. A code that is not
  `^[A-Z][A-Z0-9_]{1,79}$`, and any part of the total no code accounts for (a line without a code, or the per-code
  filter not applied yet), is `UNSPECIFIED`; at most 50 codes, most first. Read every snapshot (no longer cache: these
  are two cheap metric reads). Needs cloudwatch:ListMetrics (resource `*`; it cannot be scoped) besides the
  cloudwatch:GetMetricData every card uses (Terraform); no CloudWatch Logs grant.
- `events`: the event dispatcher's `/metrics` (pending, retry scheduled, terminal failures); no failure list.
- `jobs`: the five sweeps consultation-draft-sweep, appointment-reminder-sweep, outreach-retention-sweep,
  patient-lifecycle-sweep and verification-quota-prune (the names the backend writes in `hid.sweep.completed` and
  Terraform's `sweep_heartbeats` alarms carry): `lastCompletedAt` is the newest 5-minute period in 72 hours with a
  `SweepCompleted` heartbeat (the metric of the sweep's `*-missed` alarm); `state` is one of `ok`, `late`, `failing`,
  `off`: `off` when Terraform made neither of the sweep's two alarms (the feature is off, e.g. appointment reminders
  with `appointments_enabled = false`, or its service runs at desired count 0), else `failing` while its `*-failing`
  alarm fires, `late` while its `*-missed` alarm fires (or only the `*-failing` alarm exists), else `ok`. With no
  sweep alarm at all the card is `NO_JOB_ALARMS`.
- `database`: the latest CPUUtilization (average), FreeStorageSpace (minimum, GiB) and DatabaseConnections (maximum)
  in 30 minutes of the instance the AWS/RDS alarms watch.
- `backups`: the newest AWS Backup job in 7 days of vault `OPS_HEALTH_BACKUP_VAULT` (default `hid-staging-backup`);
  `lastJobAt` is its completion (or creation) time; FAILED covers FAILED, ABORTED, EXPIRED and PARTIAL, RUNNING the
  states not finished, NONE no job.
- `documentScanning`: the scan bridge's metrics (namespace HID/DocumentScanning, the Environment of its alarms):
  `threatsFound` is ThreatsFound in 24 hours, `needsPerson` the newest 15-minute ReconcileExhausted count (documents
  three on-demand scans left without a result). `pending` is the newest 15-minute `PendingScans` maximum in the last
  hour: how many documents each reconcile run (every 15 minutes) found with no scan result after 15 minutes, at most
  50 (the bridge's list limit). Until the bridge publishes `PendingScans`, `pending` is 0 when
  `OldestPendingScanSeconds` is 0 (none waits) and otherwise null (a number is not known); the website must accept
  `number | null`. ehr.documents forces row-level security with no owner policy, so the database cannot count them.
- `release`: the deploy receipts under `OPS_HEALTH_RELEASE_PREFIX` (default `production/releases/`) in
  `OPS_HEALTH_RELEASE_BUCKET` (default `hid-staging-releases-<account>-<region>`, as the deploy controller names it):
  release ids are listed per kind with the `/` delimiter (one prefix per release, up to 20 pages of 1,000, else
  `TRUNCATED`), the newest is the highest GitHub run id and attempt in `<kind>-<run id>-<attempt>-<hash>`, and only
  that release's receipts are listed; `failed` with `failed.json`, `rolled_back` when its
  `complete.json` is a rollback candidate's, `deployed` with `complete.json`, `in_progress` with `started.json` only;
  null when there is none. No new SSM record.
- `securityScan`: SSM parameter `OPS_HEALTH_RESCAN_PARAMETER` (default `/hid/production/ops/daily-image-rescan`),
  written by the daily rescan; `status` is `missed` when `generatedAt` is more than 36 hours old (Terraform's
  placeholder, generatedAt 1970, reads as missed). A value that is not the contract is `INVALID_PARAMETER`.
  `approvalsExpireAt` is answered as a date `YYYY-MM-DD` or null: the record's value when it is a real calendar date
  (the contract), the UTC date of an ISO instant with a zone (an older writer), and null for anything else.
  Counts only; the findings themselves, one row each, are a separate route: OPS-2.
- `cost`: AWS Budgets DescribeBudgets: the budget `OPS_HEALTH_BUDGET_NAME`, else the largest monthly cost budget;
  amounts in USD, rounded to cents; `forecastUsd` null when AWS has no forecast yet.

Fixed reasons: `NOT_CONFIGURED`, `ALARMS_UNAVAILABLE` (the card is built from the alarms, which could not be read),
`NO_SERVICE_ALARMS`, `NO_ERROR_ALARMS`, `NO_JOB_ALARMS`, `NO_DATABASE_ALARMS`, `NO_DOCUMENT_SCAN_ALARMS`,
`NO_ABNORMALITY_ALARM`, `TRUNCATED`,
`AWS_ACCESS_DENIED`, `AWS_THROTTLED`, `AWS_CREDENTIALS_UNAVAILABLE`, `TIMEOUT`, `NOT_FOUND`, `INVALID_PARAMETER`,
`INVALID_RECEIPT`, `NO_BUDGET`, `NOT_USD`, `DATABASE_PERMISSION_DENIED`, `DATABASE_NOT_MIGRATED`,
`DATABASE_UNAVAILABLE`, `UPSTREAM_UNAVAILABLE`, and the dispatcher's `DISPATCHER_NOT_CONFIGURED`, `STATUS_TIMEOUT`,
`STATUS_UNAVAILABLE`, `HTTP_<status>`.

### GET /api/v1/admin/overview/activity?days=7|30|90

`days` is 7, 30 (the default) or 90; anything else, or another query key, is 400. Kept 60 seconds per period. Days are
UTC, oldest first, today included. A database failure (or 0172 not applied) is 503 `ADMIN_DATA_UNAVAILABLE`;
`webVisits` answers unavailable on its own.

```json
{
  "days": 30,
  "generatedAt": "2026-12-03T10:00:00.000Z",
  "people": { "accounts": 341, "verifiedPct": 62, "profilesCompletePct": 48, "activeInPeriod": 188, "sharedWithFacility": 214,
              "accessPins": 146, "newInPeriod": 41, "prevNewInPeriod": 35 },
  "care": { "healthRecords": null, "visits": 486, "labRequests": null, "prescriptions": null, "emergencyAccess": 3,
            "outreachSignups": 58 },
  "migrateAsk": { "pagesRead": 1140, "recordsMoved": null, "questionsAnswered": null, "answersWithSourcesPct": null },
  "daily": [{ "date": "2026-11-04", "signups": 1, "activeAccounts": 17 }],
  "recentSignups": [],
  "recentUploads": [],
  "signups": { "total": 41, "byDay": [{ "day": "2026-11-04", "count": 1 }] },
  "registrationsCompleted": { "total": 12, "byDay": [{ "day": "2026-11-04", "count": 0 }] },
  "appointmentsBooked": { "total": 30, "byDay": [{ "day": "2026-11-04", "count": 2 }] },
  "activeAccounts": { "daily": [{ "day": "2026-11-04", "count": 17 }] },
  "webVisits": { "state": "ok", "data": {
    "visits": 1520, "pageViews": 4210,
    "byDay": [{ "day": "2026-11-04", "visits": 40, "pageViews": 120 }],
    "countries": [{ "country": "NG", "visits": 1300 }],
    "topPages": [{ "path": "/card/:id", "pageViews": 300 }],
    "referrers": [{ "host": "google.com", "visits": 400 }],
    "directVisits": 900 } }
}
```

`webVisits` is Cloudflare's GraphQL Analytics API (`rumPageloadEventsAdaptiveGroups`, filtered to the site tag and to
requestHost `healthidentitydirectory.com`), read in parts of at most 30 days and added up: `visits` and `pageViews`
for the period, per UTC day (zero-filled), the top 20 countries (ISO 3166 alpha-2 code; `XX` when unknown or one of Cloudflare's own codes such as `T1`), the top 20 paths and
the top 20 referring hosts (plain host names only; a value that is not one is left out) and `directVisits`, the
visits with no referrer (not a row of `referrers`). Paths lose their query and fragment, and any segment that looks
like an id or a token becomes `:id`: a UUID, a Health ID anywhere in the segment (`HID-7KQ3M9`, `HID-7KQ3M9.pdf`,
`hid-7kq3m9-card`, `HID 7KQ3M9`), 16 or more hex characters, 6 or more digits, an email address, or a 16+ character
token that is not a lower-case slug of words of at most 15 letters; each segment is checked as sent, decoded once and
decoded twice (so `a%2540b.ng` is an email address); equal paths are then added together. Configuration: `CLOUDFLARE_ACCOUNT_TAG` and `CLOUDFLARE_WEB_ANALYTICS_SITE_TAG` (not secret,
Terraform tfvars) and `CLOUDFLARE_ANALYTICS_TOKEN` (Secrets Manager `/hid/production/cloudflare-analytics-read`, an
API token with Account Analytics Read only, injected by the task definition). Reasons: `NOT_CONFIGURED` (any of the
three missing), `INVALID_CONFIGURATION` (a tag that is not 32 hex characters), `UPSTREAM_REJECTED` (401/403),
`UPSTREAM_HTTP_<status>`, `UPSTREAM_ERROR` (GraphQL errors), `UPSTREAM_INVALID`, `UPSTREAM_TIMEOUT` (5 seconds),
`UPSTREAM_UNAVAILABLE`. identity-api reaches api.cloudflare.com over its existing NAT 443 egress.

The answer is a superset of the website's `PlatformActivityBase` (people, care, migrateAsk, daily, recentSignups,
recentUploads), so the existing People, Care, Migrate and recent-rows sections keep working. `people` and the
counted `care` and `migrateAsk` figures come from `identity.admin_activity_summary` (0172); `verifiedPct` and
`profilesCompletePct` are whole percentages of `accounts`, the patients with a sign-in account (null with none). `daily` repeats `signups` and
`activeAccounts` by day (`date` instead of `day`). Not measured, so always null: `care.healthRecords`,
`care.labRequests`, `care.prescriptions` (their tables force row-level security with no owner policy),
`migrateAsk.recordsMoved` (ocr.publications, likewise), `migrateAsk.questionsAnswered` and
`migrateAsk.answersWithSourcesPct`; `care.visits` and `migrateAsk.pagesRead` are null only where their owner policy
does not admit the function's owner. The website should show a null as "Not measured yet", not as 0.
`recentSignups` and `recentUploads` are always empty: they would be rows about people, and this route returns counts
only.

## OPS-2. Admin security scan findings (owner decision A of 7 December 2026; ships with OPS-1 and migration 0172; not live until released)

The owner chose on 7 December 2026 that the daily image rescan also saves its full report to a private, encrypted
S3 bucket in the production account, and that the admin dashboard shows the findings. This route is that list. It
is the only admin route that answers a row per finding; OPS-1 stays counts only. No patient data: a row names a
service image, a weakness id and a package.

**Who.** `platform.dashboard.read` (0172: `platform_super_admin` and `platform_admin` only), and an admin context
(`platform.admin.access`). `platform.operations.read` alone (operations admins, security auditors) is refused 403
`PERMISSION_DENIED`. Every read is audited (`admin.operations.security-findings.read.request`, by the global
interceptor; denials by the guard); no weakness id goes into the audit details. `Cache-Control: no-store`.

**Source.** One object, `OPS_HEALTH_RESCAN_REPORT_KEY` (default `reports/latest.json`), in
`OPS_HEALTH_RESCAN_REPORT_BUCKET` (default `hid-production-rescan-reports-<account>-<region>`, as Terraform names
it), read with `ExpectedBucketOwner` set to the task's own account. The daily rescan writes it last, after that
run's dated `findings.json`, `report.md` and evidence (which only the owner opens, in the AWS console), with its
write-only role; identity-api's task role may read that one object and nothing else in the bucket (Terraform
`rescan-findings-read`). Its schema is `hid.daily-image-rescan-findings/v1`. Both settings are optional and never
block a boot. The object is read once per 5 minutes at most (an unavailable answer is not kept), within a 10-second
deadline, and refused above 2 MB (by its length, and again by the bytes read) or when S3 sends no length.

```json
{
  "state": "ok",
  "data": {
    "generatedAt": "2026-12-07T04:10:00.000Z", "status": "findings", "stale": false,
    "grypeDbBuilt": "2026-12-07T00:00:00.000Z", "approvalsExpireAt": "2027-01-02",
    "counts": { "scanned": 13, "notScanned": 1, "high": 1, "critical": 1 },
    "services": [
      { "service": "identity-api", "scanned": true, "notScannedCode": null, "revision": "0123456789ab" },
      { "service": "workload-token-agent", "scanned": false, "notScannedCode": "ECR_PULL_REFUSED", "revision": null }
    ],
    "findings": [
      { "service": "gateway", "id": "CVE-0000-0002", "severity": "Critical", "package": "example-ssl", "packageType": "deb",
        "installed": "3.0.0-1", "fixedIn": [], "fixState": "not-fixed", "reasonCode": "CRITICAL_NOT_ADMITTED",
        "advisoryUrl": null },
      { "service": "identity-api", "id": "CVE-0000-0001", "severity": "High", "package": "example-lib", "packageType": "npm",
        "installed": "1.0.0", "fixedIn": ["1.0.1"], "fixState": "fixed", "reasonCode": "NOT_ASSESSED",
        "advisoryUrl": "https://nvd.nist.gov/vuln/detail/CVE-0000-0001" }
    ],
    "truncated": false, "totalFindings": 2
  }
}
```

The report is checked strictly, and anything out of shape makes the whole answer `INVALID_REPORT` (no row of
security data is dropped quietly; the OPS-1 `securityScan` card still shows the counts): `status` is `clean`,
`findings` or `incomplete`; `generatedAt` (and `grypeDbBuilt` when not null) an ISO instant; `approvalsExpireAt` null
or a date (answered `YYYY-MM-DD`); the four counts non-negative safe integers; `service` one of the 14 images the
rescan judges (the 12 release components, `database-migration` and `workload-token-agent`); `id` a CVE, a GitHub
advisory id or another tracker's `PREFIX-...` id; `severity` `Critical` or `High`; `package` (at most 214
characters), `installed` and each of at most 10 `fixedIn` versions (at most 128) plain text with no control
characters; `revision` 12 lower-case hex characters or null. `fixState` is `fixed`, `not-fixed`, `wont-fix` or
`unknown`, and `reasonCode` (`CRITICAL_NOT_ADMITTED`, `NOT_ASSESSED`, `ASSESSMENT_EXPIRED`, `ASSESSMENT_REFUSED`,
`VEX_NOT_APPLIED`, `GATEWAY_VEX_MISSING`, `GATEWAY_VEX_UNUSABLE`, `VEX_NOT_APPROVED`, `VEX_REFUSED`) and
`notScannedCode` (`ECR_PULL_REFUSED`, `IMAGE_NOT_FOUND`, `NOT_DIGEST_PINNED`, `NOT_ARM64`, `NO_REVISION_LABEL`,
`DISTRO_UNKNOWN`, `GRYPE_INCOMPLETE`, `RUNNER_DISK_FULL`, `SCAN_FAILED`) come from their lists: any other value is
answered as `unknown` / `UNKNOWN`, never passed through. `advisoryUrl` is kept only over https on nvd.nist.gov,
github.com/advisories/, security-tracker.debian.org, ubuntu.com/security/, security.alpinelinux.org or osv.dev,
else null. Never answered: digests, image or registry names, task definitions, ARNs, the bucket, run ids or raw tool
text.

Rows are sorted Critical first, then by service, then by id, and at most 500 are answered: `truncated` is true when
rows were left out here or by the writer (which keeps at most 1,000), and `totalFindings` is the report's total.
`stale` is true when `generatedAt` is more than 36 hours old (as OPS-1's `missed`); the list is still answered.

Fixed reasons (`{"state":"unavailable","reason":...}`, HTTP 200): `NOT_CONFIGURED` (no bucket setting and no
region), `NOT_FOUND` (no such bucket or object), `AWS_ACCESS_DENIED`, `AWS_THROTTLED`, `AWS_CREDENTIALS_UNAVAILABLE`,
`TIMEOUT`, `INVALID_REPORT`, `UPSTREAM_UNAVAILABLE`. The task role has no `s3:ListBucket` on the bucket, so S3
answers a missing `reports/latest.json` with 403: before the first report is saved, as before the grant is applied,
the reason is `AWS_ACCESS_DENIED`, not `NOT_FOUND`.
