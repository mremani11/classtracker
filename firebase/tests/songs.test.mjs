// The song on a feed post, against firebase/firestore.rules on the Firestore emulator. No packages needed.
// How to run it: docs/firebase.md, "Testing the rules".
import { readFileSync } from 'node:fs'

const project = 'demo-tendance'
const host = `http://${process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8787'}`
const docs = `projects/${project}/databases/(default)/documents`

// The emulator takes unsigned tokens; "owner" skips the rules.
const base64 = value => Buffer.from(JSON.stringify(value)).toString('base64url')
const token = uid => uid === 'owner' ? 'owner' : `${base64({ alg: 'none', typ: 'JWT' })}.${base64({
  sub: uid, user_id: uid, aud: project, iss: `https://securetoken.google.com/${project}`, iat: 1, exp: 9e9,
  firebase: { sign_in_provider: 'anonymous', identities: {} },
})}.`

class Double { constructor(value) { this.value = value } }
const value = v =>
  v instanceof Date ? { timestampValue: v.toISOString() }
  : v instanceof Double ? { doubleValue: v.value }
  : Buffer.isBuffer(v) ? { bytesValue: v.toString('base64') }
  : typeof v === 'string' ? { stringValue: v }
  : typeof v === 'boolean' ? { booleanValue: v }
  : typeof v === 'number' ? { integerValue: String(v) }
  : { mapValue: { fields: fields(v) } }
const fields = o => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, value(v)]))

/** Sends the writes as `uid`: true = taken, false = refused by the rules. Anything else is a broken test. */
async function commit(uid, writes) {
  const answer = await fetch(`${host}/v1/${docs}:commit`, {
    method: 'POST',
    headers: { authorization: `Bearer ${token(uid)}`, 'content-type': 'application/json' },
    body: JSON.stringify({ writes }),
  })
  const text = await answer.text()
  if (answer.status !== 200 && answer.status !== 403) throw new Error(`${answer.status}: ${text}`)
  return answer.status === 200
}

const create = (path, f) => ({ update: { name: `${docs}/${path}`, fields: fields(f) }, currentDocument: { exists: false } })

let count = 0, failed = 0
async function check(name, wanted, uid, writes) {
  const taken = await commit(uid, writes)
  count += 1
  if (taken === wanted) return
  failed += 1
  console.log(`FAILED: ${name}: ${taken ? 'taken' : 'refused'}`)
}

const loaded = await fetch(`${host}/emulator/v1/projects/${project}:securityRules`, {
  method: 'PUT',
  body: JSON.stringify({ rules: { files: [{ content: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') }] } }),
})
const problems = await loaded.text()
if (!loaded.ok || /error/i.test(problems)) throw new Error(`the rules don't load: ${problems}`)

const cover = 'https://is1-ssl.mzstatic.com/image/thumb/a/150x150bb.jpg'
const good = {
  trackId: 1440861221, title: 'Tïtle 😎', artist: 'A', url: 'https://music.apple.com/us/album/x/1?i=2&uo=4',
  previewUrl: 'https://audio-ssl.itunes.apple.com/itunes-assets/a/mzaf_1.plus.aac.p.m4a', artworkUrl: cover,
  start: new Double(12.5), explicit: false,
}
const without = key => Object.fromEntries(Object.entries(good).filter(([k]) => k !== key))

const run = Date.now()   // so it can run twice on one emulator
const crew = `groups/g${run}`
let posts = 0
/** The photo and its feed post, in one batch as the app sends them. */
function post(uid, song) {
  const id = `${uid}_p${++posts}`, now = new Date()
  return { id, writes: [
    { ...create(`${crew}/photos/${id}`, { memberId: uid, jpeg: Buffer.from('x'), takenAt: now, schemaVersion: 1 }),
      updateTransforms: [{ fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME' }] },
    create(`${crew}/feed/${id}`, { authorId: uid, type: 'photo', photoId: id, createdAt: now, schemaVersion: 1, caption: 'hi',
                                   ...(song === undefined ? {} : { song }) }),
  ] }
}
const posting = (name, wanted, song) => check(name, wanted, 'a', post('a', song).writes)

if (!await commit('owner', ['a', 'b'].map(uid => create(`${crew}/members/${uid}`, { displayName: uid })))) throw new Error('no Crew')

await posting('no song', true)
await posting('a song', true, good)
await posting('a whole start', true, { ...good, start: 15 })
await posting('from the beginning', true, { ...good, start: 0 })
await posting('no preview', true, without('previewUrl'))
await posting('no cover', true, without('artworkUrl'))
await posting('a page on itunes.apple.com', true, { ...good, url: 'https://itunes.apple.com/us/album/1' })
await posting('explicit missing', false, without('explicit'))
await posting('not a map', false, 'x')

const long = 'a'.repeat(1000)
const bad = {
  start: [new Double(15.1), -1, '3', new Double('NaN')],
  trackId: ['1', 0],
  title: ['', 'x'.repeat(401)],
  artist: [5],
  explicit: ['no'],
  audio: ['x'],
  url: ['http://music.apple.com/a', 'https://music.apple.com.evil.com/a', 'https://music.apple.com@evil.com/a',
        'https://evil.com/https://music.apple.com/a', 'https://music.apple.com:99/a', 'https://musicxapple.com/a',
        `https://music.apple.com/${long}`, 'https://music.apple.com/a b', 'https://music.apple.com/a\nhttps://evil.com'],
  previewUrl: ['https://evil.com/a.m4a', 'https://audio.evil.com/.itunes.apple.com/a',
               'https://audio-ssl.itunes.apple.com@evil.com/a', 'https://click.itunes.apple.com/a', 5],
  artworkUrl: ['http://is1-ssl.mzstatic.com/a', 'https://evil.com/a', 'https://mzstatic.com/a',
               'https://is1.mzstatic.com.evil.com/a', 'https://is1.mzstatic.com@evil.com/a', 'https://evilmzstatic.com/a',
               'https://evil.com/.mzstatic.com/a', 'https://is1.mzstatic.com:9/a', `https://is1.mzstatic.com/${long}`, 5],
}
for (const [key, values] of Object.entries(bad)) {
  for (const v of values) await posting(`${key} ${JSON.stringify(v).slice(0, 60)}`, false, { ...good, [key]: v })
}

await check('not a member', false, 'c', post('c', good).writes)
await check("in someone else's name", false, 'b', post('a', good).writes)

const mine = post('a', good)
await check('a post to change', true, 'a', mine.writes)
const change = (f, key) => [{ update: { name: `${docs}/${crew}/feed/${mine.id}`, fields: fields(f) }, updateMask: { fieldPaths: [key] } }]
await check('a badge on a post with a song', true, 'a', change({ badge: 'perfectWeek' }, 'badge'))
await check('another start', false, 'a', change({ song: { ...good, start: 1 } }, 'song'))
await check('the song taken away', false, 'a', change({}, 'song'))
await check("someone else's song changed", false, 'b', change({ song: { ...good, start: 1 } }, 'song'))

console.log(`${count - failed} of ${count} passed`)
process.exitCode = failed ? 1 : 0
