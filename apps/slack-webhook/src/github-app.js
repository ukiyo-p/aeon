import { App } from 'octokit'

let cachedApp
let cachedAppId
let cachedPrivateKey

export function normalizeGitHubPrivateKey(value) {
  if (typeof value !== 'string' || !value.trim()) {
    throw new Error('GitHub App private-key secret is empty or not a string.')
  }

  const normalized = value
    .trim()
    .replace(/^["']|["']$/g, '')
    .trim()
    .replace(/\\r\\n/g, '\n')
    .replace(/\\n/g, '\n')
    .replace(/\\r/g, '\n')
    .replace(/\r\n?/g, '\n')

  if (!/^-----BEGIN (RSA )?PRIVATE KEY-----\s*[\s\S]+?\s*-----END \1PRIVATE KEY-----$/.test(normalized)) {
    throw new Error('GitHub App private key must be a complete PKCS#1 or PKCS#8 PEM block.')
  }

  return normalized
}

export function readGitHubAppConfig(env) {
  const appId = Number(String(env.GITHUB_APP_ID || '').trim())
  const installationId = Number(String(env.GITHUB_INSTALLATION_ID || '').trim())
  const privateKey = normalizeGitHubPrivateKey(env.GITHUB_APP_PRIVATE_KEY)

  if (!Number.isSafeInteger(appId) || appId <= 0) {
    throw new Error('GitHub App ID must be a positive safe integer.')
  }
  if (!Number.isSafeInteger(installationId) || installationId <= 0) {
    throw new Error('GitHub Installation ID must be a positive safe integer.')
  }

  return { appId, installationId, privateKey }
}

export async function getGitHubInstallationOctokit(env) {
  const { appId, installationId, privateKey } = readGitHubAppConfig(env)

  // Worker isolates reuse this App instance, so Octokit's installation-token
  // cache can avoid a JWT/token exchange for every Slack mention. A new Worker
  // version gets a fresh isolate and picks up rotated secret bindings.
  if (!cachedApp || cachedAppId !== appId || cachedPrivateKey !== privateKey) {
    cachedApp = new App({ appId, privateKey })
    cachedAppId = appId
    cachedPrivateKey = privateKey
  }

  return cachedApp.getInstallationOctokit(installationId)
}
