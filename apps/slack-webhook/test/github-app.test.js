import assert from 'node:assert/strict'
import test from 'node:test'
import { normalizeGitHubPrivateKey, readGitHubAppConfig } from '../src/github-app.js'

const pem = '-----BEGIN PRIVATE KEY-----\nZmFrZS1rZXk=\n-----END PRIVATE KEY-----'

test('normalizes escaped LF and CRLF sequences in the GitHub App key', () => {
  const escaped = '-----BEGIN PRIVATE KEY-----\\r\\nZmFrZS1rZXk=\\r\\n-----END PRIVATE KEY-----'
  assert.equal(normalizeGitHubPrivateKey(escaped), pem)
})

test('preserves an already multiline PKCS#1 key', () => {
  const pkcs1 = '-----BEGIN RSA PRIVATE KEY-----\nZmFrZS1rZXk=\n-----END RSA PRIVATE KEY-----'
  assert.equal(normalizeGitHubPrivateKey(pkcs1), pkcs1)
})

test('rejects empty or incomplete PEM values', () => {
  assert.throws(() => normalizeGitHubPrivateKey(''), /empty/)
  assert.throws(() => normalizeGitHubPrivateKey('not a PEM'), /complete PKCS#1 or PKCS#8/)
})

test('reads numeric App and installation identifiers', () => {
  const config = readGitHubAppConfig({
    GITHUB_APP_ID: '12345',
    GITHUB_INSTALLATION_ID: '67890',
    GITHUB_APP_PRIVATE_KEY: pem,
  })

  assert.deepEqual(config, {
    appId: 12345,
    installationId: 67890,
    privateKey: pem,
  })
})

test('rejects invalid App and installation identifiers', () => {
  assert.throws(() => readGitHubAppConfig({
    GITHUB_APP_ID: 'not-a-number',
    GITHUB_INSTALLATION_ID: '67890',
    GITHUB_APP_PRIVATE_KEY: pem,
  }), /App ID/)

  assert.throws(() => readGitHubAppConfig({
    GITHUB_APP_ID: '12345',
    GITHUB_INSTALLATION_ID: '0',
    GITHUB_APP_PRIVATE_KEY: pem,
  }), /Installation ID/)
})
