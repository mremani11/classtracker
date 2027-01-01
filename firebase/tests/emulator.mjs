// What the rules tests share: the Firestore emulator with firebase/firestore.rules (or RULES=<file>) loaded, spoken to
// as any user, and a count of what went wrong.
import { readFileSync } from 'node:fs'

const project = 'demo-tendance'
const host = `http://${process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8787'}`
export const docs = `projects/${project}/databases/(default)/documents`

// The emulator takes unsigned tokens; "owner" skips the rules.
const base64 = value => Buffer.from(JSON.stringify(value)).toString('base64url')
const token = uid => uid === 'owner' ? 'owner' : `${base64({ alg: 'none', typ: 'JWT' })}.${base64({
  sub: uid, user_id: uid, aud: project, iss: `https://securetoken.google.com/${project}`, iat: 1, exp: 9e9,
  firebase: { sign_in_provider: 'anonymous', identities: {} },
})}.`

const value = v =>
  v === null ? { nullValue: null }
  : v instanceof Date ? { timestampValue: v.toISOString() }
  : Buffer.isBuffer(v) ? { bytesValue: v.toString('base64') }
  : Array.isArray(v) ? { arrayValue: { values: v.map(value) } }
  : typeof v === 'string' ? { stringValue: v }
  : typeof v === 'boolean' ? { booleanValue: v }
  : typeof v === 'number' ? { integerValue: String(v) }
  : { mapValue: { fields: fields(v) } }
export const fields = o => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, value(v)]))

/** `write`, with the server's own time in these fields. */
export const stamped = (write, ...paths) =>
  ({ ...write, updateTransforms: paths.map(fieldPath => ({ fieldPath, setToServerValue: 'REQUEST_TIME' })) })

/** true = allowed, false = refused by the rules. Anything else is a broken test. */
async function ask(uid, path, body) {
  const answer = await fetch(`${host}/v1/${path}`, {
    method: body ? 'POST' : 'GET',
    headers: { ...(uid ? { authorization: `Bearer ${token(uid)}` } : {}), 'content-type': 'application/json' },
    ...(body ? { body: JSON.stringify(body) } : {}),
  })
  const text = await answer.text()
  if (![200, 403, 404].includes(answer.status)) throw new Error(`${answer.status}: ${text}`)
  return answer.status !== 403   // 404: allowed to look, and nothing there
}
export const commit = (uid, writes) => ask(uid, `${docs}:commit`, { writes })
export const get = (uid, path) => ask(uid, `${docs}/${path}`)
export const list = (uid, parent, collectionId, where) =>
  ask(uid, `${docs}/${parent}:runQuery`, { structuredQuery: { from: [{ collectionId }], ...(where ? { where } : {}) } })
export const field = (fieldPath, op, v) => ({ fieldFilter: { field: { fieldPath }, op, value: value(v) } })

export const create = (path, f) => ({ update: { name: `${docs}/${path}`, fields: fields(f) }, currentDocument: { exists: false } })
export const change = (path, f, keys = Object.keys(f)) =>
  ({ update: { name: `${docs}/${path}`, fields: fields(f) }, updateMask: { fieldPaths: keys }, currentDocument: { exists: true } })
export const remove = path => ({ delete: `${docs}/${path}` })

let count = 0, failed = 0
export async function expect(name, wanted, asked) {
  const allowed = await asked
  count += 1
  if (allowed === wanted) return
  failed += 1
  console.log(`FAILED: ${name}: ${allowed ? 'allowed' : 'refused'}`)
}
export const check = (name, wanted, uid, ...writes) => expect(name, wanted, commit(uid, writes))
export async function given(...writes) { if (!await commit('owner', writes)) throw new Error('not set up') }

const rules = process.env.RULES ?? new URL('../firestore.rules', import.meta.url)
const loaded = await fetch(`${host}/emulator/v1/projects/${project}:securityRules`, {
  method: 'PUT', body: JSON.stringify({ rules: { files: [{ content: readFileSync(rules, 'utf8') }] } }),
})
const problems = await loaded.text()
if (!loaded.ok || /error/i.test(problems)) throw new Error(`the rules don't load: ${problems}`)

/** At the end of a test file. */
export function finish() {
  console.log(`${count - failed} of ${count} passed`)
  process.exitCode = failed ? 1 : 0
}
