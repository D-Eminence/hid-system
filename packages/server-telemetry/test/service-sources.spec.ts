import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { isRouteTemplate } from '../src';

/*
 * Checks against the services' own source (services/<name>/src, not specs),
 * so a change there that this package would mishandle fails here.
 */
const repository = join(__dirname, '..', '..', '..');

function sourceFiles(): string[] {
  const out: string[] = [];
  const walk = (directory: string) => {
    for (const entry of readdirSync(directory, { withFileTypes: true })) {
      const path = join(directory, entry.name);
      if (entry.isDirectory()) {
        if (entry.name !== 'node_modules') walk(path);
      } else if (entry.name.endsWith('.ts') && !entry.name.endsWith('.spec.ts')) {
        out.push(path);
      }
    }
  };
  for (const service of readdirSync(join(repository, 'services'))) {
    const src = join(repository, 'services', service, 'src');
    if (existsSync(src)) walk(src);
  }
  return out.sort();
}

const files = sourceFiles().map((path) => ({ path: relative(repository, path), text: readFileSync(path, 'utf8') }));

it('finds the services\' source', () => {
  expect(files.length).toBeGreaterThan(100);
});

/*
 * Every route the seven APIs declare (global prefix api/v1, then the
 * controller's path and the handler's) must stay a valid route tag under the
 * tightened shape rule, or its crash events would lose their route.
 */
function declaredRoutes(): string[] {
  const routes: string[] = [];
  const decorator = /@(Controller|Get|Post|Put|Patch|Delete|All|Head|Options)\(\s*(?:\{\s*path:\s*)?((?:[^,(){}$]|\$\{[A-Z][A-Z0-9_]*\})*)/g;
  for (const { path, text } of files) {
    if (!text.includes('@Controller(')) continue;
    const constants = new Map<string, string>();
    for (const [, name, value] of text.matchAll(/const ([A-Z][A-Z0-9_]*) = '([^']*)'/g)) constants.set(name!, value!);
    const resolve = (raw: string): string => {
      const argument = raw.trim();
      if (argument === '') return '';
      const quoted = /^(['"`])(.*)\1$/s.exec(argument);
      if (quoted) {
        return quoted[2]!.replace(/\$\{([A-Z][A-Z0-9_]*)\}/g, (_, name: string) => {
          if (!constants.has(name)) throw new Error(`${path}: unresolved ${name}`);
          return constants.get(name)!;
        });
      }
      if (constants.has(argument)) return constants.get(argument)!;
      throw new Error(`${path}: unresolved route argument ${argument}`);
    };
    let prefix = '';
    for (const [, kind, argument] of text.matchAll(decorator)) {
      const value = resolve(argument!);
      if (kind === 'Controller') {
        prefix = value;
        continue;
      }
      routes.push(`/${['api/v1', prefix, value].filter(Boolean).join('/')}`.replace(/\/+/g, '/').replace(/(.)\/$/, '$1'));
    }
  }
  return routes;
}

describe('every declared route is a valid route tag', () => {
  const routes = declaredRoutes();

  it('finds the routes', () => {
    expect(routes.length).toBeGreaterThan(200);
    expect(routes).toContain('/api/v1/ehr/patients/:patientId/encounters/:encounterId/lab-requests/:requestId/order-routes/:routeId/withdraw');
  });

  it('keeps each one', () => {
    expect(routes.filter((route) => !isRouteTemplate(route))).toEqual([]);
  });
});
