import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

// Card links (0186): the receiver's public routes sit under one prefix,
// /api/v1/card-share/, so the view cookie's Path covers nothing else. Each is
// rate limited per client address (a flood guard as wide as patient sign-up's:
// carrier NAT and a hospital's network share addresses, so the per-link limits
// in the database are the real control), takes at most 1 KB of body (4 KB
// where a Turnstile token travels too), and the link's token travels only in
// a POST body, never in a path. Mixed case and trailing slashes cannot skip a
// limit.
const config = await readFile(new URL('../../gateway/nginx.conf.template', import.meta.url), 'utf8');

function location(selector) {
  const start = config.indexOf(`location ${selector} {`);
  assert.notEqual(start, -1, `missing location ${selector}`);
  return config.slice(start, config.indexOf('\n  }', start));
}

test('declares the two card-share zones keyed by the client address', () => {
  assert.match(config, /^limit_req_zone \$binary_remote_addr zone=hid_card_code:1m rate=60r\/m;$/m);
  assert.match(config, /^limit_req_zone \$binary_remote_addr zone=hid_card_view:1m rate=120r\/m;$/m);
});

test('code and verify: POST only, 60 a minute (20 at once), 4 KB and 1 KB, to Identity', () => {
  for (const [path, limit] of [['code', '4k'], ['verify', '1k']]) {
    const block = location(`= /api/v1/card-share/${path}`);
    assert.match(block, /limit_except POST \{ deny all; \}/);
    assert.match(block, /limit_req zone=hid_card_code burst=20 nodelay;/);
    assert.match(block, /limit_req_status 429;/);
    assert.ok(block.includes(`client_max_body_size ${limit};`));
    assert.match(block, /proxy_pass \$hid_identity_upstream;/);
  }
});

test('the longest card code request Identity accepts fits the limit', async () => {
  const dto = await readFile(new URL('../../services/identity-api/src/card-links/card-links.dto.ts', import.meta.url), 'utf8');
  const longest = Number(/@MaxLength\((\d+)\) turnstileToken/.exec(dto)?.[1]);
  const body = JSON.stringify({ token: 'a'.repeat(43), turnstileToken: 'b'.repeat(longest) });
  assert.ok(longest >= 2048 && body.length <= 4096);
});

test('the code limit stays under the 1,000 in 15 minutes a sign-up network has (PATIENT_SIGNUP_NETWORK_MAX)', () => {
  const [, perMinute] = /zone=hid_card_code:1m rate=(\d+)r\/m;/.exec(config);
  const [, burst] = /limit_req zone=hid_card_code burst=(\d+) nodelay;/.exec(config);
  assert.ok(Number(perMinute) * 15 + Number(burst) <= 1000);
});

test('the view limit lets 40 open cards on one address refresh every 30 seconds, with room to open more', () => {
  const [, perMinute] = /zone=hid_card_view:1m rate=(\d+)r\/m;/.exec(config);
  assert.ok(Number(perMinute) >= 40 * 2 + 40);
});

// ehr-api's own 503 and code reach the page (Q299 A); Identity's locations keep the server's error page.
test('records replaces only 502 and 504; the Identity locations set no error page of their own', () => {
  assert.match(location('= /api/v1/card-share/records'), /\n    error_page 502 504 = @upstream_unavailable;/);
  for (const selector of ['= /api/v1/card-share/code', '= /api/v1/card-share/verify', '^~ /api/v1/card-share/']) {
    assert.doesNotMatch(location(selector), /error_page/);
  }
});

test('records: GET only, to the EHR API, under the view limit', () => {
  const block = location('= /api/v1/card-share/records');
  assert.match(block, /limit_except GET \{ deny all; \}/);
  assert.match(block, /limit_req zone=hid_card_view burst=30 nodelay;/);
  assert.match(block, /proxy_pass \$hid_ehr_upstream;/);
});

test('every other card-share route goes to Identity under the view limit, aliases of the exact routes refused', () => {
  const block = location('^~ /api/v1/card-share/');
  assert.match(block, /if \(\$uri ~\* "\^\/api\/v1\/card-share\/\(code\|verify\|records\)\/\?\$"\) \{ return 404; \}/);
  assert.match(block, /limit_req zone=hid_card_view burst=30 nodelay;/);
  assert.match(block, /limit_req_status 429;/);
  assert.match(block, /client_max_body_size 1k;/);
  assert.match(block, /proxy_pass \$hid_identity_upstream;/);
  // The exact locations come before the prefix location's catch-all for /api/.
  assert.ok(config.indexOf('location ^~ /api/v1/card-share/ {') < config.indexOf('location ^~ /api/ {'));
});

test('the log format records the path only, so nothing after # or in a body is logged', () => {
  assert.doesNotMatch(config, /\$request_body|\$args|\$request_uri/);
});
