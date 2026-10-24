'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { newerLogin, fingerprint } = require('./shared-login-slot');

const login = (accessToken, expiresAt, refreshToken = 'rt') => ({ accessToken, refreshToken, expiresAt });

test('the login that expires later is the refreshed one', () => {
  assert.equal(newerLogin(login('b', 2000), login('a', 1000)), true);
  assert.equal(newerLogin(login('a', 1000), login('b', 2000)), false);
});

test('a dead login (refresh token emptied) never wins, a missing one always loses', () => {
  assert.equal(newerLogin(login('b', 9000, ''), login('a', 1000)), false);
  assert.equal(newerLogin(login('a', 1000), login('b', 9000, '')), true);
  assert.equal(newerLogin(login('a', 1000), undefined), true);
  assert.equal(newerLogin(undefined, login('a', 1000)), false);
});

test('fingerprints are short, stable and never the token itself', () => {
  const fp = fingerprint(login('sk-ant-oat01-secret', 1));
  assert.equal(fp.length, 16);
  assert.equal(fp, fingerprint(login('sk-ant-oat01-secret', 2)));
  assert.equal(fp.includes('secret'), false);
  assert.equal(fingerprint(undefined), null);
});
