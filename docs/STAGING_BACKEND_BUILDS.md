# Automated staging backend builds

`Staging backend images` runs only on pushes to `staging` and on manual runs
against `staging`. It builds affected backend components and publishes passing
images to existing staging ECR repositories using short-lived GitHub OIDC
credentials. Pull requests no longer start it: `Production backend candidates`
(`production-backend-images.yml`) builds and scans PR images under the stricter
production policy, and its PR check also runs the staging selection and scan
guard tests (`scripts/staging-backend-build.test.mjs`,
`scripts/assess_staging_runtime_test.py`).
Frontend-only changes do not run this pipeline. The current frontend release is
retained while the developer finishes its changes.

The pipeline installs service lockfiles, runs tests/type checks, builds ARM64,
generates an SPDX SBOM and rejects High/Critical Grype findings. Image transfer
between jobs is checked against hashes, source SHA and Docker configuration.
Immutable ECR tags contain source SHA, Actions run ID/attempt and Docker target.
Each `staging-digest-*` artifact includes `publication.json`, SBOM and scan result.
Terraform deployment uses the recorded `image_uri` digest as a separate step.
Other images and frontend archives keep their own original source provenance.

No runtime API keys, database passwords or production permissions are used by CI.
The AWS role trusts exact immutable repository/owner IDs and staging branches.
The owner should protect the staging branch against unreviewed changes. Existing
TUF production workflows are unchanged; CDK is not a gate for this pipeline.

To retry one component after the workflow is on the default branch, use Actions
→ Staging backend images → Run workflow, select the staging branch and component.
Until then, a push to the dedicated staging branch starts the workflow.

## Novu update

Developer fix `879ed55` provisions/updates the patient's Novu subscriber from
their current verified account email before triggering generic notification text.
The restricted worker uses `integration.notification_recipient_for_claim` rather
than reading identity/auth tables directly. Apply additive migration 0063 and
the reviewed runtime grants before deploying this worker. Existing migration
checksums remain unchanged. `test-notification-recipient.mjs` exercises real
restricted PostgreSQL logins using synthetic data in a disposable container.

## First live build and scan results (2026-10-05)

The workflow runs on the dedicated staging branch. All thirteen component test,
typecheck and ARM64 build jobs passed those steps in run `37294730067`; final
OS-inclusive Syft/Grype scans blocked publication. The repository's action
allowlist rejected Anchore actions, so official scanner binaries are installed
using pinned release SHA-256 values. Failed scan artifacts retain the exact SPDX
SBOM and full Grype report; package findings also appear in the job log.

The original Node 22 distroless base had outdated OpenSSL and glibc libraries.
The pinned base was then updated within the same Node 22/Debian 13 image family to
`sha256:55e7cd155c86d8956af63fec0a9d0790dd6d0ba98c7d38e63c0866557ee7aff8`.
Scanning that exact ARM64 base removed all Critical findings and the High findings
with available Debian fixes. Seven unique High advisory IDs were then left
(thirteen package matches) with no packaged fix reported. Each had a runtime
assessment in `security/production-runtime-assessment.json`; CVE-2026-76844 was
added on 2026-11-06 after owner approval. The two zlib advisories were fixed by
DSA-6613-1 and removed on 2026-11-12 (see below). Four OpenSSL advisories in
libssl3t64 3.5.7-1~deb13u3 were added on 2026-11-17 and two more on 2026-11-18,
so eleven High advisory IDs remained (seventeen package matches). On 2026-12-03
(Q304 A) the base was repinned to libc6 2.41-12+deb13u5 and libssl3t64, libzstd1
and zlib1g were removed from the Node images (see "3 December 2026: newer base
without the system OpenSSL, zlib and zstd" below), so three High advisory IDs
remain (nine package matches): CVE-2026-84243, CVE-2026-95619 and CVE-2026-102010.
On 2026-12-14 the base was repinned to libc6 2.41-12+deb13u6 and Node 22.24.0 (see
"14 December 2026: base repinned to libc6 2.41-12+deb13u6 and Node 22.24.0" below):
CVE-2026-84243 and CVE-2026-136270 are fixed there, so four High advisory IDs remain
(ten package matches): CVE-2026-95619, CVE-2026-102010, CVE-2026-146837 and
CVE-2026-146838. The last two were approved on deb13u6 until 2 January 2027 (Q306 A).
On 2026-12-27 the assessment was re-checked on the same base for a renewal to
26 January 2027 (see "27 December 2026: assessment re-checked for renewal" below); the
owner approved it for the two libc6 entries the same day (Q309 A).

| Advisory | Package(s) | Current scan result |
|---|---|---|
| CVE-2026-85091 | zlib1g | fixed in 1:1.3.dfsg+really1.3.1-1+deb13u1 (DSA-6613-1); base repinned and assessment removed 2026-11-12 |
| CVE-2026-5435 | libc6 | fixed in 2.41-12+deb13u5; base repinned and assessment removed 2026-12-03 (Q304 A) |
| CVE-2026-19499 | libc6 | fixed in 2.41-12+deb13u5; base repinned and assessment removed 2026-12-03 (Q304 A) |
| CVE-2026-95619 | GCC runtime packages including libstdc++6 | not-fixed |
| CVE-2026-102010 | GCC runtime packages including libstdc++6 | not-fixed |
| CVE-2026-84243 | libc6 | gettext accepts LANGUAGE paths (added 2026-10-31; libc6 2.41-12+deb13u5 since 2026-12-03); fixed in 2.41-12+deb13u6 (OSV, 2026-12-08); base repinned and assessment removed 2026-12-14 |
| CVE-2026-136270 | libc6 | OUTPUT_CHARSET passed to setuid programs (2026-12-09; entry on 2.41-12+deb13u5, Q305 A); fixed in 2.41-12+deb13u6; base repinned and assessment removed 2026-12-14 |
| CVE-2026-146837 | libc6 | wont-fix; catopen accepts LANG paths (2026-12-09; entry on 2.41-12+deb13u5, Q305 A). Since 2026-12-14 the entry is on 2.41-12+deb13u6, approved until 2027-01-02 (Q306 A); renewed until 2027-01-26 (Q309 A) |
| CVE-2026-146838 | libc6 | wont-fix; MB_CUR_MAX 1 for the CP1255 locale (2026-12-09; entry on 2.41-12+deb13u5, Q305 A). Since 2026-12-14 the entry is on 2.41-12+deb13u6, approved until 2027-01-02 (Q306 A); renewed until 2027-01-26 (Q309 A). No Debian 13 fix; fixed in Debian 14 (glibc 2.43-10) |
| CVE-2026-76844 | zlib1g | fixed in 1:1.3.dfsg+really1.3.1-1+deb13u1 (DSA-6613-1); base repinned and assessment removed 2026-11-12 (the gate still rejects any gz* write import) |
| CVE-2026-95692 | libssl3t64 | not-fixed; AES-GCM-SIV IV length (added 2026-11-17); package removed from the Node images and assessment removed 2026-12-03 (Q304 A) |
| CVE-2026-95691 | libssl3t64 | not-fixed; QUIC client CRYPTO frame use-after-free (added 2026-11-17); package removed from the Node images and assessment removed 2026-12-03 (Q304 A) |
| CVE-2026-88823 | libssl3t64 | not-fixed; AES-GCM-SIV empty AAD update (added 2026-11-17); package removed from the Node images and assessment removed 2026-12-03 (Q304 A) |
| CVE-2026-107496 | libssl3t64 | not-fixed; CMS_encrypt with EC group order 1 (added 2026-11-17); package removed from the Node images and assessment removed 2026-12-03 (Q304 A) |
| CVE-2026-107493 | libssl3t64 | not-fixed; PEM_X509_INFO_read_bio_ex with a caller-supplied stack (added 2026-11-18); package removed from the Node images and assessment removed 2026-12-03 (Q304 A) |
| CVE-2026-124709 | libssl3t64 | not-fixed; QUIC server keeps rejected streams (added 2026-11-18); package removed from the Node images and assessment removed 2026-12-03 (Q304 A) |

Sources: [zlib](https://security-tracker.debian.org/tracker/CVE-2026-85091),
[glibc deprecated functions](https://security-tracker.debian.org/tracker/CVE-2026-5435),
[glibc formatting](https://security-tracker.debian.org/tracker/CVE-2026-19499),
[GCC allocation](https://security-tracker.debian.org/tracker/CVE-2026-95619),
[GCC queue](https://security-tracker.debian.org/tracker/CVE-2026-102010),
[glibc gettext](https://security-tracker.debian.org/tracker/CVE-2026-84243),
[glibc OUTPUT_CHARSET](https://security-tracker.debian.org/tracker/CVE-2026-136270),
[glibc catopen](https://security-tracker.debian.org/tracker/CVE-2026-146837),
[glibc CP1255](https://security-tracker.debian.org/tracker/CVE-2026-146838),
[zlib gz_write](https://security-tracker.debian.org/tracker/CVE-2026-76844),
[OpenSSL GCM-SIV IV](https://security-tracker.debian.org/tracker/CVE-2026-95692),
[OpenSSL QUIC client](https://security-tracker.debian.org/tracker/CVE-2026-95691),
[OpenSSL GCM-SIV AAD](https://security-tracker.debian.org/tracker/CVE-2026-88823),
[OpenSSL CMS_encrypt](https://security-tracker.debian.org/tracker/CVE-2026-107496),
[OpenSSL advisory 20261110](https://openssl-library.org/news/secadv/20261110.txt),
[OpenSSL PEM_X509_INFO](https://security-tracker.debian.org/tracker/CVE-2026-107493),
[OpenSSL QUIC server](https://security-tracker.debian.org/tracker/CVE-2026-124709),
[OpenSSL advisory 20261117](https://openssl-library.org/news/secadv/20261117.txt).
These are scanner findings, not a claim that each is exploitable through HID.
No blanket ignore, severity downgrade or security exception is applied.

By late October 2026 Grype reported CVE-2026-111497 (Critical), CVE-2026-105482
and CVE-2026-106069 (High) against that base's Node 22.23.3 (for example run
`40910587476`); all are fixed in the Node 22.23.4 security release. The base was then pinned to
`sha256:f643bc05bdcf5a8d98442e8a2a5c7a3a4c3a0e3bc4cdc5f10557d47f1ddd5812`, the
same image variant carrying Node 22.23.4. Its only changed ELF is
`/nodejs/bin/node`, byte-identical to the signed nodejs.org linux-arm64 release
binary; the Debian library layers are unchanged. The only other changes are data
packages: tzdata and tzdata-legacy 2026c-0+deb13u1 to 2026e-0+deb13u1, and
ca-certificates 20250419 to 20250419+deb13u1, which removes the AAA Certificate
Services (Comodo) and emSign ECC Root CA - G3 roots from
`/etc/ssl/certs/ca-certificates.crt`. Node uses its bundled root store by default,
and no HID service reads the system bundle or switches Node to it. These checks
are recorded in `security/node-22.23.4-runtime-evidence.json`. Scanning that ARM64
base reported no Node finding and the zlib, glibc and GCC High matches listed
above.

On 2026-11-12 the base was repinned to
`sha256:74224b87e0ca49c53adcc9b475d13f4080a10eea5ab2fdd4684e5094accd4041`
(pushed 2026-11-08), the same image variant with zlib1g
1:1.3.dfsg+really1.3.1-1+deb13u1 from DSA-6613-1, which Debian lists as fixing
CVE-2026-85091 and CVE-2026-76844. Its only changed ELF is
`/usr/lib/aarch64-linux-gnu/libz.so.1.3.1`, byte-identical to Debian's arm64
package, with the same exported symbols and imports; the only other change is
tzdata and tzdata-legacy 2026e to 2026f. libc6, the GCC runtime and the Node
22.23.4 layer are unchanged. Both zlib findings were removed from the assessment
as fixed, and these checks are recorded in
`security/zlib-deb13u1-runtime-evidence.json`. The expected scan of this base is
the eleven glibc and GCC High matches above and no zlib finding.

On 2026-11-17 Grype began reporting four High OpenSSL advisories (OpenSSL
severity Low, advisory 20261110, fixed upstream in 3.5.10 due 2026-12-01) in
libssl3t64 3.5.7-1~deb13u3, which Debian marks vulnerable for trixie with no
fixed version. The base and its native bytes are unchanged. No process in these
images loads the system `libssl.so.3` or `libcrypto.so.3`: node links its own
OpenSSL statically, the Argon2 addon imports no OpenSSL symbol, and the only
ELFs that need `libcrypto.so.3` are `libssl.so.3` and the two `engines-3`
modules of the same package. The four entries are assessed as vulnerable code
not in execute path. They cover only the Debian copy: node 22.23.4's statically
linked OpenSSL 3.5.9 is also in the affected range, Grype does not report it,
and it stays open until a Node 22 release ships OpenSSL 3.5.10. HID services
use only `aes-256-gcm` and no CMS or QUIC API. The expected scan is now fifteen
High matches: the eleven glibc and GCC matches and the four libssl3t64 matches.

On 2026-11-18 Grype (database built 2026-11-18T06:21Z) added two more High
libssl3t64 3.5.7-1~deb13u3 findings from OpenSSL advisory 20261117 (OpenSSL
severity Low, High in Grype only from the CISA-ADP CVSS score, fixed in 3.5.10 due
2026-12-01, Debian vulnerable with no fixed version): CVE-2026-107493, a
use-after-free in `PEM_X509_INFO_read_bio_ex()` that needs a caller-supplied
non-NULL stack, and CVE-2026-124709, unbounded memory retention in the OpenSSL
QUIC server. Staging run `44300202434` confirmed that all twelve native
inventories are unchanged and that these two were the only unassessed rows. Both
are assessed on the same basis as the four above (no process loads the system
`libssl.so.3` or `libcrypto.so.3`). Node's static OpenSSL 3.5.9 is also in their
range; the Node 22.23.4 source has no `PEM_X509_INFO_read*`, `OSSL_QUIC_*` or
`SSL_new_listener` call outside `deps/openssl`. The expected scan is now
seventeen High matches. The policy `expires_at` stays 2026-12-12, but these two
entries carry a per-finding `expires_at` of 2026-12-01T00:00:00+00:00: the
assessor (`scripts/assess-staging-runtime.py`, also used by production) and
`assertScan` in both build scripts refuse a match against them from that instant,
and production refuses a per-finding expiry later than the policy's. Findings
without one are unchanged. All six libssl3t64 entries should be removed once a
Debian 3.5.10 package is in the base rather than renewed past 2026-12-01.

**1 December 2026: five libssl3t64 entries renewed to 2026-12-12 (Q297 A).** The
per-finding `expires_at` of CVE-2026-84786, CVE-2026-107493, CVE-2026-124709,
CVE-2026-107494 and CVE-2026-121482 passed at 00:00 UTC, so every Node and
migration image build of PR #353 (production-backend-images run `46627259503`)
failed with `Finding assessment expired`. Debian still lists all five as
vulnerable and `<postponed>` for trixie (3.5.9-1~deb13u1 and, in
trixie-security, 3.5.7-1~deb13u3) with no fixed version, so no
`gcr.io/distroless/nodejs22-debian13` digest can retire them. Each was
re-reviewed against how the services use OpenSSL: only node's static OpenSSL is
loaded; the services use it only as TLS clients (pg to RDS with a configured CA,
HTTPS to AWS and provider APIs) and listen only on plain HTTP behind the gateway;
neither they nor the node-v22.23.5 source outside `deps/openssl` use DANE,
`PEM_X509_INFO_read*`, OpenSSL QUIC (`OSSL_QUIC_*`, `SSL_new_listener`; Node 22
has no public `node:quic`) or CMS/PKCS#7 verification. Replaying that run's twelve
raw scans and native inventories against the renewed policy admits every image
with no unassessed row. The five entries now carry a per-finding `expires_at` of
2026-12-12T00:00:00+00:00, the policy's own expiry, which no finding may exceed.
Before 2026-12-12 everything in the assessment must be fixed or re-assessed,
because the assessment itself expires then (superseded by the 3 December renewal
below).

**3 December 2026: assessment renewed to 2027-01-02 (Q303 A).** The owner
approved, verbatim in the coordinator's chat on 3 Dec 2026: "Approve renewing the production runtime assessment, its five libssl3t64 exceptions and the gateway OpenVEX for up to 30 days from a fresh re-check (Q303 A), renewable the same way each month until a permanent fix ships."
After a fresh re-check, `security/production-runtime-assessment.json` now has
`assessed_at` 2026-12-03T00:00:00+00:00 and `expires_at` 2027-01-02T00:00:00+00:00
(30 days, the gate's maximum), and the five libssl3t64 entries above carry a
per-finding `expires_at` of 2027-01-02T00:00:00+00:00, the policy's own expiry and
never later, each with a dated 2026-12-03 recheck in its rationale. No finding,
package version, base digest or `elf_inventory` entry changed. The re-check:
the pinned base `af2e7dd3...` was rebuilt from the 22 layers of its arm64
manifest `ee50dbc7...`, fetched by digest, and its 283 ELFs equal the base
entries of all twelve inventories; the eight Argon2 0.44.0 prebuilds (npm
integrity as locked) equal the identity-api, ehr-api and database-migration
entries; the checksum-verified node-v22.23.5 source has no `SSL_dane_*`,
`PEM_X509_INFO_read*`, `OSSL_QUIC_*`, `SSL_new_listener`, `CMS_*` or
`PKCS7_verify` call outside `deps/openssl`, and the services' own sources use no
DANE, QUIC, TLS server, CMS/PKCS#7, engine or `dlopen`. Debian's status was read
through OSV's Debian feed (all.zip last modified 2026-12-03 10:03 UTC), because
security-tracker.debian.org was not reachable from the re-check: there is still no
fixed Debian 13 openssl for any of the nine libssl3t64 entries, and none for the
GCC runtime or CVE-2026-84243. No Grype rescan could be run (no container
runtime); the first build after this change rebuilds and rescans every component,
and the gate refuses any changed ELF or uncovered High row.

One part of the re-check needs follow-up: CVE-2026-5435 and CVE-2026-19499 are
fixed in libc6 2.41-12+deb13u5 (OSV's Debian 13 records and the package's Debian
changelog), which the newest `gcr.io/distroless/nodejs22-debian13` digest,
`sha256:ac59d472876898dec74a0299bda277f68805a6db49236f46157ed2c330b2db34`
(pushed 2026-11-25), ships. That digest also moves libssl3t64 to
3.5.9-1~deb13u1 (still unfixed for the nine entries), libzstd1 to
1.5.7+dfsg-1+deb13u1 and base-files to 13.8+deb13u8, with the node layer
unchanged. As with zlib on 2026-11-12, the assessment is renewed on the pinned
base, and those two entries are retired by repinning the base to a deb13u5
digest (new image builds, a new `elf_inventory` and a re-assessment). Under Q303 A
they are not renewed again: a fix has shipped. Everything else may be renewed
the same way each month until a permanent fix ships.

**3 December 2026: newer base without the system OpenSSL, zlib and zstd (Q304 A).**
The owner approved, verbatim in the coordinator's chat on 3 Dec 2026: "Approve removing the unused OpenSSL, zlib and zstd libraries from the backend images and moving to the newer base, re-checked before release (Q304 A)".

- Base: every service Dockerfile (all eleven, support-api included) and the EHR
  migration target now start `FROM node-runtime`, a stage then built from (repinned
  on 14 December 2026, see below)
  `gcr.io/distroless/nodejs22-debian13@sha256:ac59d472876898dec74a0299bda277f68805a6db49236f46157ed2c330b2db34`
  (pushed 2026-11-25; arm64 manifest `90088702...`, amd64 `08c6dd07...`). Versus
  `af2e7dd3...` it moves libc6 to 2.41-12+deb13u5, base-files to 13.8+deb13u8,
  libssl3t64 to 3.5.9-1~deb13u1 and libzstd1 to 1.5.7+dfsg-1+deb13u1; the GCC
  runtime and Node 22.23.5 layers are byte-identical.
- Removal: one `RUN` in `node-runtime` deletes the files of libssl3t64 (the system
  `libssl.so.3`, `libcrypto.so.3` and `engines-3`), libzstd1 and zlib1g, as listed in
  each package's own md5sums, plus the `libz.so.1` and `libzstd.so.1` links and the
  three dpkg records (`var/lib/dpkg/status.d`), so Syft and Grype no longer see the
  packages; it fails the build if any of those libraries is left. It runs the
  statically linked busybox of
  `gcr.io/distroless/static-debian13@sha256:a97e59debfbb00f104068c1de7d9c6d4163abc117d437d97797ba31b14e9ce9f`,
  the `static-debian13:debug` tag as resolved on 2026-12-03 (plain
  `static-debian13`, `:latest` `sha256:4c2cd1de...` that day, has no busybox, so a
  repin must take the `:debug` digest again), from a read-only bind mount with
  `--network=none`, so nothing from that image
  enters the result and the image still has no shell. The 22 base layers are kept
  unchanged and the step adds one layer of whiteouts only, so every kept file keeps
  its bytes, owner and mode (`/tmp` 1777, `/home/nonroot` 0700 65532:65532), the CA
  bundle and the image config (user, `PATH`, `SSL_CERT_FILE`, entrypoint) are the
  Distroless ones, and `base_digest` still names the digest the image is built
  from. The deleted bytes remain inside the compressed base layers that are pulled
  with the image; they are absent from the image filesystem, `docker export` and the
  squashed SBOM that the gate scans.
- Why nothing needs them: node links its own OpenSSL 3.5.9 and, like the Argon2
  addon, needs none of libssl, libcrypto, libz or libzstd; only `libssl.so.3` and
  the engines-3 modules needed `libcrypto.so.3`, and only `libcrypto.so.3` needed
  zlib and zstd. Nothing in the services uses the system OpenSSL or CA store
  configuration.
- Enforcement: `scripts/verify-node-runtime-base.mjs` holds the three
  `node-runtime` lines exactly (both digests, the removed-package list
  `libssl3t64 libzstd1 zlib1g`, the read-only mount, no network) and refuses any
  other stage, any other registry image, any other `--mount`, any instruction after
  the strip step in `node-runtime` (only blank and comment lines may come before the
  next `FROM`, and no instruction may continue into the reviewed lines), any
  `COPY --from` other than the `build` and `production-dependencies` stages in any
  stage, any `RUN`, `ADD` or `SHELL` in the runtime and migration stages, and a
  runtime or migration stage whose last `USER` is not `65532:65532`;
  `verify-container-platform.mjs` and `verify-platform-graph.mjs` use it, and
  `scripts/tests/node-runtime-base.test.mjs` checks that each such change is refused.
  Since the 4 Dec security review it also reads each Dockerfile as BuildKit does.
  It refuses any Dockerfile outside a subset in which every instruction starts at
  column 0:
  - printable ASCII and plain newlines only, with no trailing spaces;
  - no parser directive (`# syntax=`, `# escape=`, `# check=`, or the `//` form);
  - no heredoc;
  - comments and blank lines are never inside a continuation;
  - only `RUN`, `ENV` and `HEALTHCHECK` continue, with ` \` and an indented next
    line.

  BuildKit joins `USER\` and ` 0` into `USER 0`, so without this rule physical
  lines could hide instructions. It then checks the joined instructions. The
  runtime and migration stages may hold only these instructions:
  - `ENV` with the service's exact `NAME=value` pairs;
  - `WORKDIR` under `/app`;
  - `COPY` with `--chown=65532:65532`, `--chmod` and `--from` the build stages,
    where a `--from` source must be a built file under `/app/` and every
    destination is under `/app` (identity-api's token directory is the one
    exception for both); a `./` destination counts from the stage's own
    `WORKDIR`, so it is refused before the stage sets one;
  - `USER 65532:65532` only;
  - `EXPOSE`, `STOPSIGNAL`, `HEALTHCHECK` and `CMD`;
  - identity-api's one `VOLUME`.

  `USER`, `CMD`, `HEALTHCHECK`, `STOPSIGNAL` and `VOLUME` may appear at most once
  per stage.

  The build stages start `FROM` the pinned Node build image (see 5 December
  below) and may hold only `WORKDIR`, `ENV`, `COPY` (from the context or the
  other build stage) and `RUN` with no flags, so no `ADD`, and no `--mount`,
  `--network`, `--security` or `--device`.

  `verify-container-platform` and `verify-platform-graph` compare the runtime's
  `CMD`, `STOPSIGNAL` and `HEALTHCHECK` (and the EHR migration's `CMD`) as
  instructions, so a comment that contains the expected text does not count.

  These checks read paths as text. A symlink that a build stage puts under
  `/app` could still point a `COPY` source or destination elsewhere when
  BuildKit resolves it. Since 5 Dec the image check reads the built image and
  refuses what such a symlink or a planted file leaves outside `/app` or in the
  token directory, and any config the text checks miss (see 5 December below).

  `production-backend-images.yml` and `staging-backend-images.yml` run the test,
  and `scripts/tests/check-node-image.test.mjs`, in their select steps. Their
  build jobs run the image check after each Node image build.
- Assessment: `security/production-runtime-assessment.json` drops the nine
  libssl3t64 entries (package removed) and CVE-2026-5435 and CVE-2026-19499 (fixed
  in deb13u5; OSV Debian 13 and the Debian changelog). CVE-2026-84243 now names
  libc6 2.41-12+deb13u5, which does not fix it (OSV has no fixed trixie version),
  and CVE-2026-95619 and CVE-2026-102010 keep GCC 14.2.0-19 (no fixed trixie gcc-14
  in OSV); each rationale carries the dated 2026-12-03 recheck. `elf_inventory` has
  277 base ELFs for every component (283 less the six ELFs of the removed packages;
  `libc.so.6`, `ld-linux-aarch64.so.1`, `libresolv.so.2` and the EUC-JISX0213 and
  SHIFT_JISX0213 gconv modules changed with libc6) plus the unchanged eight Argon2
  prebuilds of identity-api, ehr-api and database-migration. `assessed_at` and
  `expires_at` stay 2026-12-03 and 2027-01-02 (Q303 A). Details and hashes are in
  `security/libc6-deb13u5-runtime-evidence.json`.
- Re-check done here: all layers of both platforms were fetched from gcr.io by
  digest and checked; the `node-runtime` stage was built with BuildKit for
  linux/arm64 (QEMU) and linux/amd64; its `docker export` equals the pinned layers
  less the 29 deleted paths, with every kept path's type, mode, owner and content
  unchanged; no ELF in the reconstructed identity-api filesystem needs a removed
  library; `scripts/assess-production-runtime.py`, run on a hand-written raw scan
  (no Syft or Grype run was possible here), admitted the stripped arm64 image
  with argon2 against the three remaining findings and refused a libssl3t64
  finding, a deb13u4 libc6 finding and the same base without the strip
  (inventory changed). Node 22.23.5 in the stripped image, as uid 65532 with no
  network and a read-only root, completed TLS 1.3 with a pinned CA (and refused
  without it), AES-256-GCM and Argon2id on arm64 and amd64, with no libssl,
  libcrypto, libz or libzstd mapped.
- Re-check still needed before release: no Syft or Grype scan could run here and
  the full service images were not built. The CI run of this change is the
  image-level re-check: it builds and scans all twelve Node images and the gate
  refuses any changed ELF or any High row the three entries do not cover. Once it
  merges, live images still on `af2e7dd3...` no longer match the assessment, so the
  daily rescan reports them until the release deploys the new images.
  **Rollback after this release:** the assessment no longer covers release K's
  `af2e7dd3...` images (277 base ELFs against 283, and no libssl3t64 entries). A
  rollback to K's images still passes, because it re-checks only the receipts'
  hashes, and the daily rescan then reports them. The recovery is to restore #393's
  `security/production-runtime-assessment.json` (its findings and `elf_inventory`,
  valid under Q303 A until 2027-01-02) in the same change as the rollback.
  A staging
  deploy must also pass the ECS health checks and a migration `RunTask` with the
  new images (the production task definitions are in `infra/terraform` on `dev`,
  not in this tree).
- Scanners that read every layer: the deleted packages' files and dpkg records are
  still inside base layers 15 to 17 (numbered from 1 as in the evidence file), so
  ECR scan-on-push or any scanner set to scan all layers rather than the squashed
  filesystem may still list libssl3t64, zlib1g and libzstd1. Those rows are
  not in the image filesystem and nothing loads them at run time; the release gate's
  Syft and Grype scan the squashed filesystem.

**4 December 2026: Debian fixed the libssl3t64 findings (DSA-6682-1).** DSA-6682-1
ships openssl 3.5.10-1~deb13u1 for trixie and fixes all nine libssl3t64 CVEs (checked
on the Debian security tracker by Rahman, 4 Dec). No Distroless `nodejs22-debian13`
digest carries 3.5.10 yet: the digest above still has 3.5.9-1~deb13u1. This changes
nothing in the images, because Q304 A removes libssl3t64 from them. It does end Q303 A's
monthly renewal ("until a permanent fix ships"): the libssl3t64 entries are not renewed
after this change is released, or after a repin to a Distroless digest with 3.5.10,
whichever comes first. Until then the entries renewed to 2027-01-02 stand for release
K's `af2e7dd3...` images.

**5 December 2026: build stages pinned by digest, and an image-level check (Q304 A
follow-up).** This takes items 1 and 2 of the 4 Dec review's larger items (and
minors 3, 5 and 6 of its security review).
- Build image: every `build` and `production-dependencies` stage (21 `FROM` lines
  in the 11 service Dockerfiles) now starts
  `FROM node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb`.
  That is the multi-arch index of the tag as resolved from Docker Hub on
  2026-12-05 (pushed 2026-11-24). Its linux/arm64 manifest is `dbfc182a...` and
  its linux/amd64 manifest is `d20a7b8b...`. Both configs carry
  `NODE_VERSION=22.23.5`, the same Node major as the Distroless runtime.
- No build input changes: the 4 Dec CI run of #394 already built from this
  digest (the `build (ehr-api)` log names `node:22-bookworm-slim@sha256:be979e55...`).
- Enforcement: `nodeBuildImage` in `scripts/verify-node-runtime-base.mjs` holds the
  digest. The stage allowlist is built from it, so the bare tag, another digest, the
  digest without the tag, `docker.io/library/...`, another Node major and a
  `FROM --platform=...` flag are all refused, and the build-stage rules apply to
  the pinned stages. `verify-container-platform` and `verify-platform-graph` check
  the parsed `FROM` instruction, and `node-runtime-base.test.mjs` checks each
  refusal.
- Repin rule: take the index digest of `node:22-bookworm-slim` again (not a
  platform manifest), check that the arm64 and amd64 configs carry Node 22, then
  update `nodeBuildImage`, the 21 `FROM` lines, the comment at the top of each
  Dockerfile and this note, and have it re-reviewed. The tag is rebuilt often for
  Debian updates, but build-stage Debian packages do not ship, so repin with Node
  security releases or Distroless repins, by hand.
- Image check: `scripts/check-node-image.mjs <component> <image>` runs in the build
  job of both image workflows right after the image is built, for every Node image
  (the 11 runtimes and the EHR migration target; the gateway has its own check).
  So every pull request's `build (<component>)` job runs it on the real image.
  - What it compares against: `node-runtime`, built from the same Dockerfile with
    `docker buildx build --target node-runtime`, a build-cache hit. Both images are
    saved with `docker save`. Each archive is bound to its image ID (the config
    digest in the classic image store, or a manifest or index in the archive that
    names exactly that config and those layers in the containerd store). Every
    blob must hash to its name and every layer must hash to its diff_id. The
    image's diff_ids must start with node-runtime's, so it was built on it.
  - What it reads: the config and every layer, with whiteouts applied as the OCI
    layer spec says. A layer may not write under a symlink or a missing directory,
    nor place a whiteout under a symlink or a file (containerd would follow the
    link), nor hold a path twice. A whiteout under a missing directory does
    nothing. Each tar header checksum is verified.
  - Config: `User` is `65532:65532`. `Entrypoint` is `["/nodejs/bin/node"]` and
    node-runtime's. `Env` is node-runtime's `PATH` and `SSL_CERT_FILE`, unchanged
    and first, then exactly the service's pairs from `finalStageEnv`, each name
    once. `Volumes` is `finalStageVolumes` (identity-api's token directory only).
    `Cmd`, `WorkingDir`, `ExposedPorts`, `StopSignal` and `Healthcheck` are what
    the stage's parsed instructions give, and `ArgsEscaped` is BuildKit's `true`.
    `Labels` are node-runtime's plus exactly the source URL and the revision (the
    image tag when that is a commit). Every other key, and the architecture, OS
    and variant, must equal node-runtime's.
  - Files outside `/app`: every path must exist in both, with the same type, mode
    (setuid, setgid and sticky included), owner, size, link target, content
    digest, device numbers and xattrs. So an added, removed or changed file, a
    whiteout of a base file, or a file capability fails. mtime is not compared.
  - Token directory (identity-api only): `/var/run/hid` is absent in node-runtime
    and holds only `workload-tokens`; both are directories 0755 65532:65532 with
    no xattrs, and `workload-tokens` is empty. Any other image with them fails.
  - Under `/app`: `/app` is a directory. Nothing is setuid or setgid, a device, a
    fifo or carries `security.capability`. A hardlink stays inside `/app`, and
    each symlink must resolve inside `/app` the way the kernel resolves it, link
    by link through the final filesystem, so `deep/s/..` with `deep/s -> /app`
    is refused. A dangling link inside `/app` passes.
  - Result: exit 0 when the image matches, 1 when it breaks the contract, 2 on a
    usage or input error (an unreadable archive, a docker failure, or a
    Dockerfile outside the node-runtime contract). It writes
    `build-evidence/<component>/node-image-check.json` either way; a failed job
    keeps it in its diagnostics artifact.
  - Binding: `pack` saves a Node image only when that report has passed for the
    same tag and image ID, and `build.json` records the report's sha256 as
    `node_image_check_sha256` (null for the gateway). `publish` re-hashes the
    report and checks it again against the loaded image before it pushes. The
    report is kept with the 30-day digest evidence.
  - Tests: `scripts/tests/check-node-image.test.mjs` builds image archives in
    memory (ustar, GNU and PAX headers, gzip layers, whiteouts and symlinks) and
    checks each refusal. A local run on three of #394's CI images (identity-api,
    event-dispatcher and database-migration), with node-runtime taken as their
    first 23 layers, matched: 1726 paths outside `/app` in each.
- What the check closes: a `COPY` destination redirected outside `/app`, a
  symlink left under `/app` that leads out, files planted in the token
  directory, setuid, setgid and device files, and `ENV`, `ENTRYPOINT`, `USER`,
  `CMD`, `VOLUME`, `EXPOSE`, `HEALTHCHECK`, `STOPSIGNAL`, `ONBUILD`, `SHELL` and
  `LABEL` drift, which were only text-checked before.
- What it does not cover: bytes under `/app` are not compared with anything,
  since the build output is what the image is for. A build step that copies
  registry-image files into `/app`, or a symlinked `COPY` source, still yields
  ordinary files there. ELF files there are refused by the `elf_inventory` gate
  only when the raw scan has a High row, since only then does the workflow run
  the runtime assessment that holds the inventory. Every Node image has such
  rows today. With a clean scan nothing inventories them, so ELF files under
  `/app` then rest on review, like the other files there, and npm packages rest
  on Grype.
- Token directory mode: the built identity-api image has
  `/var/run/hid/workload-tokens` at 0755, not 0700. BuildKit creates the `COPY`
  destination itself with 0755 and the `--chown` owner, and `--chmod=0700`
  applies only to copied contents, of which there are none. The check holds
  today's 0755 exactly, so any change is caught. Making it 0700 is a separate
  change (copy the parent from `production-dependencies`), after which the check
  expects 0700.

**14 December 2026: base repinned to libc6 2.41-12+deb13u6 and Node 22.24.0.**
- Base: `node-runtime` in all eleven service Dockerfiles (and so the EHR migration
  target) now starts from
  `gcr.io/distroless/nodejs22-debian13@sha256:18cfb30cddc42315df630272b093422e18cc692168fc5c0d46b201a1735c250b`,
  the `:latest` index uploaded 2026-12-09 21:24 UTC (arm64 manifest `d83d8e69...`,
  amd64 `31ba7a7b...`). `scripts/verify-node-runtime-base.mjs` holds the digest; the
  strip step and the busybox digest are unchanged.
- What changed versus `ac59d472...`: three of the 22 layers. libc6 2.41-12+deb13u5 to
  deb13u6 (DSA-6693-1; fixes CVE-2026-84243, CVE-2026-136270 and six other glibc
  CVEs), libssl3t64 3.5.9-1~deb13u1 to 3.5.10-1~deb13u1 (still deleted by
  `node-runtime`), and `nodejs/bin/node` 22.23.5 to 22.24.0 (the 2026-12-07 security
  release, bundled OpenSSL 3.5.10, byte-identical to the signed linux-arm64
  release). The GCC 14.2.0-19, zlib1g, libzstd1, tzdata 2026f, base-files,
  ca-certificates and other layers are byte-identical, the config is unchanged and
  no path is added or removed.
- Re-checked on the new base: no setuid, setgid or file-capability entry, no locale
  data or message catalogs, no shell; no ELF imports catopen, catgets, catclose or
  wcsrtombs; node 22.24.0's only `setlocale` call is still the ICU query
  `setlocale(LC_MESSAGES, NULL)`; node has no aligned new or PBDS content and its
  checksum-verified source no forbidden pattern. The `node-runtime` stage was built
  for linux/arm64 with BuildKit (QEMU): its export has 277 ELFs, equal to the pinned
  layers less the six deleted, and node 22.24.0 in it, as uid 65532 with no network
  and a read-only root, completed TLS 1.3 with a test CA (and refused without it),
  AES-256-GCM and loaded the Argon2 prebuild, with no libssl, libcrypto, libz or
  libzstd mapped.
- Assessment: `elf_inventory` changes in eight base ELFs of every component
  (`nodejs/bin/node`, `libc.so.6`, `ld-linux-aarch64.so.1`, `libmvec.so.1` and the
  IBM1390, IBM1399, ISO-2022-CN-EXT and UHC gconv modules). CVE-2026-84243 and
  CVE-2026-136270 are removed (fixed in deb13u6; Grype's 2026-12-09 report also gives
  both as fixed in deb13u6). CVE-2026-146837 and CVE-2026-146838 (no Debian fix)
  move to deb13u6 with the same basis and expiry (2027-01-02) and read PENDING OWNER
  APPROVAL, so the gate refuses every image until the owner approves them (a quoted
  decision later than Q305, which
  `scripts/assess_production_runtime_test.py` requires). CVE-2026-95619 and
  CVE-2026-102010 keep GCC 14.2.0-19. Details, commands and hashes are in
  `security/libc6-deb13u6-runtime-evidence.json`.
- Not done here: no Grype scan (its database host is not reachable from the
  re-check), so the replay of the 2026-12-09 Grype rows stands in for it, and the CI
  run of this change is the image-level re-check. OSV now also lists
  CVE-2026-148716 (glibc RES_NOAAAA DNS read, crash only, published 2026-12-12, no
  Debian fix, not rated in OSV) against both deb13u5 and deb13u6; if Grype rates it
  High the gate refuses it, and it has no assessment. The resolver is in the
  execution path (node imports `getaddrinfo`), so the only basis would be that
  `RES_NOAAAA` is never set: nothing in this tree sets `RES_OPTIONS` or a
  `resolv.conf` option, but a running task's `/etc/resolv.conf` has not been read.
  The `CVE-2026-148716` section of the evidence file records what was checked and
  what an entry would need. The build stages still use
  `node:22-bookworm-slim` with Node 22.23.5 (same major); repinning them is separate.
- Before merging: the owner must record a quoted decision later than Q305 for the
  two deb13u6 entries (and for CVE-2026-148716 if CI's Grype scan rates it High).
  Until then this change refuses every Node image. The current base's
  CVE-2026-136270 entry (Q305 A) expires on 2026-12-23, after which the current
  base is refused instead.

**27 December 2026: assessment re-checked for renewal.** The base is unchanged and still
`:latest`. Its layers were fetched again by digest, all 277 kept ELFs equal the reviewed
inventory for the twelve components, and the four justifications were derived again and
hold. Debian 13 has a fix for none of the four. The policy and the two GCC entries move to
26 January 2027 under Q303 A. The two libc6 entries were approved only until 2 January
2027 (Q306 A); the owner approved them until 26 January 2027 on 27 December (Q309 A). No Grype scan was run for the re-check; the pull request build
runs it. Evidence: `security/libc6-deb13u6-recheck-runtime-evidence.json`.

On 2026-11-19 Grype began reporting CVE-2026-123864, CVE-2026-123865,
CVE-2026-123866 and CVE-2026-123872 (High) against node 22.23.4 in every Node
image (for example the ehr-api job of PR #280), all fixed in the Node 22.23.5
security release (2026-11-11). The base was repinned to
`sha256:af2e7dd3017037b3ba73238b818c7273f3b4349c005f8bd1454b78d580fe7e37`
(`latest`, pushed 2026-11-12), the same image variant carrying Node 22.23.5. Its
only changed ELF is `/nodejs/bin/node`, byte-identical to the signed nodejs.org
linux-arm64 release binary, with the same imports; the only other change is the
file mode of `/usr/lib/os-release`. libc6, the GCC runtime, zlib1g and libssl3t64
are byte-identical, so the findings above are unchanged and no finding is added.
Node 22.23.5 still bundles OpenSSL 3.5.9. These checks are recorded in
`security/node-22.23.5-runtime-evidence.json`.

The gateway (nginx-unprivileged on Alpine 3.24.2) has no ELF inventory
assessment. Earlier gateway findings were fixed by pinning a fixed package from the
signed Alpine 3.24 repository (see `gateway/Dockerfile`). On 2026-11-18 Grype
began reporting CVE-2026-88823, CVE-2026-95691, CVE-2026-95692 and
CVE-2026-107496 against libssl3 and libcrypto3 3.5.9-r0 (eight High matches,
through NVD CPE data), and later CVE-2026-84786, CVE-2026-107493,
CVE-2026-124709, CVE-2026-107494 and CVE-2026-121482. Alpine 3.24 then served no
newer package, so those nine were covered by an OpenVEX (Q99 A, Q136 A). As of
2026-11-25 Alpine v3.24/main serves libssl3 and libcrypto3 3.5.9-r1 (built
2026-11-18, aports 0f4c7e8d0f5f), which patches CVE-2026-88822, CVE-2026-88823,
CVE-2026-95691, CVE-2026-95692 and CVE-2026-107496, and `gateway/Dockerfile` pins
it (Q292 A). The other five are not fixed in 3.5.9-r1; 3.5.9-r2 (2026-12-01, see
below) also fixes CVE-2026-107493 and CVE-2026-124709. The gateway serves plain
HTTP on port 3000 and proxies only to `http://` upstreams, so it never creates a
TLS or QUIC session; nginx, its modules, njs, libapk and ssl_client import no
QUIC method, `SSL_new_listener`, DANE, `PEM_X509_INFO_*`, `CMS_*` or
`PKCS7_verify` function, and no module is loaded. Both workflows therefore apply
the committed `security/gateway-runtime.vex.json` to the gateway scan only. Until
version 12 (since version 13 see "30 December 2026" below) it named the three CVEs that were then unfixed, CVE-2026-84786, CVE-2026-107494 and
CVE-2026-121482, as `not_affected`, and CVE-2026-107493 and CVE-2026-124709 as
`fixed` (see below), for the exact libssl3 and libcrypto3 3.5.9-r2 aarch64 Alpine
3.24.2 purls, and `assertGatewayVex` in `scripts/production-backend-build.mjs`
refuses it after `hid_expires_at` (then 2026-12-12), for any other package, version, CVE or Critical finding, or when the
sha256 of `gateway/Dockerfile`, `gateway/nginx.conf.template` or
`gateway/proxy-headers.conf` differs from its `hid_bound_files`, so any gateway
change needs the VEX re-reviewed. The build scripts read the VEX only for a gateway
scan with ignored High/Critical rows (a clean gateway scan needs no file), and
`pack` copies it into the gateway build evidence as `gateway-runtime.vex.json`.
Replace it with a pinned fixed Alpine 3.24 package when one is served (OpenSSL
3.5.10 was due 2026-12-01 and was not yet tagged at 10:30 UTC that day). Since
Q300 A `gateway/Dockerfile` pins libssl3 and libcrypto3 3.5.10-r0, which fixes
all five CVEs, so the statements match no installed package; the VEX was not
renewed under Q303 A and lapses on 2026-12-12 (see "3 December 2026" below).

On 2026-11-19 Grype began reporting CVE-2026-113425, CVE-2026-121810,
CVE-2026-123007, CVE-2026-123633, CVE-2026-123634 (Critical) and CVE-2026-118899
(High) against the base's nginx 1.30.6-r1, fixed from 1.30.7-r0. No
nginx-unprivileged image with 1.30.7 is published yet, so `gateway/Dockerfile`
pins nginx and its four installed modules at 1.30.7-r1 (njs 1.30.7.1.0.2-r1) from
the nginx.org Alpine 3.24 repository the base installed nginx from, verified by
the `nginx_signing.rsa.pub` key already in the base. apk keeps the base's
unprivileged `nginx.conf` and `default.conf`. Because `gateway/Dockerfile`
changed, `security/gateway-runtime.vex.json` was re-reviewed: nginx, its modules
and njs at 1.30.7-r1 have the same OpenSSL imports as 1.30.6-r1, so only its
`gateway/Dockerfile` hash and the nginx version in its statements changed; its
CVEs, purls and 2026-12-01 expiry are unchanged.

At 14:14 UTC on 2026-11-26 Alpine v3.24/main replaced libxml2 2.13.9-r3 with
2.13.9-r5 (aports ec25eb188b4f) for both aarch64 and x86_64, so the exact
`libxml2=2.13.9-r3` pin made every gateway build fail with `unable to select
packages`. `gateway/Dockerfile` now pins 2.13.9-r5 (Q294 A). It keeps -r3's fix
for CVE-2026-86144 and adds the -r4 fixes for CVE-2026-0990, CVE-2026-0992 and
CVE-2026-86137 to CVE-2026-86143 and the -r5 fixes for CVE-2026-0989,
CVE-2026-1757 and CVE-2026-11979. Every other pin is still served by the Alpine
3.24 and nginx.org repositories. libxml2 links only musl, zlib and liblzma, not
OpenSSL, so `security/gateway-runtime.vex.json` was re-reviewed with no change to
its statements: only its `gateway/Dockerfile` hash, version and timestamp changed,
and its CVEs, libssl3/libcrypto3 3.5.9-r1 purls and 2026-12-01 expiry are
unchanged.

At 00:00 UTC on 2026-12-01 the gateway OpenVEX expired, and at 06:11 UTC Alpine
v3.24/main replaced libssl3, libcrypto3 and openssl 3.5.9-r1 with 3.5.9-r2
(aports 451182c954b0) for both aarch64 and x86_64, so the exact 3.5.9-r1 pins no
longer resolved either. The 3.5.9-r2 secfixes add CVE-2026-107493 and
CVE-2026-124709 (its only new patches change `crypto/pem/pem_info.c` and
`ssl/quic/quic_stream_map.c`). `gateway/Dockerfile` now pins
`libssl3=3.5.9-r2` and `libcrypto3=3.5.9-r2` from the same signed repository, and
their two `not_affected` statements were removed from
`security/gateway-runtime.vex.json` (Q296 A). Later that day, after the first
gateway build on 3.5.9-r2 failed, two `fixed` statements for the same two CVEs were
added to the VEX (see below); they record Alpine's fix and do not restore the
removed `not_affected` assessments.
CVE-2026-84786 (DANE client), CVE-2026-107494 (QUIC RETIRE_CONNECTION_ID) and
CVE-2026-121482 (CMS/PKCS#7 verify with CRLs) are still unfixed in Alpine 3.24.
They were re-reviewed against the unchanged `gateway/nginx.conf.template` and
`gateway/proxy-headers.conf` and the unchanged nginx, module, njs, apk-tools and
ssl_client packages, moved to the 3.5.9-r2 purls and extended to 2026-12-12. The
owner named 15 December; 2026-12-12 was then the `expires_at` of
`security/production-runtime-assessment.json`, which no finding may exceed (the
Q296 A cap; the assessment itself was renewed to 2027-01-02 under Q303 A, and the
gateway VEX was not). Every
other gateway pin is still served by the Alpine 3.24 and nginx.org repositories.

The first gateway build on 3.5.9-r2 (run `46627259503`) still failed: Grype 0.120.0
reported CVE-2026-107493 and CVE-2026-124709 (High) on libssl3 and libcrypto3
3.5.9-r2. The Grype database downloaded and validated normally (v6.1.10, built
2026-12-01T06:28:10Z, still the latest published at 10:46 UTC); the job's
`::error::` lines about the download are only the step's script text. The two
matches come from NVD's CPE range for upstream openssl (`< 3.5.10`, namespace
`nvd:cpe`, fix state unknown). That database's Alpine data was captured at
00:28:59 UTC, before the 06:11 UTC aports commit, and has fixed records for these
two CVEs only for Alpine 3.22 and edge, so no Alpine 3.24 record overrides the CPE
match (Alpine 3.24 records such as CVE-2026-107496, fixed in 3.5.9-r1, do).
Alpine's own data is already correct: the aports 3.24-stable commit
451182c954b0df3bb2cfa3072612dddd3563dbe1 lists both under `secfixes: 3.5.9-r2`
and adds their patches, and `https://secdb.alpinelinux.org/v3.24/main.json`
(last modified 09:56:30 UTC) lists both fixed in 3.5.9-r2. The gateway VEX
therefore records the distribution fix with two `fixed` statements on the exact
3.5.9-r2 purls, citing that commit; this is not an applicability assessment and
no risk is accepted. `assertGatewayVex` accepts a `fixed` statement only without a
justification, only for a match that Grype itself applied as `fixed`, only on
libssl3 or libcrypto3, and only for an NVD CPE match (namespace `nvd:cpe`, fix
state not `not-fixed` or `wont-fix`), so it can never override Alpine's own data; a
`not_affected` statement still needs `vulnerable_code_not_in_execute_path` and a
`not_affected` match. The scan threshold (`--fail-on high`) is unchanged. A local
Grype 0.120.0 scan of that run's gateway SBOM with the same database reproduces the
ten High rows and, with the VEX, reports none unsuppressed; both build scripts
admit the result. The fixed statements become unnecessary once Grype's Alpine 3.24
data carries the 3.5.9-r2 secfixes, and lapse with the VEX on 2026-12-12 (not
renewed under Q303 A, see below).

On 2026-12-02 Grype's vulnerability database (v6.1.10, built 2026-12-02T06:27:14Z)
began reporting CVE-2026-140044 (High, Alpine 3.24 data) against the base's
busybox, busybox-binsh and ssl_client 1.37.0-r31, fixed in 1.37.0-r32, so every
gateway build failed the scan (#356 run `46917032130`). busybox is in the execute
path (`/bin/sh` and the health check's `wget`), so it is not a VEX case:
`gateway/Dockerfile` pins all three at 1.37.0-r32 from the same signed Alpine 3.24
repository, and `security/gateway-runtime.vex.json` was re-bound to the new
`gateway/Dockerfile` hash (version 9) with no change to its statements, purls or
expiry; the owner approved that re-binding (Q302 A). The current
nginx-unprivileged images still ship 1.37.0-r31. If Alpine replaces -r32, the
build fails with `unable to select packages` and the pin must move, as for
libxml2 above.

On 2026-12-17 the build scan began reporting CVE-2026-38753 and CVE-2026-38754
(High, Alpine 3.24 data) against busybox, busybox-binsh and ssl_client
1.37.0-r32, fixed in 1.37.0-r33 and 1.37.0-r34 (hid-system#439's gateway build).
The owner approved pinning 1.37.0-r34 (Q307 A), but Alpine 3.24 published the
fixed builds for x86_64 first, and the gateway builds for arm64; aarch64 served
only -r32 until 1.37.0-r35 appeared on 2026-12-20. `gateway/Dockerfile` pins all three at
1.37.0-r35, the newest fixed build Alpine publishes for aarch64, and
`security/gateway-runtime.vex.json` is re-bound to the new `gateway/Dockerfile`
hash (version 11) with no change to its statements, purls or expiry; the owner
approved that re-binding (Q308 A).

**3 December 2026: the gateway OpenVEX is not renewed (Q303 A).** Q303 A (quoted
in full under "3 December 2026" above) allows renewing the gateway OpenVEX for up
to 30 days, renewable each month until a permanent fix ships. For the gateway
the fix has shipped and is installed: `gateway/Dockerfile` pins libssl3 and
libcrypto3 3.5.10-r0 (Q300 A), and Alpine 3.24's security data, read through
OSV's Alpine feed (all.zip last modified 2026-12-02 13:33 UTC) because
secdb.alpinelinux.org was not reachable from the re-check, lists CVE-2026-107493
and CVE-2026-124709 fixed in 3.5.9-r2 and CVE-2026-84786, CVE-2026-107494 and
CVE-2026-121482 fixed in 3.5.10-r0. Every statement names only the 3.5.9-r2
purls, and `assertGatewayVex` admits an ignored match only when a statement's
products include that match's exact purl, so the VEX cannot suppress any match
on the installed 3.5.10-r0 packages; renewing it would protect nothing. Version 9
(`hid_expires_at` 2026-12-12T00:00:00Z) is therefore left unchanged to lapse. A
clean gateway scan does not read it; a gateway build or daily rescan that reports
a High OpenSSL row on 3.5.10-r0 after that is refused, exactly as it would be with
the VEX in place. The three bound files still hash to its `hid_bound_files`.
Whether to delete the file and its statements (as Q292 A and Q296 A retired
statements) is left to the owner. Grype's current database could not be fetched
from the re-check, so its own view of 3.5.10-r0 was not confirmed there.

**30 December 2026: two new findings on the gateway, OpenVEX version 13 (Q334).**
The scan began to report CVE-2026-157324 (busybox, busybox-binsh and ssl_client
1.37.0-r35) and CVE-2026-120664 (libssl3 and libcrypto3 3.5.10-r0), five High rows
from NVD CPE data. Alpine 3.24 serves no fixed package for either, and neither
code runs in the gateway:

- CVE-2026-157324 is in BusyBox's own web server when it runs CGI scripts. Alpine
  builds busybox without it; only `busybox-extras` has it, and the image does not
  install that.
- CVE-2026-120664 is in the certificate chain check, for a program that accepts
  every verification error. The gateway serves plain HTTP on port 3000, proxies to
  `http://` upstreams only and checks no certificate. OpenSSL rates it Low.

Version 13 has one `not_affected` statement for each, for the exact installed
purls, until 2027-01-26. The five 3.5.9-r2 statements, which matched no installed
package any more, are retired. No code of the gate and no gateway file changed.
Replace the statements with pinned fixed packages when Alpine serves them.

Every staging image with High scan findings except the gateway (see above) is admitted against the same exact-image not-affected assessment as
production, `security/production-runtime-assessment.json`, which covers all
twelve assessed components. Editing it rebuilds every staging image.
The earlier per-component staging assessments (first for the Novu update, see
`security/STAGING_NOVU_RUNTIME_ASSESSMENT.md`) are kept only as the native
evidence that assessment cites. The expiring OpenVEX is generated only after
native-binary/package checks, and is rechecked before publication.
Both raw and assessed findings are retained. `component=novu-update` builds and
publishes only the worker and migration images; no frontend is rebuilt.
Publication remains blocked until supported patches or evidence-backed affectedness
decisions resolve the actual findings. Gateway findings remain in its separate
scan artifact; its Nginx/base image is unchanged by this scoped Novu update.

## npm audit exception: minimatch in aws-cdk-lib (2026-11-01)

Since 31 October every backend run has failed the infra/aws dependency audit
(`npm --prefix infra/aws audit --audit-level=moderate`, in the AWS release-trust
job of `tuf-local-gates.yml` and the tooling audit of `tuf-publish.yml`). It
reports one moderate advisory,
[GHSA-g3hv-75wg-m249](https://github.com/advisories/GHSA-g3hv-75wg-m249):
minimatch below 11.0.1 can be made to do excessive work by a crafted glob pattern
(globparts amplification, CWE-405). The affected copy is minimatch 10.2.5,
bundled inside aws-cdk-lib 2.273.0, which infra/aws pins; npm also lists
aws-cdk-lib itself because of it. There is no fix to take: aws-cdk-lib 2.273.0,
2.274.0 and 2.275.0 (the latest on 1 November) all bundle minimatch ^10.2.x, and
npm overrides cannot replace a bundled dependency.

The owner (D-Eminence) approved an exception in chat on 2026-11-01. It is
recorded in `security/npm-audit-exceptions.json`, approved 2026-11-01 and
expiring 2026-12-01 at 00:00 UTC. The basis:

- minimatch runs only while CDK synthesizes infra/aws: asset exclude patterns,
  the bundling-stacks context patterns and construct-id selectors. The patterns
  come from this repository's source and CDK context, and the strings matched are
  its own construct paths and asset file paths. No outside input reaches it.
- infra/aws is not part of any runtime image. No Dockerfile copies it, its
  `node_modules` are not in the TUF tooling archive, and its one Lambda asset
  (`runtime/workload-issuer`) contains no CDK code.
- The worst case is a slow synth on a developer or CI machine.

Both infra/aws audit steps now run
`node release/scripts/npm-audit-with-exceptions.mjs infra/aws` (Node built-ins
only). It runs `npm --prefix infra/aws audit --json` and passes only if every
advisory at moderate or above matches an entry for that directory with the same
GHSA id, package, npm vulnerable range, severity and installed path. It fails when:

- an advisory, or a new installed path of one, has no entry;
- any entry in the file has expired;
- an entry is stale: one of its paths no longer matches the audit. Stale entries
  fail rather than warn, so the file cannot keep approvals for things that are gone;
- the exceptions file is malformed: unknown or missing fields, a window longer
  than 92 days, an approval date in the future, two entries for one advisory, or
  text that is not canonical 2-space JSON (which also rules out duplicate keys);
- npm cannot run, exits other than 0 or 1, prints anything but a version 2 audit
  report, or reports an error.

Advisories below moderate pass without an entry, as they did with
`--audit-level=moderate`. Every other audit is unchanged: release,
infra/cloudflare and the shared-package audits still run plain
`npm audit --audit-level=moderate` (apps/ehr has used the gate since
17 November; see the next section). `release/scripts/verify-publication-workflow.mjs`
now pins every npm audit command in both workflows. It rejects these changes, and
the release tests try each one: dropping an audit, sending another directory
through the exception gate, a different exceptions file, `|| true`, a condition or
`continue-on-error` on an audit step or its job, a `needs` on an audit job (it
would be skipped whenever the job it waits on is), a container, service or
matrix on an audit job, a workflow or job default shell, a step in an audit job
that writes `GITHUB_ENV` or `GITHUB_PATH`, a registry override, or another step
touching `security/`.

Since the audit pin hardening (2 November 2026, owner's request) it also checks:

- **The audit runs first, in a shell that reads no BASH_ENV.** In every audit job
  only `actions/checkout` and `actions/setup-node` come before the audit step:
  no `npm ci`, install script, build or test, and no cache restore. `npm audit`
  reads only the lockfile, and the exception gate uses only Node built-ins.
  setup-node must say `package-manager-cache: false` (it takes a missing or
  empty value as true), and setup-go comes after the audit, because a cache
  restored before it could bring back whatever an earlier run's dependency code
  saved, a replaced `npm` in the tool cache included. The publisher tooling
  job's setup-go must also say `cache: false`. Each audit job has exactly one
  checkout step, before its audit: the local gates at the event's own commit
  (no `ref`), the publisher at `inputs.tooling_sha`, so no checkout step can
  point the audit at another commit. A later `run` step that rewrites the tree
  or a lockfile is not checked: like any step after the audit, it is left to
  owner review. The step runs in
  `shell: /usr/bin/bash -p -e {0}`: an absolute path, so no `bash` found on PATH
  runs it, and privileged mode, so bash reads no `BASH_ENV` or `ENV` file and
  imports no shell function from the environment, even one written to
  `GITHUB_ENV` at run time. A release test runs both shells to show the
  difference.
- **The environment, by allowlist.** The workflow env, every audit job's env
  and the env of every step in an audit job may set only the variables these
  workflows use today
  (`AUDIT_ENV_ALLOWLIST`: `CI`, `NODE_VERSION`, `GO_VERSION`, the two broker
  images, `GOTOOLCHAIN`, `TOOLING_SHA`, `PLAN_JSON`, `WRANGLER_SEND_METRICS`,
  `HID_REQUIRE_CLOUDFLARE_VALIDATOR`, `HID_PUBLIC_BASE` and `GATE_STEPS_JSON`;
  `NODE_VERSION` only in the workflow env). `BASH_ENV`, `ENV`, `NODE_OPTIONS`,
  `npm_config_*`, `PATH`, a proxy, an extra CA and anything else are refused
  there. In every other job, the publish job included, `npm_config_*`,
  `NODE_OPTIONS`, `PATH`, `BASH_ENV` and `ENV` (matched in any case) are refused
  in any env: the job's and its steps'. Every env anywhere in the workflow
  must be a plain map, not an expression whose keys a reviewer cannot see. No
  job may run in a container or with services. A job container's env, image,
  Docker options, ports and volumes can each set an environment variable for
  every step, in more spellings than a static check can list; a service
  container runs beside the steps and, through its image, options or volumes,
  can change what they reach. None of these workflows uses one.
- **The actions and the runner, by allowlist.** An audit job may use only
  `actions/checkout`, `actions/setup-node`, `actions/setup-go` and
  `actions/upload-artifact`, each at its reviewed commit and with only the inputs
  it takes today (`AUDIT_JOB_ACTIONS`); any other action, a local action or a
  container action is refused. setup-node must install the reviewed Node
  (22.23.2), and every audit job runs on `ubuntu-24.04`.
- **One reading of the YAML.** The verifier's YAML parser ends a line only at
  LF. YAML 1.2 also ends one at a lone CR, and libyaml-family parsers (the
  family of GitHub's) also at NEL, LS and PS. Such a character in a comment
  would hide every key and step after it from the verifier while GitHub runs
  them. So every workflow read through the verifier's parser (these two, and
  the protected readiness workflow) must be printable ASCII with LF line breaks
  (tab allowed), end with a line break, and carry no `%YAML` directive. Release tests hide a checkout `ref`, a step before
  the audit, `continue-on-error` and an npm cache behind each of the four. Those
  workflows must also keep to a block-style subset that a differential test
  against libyaml (about 150,000 generated documents) found both parsers read
  the same way: no flow collection except an empty one (in `{?ref: …}` the key is "?ref"
  to the verifier and "ref" to libyaml), no anchor (libyaml ends its name at
  `:` or `?`), no explicit tag, no `<<` merge key, no quoted or plain value over
  several lines (an escaped line break folds differently, and after a bare `-`
  and a comment the verifier joins the following items into one value), no
  block scalar indentation indicator (trailing whitespace lines differ), and no
  block scalar header on a line of its own (after a comment line, it swallows
  the keys below it in the verifier's parser, `continue-on-error` included).
- **PATH, pinned in the audit step.** Every audit command starts with
  `export PATH="$RUNNER_TOOL_CACHE/node/22.23.2/x64/bin:/usr/bin:/bin"` and
  `test "$(node --version)" = v22.23.2`, where setup-node installs that Node.
  Whatever a reviewed action added to PATH does not reach npm or the gate, and a
  workflow cannot redirect `RUNNER_TOOL_CACHE`: the runner sets `RUNNER_*`
  itself after `GITHUB_ENV` and env maps.

These are still static checks on the workflow text, not a sandbox, and the list
is not complete. One of the four reviewed actions itself turned hostile (it runs
as the runner user and could replace files in the tool cache or write
`~/.npmrc`), or a self-hosted runner set up to answer `ubuntu-24.04`, can still
get past them. The owner's review of every workflow change (CODEOWNERS) is still
the real control. The local gate evidence records
the exceptions file's SHA-256. The gate compares real paths when it decides
whether it was run directly, so running it through a symlink still runs the
audit instead of exiting 0 without output.

This exception covers the infra/aws npm audit only. It changes nothing in the
image scans or `security/production-runtime-assessment.json`. It is also the
first npm audit exception: RF-005 in `docs/RELEASE_FINDINGS.md` declined one
for a High in the same bundled tree. This one is a moderate, approved by the
owner, limited to one installed path and expiring.

Before 1 December, either move infra/aws to an aws-cdk-lib release that bundles
minimatch 11.0.1 or later and delete the entry (left in place it fails as stale),
or have the owner review the basis again and set new `approved_at` and
`expires_at` dates. With no entries the gate behaves like the plain audit, so the
workflows can keep it.

**1 December 2026: entry removed by upgrading.** The entry expired at 00:00 UTC
on 1 December, and because the gate fails on any expired entry, both the infra/aws
audit and the apps/ehr audit (the "EHR release-bound offline cache" job) failed on
every branch. It was not renewed. infra/aws moved to aws-cdk-lib 2.278.0
(published 20 November), the first release that bundles minimatch ^11.0.9
(installed 11.0.9, outside `>=7.0.0 <11.0.1`); 2.276.0 and 2.277.0 still bundled
^10.2.6. aws-cdk-lib 2.278.0 writes cloud assembly schema 55, which the pinned CLI
aws-cdk 2.1135.1 rejects ("Maximum schema version supported is 54.x.x"), so the CLI
moved to aws-cdk 2.1149.0 with it. `npm --prefix infra/aws audit` now reports 0
vulnerabilities, and the synthesized templates for development, staging
sleep/economy/fidelity and production are identical to those from 2.273.0 apart
from the `CDKMetadata` version string. `security/npm-audit-exceptions.json` now has
no entries; both gated audits stay on the gate. The release tests keep the
removed entry as a fixture (`WITHDRAWN_MINIMATCH_ENTRY`).

**30 December 2026: a new advisory for the same bundled copy.**
[GHSA-p9q2-3w37-w9wr](https://github.com/advisories/GHSA-p9q2-3w37-w9wr) (moderate)
covers minimatch 11.0.0 to 11.0.24: a crafted glob pattern takes too long to compile.
infra/aws installs 11.0.9 inside aws-cdk-lib 2.278.0, so its audit fails on every
branch. There is no fix to take: 2.279.0 bundles 11.0.12 and 2.280.0, the latest,
11.0.22. The basis of the November exception holds unchanged (build time only, our
own patterns, in no runtime image), and the entry expires on 29 January 2027.
Before then, move to an aws-cdk-lib release that bundles 11.0.25 or later and delete
the entry.

**31 December 2026: two more advisories for the same bundled code.**
[GHSA-69rp-mmxg-f33g](https://github.com/advisories/GHSA-69rp-mmxg-f33g) covers
minimatch 11.0.0 to 11.0.22 and its matcher `@isaacs/nonrecursive-glob-match` 1.0.1 to
1.1.10; [GHSA-x3pc-7mcg-p4r2](https://github.com/advisories/GHSA-x3pc-7mcg-p4r2) covers
minimatch 11.0.8 to 11.0.13. Both are moderate and about memory kept for glob patterns.
aws-cdk-lib 2.280.1, the latest, still bundles minimatch 11.0.22 and the matcher 1.1.10.
The basis is the same, and the three entries expire on 29 January 2027 with the one above.

**January 2027: the move, rehearsed with aws-cdk-lib 2.280.1.** infra/aws moved to
aws-cdk-lib 2.280.1 (minimatch 11.0.22, the matcher 1.1.10). It writes cloud assembly
schema 56, so the CLI moved with it, to aws-cdk 2.1153.0. The synthesized templates for
development, staging sleep/economy/fidelity and production are identical to those from
2.278.0 apart from the `CDKMetadata` version string. GHSA-x3pc-7mcg-p4r2 is fixed in it and
its entry is deleted (left in place it fails as stale). The other three entries stay until 29
January 2027: no aws-cdk-lib release carries minimatch 11.0.25 yet. When one does:

```
npm view aws-cdk-lib@latest version                       # and, in its package, what it bundles
npm --prefix infra/aws install --save-exact aws-cdk-lib@<version>
npm --prefix infra/aws install --save-exact --save-dev aws-cdk@<the newest CLI>
node -p "require('./infra/aws/node_modules/aws-cdk-lib/node_modules/minimatch/package.json').version"
npm --prefix infra/aws audit                              # 0 vulnerabilities
```

Then delete the three entries, correct the two tests that count them in
`release/test/npm-audit-exceptions.test.mjs`, and synthesize and verify every environment
(`synth:dev`, `synth:staging:sleep`, `:economy`, `:fidelity`, `synth:prod`, each followed by
`verify:synth` with the same variables, then `verify:policy`, `typecheck` and `test`).
Compare the templates with those from before: nothing but `CDKMetadata` may differ.

## npm audit exception: picomatch in apps/ehr build tooling (2026-11-17)

The EHR release-bound offline cache job of `tuf-local-gates.yml` now
fails its apps/ehr audit with five high findings from one advisory,
[GHSA-fc5q-39xc-vjpf](https://github.com/advisories/GHSA-fc5q-39xc-vjpf):
picomatch up to 4.0.7 is open to regular expression denial of service through
single-branch repeated extglobs. npm reports picomatch 4.0.7 and, through it,
vite 8.2.4, tinyglobby 0.2.17, fdir 6.5.0 and @vitejs/plugin-react 6.1.1, all
devDependencies. There is no fix to take: 4.0.7 is picomatch's latest release.

The owner (D-Eminence) approved a narrow exception in chat on 17 November 2026
("Q95 A"): wherever picomatch is build or test tooling only and in nothing
shipped, until 2026-12-01, and only while no fixed version is published. The
evidence, from `origin/staging-novu-ci-20261005` at 73eae090:

- `npm --prefix apps/ehr test` passed, `HID_PUBLIC_BASE=/ npm --prefix apps/ehr
  run build` completed, and the job's release-binding check passed on the
  output. None of the 10 files in `apps/ehr/dist` contains picomatch's source
  strings (`picomatch`, `POSIX_REGEX_SOURCE`, `REGEX_NON_SPECIAL_CHARS`,
  `Expected pattern to be a non-empty string`); the same search finds them in
  `apps/ehr/node_modules/picomatch/lib`.
- `npm ls picomatch --omit=dev --all` is empty for apps/ehr, and
  `npm ls picomatch --package-lock-only --omit=dev --all` is empty for all 27
  `package-lock.json` directories, the 11 services included (their images
  install with `npm ci --omit=dev`). Every picomatch in a lockfile is marked dev.

The audit step of that job now runs the shared-package audits as before and
`node release/scripts/npm-audit-with-exceptions.mjs apps/ehr`, and the entry in
`security/npm-audit-exceptions.json` covers `node_modules/picomatch` in
apps/ehr only. It expires at 00:00 UTC on 2026-12-01, like the minimatch entry.
It uses two optional fields the gate gained for it:

- `dependent_paths` lists the four package paths npm reports as vulnerable
  through picomatch. The gate fails if the advisory reaches any other package
  path (for example a runtime dependency that starts using tinyglobby), and
  fails as stale if a listed one is no longer reached.
- `ends_when_fix_published: true` makes the gate run `npm view picomatch
  versions --json` and read the installed version from
  `apps/ehr/package-lock.json`. Any release outside `<=4.0.7` newer than the
  installed copy fails the gate, as does a registry or lockfile it cannot read.
  When that happens, upgrade vite (or override picomatch) and delete the entry.

`release/scripts/verify-publication-workflow.mjs` pins the new audit command
(`EHR_AUDIT_GATE`) and the directories an exception may name
(`EXCEPTION_GATE_DIRECTORIES`: infra/aws and apps/ehr); the release tests try
dropping, weakening or redirecting it.

**18 November 2026: entry removed.** npm audit stopped reporting
GHSA-fc5q-39xc-vjpf while picomatch was still 4.0.7, its latest release, so the
advisory was withdrawn or changed upstream rather than fixed:
`npm --prefix apps/ehr audit --json` now reports 0 vulnerabilities. The gate then
failed the entry as stale on every branch (`stale exception: GHSA-fc5q-39xc-vjpf
picomatch <=4.0.7 (high) in apps/ehr no longer matches npm audit at
node_modules/picomatch; correct or remove it`), so the entry was deleted, as
the stale rule above requires; the infra/aws minimatch entry was then the only one
left. The apps/ehr audit stays on the gate (`EHR_AUDIT_GATE`, with apps/ehr
still in `EXCEPTION_GATE_DIRECTORIES`), so a future exception needs no workflow
change.
With no apps/ehr entry it behaves like the plain audit at moderate: if npm
reports the advisory again, the job fails until it is reviewed again. The
release tests keep the removed entry as a fixture, to go on covering
`dependent_paths`, `ends_when_fix_published` and the registry lookup.

## Daily rescan of live production images

Amazon Inspector ECR scanning is off by owner decision of 2 December 2026. It
cost about USD 63 a month (703 initial scans), and the release gate above
already scans every image before publication; Inspector's one unique value was
rescanning images already in production when a new vulnerability is published.
`Daily image rescan` (`.github/workflows/daily-image-rescan.yml`) replaces that,
at no AWS cost beyond a few S3 and ECR reads and the private findings report
(well under USD 1 a month).

Each day it:

1. reads `production/current.json` from the release bucket with the release
   scripts' own `Store` and `validate_index` (`.github/scripts/live_production_images.py`),
   for the twelve service digests and the migration image digest that the last
   verified deployment recorded after comparing them with the running ECS
   services. The index has no field for the `workload-token-agent` sidecar, and
   the deploy replaces only each service's own container, so the sidecar keeps
   the digest Terraform pins: `production_workload_token_agent_image_uri` in
   `infra/terraform/environments/production.tfvars` on `dev` (the branch
   production is applied from), read from a sparse checkout of `dev`. It is
   scanned under identity-api's rules, since it is an identity-api image;
2. pulls each digest and scans it as the release gate does: the same
   checksum-verified Syft and Grype (`scripts/install-production-scanners.mjs`),
   the same SPDX SBOM and `--distro`, a freshly downloaded and validated Grype
   database, `security/gateway-runtime.vex.json` under `assertGatewayVex` for the
   gateway, and `security/production-runtime-assessment.json` through
   `scripts/assess-production-runtime.py` for every other image, with all their
   expiry rules and exact package, purl and binary bindings. A Grype report that
   is not complete (no `matches` array, no distribution) or not from the pinned
   Grype version makes that image "not scanned", never clean, as `assertScan`
   would refuse it. So does a Docker, disk or Grype failure during the runtime
   assessment or the VEX rescan; only the assessment script's own refusal is
   reported as a finding;
3. fails the run and opens or updates one issue, labelled `security` and titled
   `Daily image rescan: new findings`. It also opens the issue when the rescan
   could not complete, since that gives no assurance. It comments when the
   result changes, and closes the issue once a complete rescan is clean.

### What is published, and where the findings go

The repository is public, so its issues, run summaries, logs and artifacts are
too. The issue and the run summary therefore carry the status only (clean,
findings or incomplete), the run link, the components scanned or not scanned and
why, and the scanner version: never a component's findings, CVE, package,
version or digest. Why an image was not scanned is one of a fixed set of
reasons (for example "ECR refused the pull" or "the image was not found in
ECR"), never the tool's own error text, which can carry image references, paths
or package names; that text is only in the private report. The logs name the
images and give the same fixed reasons, not their findings.

The findings, with the reason each is not covered, are in `report.md`. It is
kept encrypted in two places: the private AWS bucket and the encrypted artifact.
The job puts the report, results, live digests, scans and SBOMs into one tar
file on the runner. It encrypts that file with `openssl cms` for the
certificate in the repository variable `DAILY_RESCAN_REPORT_CERT` and uploads
only the encrypted file as the artifact
`daily-image-rescan-report-<run id>-<attempt>` (30 days). It also saves the same
tar file, `report.md` and an admin-shaped findings record to the private bucket
(see "Private findings report (AWS)", 90 days). Without the certificate the run
keeps no encrypted artifact; without the bucket nothing goes to AWS; without
either nothing detailed is kept, and the issue says so. The plaintext tar file
and findings record are removed from the runner before the job ends.
To set up the artifact once, keep the key off GitHub:

```sh
openssl req -x509 -newkey rsa:4096 -nodes -days 730 -subj '/CN=hid daily image rescan' \
  -keyout rescan-report.key -out rescan-report.crt
gh variable set DAILY_RESCAN_REPORT_CERT < rescan-report.crt
# To read a run's report: download its artifact, then
openssl cms -decrypt -binary -inform DER -inkey rescan-report.key \
  -in daily-image-rescan-report-<run id>-<attempt>.p7m -out report.tar.gz
```

The issue tells "status changed" from "findings changed" only with the optional
repository secret `DAILY_RESCAN_FINDINGS_KEY` (any long random value): the issue
then holds a keyed hash of the findings, which nobody without the key can match
against a guessed list. Without it, the issue comments only when the status
changes, and new findings in a run already failing for findings show only in
the private findings report and that run's encrypted artifact.

### How to read a finding

The release gate stops at the first refusal; the rescan lists every uncovered
match, but judges each one by the same rules, so a finding here is one the gate
would refuse today. An approval that expires (for example the gateway OpenVEX on
2026-12-12 or the runtime assessment on 2027-01-02) therefore shows up here as well as in the next
build. To clear a finding, release a fixed image or add a reviewed statement with
owner approval, as for a build.

The rules (the gateway OpenVEX and the gateway files it is bound to, and the
runtime assessment's binary inventory) are read from the release branch at the
run's commit, not from the commit each image was built from. When the branch has
moved ahead of production, a reason such as "Gateway changed since its OpenVEX was
reviewed" or "Native binary inventory changed" can be that drift rather than a new
vulnerability, and the issue stays open until the next deploy. The report gives
each image's own revision next to the rules' revision so the two can be told apart.

### Access

The scan's only AWS role is the read-only release-read role
(`vars.PRODUCTION_RELEASE_READ_ROLE_ARN`, default
`hid-staging-github-release-read`), assumed once for both of its AWS calls: it
reads the release index (`s3:GetObject` and `s3:GetObjectVersion` on
`production/current.json` and `production/releases/*`, and `kms:Decrypt`
through S3; the repository variable `RELEASE_KMS_KEY_ARN`, which the rollback
workflow also needs, names the key) and pulls the images
(`ecr:GetAuthorizationToken`, and `ecr:BatchGetImage`,
`ecr:GetDownloadUrlForLayer` and `ecr:BatchCheckLayerAvailability` on the
`staging/hid/*` workload repositories). It cannot push an image, write the
release state or deploy. It trusts the backend repository's
`staging-novu-ci-20261005` branch and the frontend repository's `main` branch.
No build or deploy role is used, and no session policy is involved. The only
other role, assumed after the scan, is the status writer, which may only write:
the status record and heartbeat, and the private findings report (see "Status
record for the admin page (AWS)" and "Private findings report (AWS)").

The ECR pull permission is an IAM change on `dev`, branch
`claude/release-read-ecr-pull`, which adds those four ECR actions to the
release-read role's existing inline policy (one policy updated in place; see
infra/DEVOPS_HANDOVER.md there, "Release-read role: image pulls for the daily
rescan"). It must be applied to production before the rescan can pull: until
then the ECR login step is refused, and the run reports itself incomplete,
with the tracking issue saying no assurance was given.

The rescan job has `id-token: write` for its two `configure-aws-credentials`
steps (the release-read role here, and the status-writer role below); no other
job in the workflow has it. The workflow starts every `run` step without the
OIDC request variables, so no tool picks the token up from its environment, but that is a mitigation,
not a boundary: a step that is taken over (a scanner, the Grype database, image
content) runs as a user with passwordless sudo on the runner and can reach the
token through it. The gate's own scanners run in a job without `id-token`.

What such a step can do with the token is set by the roles that trust it, not
by the workflow. The release-read role gives it only what the job already
does. But the build role `hid-staging-github-ecr-build` (`infra/github-builds`
on `dev`) trusts every workflow on `staging-novu-ci-20261005` and `staging`,
and this job's token carries that branch subject, so a taken-over step can
still assume the build role and push to `staging/hid/*`. Using only the
release-read role here removes the build role from this workflow; it does not
close that path. Closing it needs a second IAM change on `dev`: narrow the
build role's trust to its own workflows (for example by adding
`job_workflow_ref` to the OIDC subject it trusts, so only
`production-backend-images.yml` and `staging-backend-images.yml` can assume
it).

### Status record for the admin page (AWS)

After publishing the status, the rescan job writes a counts-only status record
to the SSM String parameter `/hid/production/ops/daily-image-rescan`, which the
admin System health page reads. When the rescan completed (status `clean` or
`findings`, not `incomplete`), it also puts the CloudWatch metric `HID/Ops`
`DailyImageRescanCompleted` (value 1) as a heartbeat; its alarm treats missing
data as breaching over 36 hours, so it pages when no completed rescan has
reported for 36 hours, including when every run since was incomplete. The record is
`{"status","generatedAt","scannedCount","notScannedCount","grypeDbBuilt","approvalsExpireAt","findingsHigh","findingsCritical"}`:
no image names, digests, CVEs or reasons. `approvalsExpireAt` is the earliest
expiry among the approvals the gates enforce that are still in force at the
run's `generatedAt`: the production runtime assessment's `expires_at` and, while
it is in force, any per-finding `expires_at`, the gateway OpenVEX
`hid_expires_at`, and each npm audit exception's `expires_at`. An approval that
has already lapsed, or whose expiry cannot be read, approves nothing and is left
out (so after 2026-12-12 the lapsed gateway OpenVEX no longer pins the date to
the past); the rescan reports any finding it no longer covers. It is null when
no approval is in force.

The uncovered High and Critical counts are not public. The record is built from
`results.json` inside the rescan job into a file on the runner, and goes only to
AWS: it is not in the job outputs, the run summary, any step's environment or
the log (the step prints only that it wrote the record). The public summary and
the issue carry the status alone, as before.

The job assumes the role in the repository variable `RESCAN_STATUS_ROLE_ARN`
(Terraform role `hid-production-rescan-status-writer` on `dev`, which may only
put that parameter, metric data in the `HID/Ops` namespace (IAM can limit
`cloudwatch:PutMetricData` by namespace, not by metric name) and the private
findings report's objects (below), and trusts only this workflow's
`job_workflow_ref` on `staging-novu-ci-20261005`), with its credentials in step
outputs held only by the write step. While the variable is empty, the step is
skipped with a notice. A failed write is a warning and does not change the
job's result; the heartbeat alarm notices it instead. A run that never reaches
the rescan job's steps writes no record, so the admin page shows the previous
one, which it reports as missed after 36 hours. The write happens in the
rescan job, which already holds an OIDC token, so the report job keeps no
`id-token` and the workflow adds no job to those that could use the build role
(see "Access"). The rescan job runs the scanners before this write, so a step
taken over there could also forge this record and the latest findings report
(below); it cannot read either, and gains nothing else from the status-writer
role.

### Private findings report (AWS)

So the owner and the admin page can see the findings without the certificate's
key, the rescan job also saves the detail to a private S3 bucket, named in the
repository variable `RESCAN_REPORT_BUCKET` (in production
`hid-production-rescan-reports-659225405023-eu-west-1`, created by Terraform on
`dev`). Each run writes, after the status record is built:

- `reports/daily/<YYYY/MM/DD>/<run id>-<attempt>/findings.json`: the findings
  record (schema `hid.daily-image-rescan-findings/v1`). It has the status and
  the same counts as the status record; each image, whether it was scanned (with
  a fixed code if not), its revision and digest prefix; and each uncovered High
  or Critical finding: the service, CVE or GHSA id, severity, package and its
  type, installed version, fix state and fixed-in versions, a fixed code for why
  it is not covered (for example `NOT_ASSESSED` or `ASSESSMENT_EXPIRED`) and an
  advisory link (https on a short list of advisory sites only, otherwise none).
  Critical findings come first; at most 1000 rows and 1 MB, with the total. A
  finding the admin page could not read (no recognised id, package or installed
  version) is counted in the total but not listed, so the page says the list is
  incomplete. It has no tool error text, image references, full digests, purls or task
  definitions; those are in the other two files;
- `reports/daily/<YYYY/MM/DD>/<run id>-<attempt>/report.md`: the report, as in
  the artifact;
- `reports/daily/<YYYY/MM/DD>/<run id>-<attempt>/evidence.tar.gz`: the same tar
  file the artifact encrypts (results, live digests, scans, SBOMs and
  assessments);
- `reports/latest.json`: a copy of that run's `findings.json`, replaced every
  run, and only once the three files above are saved. It is the only object the
  admin page reads.

The dated files are written once: each upload sends `If-None-Match: *`, and the
bucket policy refuses any other write there. Every object is encrypted with
SSE-KMS under the release KMS key (`RELEASE_KMS_KEY_ARN`, with the S3 bucket
key), and every upload checks that the bucket belongs to account
`659225405023`. The dated files expire after 90 days, and earlier versions of
`latest.json` are kept for 30 days. The artifact is still kept for 30 days.

Who can read it:

- the owner, in the AWS console: S3, the bucket, `reports/daily/`, the day and
  run, then Open `report.md` or `findings.json`, or Download `evidence.tar.gz`;
- identity-api, for the admin System health page (platform admins only), reads
  `reports/latest.json` and nothing else;
- the status writer may put these objects but cannot read or list the bucket,
  so a step taken over in the rescan job cannot read past reports; the bucket
  policy also denies reads to the release-read role. Nothing on GitHub can read
  it.

Nothing of the report reaches the public run. The output of every `aws` call is
discarded, because AWS error text can carry ARNs, keys and the account; the log
shows only a fixed warning when the save fails. The report's files and their
contents are never printed, and the report job has no AWS access. The bucket
name, the KMS key ARN and the account are not secret: they are published here,
and the save step's environment shows them in the run log.

To turn it on, once Terraform has created the bucket and the grants:

```sh
gh variable set RESCAN_REPORT_BUCKET --body hid-production-rescan-reports-659225405023-eu-west-1
```

While the variable is empty, the step is skipped with a notice and only the
status record is written. A failed save is a warning and does not change the
job's result or stop the status record; `latest.json` then stays at the last
run that saved, and the admin page shows that run's date. The bucket holds a
few GB at most and uses no new KMS key, so it costs about USD 0.10 a month.

### Schedule and gaps

GitHub runs schedules only from the default branch, `main`. The scheduled run
there only starts the workflow on `staging-novu-ci-20261005`, where the
release-read role is trusted, so the daily schedule starts once this workflow
file is also on `main`. Until then it runs on a push that changes it and on a
manual run. The scheduled run on `main` also opens or updates the issue when it
cannot start the release-branch run, or when no release-branch run has reached
its report job in the last 36 hours (a schedule that stopped, a run that never
got a runner, or one that died first). A schedule that never fires at all (the
file not on `main`, the workflow disabled) is not noticed by the workflow
itself.

Not covered: what the release index and the `dev` tfvars do not show. The index
is what the last deployment verified, not a live ECS read, and the sidecar pin is
the one on `dev`, so an image changed in production since then outside a release
(a Terraform apply of a different pin, a manual change) is not seen, and a pin
changed on `dev` but not yet applied is scanned in place of the running one. The
sidecar runs in the identity-api, ehr-api, lab-api, pharmacy-api, ocr-api and
outreach-api task definitions, and in support-api's when its workload caller is
on. Reading the task definitions directly would need `ecs:DescribeServices` on
the twelve `hid-production-*` services and `ecs:DescribeTaskDefinition` added to
the release-read role. Keep ECR scan-on-push enabled on the repositories: it is
free basic scanning, and `scripts/production-backend-build.mjs` refuses to publish
to a repository without it.
