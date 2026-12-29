// Class counts, old photos, leaving and being removed, against firebase/firestore.rules on the Firestore emulator.
// How to run it: docs/firebase.md, "Testing the rules". RULES=<file> tries other rules, EXPECT=before says they're
// the ones from before 28 December 2026: then the new writes must be refused and all the others still taken.
import { readFileSync } from 'node:fs'

const project = 'demo-tendance'
const host = `http://${process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8787'}`
const docs = `projects/${project}/databases/(default)/documents`
const isNew = process.env.EXPECT !== 'before'

// The emulator takes unsigned tokens; "owner" skips the rules.
const base64 = value => Buffer.from(JSON.stringify(value)).toString('base64url')
const token = uid => uid === 'owner' ? 'owner' : `${base64({ alg: 'none', typ: 'JWT' })}.${base64({
  sub: uid, user_id: uid, aud: project, iss: `https://securetoken.google.com/${project}`, iat: 1, exp: 9e9,
  firebase: { sign_in_provider: 'anonymous', identities: {} },
})}.`

const value = v =>
  v instanceof Date ? { timestampValue: v.toISOString() }
  : Buffer.isBuffer(v) ? { bytesValue: v.toString('base64') }
  : Array.isArray(v) ? { arrayValue: { values: v.map(value) } }
  : typeof v === 'string' ? { stringValue: v }
  : typeof v === 'boolean' ? { booleanValue: v }
  : typeof v === 'number' ? { integerValue: String(v) }
  : { mapValue: { fields: fields(v) } }
const fields = o => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, value(v)]))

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
const commit = (uid, writes) => ask(uid, `${docs}:commit`, { writes })
const get = (uid, path) => ask(uid, `${docs}/${path}`)
const list = (uid, parent, collectionId, where) =>
  ask(uid, `${docs}/${parent}:runQuery`, { structuredQuery: { from: [{ collectionId }], ...(where ? { where } : {}) } })
const field = (fieldPath, op, v) => ({ fieldFilter: { field: { fieldPath }, op, value: value(v) } })

const create = (path, f) => ({ update: { name: `${docs}/${path}`, fields: fields(f) }, currentDocument: { exists: false } })
const change = (path, f, keys = Object.keys(f)) =>
  ({ update: { name: `${docs}/${path}`, fields: fields(f) }, updateMask: { fieldPaths: keys }, currentDocument: { exists: true } })
const remove = path => ({ delete: `${docs}/${path}` })

let count = 0, failed = 0
async function expect(name, wanted, asked) {
  const allowed = await asked
  count += 1
  if (allowed === wanted) return
  failed += 1
  console.log(`FAILED: ${name}: ${allowed ? 'allowed' : 'refused'}`)
}
const check = (name, wanted, uid, ...writes) => expect(name, wanted, commit(uid, writes))
async function given(...writes) { if (!await commit('owner', writes)) throw new Error('not set up') }

const rules = process.env.RULES ?? new URL('../firestore.rules', import.meta.url)
const loaded = await fetch(`${host}/emulator/v1/projects/${project}:securityRules`, {
  method: 'PUT', body: JSON.stringify({ rules: { files: [{ content: readFileSync(rules, 'utf8') }] } }),
})
const problems = await loaded.text()
if (!loaded.ok || /error/i.test(problems)) throw new Error(`the rules don't load: ${problems}`)

// "maker" made the Crew, "a" and "b" are in it, "out" never was. Another Crew was made by "b".
const run = Date.now(), now = new Date(), day = 86_400_000
const code = 'K7M4QX'
const crew = `groups/g${run}`, other = `groups/h${run}`
const group = createdBy => ({ name: 'Crew', inviteCode: code, createdBy, createdAt: now, agreement: '', schemaVersion: 1 })
const member = name => ({ displayName: name, joinCode: code, joinedAt: now })
await given(create(crew, group('maker')), create(other, group('b')),
  ...['maker', 'a', 'b'].map(uid => create(`${crew}/members/${uid}`, member(uid))),
  ...['maker', 'b'].map(uid => create(`${other}/members/${uid}`, member(uid))),
  { update: { name: `${docs}/inviteCodes/${code}`, fields: fields({ groupId: `g${run}`, createdBy: 'maker', createdAt: now }) } })

// ---- Class counts
const due = { from: '20261228', zone: 'America/Argentina/Buenos_Aires', days: '02300'.padEnd(35, '1') }
const mine = `${crew}/members/a`
await check('class counts', isNew, 'a', change(mine, { due }))
await check('with absences', isNew, 'a', change(mine, { due: { ...due, away: ['20261001-20261110', '20261115-20261120'] } }))
await check('twelve absences', isNew, 'a', change(mine, { due: { ...due, away: Array(12).fill('20261001-20261110') } }))
await check('an unreadable timetable', isNew, 'a', change(mine, { due: { ...due, days: '' } }))
await check('UTC', isNew, 'a', change(mine, { due: { ...due, zone: 'Etc/GMT+5' } }))
await check("somebody else's counts", false, 'b', change(mine, { due }))
await check("the maker can't write them either", false, 'maker', change(mine, { due }))
await check('counts and something new', false, 'a', change(mine, { due, extra: 1 }))
const badDue = {
  '36 days': { ...due, days: '1'.repeat(36) }, 'a letter': { ...due, days: '12a' }, 'a list of days': { ...due, days: [1, 2] },
  'a class name': { ...due, name: 'BIO 201' }, 'no zone': { from: due.from, days: due.days }, 'a long zone': { ...due, zone: 'a'.repeat(65) },
  'a sentence as zone': { ...due, zone: 'in the library' }, 'a date': { ...due, from: now }, 'a short date': { ...due, from: '2026122' },
  '13 absences': { ...due, away: Array(13).fill('20261001-20261110') }, 'a bad absence': { ...due, away: ['20261001-20261110', 'x'] },
  'text as absence': { ...due, away: '20261001-20261110' }, 'a number as absence': { ...due, away: [5] }, 'not a map': 'x',
}
for (const [name, bad] of Object.entries(badDue)) await check(`counts: ${name}`, false, 'a', change(mine, { due: bad }))
// What older versions of the app write, on a doc that has counts now.
await given(change(mine, { due }))
await check('a new name', true, 'a', change(mine, { displayName: 'Ada' }))
await check('badges', true, 'a', change(mine, { wornBadges: ['perfectWeek'] }))
await check('the field taken away', isNew, 'a', change(mine, {}, ['due']))

// ---- Who may see whom
await expect('members read the list', true, list('a', crew, 'members'))
await expect('a member reads another', true, get('a', `${crew}/members/b`))
await expect('nobody else reads the list', false, list('out', crew, 'members'))
await expect('nobody else reads a member', false, get('out', `${crew}/members/a`))
await expect('not signed in', false, get(null, `${crew}/members/a`))
await expect("that I'm not in it", isNew, get('out', `${crew}/members/out`))

// ---- Old photos
let photos = 0
const photo = (uid, age) => {
  const path = `${crew}/photos/${uid}_p${++photos}`, at = new Date(run - age)
  return [path, create(path, { memberId: uid, jpeg: Buffer.from('x'), takenAt: at, createdAt: at, schemaVersion: 1 })]
}
const [young, y] = photo('a', 13.9 * day), [old, o] = photo('a', 14.1 * day), [older, e] = photo('gone', 60 * day)
const [own, w] = photo('b', 60_000), [strange, s] = photo('a', 60 * day)
await given(y, o, e, w, s)
await check("a friend's photo of less than two weeks", false, 'b', remove(young))
await check('by somebody outside', false, 'out', remove(strange))
await check("a friend's old photo", isNew, 'b', remove(old))
await check('of someone who left', isNew, 'b', remove(older))
await check('your own at any time', true, 'b', remove(own))
await check('your own at any time (as a friend)', false, 'a', remove(`${crew}/photos/b_none`))
await expect('looking for old photos', true, list('a', crew, 'photos', field('createdAt', 'LESS_THAN', new Date(run - 15 * day))))

// ---- When a new photo arrived
const send = (uid, createdAt) => {
  const path = `${crew}/photos/${uid}_n${++photos}`
  const write = create(path, { memberId: uid, jpeg: Buffer.from('x'), takenAt: new Date(run - 3 * day), schemaVersion: 1, ...(createdAt ? { createdAt } : {}) })
  return createdAt === undefined ? { ...write, updateTransforms: [{ fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME' }] } : write
}
await check("the server's time, taken days ago offline", true, 'a', send('a'))
await check('a time far ahead', !isNew, 'a', send('a', new Date(run + 3650 * day)))
await check('a time long ago', !isNew, 'a', send('a', new Date(run - 60 * day)))
await check("the phone's own time", !isNew, 'a', send('a', new Date(run - 1000)))
await check('no time', !isNew, 'a', send('a', null))
await check('by somebody outside', false, 'out', send('out'))

// ---- Leaving with my things
const things = {
  feed: ['a_1', { authorId: 'a', type: 'photo', photoId: 'a_1', createdAt: now }],
  reactions: ['a_1', { memberId: 'a', itemId: 'x', emoji: '🔥', createdAt: now }],
  summaries: ['a_1', { memberId: 'a', occurrenceId: '1' }],
  comments: ['a_1', { authorId: 'a', itemId: 'x', text: 'hi', createdAt: now, reports: {} }],
  cancellations: ['a_1', { posterId: 'a', sessionId: '1', postedAt: now }],
}
const newDeletes = ['comments', 'cancellations']
for (const [name, [id, f]] of Object.entries(things)) {
  const path = `${crew}/${name}/${id}`, author = Object.keys(f)[0]
  await given(create(path, f))
  await expect(`finding my ${name}`, true, list('a', crew, name, field(author, 'EQUAL', 'a')))
  await check(`${name} of a friend`, false, 'b', remove(path))
  await check(`${name} of a friend, by the maker`, false, 'maker', remove(path))
  await check(`${name} of mine`, isNew || !newDeletes.includes(name), 'a', remove(path))
}
await given(create(`${crew}/comments/a_2`, things.comments[1]), create(`${crew}/signatures/a`, { signedAt: now }),
            create(`${crew}/proposals/a_1`, { proposerId: 'a', outcome: 'open' }))
await check('a comment marked as deleted', true, 'a', change(`${crew}/comments/a_2`, { deletedAt: now }))
await check('a proposal stays', false, 'a', remove(`${crew}/proposals/a_1`))
await check("a friend's signature", false, 'maker', remove(`${crew}/signatures/a`))
await check('my signature', true, 'a', remove(`${crew}/signatures/a`))
await check('a signature that was never there', true, 'b', remove(`${crew}/signatures/b`))

// ---- Removing and leaving
await check("a member can't remove a member", false, 'b', remove(`${crew}/members/a`))
await check("nor the maker", false, 'b', remove(`${crew}/members/maker`))
await check("somebody outside can't", false, 'out', remove(`${crew}/members/a`))
await check("the maker of another Crew can't", false, 'b', remove(`${crew}/members/a`))
await check("the maker can't in another Crew", false, 'maker', remove(`${other}/members/b`))
await check('the maker removes someone', isNew, 'maker', remove(`${crew}/members/a`))
await given(remove(`${crew}/members/a`))
await expect('they can find out', isNew, get('a', `${crew}/members/a`))
await expect("and don't see the others", false, get('a', `${crew}/members/b`))
await expect('nor their classes', false, list('a', crew, 'summaries'))
// Their own things, after they were removed ("a"), and nothing else.
const left = { ...things, photos: ['a_9', { memberId: 'a', jpeg: Buffer.from('x'), takenAt: now, createdAt: now }] }
for (const [name, [, f]] of Object.entries(left)) {
  const author = Object.keys(f)[0], theirs = `${crew}/${name}/a_8`, others = `${crew}/${name}/b_9`
  const may = isNew && name !== 'reactions'
  await given(create(theirs, f), create(others, { ...f, [author]: 'b' }))
  await expect(`gone: finding my ${name}`, may, list('a', crew, name, field(author, 'EQUAL', 'a')))
  await expect(`gone: reading one of my ${name}`, may, get('a', theirs))
  await expect(`gone: all ${name}`, false, list('a', crew, name))
  await expect(`gone: ${name} of a friend`, false, list('a', crew, name, field(author, 'EQUAL', 'b')))
  await expect(`gone: one of a friend's ${name}`, false, get('a', others))
  await check(`gone: deleting a friend's ${name}`, false, 'a', remove(others))
  await check(`gone: changing my ${name}`, false, 'a', change(theirs, { schemaVersion: 2 }))
  await check(`gone: ${name} by somebody outside`, false, 'out', remove(theirs))
  await expect(`gone: ${name}, not signed in`, false, get(null, theirs))
  await check(`gone: deleting my ${name}`, may, 'a', remove(theirs))
}
await given(...[older, strange].map((path, i) => create(`${path}_x${i}`, { memberId: 'gone', jpeg: Buffer.from('x'), takenAt: now, createdAt: new Date(run - 60 * day) })))
await check("gone: a friend's old photo", false, 'a', remove(`${older}_x0`))
await expect('gone: looking for old photos', false, list('a', crew, 'photos', field('createdAt', 'LESS_THAN', new Date(run - 15 * day))))
await check('gone: posting', false, 'a', send('a'))
await expect('gone: the Crew itself', false, get('a', crew))
await expect('gone: the bets', false, list('a', crew, 'proposals'))
await expect('gone: the signatures', false, list('a', crew, 'signatures'))
await check('gone: a comment marked as deleted earlier', isNew, 'a', remove(`${crew}/comments/a_2`))
await check('they can join again with the code', true, 'a', create(`${crew}/members/a`, member('a')))
await check('leaving', true, 'a', remove(`${crew}/members/a`))
await check('the maker leaves', true, 'maker', remove(`${crew}/members/maker`))
await check("and can't remove anybody then", false, 'maker', remove(`${crew}/members/b`))

console.log(`${count - failed} of ${count} passed`)
process.exitCode = failed ? 1 : 0
