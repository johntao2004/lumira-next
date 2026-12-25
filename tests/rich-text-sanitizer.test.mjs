import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import test from 'node:test';

const ROOT = process.cwd();
const EDITOR_FILE = path.join(ROOT, 'apps/web/src/platform/components/rich-text-editor.tsx');

function loadFallbackSanitizer() {
  const source = readFileSync(EDITOR_FILE, 'utf8');
  const match = source.match(/if \(typeof DOMParser === "undefined"\) \{([\s\S]*?)\n  \}/);
  assert.ok(match, 'sanitizeRichText non-DOM fallback block must exist in rich-text-editor.tsx');
  const fn = new Function('source', match[1]);
  return input => fn(input);
}

test('sanitizeRichText non-DOM fallback strips scripts, dangerous tags, event handlers, and javascript URLs', () => {
  const sanitize = loadFallbackSanitizer();
  const payloads = [
    '<p>Hello</p><script>alert(1)</script>',
    '<img src="x" onerror="alert(1)">',
    '<a href="javascript:alert(1)">click</a>',
    '<svg onload="alert(1)"><circle /></svg>',
    '<iframe src="https://evil.example"></iframe>',
    '<a href="data:text/html,<script>alert(1)</script>">data</a>',
  ];
  for (const payload of payloads) {
    const out = sanitize(payload);
    assert.doesNotMatch(out, /<script|<iframe|<svg/i, `unsafe tag survived: ${out}`);
    assert.doesNotMatch(out, /\bon[a-z]+\s*=/i, `event handler survived: ${out}`);
    assert.doesNotMatch(out, /javascript:|vbscript:|data:/i, `unsafe scheme survived: ${out}`);
  }
  assert.equal(sanitize('<p><strong>Safe</strong> text</p>'), '<p><strong>Safe</strong> text</p>');
});
