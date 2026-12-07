import assert from 'node:assert/strict';
import { test } from 'node:test';

// Proves the test runner loads TypeScript sources directly (Node type
// stripping, no build step) and that the package entry imports. Replaced by
// tests against the fake helper in S7.
test('package entry loads', async () => {
  const entry: unknown = await import('../src/index.ts');
  assert.equal(typeof entry, 'object');
});
