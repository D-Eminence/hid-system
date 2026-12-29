# HID API gateway

This image is the regional API routing boundary behind the AWS public ALB and
WAF. It contains no frontend artifacts. Web, EHR, Lab, Pharmacy, OCR, Outreach,
and Admin are built and released independently through Cloudflare Workers
Static Assets.

Build from the repository root:

```bash
docker build -f gateway/Dockerfile -t hid/gateway:local .
```

The default internal upstream names match the runtime inventory. A deployment
may override the six `*_API_UPSTREAM` variables. Notification API, Notification
Worker, Event Dispatcher, and OCR Worker are intentionally not browser-routed.
The gateway overwrites forwarding headers at its trust boundary, preserves
Cookie, Origin, CSRF, and correlation evidence, and returns bounded Problem
Details for unavailable or unknown routes. Every non-API path returns
`API_ONLY_ORIGIN` with `Cache-Control: no-store`. The document scanner's EHR
routes (`/api/v1/ehr/documents/scan-events` and `/scan-targets`) answer 404
here; only the internal load balancer serves them (INTERFACE_CONTRACT.md §33).

A 502, 503 or 504 from an upstream becomes the gateway's own `503
UPSTREAM_UNAVAILABLE`, with the server's security headers, except on the
locations that proxy to ehr-api (EHR, patient chat, a card link's records and
Billing): there only 502 and 504 are replaced, and ehr-api's own 503 passes
through with its code (owner Q299 A; INTERFACE_CONTRACT.md, "What the website
gets"). Any 502 or 504 there still becomes `503 UPSTREAM_UNAVAILABLE`: nginx's own (ehr-api down or
slow) and ehr-api's own, including the single lab request create's `502
LAB_HANDOFF_UNCONFIRMED` (EHR_PLANNED_CONTRACT.md), which the browser does not
receive behind this gateway.

The image accepts no frontend configuration, workload tokens, database
credentials, provider secrets, or AWS credentials as build inputs.
