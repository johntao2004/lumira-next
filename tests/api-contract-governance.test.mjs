import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import path from 'node:path';
import test from 'node:test';

const ROOT = process.cwd();

function collectJavaControllers(dir, acc = []) {
  for (const entry of readdirSync(dir)) {
    if (entry === 'node_modules' || entry === 'target' || entry === 'dist' || entry === '.git') continue;
    const full = path.join(dir, entry);
    const st = statSync(full);
    if (st.isDirectory()) {
      collectJavaControllers(full, acc);
    } else if (entry.endsWith('.java') && full.includes(`${path.sep}src${path.sep}main${path.sep}java${path.sep}`)) {
      const content = readFileSync(full, 'utf8');
      if (content.includes('@RestController') || content.includes('@Controller')) {
        acc.push({ file: path.relative(ROOT, full), content });
      }
    }
  }
  return acc;
}

function extractEndpoints(controllers) {
  const endpoints = [];
  const mappingRegex = /@(Get|Post|Put|Patch|Delete|Request)Mapping\s*(?:\(([^)]*)\))?/g;
  for (const { file, content } of controllers) {
    const clsMatch = content.match(/class\s+([A-Za-z0-9_]+)/);
    const classIdx = clsMatch ? clsMatch.index : content.length;
    const header = content.slice(0, classIdx);
    const rmMatch = header.match(/@RequestMapping\s*\(([^)]*)\)/);
    let basePaths = [''];
    if (rmMatch) {
      const matches = [...rmMatch[1].matchAll(/"([^"]+)"/g)].map(m => m[1]);
      if (matches.length) basePaths = matches;
    }
    const body = content.slice(classIdx);
    for (const m of body.matchAll(mappingRegex)) {
      const rawArgs = (m[2] ?? '').replace(/(?:produces|consumes|params|headers)\s*=\s*(?:\{[^}]*\}|"[^"]*")/g, '');
      const subPaths = [...rawArgs.matchAll(/"([^"]*)"/g)].map(x => x[1]);
      const subs = subPaths.length ? subPaths : [''];
      for (const bp of basePaths) {
        for (const sp of subs) {
          let full = `/${bp.replace(/^\/|\/$/g, '')}/${sp.replace(/^\/|\/$/g, '')}`.replace(/\/+/g, '/');
          if (full !== '/' && full.endsWith('/')) full = full.slice(0, -1);
          endpoints.push({ file, method: m[1].toUpperCase(), path: full });
        }
      }
    }
  }
  return endpoints;
}

const CANONICAL_PREFIXES = ['/api/platform', '/api/account', '/api/auth', '/api/public'];
const FROZEN_LEGACY_ENDPOINTS = new Set([
  '/api/dictionaries/{code}/items',
  '/api/dictionaries/{code}/items/{id}',
  '/api/feedback/images/{id}',
  '/api/feedback/manage/images/{id}',
  '/api/mfa/account/label',
  '/api/mfa/account',
  '/api/mfa/account/replacement/cancel',
  '/api/mfa/manage/{id}/reset',
]);
const FORBIDDEN_VERB_SEGMENTS = new Set(['get', 'create', 'update', 'delete', 'list', 'add', 'remove', 'edit', 'save']);

test('all backend and plugin REST endpoints follow kebab-case, verb-free REST naming and canonical namespaces', () => {
  const controllers = [
    ...collectJavaControllers(path.join(ROOT, 'backend')),
    ...collectJavaControllers(path.join(ROOT, 'plugins')),
  ];
  const endpoints = extractEndpoints(controllers);
  assert.ok(endpoints.length >= 100, `Expected >= 100 endpoints, found ${endpoints.length}`);

  for (const ep of endpoints) {
    assert.ok(ep.path.startsWith('/api/'), `Endpoint must start with /api/: ${ep.path} (${ep.file})`);
    const segments = ep.path.split('/').filter(Boolean);
    for (const seg of segments) {
      if (seg.startsWith('{') && seg.endsWith('}')) continue;
      assert.match(seg, /^[a-z0-9-]+(?:\.[a-z0-9]+)?$/, `Static path segment "${seg}" in ${ep.path} (${ep.file}) must be lowercase kebab-case`);
      assert.equal(FORBIDDEN_VERB_SEGMENTS.has(seg), false, `Path ${ep.path} (${ep.file}) must not contain CRUD verb segment "${seg}"`);
    }

    const isCanonical = CANONICAL_PREFIXES.some(p => ep.path === p || ep.path.startsWith(`${p}/`));
    const isPluginCallback = /^\/api\/plugins\/[a-z0-9-]+\//.test(ep.path);
    const isFrozenLegacy = FROZEN_LEGACY_ENDPOINTS.has(ep.path) || ["/api/mfa", "/api/feedback", "/api/dictionaries"].some(lp => ep.path === lp || ep.path.startsWith(`${lp}/`));
    assert.ok(
      isCanonical || isPluginCallback || isFrozenLegacy,
      `Non-standard API namespace "${ep.path}" in ${ep.file}. Use /api/platform/*, /api/account/*, /api/auth/*, /api/public/*, or /api/plugins/{id}/callbacks/*.`,
    );
  }
});
