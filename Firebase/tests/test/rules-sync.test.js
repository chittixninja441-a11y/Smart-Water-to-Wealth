'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const { build } = require('../../tools/build_rules.js');

const rulesPath = path.resolve(__dirname, '../../database.rules.json');

test('database.rules.json matches tools/build_rules.js output', () => {
  assert.ok(fs.existsSync(rulesPath), `Missing ${rulesPath}; run: node tools/build_rules.js`);
  const expected = build().replace(/\r\n/g, '\n');
  const actual = fs.readFileSync(rulesPath, 'utf8').replace(/\r\n/g, '\n');
  assert.equal(actual, expected, 'database.rules.json drifted from tools/build_rules.js; re-run build_rules.js');
});

test('database.rules.json is valid JSON with default deny at root', () => {
  const parsed = JSON.parse(fs.readFileSync(rulesPath, 'utf8'));
  assert.equal(parsed.rules['.read'], false);
  assert.equal(parsed.rules['.write'], false);
});
