import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import test from 'node:test';

const ROOT = process.cwd();
const PLUGINS_DIR = path.join(ROOT, 'plugins');

function listPluginIds() {
  return readdirSync(PLUGINS_DIR)
    .filter(id => existsSync(path.join(PLUGINS_DIR, id, 'plugin.json')))
    .sort();
}

function walkJava(dir) {
  if (!existsSync(dir)) return [];
  const results = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) results.push(...walkJava(full));
    else if (entry.name.endsWith('.java')) results.push(full);
  }
  return results;
}

function normalizeRoute(base, sub) {
  const joined = `${base || ''}/${sub || ''}`.replace(/\/+/g, '/');
  return joined.length > 1 && joined.endsWith('/') ? joined.slice(0, -1) : joined;
}

function ruleMatchesPath(rulePath, routePath) {
  const normalizedRule = rulePath.replace(/\{[^}]+\}/g, '*');
  const concreteRoute = routePath.replace(/\{[^}]+\}/g, 'sample');
  if (normalizedRule === concreteRoute) return true;
  if (normalizedRule.endsWith('/**')) {
    const prefix = normalizedRule.slice(0, -3);
    return concreteRoute === prefix || concreteRoute.startsWith(`${prefix}/`);
  }
  const escaped = normalizedRule
    .replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
    .replace(/\\\*/g, '[^/]+');
  return new RegExp(`^${escaped}$`).test(concreteRoute);
}

function extractAnnotationPaths(rawArgs) {
  if (!rawArgs || !rawArgs.trim()) return [''];
  const cleaned = rawArgs.replace(/\b(?:produces|consumes|headers|params|name)\s*=\s*(?:\{[^}]*\}|["'][^"']*["'])/g, '');
  const paths = [...cleaned.matchAll(/["']([^"']+)["']/g)].map(m => m[1]);
  return paths.length > 0 ? paths : [''];
}

test('all plugins are uniquely classified in plugins/module-tiers.json and bootstrap.json matches platformCore exactly', () => {
  const tiers = JSON.parse(readFileSync(path.join(PLUGINS_DIR, 'module-tiers.json'), 'utf8'));
  const bootstrap = JSON.parse(readFileSync(path.join(PLUGINS_DIR, 'bootstrap.json'), 'utf8'));
  const core = tiers.platformCore;
  const optional = tiers.optionalExtensions;
  const combined = [...core, ...optional];

  assert.equal(new Set(combined).size, combined.length, 'module-tiers.json must not duplicate plugin IDs');
  assert.deepEqual([...combined].sort(), listPluginIds(), 'every plugin must be classified in module-tiers.json');
  assert.deepEqual([...bootstrap].sort(), [...core].sort(), 'plugins/bootstrap.json must boot only platformCore modules');
});

test('production manifests enforce fixed module graph', () => {
  for (const rel of [
    'deploy/compose.yml',
    'deploy/server.Dockerfile',
    'deploy/kubernetes/kustomization.yaml',
  ]) {
    const text = readFileSync(path.join(ROOT, rel), 'utf8');
    assert.match(text, /LUMIRA_PLUGINS_FIXED_GRAPH\s*[:=]\s*"?true"?/, `${rel} must pin LUMIRA_PLUGINS_FIXED_GRAPH=true`);
  }
});

test('every plugin manifest uses a supported sdkVersion and declares well-formed apiRules', () => {
  for (const id of listPluginIds()) {
    const manifest = JSON.parse(readFileSync(path.join(PLUGINS_DIR, id, 'plugin.json'), 'utf8'));
    assert.ok(['1', '2'].includes(String(manifest.sdkVersion)), `${id} has unsupported sdkVersion: ${manifest.sdkVersion}`);
    for (const rule of manifest.apiRules || []) {
      assert.ok(typeof rule.method === 'string' && rule.method.length > 0, `${id} apiRule missing method`);
      assert.ok(typeof rule.path === 'string' && rule.path.startsWith('/api/'), `${id} apiRule invalid path: ${rule.path}`);
      assert.equal(typeof rule.publicAccess, 'boolean', `${id} apiRule ${rule.method} ${rule.path} must explicitly set boolean publicAccess`);
      const hasAuthorityList = Array.isArray(rule.authorities) || Array.isArray(rule.allAuthorities);
      assert.ok(hasAuthorityList, `${id} apiRule ${rule.method} ${rule.path} must declare authorities or allAuthorities array`);
      if (rule.publicAccess) {
        assert.match(
          rule.path,
          /^\/api\/(?:public\/|plugins\/[^/]+\/(?:callbacks?|webhooks?)\/|payments\/.*(?:notify|callback|webhook)|mfa\/|auth\/|branding|health)/,
          `${id} publicAccess=true route ${rule.path} must live under an approved public or callback prefix`,
        );
      }
    }
  }
});

test('every plugin @RestController endpoint is covered by plugin.json apiRules', () => {
  const methodAnnotations = [
    ['GET', /@GetMapping(?:\s*\(([^)]*)\))?/g],
    ['POST', /@PostMapping(?:\s*\(([^)]*)\))?/g],
    ['PUT', /@PutMapping(?:\s*\(([^)]*)\))?/g],
    ['DELETE', /@DeleteMapping(?:\s*\(([^)]*)\))?/g],
    ['PATCH', /@PatchMapping(?:\s*\(([^)]*)\))?/g],
  ];

  let checkedEndpoints = 0;
  for (const id of listPluginIds()) {
    const manifest = JSON.parse(readFileSync(path.join(PLUGINS_DIR, id, 'plugin.json'), 'utf8'));
    const rules = manifest.apiRules || [];
    const javaFiles = walkJava(path.join(PLUGINS_DIR, id, 'backend/src/main/java'));

    for (const file of javaFiles) {
      const source = readFileSync(file, 'utf8');
      if (!source.includes('@RestController')) continue;
      const classMapping = source.match(/@RequestMapping\s*\(\s*(?:(?:value|path)\s*=\s*)?["']([^"']+)["']/)?.[1] || '';

      for (const [httpMethod, regex] of methodAnnotations) {
        for (const match of source.matchAll(regex)) {
          const routePaths = extractAnnotationPaths(match[1] || '');
          for (const subPath of routePaths) {
            const fullPath = normalizeRoute(classMapping, subPath);
            if (!fullPath.startsWith('/api/')) continue;
            checkedEndpoints++;
            const covered = rules.some(
              rule =>
                (rule.method === httpMethod || rule.method === '*') &&
                ruleMatchesPath(rule.path, fullPath),
            );
            assert.ok(
              covered,
              `Uncovered plugin endpoint ${httpMethod} ${fullPath} in ${path.relative(ROOT, file)} (add matching apiRules entry to plugins/${id}/plugin.json)`,
            );
          }
        }
      }
    }
  }
  assert.ok(checkedEndpoints >= 50, `expected >= 50 plugin controller endpoints scanned, got ${checkedEndpoints}`);
});

test('kubernetes and compose deployments enforce non-root, network isolation, and backup schedules', () => {
  const webYaml = readFileSync(path.join(ROOT, 'deploy/kubernetes/web.yaml'), 'utf8');
  assert.match(webYaml, /runAsNonRoot:\s*true/);
  assert.match(webYaml, /readOnlyRootFilesystem:\s*true/);
  assert.match(webYaml, /drop:\s*\[ALL\]/);

  const netpol = readFileSync(path.join(ROOT, 'deploy/kubernetes/network-policy.yaml'), 'utf8');
  assert.match(netpol, /name:\s*lumira-server/);
  assert.match(netpol, /name:\s*lumira-web/);

  const backup = readFileSync(path.join(ROOT, 'deploy/kubernetes/backup-cronjob.yaml'), 'utf8');
  assert.match(backup, /kind:\s*CronJob/);
  assert.match(backup, /runAsNonRoot:\s*true/);

  const compose = readFileSync(path.join(ROOT, 'deploy/compose.yml'), 'utf8');
  const capDropMatches = compose.match(/cap_drop:/g) || [];
  assert.ok(capDropMatches.length >= 4, 'compose.yml must drop Linux capabilities on server, office-worker, web, and edge');
});

test("database baseline isolates optional plugin tables and strips empty pg_dump data sections", () => {
  const baseline = readFileSync(
    path.join(ROOT, "backend/src/main/resources/db/migration/B52__platform_initialization.sql"),
    "utf8",
  );
  const isolatedTables = [
    "platform_ai_provider",
    "platform_ai_conversation_share",
    "platform_ai_pending_action",
    "platform_localization_locale",
    "platform_localization_entry",
    "platform_localization_release",
    "platform_sensitive_word",
    "platform_sensitive_word_revision",
    "platform_sensitive_role_policy",
    "platform_content_policy_hit",
  ];
  for (const table of isolatedTables) {
    assert.equal(
      new RegExp(`CREATE TABLE (?:IF NOT EXISTS )?public\\.${table}\\b`).test(baseline),
      false,
      `Host B52 baseline must not own optional plugin table ${table}`,
    );
  }
  const emptyDataSections = baseline.match(/-- Data for Name: [^\n]+\n\s*-- Data for Name:/g) || [];
  assert.equal(emptyDataSections.length, 0, "Host B52 baseline must not contain empty pg_dump TABLE DATA sections");

  for (const [plugin, script, expectedTable] of [
    ["ai", "V1__plugin_initialization.sql", "platform_ai_provider"],
    ["localization", "V3__plugin_initialization.sql", "platform_localization_locale"],
    ["sensitive-words", "V3__plugin_initialization.sql", "platform_sensitive_word"],
  ]) {
    const pluginSql = readFileSync(path.join(ROOT, `plugins/${plugin}/migrations/${script}`), "utf8");
    const initJson = JSON.parse(readFileSync(path.join(ROOT, `plugins/${plugin}/migrations/initialization.json`), "utf8"));
    assert.equal(initJson.pluginId, plugin);
    assert.equal(initJson.script, script);
    assert.match(pluginSql, new RegExp(`CREATE TABLE (?:IF NOT EXISTS )?public\\.${expectedTable}\\b`));
  }
});
