// Makes a fresh App Store profile for everything the project ships, installs them, and writes the two files a signed
// build needs: release.yml (project.yml plus signing, for xcodegen) and ExportOptions.plist. .github/workflows/release.yml
// runs it. The project comes in as JSON, since Node reads no YAML:  yq -o json project.yml | node scripts/signing.mjs
import { createPrivateKey, sign, X509Certificate } from 'node:crypto'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

const apple = process.env.ASC_URL ?? 'https://api.appstoreconnect.apple.com'
const { ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_FILE, CERTIFICATE_FILE } = process.env
const key = createPrivateKey(readFileSync(ASC_KEY_FILE))
const project = JSON.parse(readFileSync(0, 'utf8'))
const team = project.settings.base.DEVELOPMENT_TEAM

function token() {
  const part = value => Buffer.from(JSON.stringify(value)).toString('base64url')
  const now = Math.floor(Date.now() / 1000)
  const body = `${part({ alg: 'ES256', kid: ASC_KEY_ID, typ: 'JWT' })}.${part({ iss: ASC_ISSUER_ID, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' })}`
  return `${body}.${sign('sha256', Buffer.from(body), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`
}

async function asc(method, path, body) {
  const answer = await fetch(apple + path, {
    method,
    headers: { authorization: `Bearer ${token()}`, 'content-type': 'application/json' },
    body: body && JSON.stringify(body),
  })
  const text = await answer.text()
  if (!answer.ok) throw new Error(`${method} ${path}: Apple answered ${answer.status}: ${text}`)
  return text ? JSON.parse(text).data : undefined
}

const plain = serial => serial.toUpperCase().replace(/^0+/, '')
const serial = plain(new X509Certificate(readFileSync(CERTIFICATE_FILE)).serialNumber)
const certificate = (await asc('GET', '/v1/certificates?limit=200')).find(one => plain(one.attributes.serialNumber) === serial)
if (!certificate) throw new Error('Apple no longer has the certificate in DISTRIBUTION_P12. Run scripts/setup-signing.mjs again.')

const shipped = Object.entries(project.targets).filter(([, target]) => ['application', 'app-extension'].includes(target.type))
const signing = {}
const profiles = {}
for (const [name, target] of shipped) {
  const id = target.settings.base.PRODUCT_BUNDLE_IDENTIFIER
  // The filter also finds identifiers that only begin with this one.
  const bundle = (await asc('GET', `/v1/bundleIds?limit=200&filter[identifier]=${id}`)).find(one => one.attributes.identifier === id)
  if (!bundle) throw new Error(`${id} isn't registered with Apple`)

  // A profile holds what its identifier allowed when it was made, so the last build's is replaced.
  const called = `Fenir release ${id}`
  for (const old of await asc('GET', `/v1/profiles?limit=200&filter[name]=${encodeURIComponent(called)}`)) {
    if (old.attributes.name === called) await asc('DELETE', `/v1/profiles/${old.id}`)
  }
  const { attributes } = await asc('POST', '/v1/profiles', {
    data: {
      type: 'profiles',
      attributes: { name: called, profileType: 'IOS_APP_STORE' },
      relationships: {
        bundleId: { data: { type: 'bundleIds', id: bundle.id } },
        certificates: { data: [{ type: 'certificates', id: certificate.id }] },
      },
    },
  })
  const folder = join(homedir(), 'Library/Developer/Xcode/UserData/Provisioning Profiles')
  mkdirSync(folder, { recursive: true })
  writeFileSync(join(folder, `${attributes.uuid}.mobileprovision`), Buffer.from(attributes.profileContent, 'base64'))
  profiles[id] = attributes.uuid // not its name, which an older one could share
  signing[name] = {
    settings: { base: { CODE_SIGN_STYLE: 'Manual', CODE_SIGN_IDENTITY: 'iPhone Distribution', PROVISIONING_PROFILE_SPECIFIER: attributes.uuid } },
  }
  console.log(`${name}: ${called}`)
}

// JSON is YAML too.
writeFileSync('release.yml', JSON.stringify({ include: ['project.yml'], targets: signing }, null, 2))
const entries = Object.entries(profiles).map(([id, uuid]) => `    <key>${id}</key><string>${uuid}</string>`)
writeFileSync('ExportOptions.plist', `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>${team}</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>iPhone Distribution</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>provisioningProfiles</key>
  <dict>
${entries.join('\n')}
  </dict>
</dict>
</plist>
`)
