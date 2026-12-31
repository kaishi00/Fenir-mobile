// Makes Fenir's distribution certificate and puts what signing needs into GitHub's secrets.
// Run it on your own computer:  node scripts/setup-signing.mjs <Key ID> <Issuer ID> <Key ID of the notification key>
// Needs Node, Git (for its openssl) and the GitHub CLI signed in as you (gh auth login).
// Safe to run again: a certificate it already made is used again until its last 30 days. It never prints a key.
import { createPrivateKey, randomBytes, sign } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import { copyFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

const repo = 'kaishi00/fenir-mobile'
const place = 'app-store' // the GitHub environment that holds the secrets, open to main only
const apple = process.env.ASC_URL ?? 'https://api.appstoreconnect.apple.com'
const home = join(homedir(), 'fenir-apple-signing')
const at = name => join(home, name)

const ok = text => console.log(`ok: ${text}`)
function stop(text) {
  console.error(`FAILED: ${text}`)
  process.exit(1)
}

function run(command, args, input) {
  const done = spawnSync(command, args, { input, encoding: 'utf8' })
  if (done.error || done.status !== 0) {
    stop(`${command} ${args.slice(0, 2).join(' ')}: ${done.error?.message ?? done.stderr.trim()}`)
  }
  return done.stdout
}

function findOpenssl() {
  const choices = ['openssl', 'C:\\Program Files\\Git\\usr\\bin\\openssl.exe', 'C:\\Program Files\\Git\\mingw64\\bin\\openssl.exe']
  return choices.find(one => spawnSync(one, ['version']).status === 0) ?? stop('openssl was not found. It comes with Git for Windows.')
}

// 1. The tools, before anything is made.
const openssl = findOpenssl()
if (spawnSync('gh', ['api', `repos/${repo}`, '--silent']).status !== 0) stop('GitHub did not answer. Run "gh auth login" first.')
ok('openssl and GitHub are ready')
mkdirSync(home, { recursive: true, mode: 0o700 })

// 2. The App Store Connect key.
const [keyId = '', issuer = '', pushKeyId = ''] = process.argv.slice(2)
if (!/^[A-Z0-9]{10}$/.test(keyId)) stop('that is not a Key ID')
if (!/^[0-9a-f-]{36}$/i.test(issuer)) stop('that is not an Issuer ID')

if (!/^[A-Z0-9]{10}$/.test(pushKeyId)) stop('the notification key has no Key ID')

// Both keys can be downloaded from Apple only once, so both go into the folder, checked before anything else.
function keep(id) {
  const name = `AuthKey_${id}.p8`
  if (existsSync(at(name))) return name
  const downloaded = join(homedir(), 'Downloads', name)
  if (!existsSync(downloaded)) stop(`${name} is not in Downloads or in ${home}. Download it from Apple first.`)
  copyFileSync(downloaded, at(name))
  return name
}
const keyFile = keep(keyId)
const pushFile = keep(pushKeyId)
createPrivateKey(readFileSync(at(pushFile), 'utf8'))
ok('both keys are here')
const pem = readFileSync(at(keyFile), 'utf8')
const key = createPrivateKey(pem)

function token() {
  const part = value => Buffer.from(JSON.stringify(value)).toString('base64url')
  const now = Math.floor(Date.now() / 1000)
  const body = `${part({ alg: 'ES256', kid: keyId, typ: 'JWT' })}.${part({ iss: issuer, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' })}`
  return `${body}.${sign('sha256', Buffer.from(body), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`
}

async function ascCall(method, path, body) {
  const answer = await fetch(apple + path, {
    method,
    headers: { authorization: `Bearer ${token()}`, 'content-type': 'application/json' },
    body: body && JSON.stringify(body),
  })
  const data = await answer.json().catch(() => ({}))
  if (!answer.ok) {
    const why = data.errors?.map(error => error.detail ?? error.title).join(' ') ?? answer.statusText
    stop(`Apple answered ${answer.status}: ${why}`)
  }
  return data
}

// 3. The certificate. The account already has the three Apple Distribution ones Apple allows, so this is the kind
// for iPhone, iPad and Watch apps alone. Its private key is made here and only leaves for GitHub's secrets.
const certs = await ascCall('GET', '/v1/certificates?limit=200')
ok('Apple accepts the key')
const madeBefore = existsSync(at('certificate.json')) && JSON.parse(readFileSync(at('certificate.json'), 'utf8'))
const soon = new Date(Date.now() + 30 * 24 * 60 * 60 * 1000)
const stillThere = madeBefore && certs.data.some(one => one.id === madeBefore.id && new Date(one.attributes.expirationDate) > soon)
if (stillThere) {
  ok('the certificate from before is still good')
} else {
  run(openssl, ['req', '-new', '-newkey', 'rsa:2048', '-nodes', '-keyout', at('distribution.key'), '-out', at('distribution.csr'), '-subj', '/CN=Fenir distribution', ...config()])
  const made = await ascCall('POST', '/v1/certificates', {
    data: { type: 'certificates', attributes: { certificateType: 'IOS_DISTRIBUTION', csrContent: readFileSync(at('distribution.csr'), 'utf8') } },
  })
  const { certificateContent, expirationDate, serialNumber } = made.data.attributes
  writeFileSync(at('distribution.cer'), Buffer.from(certificateContent, 'base64'))
  writeFileSync(at('certificate.json'), JSON.stringify({ id: made.data.id, serialNumber, expirationDate }, null, 2))
  ok(`Apple made the certificate, good until ${expirationDate.slice(0, 10)}`)
}

// Git's openssl looks for a settings file that isn't always there.
function config() {
  writeFileSync(at('openssl.cnf'), '[req]\ndistinguished_name = name\n[name]\n')
  return ['-config', at('openssl.cnf')]
}

// A Mac can't read openssl 3's usual .p12, so it is made the older way.
const password = randomBytes(24).toString('base64url')
run(openssl, ['x509', '-inform', 'DER', '-in', at('distribution.cer'), '-out', at('distribution.pem')])
run(openssl, ['pkcs12', '-export', '-inkey', at('distribution.key'), '-in', at('distribution.pem'), '-out', at('distribution.p12'),
  '-name', 'Fenir distribution', '-keypbe', 'PBE-SHA1-3DES', '-certpbe', 'PBE-SHA1-3DES', '-macalg', 'sha1', '-passout', 'stdin'], password)
ok('the certificate and its key are packed')

// 4. GitHub: an environment only main can use, and its secrets.
const env = `repos/${repo}/environments/${place}`
run('gh', ['api', '-X', 'PUT', env, '--input', '-', '--silent'], JSON.stringify({ deployment_branch_policy: { protected_branches: false, custom_branch_policies: true } }))
const branches = JSON.parse(run('gh', ['api', `${env}/deployment-branch-policies`])).branch_policies.map(one => one.name)
if (!branches.includes('main')) run('gh', ['api', '-X', 'POST', `${env}/deployment-branch-policies`, '--input', '-', '--silent'], '{"name":"main"}')
const extra = branches.filter(name => name !== 'main')
if (extra.length) stop(`the environment ${place} is also open to ${extra.join(', ')}. No secret was stored.`)
ok(`the environment ${place} is open to main only`)

const secrets = {
  ASC_KEY_ID: keyId,
  ASC_ISSUER_ID: issuer,
  ASC_KEY: pem,
  DISTRIBUTION_P12: readFileSync(at('distribution.p12')).toString('base64'),
  DISTRIBUTION_PASSWORD: password,
}
for (const [name, value] of Object.entries(secrets)) {
  run('gh', ['secret', 'set', name, '--repo', repo, '--env', place], value)
  ok(`secret ${name}`)
}
console.log(`\nDone. Your copies are in ${home}. Back that folder up somewhere private, and delete ${keyFile} and ${pushFile} from Downloads.`)
