import { spawnSync } from 'node:child_process';
import { join } from 'node:path';

/*
 * Real child processes against the built package (dist): crash semantics must
 * match Node's defaults when reporting is enabled. The transport is in-memory
 * and prints a marker, so nothing touches the network.
 */
const dist = join(__dirname, '..', 'dist');

function run(body: string) {
  const script = `
    const t = require(${JSON.stringify(dist)});
    const transport = () => ({ send: async (env) => { process.stdout.write('EVENT ' + JSON.stringify(env[1][0][1].exception.values.map(v => [v.type, v.mechanism])) + '\\n'); return {}; }, flush: async () => true });
    if (!t.initErrorReporting({ service: 'child', transport })) throw new Error('not enabled');
    ${body}
  `;
  return spawnSync(process.execPath, ['-e', script], {
    env: { PATH: process.env.PATH, SENTRY_DSN: 'https://public@example.invalid/1' },
    encoding: 'utf8',
    timeout: 20_000,
  });
}

describe('process crash semantics with reporting enabled', () => {
  it('an uncaught exception is reported and still crashes with exit code 1', () => {
    const result = run(`setTimeout(() => { throw new TypeError('Adaeze Okonkwo'); }, 10);`);
    expect(result.status).toBe(1);
    expect(result.stdout).toContain('EVENT [["TypeError"');
    expect(result.stdout).not.toContain('Adaeze');
    // Only the type reaches stderr (CloudWatch), never the message.
    expect(result.stderr).toContain('Uncaught exception: TypeError');
    expect(result.stderr).not.toContain('Adaeze');
  });

  it('an uncaught database error prints its type and SQLSTATE, never its message', () => {
    const result = run(`setTimeout(() => { throw Object.assign(new Error('Key (nin)=(12345678901) already exists'), { name: 'DatabaseError', code: '23505', severity: 'ERROR' }); }, 10);`);
    expect(result.status).toBe(1);
    expect(result.stderr.trim()).toBe('Uncaught exception: DatabaseError sqlstate=23505');
  });

  it('a second uncaught exception while the first is flushed is reported but never printed', () => {
    // The transport takes 300 ms, so the flush is still waiting when the second error is thrown.
    const script = `
      const t = require(${JSON.stringify(dist)});
      const pending = new Set();
      const transport = () => ({
        send: (env) => { const p = new Promise((r) => setTimeout(r, 300)).then(() => { process.stdout.write('EVENT ' + JSON.stringify(env[1][0][1].exception.values.map(v => v.type)) + '\\n'); return {}; }); pending.add(p); p.then(() => pending.delete(p)); return p; },
        flush: async () => { while (pending.size > 0) await Promise.all([...pending]); return true; },
      });
      if (!t.initErrorReporting({ service: 'child', transport })) throw new Error('not enabled');
      setTimeout(() => { throw new TypeError('Adaeze Okonkwo'); }, 10);
      setTimeout(() => { throw Object.assign(new Error('Key (phone)=(08031234567) already exists'), { name: 'DatabaseError', code: '23505', severity: 'ERROR' }); }, 60);
    `;
    const result = spawnSync(process.execPath, ['-e', script], {
      env: { PATH: process.env.PATH, SENTRY_DSN: 'https://public@example.invalid/1' }, encoding: 'utf8', timeout: 20_000,
    });
    expect(result.status).toBe(1);
    expect(result.stderr.trim()).toBe('Uncaught exception: TypeError');
    for (const secret of ['Adaeze', '08031234567', 'Key (phone)']) {
      expect(result.stderr).not.toContain(secret);
      expect(result.stdout).not.toContain(secret);
    }
    expect(result.stdout).toContain('EVENT ["TypeError"]');
    expect(result.stdout).toContain('EVENT ["DatabaseError"]');
  });

  it('an unhandled AbortError rejection is reported and still crashes with exit code 1', () => {
    const result = run(`Promise.reject(new DOMException('aborted', 'AbortError')); setTimeout(() => {}, 5000);`);
    expect(result.status).toBe(1);
    expect(result.stdout).toContain('auto.node.onunhandledrejection');
    expect(result.stderr).toContain('Unhandled rejection: AbortError');
  });

  it('an unhandled plain rejection is reported and still crashes with exit code 1', () => {
    const result = run(`Promise.reject(new RangeError('Adaeze Okonkwo')); setTimeout(() => {}, 5000);`);
    expect(result.status).toBe(1);
    expect(result.stdout).toContain('EVENT [["RangeError"');
    expect(result.stderr.trim()).toBe('Unhandled rejection: RangeError');
  });
});

/*
 * Without SENTRY_DSN (event-dispatcher once its DSN is removed) the same safe
 * handlers are installed: a crash prints only its type, code and SQLSTATE,
 * never Node's default output (message, stack, a pg `detail`), and exits 1.
 */
function runWithoutDsn(body: string) {
  const script = `
    const t = require(${JSON.stringify(dist)});
    if (t.initErrorReporting({ service: 'child' })) throw new Error('enabled without a DSN');
    ${body}
  `;
  return spawnSync(process.execPath, ['-e', script], {
    env: { PATH: process.env.PATH }, encoding: 'utf8', timeout: 20_000,
  });
}

describe('process crash semantics with reporting disabled (no SENTRY_DSN)', () => {
  it('an unhandled rejection prints exactly its type and crashes with exit code 1', () => {
    const result = runWithoutDsn(`Promise.reject(Object.assign(new Error('Key (phone)=(+2348031234567) already exists.'), { name: 'DatabaseError', code: '23505', severity: 'ERROR', detail: 'Key (phone)=(+2348031234567) already exists.' })); setTimeout(() => {}, 5000);`);
    expect(result.status).toBe(1);
    expect(result.stderr).toBe('Unhandled rejection: DatabaseError sqlstate=23505\n');
    expect(result.stdout).toBe('');
  });

  it('an unhandled plain rejection prints exactly "Unhandled rejection: <Type>"', () => {
    const result = runWithoutDsn(`Promise.reject(new RangeError('Adaeze Okonkwo')); setTimeout(() => {}, 5000);`);
    expect(result.status).toBe(1);
    expect(result.stderr).toBe('Unhandled rejection: RangeError\n');
  });

  it('an uncaught exception prints exactly its type and crashes with exit code 1', () => {
    const result = runWithoutDsn(`setTimeout(() => { throw new TypeError('Adaeze Okonkwo 12345678901'); }, 10);`);
    expect(result.status).toBe(1);
    expect(result.stderr).toBe('Uncaught exception: TypeError\n');
    expect(result.stdout).toBe('');
  });
});
