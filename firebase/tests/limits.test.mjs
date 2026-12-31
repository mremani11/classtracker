// Invite codes, bets, and the type and size of every field, against firebase/firestore.rules on the Firestore
// emulator. The good documents are what the app sends, field for field (Sync/FirestoreLayout.swift and
// Sync/FirestoreSocialLayout.swift), also the versions of 30 and 31 December 2026.
// How to run it: docs/firebase.md, "Testing the rules".
import { change, check, create, docs, expect, fields, finish, get, given, remove, stamped } from './emulator.mjs'

const run = Date.now(), day = 86_400_000
const at = days => new Date(run + days * day)
const now = at(0)
const letters = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'
let made = 0
/** A code nobody has yet. */
const newCode = () => {
  let n = run % 1e8 * 100 + ++made, code = ''
  for (let i = 0; i < 6; i++) { code += letters[n % letters.length]; n = Math.floor(n / letters.length) }
  return code
}
const big = n => 'x'.repeat(n)
const long = Buffer.alloc

// ---- Making a Crew, and joining it
const inviteOf = code => `inviteCodes/${code}`
const groupOf = (code, by) => ({ name: 'Crew', inviteCode: code, createdBy: by, agreement: '', schemaVersion: 1 })
const invite = (code, id, by) => stamped(create(inviteOf(code), { groupId: id, createdBy: by }), 'createdAt')
const join = (id, uid, code, more = {}) =>
  stamped(create(`groups/${id}/members/${uid}`, { displayName: uid, joinCode: code, ...more }), 'joinedAt')
const makeCrew = (id, uid, code, more = {}) =>
  [stamped(create(`groups/${id}`, { ...groupOf(code, uid), ...more }), 'createdAt'), invite(code, id, uid), join(id, uid, code)]

const id = `m${run}`, crew = `groups/${id}`, first = newCode()
await check('making a Crew', true, 'maker', ...makeCrew(id, 'maker', first))
await check('joining', true, 'a', join(id, 'a', first))
await check('joining as a second one', true, 'b', join(id, 'b', first))
await check('somebody else as a member', false, 'out', join(id, 'c', first))
await check('a code that leads nowhere', false, 'out', join(id, 'out', newCode()))
for (const [name, more] of Object.entries({
  'an unknown field': { extra: 1 }, 'a version as text': { schemaVersion: '1' }, 'a huge version': { schemaVersion: 1e9 },
  'a name as number': { name: 5 }, 'a long name': { name: big(41) }, 'an agreement': { agreement: 'x' },
})) await check(`a Crew with ${name}`, false, 'maker', ...makeCrew(`x${++made}${run}`, 'maker', newCode(), more))
const [g, i, m] = makeCrew(`y${run}`, 'maker', newCode())
const ownTime = (write, key, v) => { const { updateTransforms, ...w } = write; return { ...w, update: { ...w.update, fields: { ...w.update.fields, ...fields({ [key]: v }) } } } }
await check('a Crew with its own time', false, 'maker', ownTime(g, 'createdAt', now), i, m)
await check('a code with its own time', false, 'maker', g, ownTime(i, 'createdAt', now), m)
await check('a code with a time as text', false, 'maker', g, ownTime(i, 'createdAt', 'x'), m)
await check('the same Crew as it should be', true, 'maker', g, i, m)
const joining = join(id, 'late', first)
await check('joining with its own time', false, 'late', ownTime(joining, 'joinedAt', at(-30)))
await check('joining with a time as text', false, 'late', ownTime(joining, 'joinedAt', 'x'))
await check('joining with an unknown field', false, 'late', join(id, 'late', first, { extra: 1 }))
await check('joining with a long name', false, 'late', join(id, 'late', first, { displayName: big(25) }))

// ---- Another invite code
const next = (from, to, by = 'maker', of = id) => [change(`groups/${of}`, { inviteCode: to }), invite(to, of, by), remove(inviteOf(from))]
const second = newCode(), other = `z${run}`, otherCode = newCode()
await check('another Crew, by b', true, 'b', ...makeCrew(other, 'b', otherCode))
await check('a member changes the code', false, 'a', ...next(first, second, 'a'))
await check("in the maker's name", false, 'a', ...next(first, second))
await check('somebody outside', false, 'out', ...next(first, second, 'out'))
await check('without a code to look up', false, 'maker', change(crew, { inviteCode: second }))
await check('while the old one stays', false, 'maker', ...next(first, second).slice(0, 2))
await check('without telling the Crew', false, 'maker', invite(second, id, 'maker'), remove(inviteOf(first)))
await check('taking the code away', false, 'maker', remove(inviteOf(first)))
await check('a code of another Crew', false, 'maker', change(crew, { inviteCode: otherCode }), remove(inviteOf(first)))
await check('a short code', false, 'maker', ...next(first, 'ABC'))
await check("another Crew's code taken away", false, 'maker', ...next(first, second), remove(inviteOf(otherCode)))
await check('the old code still lets people in', true, 'late', join(id, 'late', first))
await check('changing it', true, 'maker', ...next(first, second))
await expect('the old one can be looked up', true, get('out', inviteOf(first)))   // and nothing is there
await check('the old code', false, 'out', join(id, 'out', first))
await check('the old code, put back by a member', false, 'a', invite(first, id, 'a'))
await check('the new code', true, 'out', join(id, 'out', second))
await check('members stay in', true, 'a', change(`${crew}/members/a`, { displayName: 'Ada' }))
await check('another name', true, 'maker', change(crew, { name: 'New name' }))
await check('anything else about it', false, 'maker', change(crew, { createdBy: 'a' }))
const third = newCode()
await check('removing someone, with a new code', true, 'maker', remove(`${crew}/members/late`), ...next(second, third))
await check("they can't come back with the old one", false, 'late', join(id, 'late', second))
await check('removing someone the way older versions do', true, 'maker', remove(`${crew}/members/out`))
await given(create(inviteOf(first), { groupId: id, createdBy: 'maker', createdAt: now }))
await check('a code left over from before', false, 'late', join(id, 'late', first))
await check('put away by a member', false, 'a', remove(inviteOf(first)))
await check('put away by the maker', true, 'maker', remove(inviteOf(first)))

// ---- Bets and seasons
const season = { id: 's', name: 'Fall', start: at(-10), end: at(100) }
const proposal = (uid, more = {}, when = now) => ({
  proposerId: uid, createdAt: when, acceptances: { [uid]: when }, outcome: 'open', schemaVersion: 1, type: 'agreement', text: 'Dinner', ...more })
const agreed = (when = now, from = new Date(+when + 5 * day)) => ({ outcome: 'agreed', closedAt: when, effectiveFrom: from })
const signature = (uid, more = {}) => create(`${crew}/signatures/${uid}`, { signedAt: now, effectiveFrom: at(5), schemaVersion: 1, ...more })
const propose = (uid, more, when) => create(`${crew}/proposals/${uid}_${++made}`, proposal(uid, more, when))
const seasonal = (s, more = {}) => { const { text, ...f } = proposal('a', { type: 'season', season: s, ...more }); return create(`${crew}/proposals/a_${++made}`, f) }

await check('the first bet, agreed without signing it', false, 'a', propose('a', agreed()))
await check('the first bet, signed', true, 'a', signature('a', { strokes: long(8192, 1) }), propose('a', agreed()))
await check('the only one in the bet changes it', true, 'a', propose('a', agreed()))
await check('a proposal', true, 'a', propose('a'))
await check('one from days ago, written offline', true, 'a', propose('a', {}, at(-6)))
await check('a season', true, 'a', seasonal(season))
await check('no season', true, 'a', seasonal(null))
await check('a season, agreed at once', true, 'a', seasonal(season, agreed()))
const badProposals = {
  'agreed for somebody else': { ...agreed(), acceptances: { a: now, b: now } }, 'agreed by nobody': { ...agreed(), acceptances: {} },
  'agreed without a time': { outcome: 'agreed' }, 'agreed, starting before': agreed(now, at(-1)), 'agreed, starting late': agreed(now, at(9)),
  'agreed long ago': agreed(at(-8)), 'agreed far ahead': agreed(at(5)), 'agreed at a text': { ...agreed(), closedAt: 'x' },
  'open but closed': { closedAt: now }, 'open with a start': { effectiveFrom: at(5) }, 'closed at once': { outcome: 'superseded', closedAt: now },
  'an acceptance as text': { acceptances: { a: 'x' } }, 'an acceptance long ago': { acceptances: { a: at(-30) } },
  'made long ago': { createdAt: at(-30) }, 'made far ahead': { createdAt: at(5) }, 'an unknown field': { extra: 1 },
  'a version as text': { schemaVersion: 'x' }, 'a long text': { text: big(2001) }, 'a text as number': { text: 5 }, 'another type': { type: 'x' },
}
for (const [name, more] of Object.entries(badProposals)) await check(`a proposal, ${name}`, false, 'a', propose('a', more))
for (const [name, more] of Object.entries({
  'a long name': { name: big(101) }, 'a long id': { id: big(201) }, 'a start as text': { start: 'x' }, 'the end first': { end: at(-20) },
  'the year 9999': { end: new Date('9999-01-01') }, 'an unknown field': { extra: 1 },
})) await check(`a season with ${name}`, false, 'a', seasonal({ ...season, ...more }))
await check("a proposal in a friend's name", false, 'b', propose('a'))
await check('an id without end', false, 'a', create(`${crew}/proposals/a_${big(400)}`, proposal('a')))

/** An open one by a, to answer. */
async function open() {
  const path = `${crew}/proposals/a_${++made}`
  await given(create(path, proposal('a')))
  return path
}
const answer = (path, f, ...keys) => change(path, f, keys)
const accepting = (uid, more, when = now) => [{ acceptances: { [uid]: when }, ...more }, `acceptances.${uid}`, ...Object.keys(more ?? {})]
await check('accepting', true, 'b', answer(await open(), ...accepting('b')))
await check('accepting as the last one', true, 'b', answer(await open(), ...accepting('b', agreed())))
await check('accepting for somebody else', false, 'b', answer(await open(), ...accepting('maker')))
await check('agreed without accepting', false, 'b', answer(await open(), agreed(), 'outcome', 'closedAt', 'effectiveFrom'))
await check('agreed by the proposer alone', false, 'a', answer(await open(), agreed(), 'outcome', 'closedAt', 'effectiveFrom'))
await check('agreed long ago', false, 'b', answer(await open(), ...accepting('b', agreed(at(-20)))))
await check('agreed, starting before', false, 'b', answer(await open(), ...accepting('b', agreed(now, at(-3)))))
await check('agreed, starting in a month', false, 'b', answer(await open(), ...accepting('b', agreed(now, at(30)))))
await check('accepted long ago', false, 'b', answer(await open(), ...accepting('b', undefined, at(-20))))
await check('accepted, a time as text', false, 'b', answer(await open(), ...accepting('b', undefined, 'x')))
await check('accepted, and closed but open', false, 'b', answer(await open(), ...accepting('b', { closedAt: now })))
await check('accepted, with another text', false, 'b', answer(await open(), ...accepting('b', { text: 'x' })))
await check('saying no', true, 'b', answer(await open(), { outcome: 'declined', declinedBy: 'b', closedAt: now }, 'outcome', 'declinedBy', 'closedAt'))
await check('saying no for somebody else', false, 'b', answer(await open(), { outcome: 'declined', declinedBy: 'a', closedAt: now }, 'outcome', 'declinedBy', 'closedAt'))
const replaced = { outcome: 'superseded', closedAt: now }
await check('a newer one in its place', true, 'b', propose('b'), answer(await open(), replaced, 'outcome', 'closedAt'))
await check('somebody outside', false, 'out', answer(await open(), ...accepting('out')))

await check('signing', true, 'b', signature('b'))
for (const [name, more] of Object.entries({
  'long ago': { signedAt: at(-30), effectiveFrom: at(-25) }, 'far ahead': { signedAt: at(5), effectiveFrom: at(9) }, 'in at once': { effectiveFrom: at(-1) },
  'in after a month': { effectiveFrom: at(30) }, 'a time as text': { signedAt: 'x' }, 'too many strokes': { strokes: long(8193, 1) },
  'strokes as text': { strokes: 'x' }, 'a version as text': { schemaVersion: 'x' }, 'an unknown field': { extra: 1 },
})) await check(`signing, ${name}`, false, 'maker', signature('maker', more))

// ---- Every other document: as the app sends it, then with one thing wrong at a time
const summary = {
  memberId: 'a', occurrenceId: 'c1|2026', classId: 'c1', classLabel: 'BIO 201', scheduledStart: at(-1), scheduledEnd: at(-0.95),
  minutesPresent: 50, status: 'verified', isTest: false, isCancelled: false, schemaVersion: 1 }
const klass = { posterId: 'a', sessionId: 's', classId: 'c1', classLabel: 'BIO 201', scheduledStart: at(1), scheduledEnd: at(1.05), postedAt: now, schemaVersion: 1 }
const photo = { memberId: 'a', jpeg: long(60_000, 1), takenAt: at(-3), schemaVersion: 1, sessionId: 's', classId: 'c1', selfie: long(20_000, 1) }
const item = `photo:b_${run}`
const badTimes = { 'x': 'x', 'far ahead': at(3) }
const badVersions = { 'text': '1', 'zero': 0, 'huge': 1e6 }
const classTimes = { scheduledStart: { text: 'x', 'in two years': at(800) }, scheduledEnd: { text: 'x', 'before the start': at(-9), 'a year later': at(360) } }
const documents = {
  summaries: { doc: summary, server: ['updatedAt'], more: { photoId: 'a_1', resolutionNote: 'ok', hasClassPhoto: true, notOn: true }, bad: {
    occurrenceId: { long: big(201), number: 5 }, classId: { long: big(201), number: 5 }, classLabel: { long: big(101), number: 5 }, ...classTimes,
    minutesPresent: { text: '5', negative: -1, huge: 1441 }, status: { unknown: 'x' }, isTest: { text: 'x' }, isCancelled: { number: 1 },
    photoId: { long: big(201), number: 5 }, resolutionNote: { long: big(501), number: 5 }, hasClassPhoto: { text: 'x' }, notOn: { text: 'x' },
    schemaVersion: badVersions, extra: { field: 1 } } },
  photos: { doc: photo, server: ['createdAt'], bad: {
    jpeg: { text: 'x', empty: long(0), large: long(150_001, 1) }, selfie: { text: 'x', large: long(40_001, 1) }, takenAt: badTimes,
    sessionId: { long: big(201), number: 5 }, classId: { long: big(201), number: 5 }, schemaVersion: badVersions, extra: { field: 1 } } },
  reactions: { id: `a_${'0'.repeat(64)}`, doc: { itemId: item, memberId: 'a', emoji: '🔥', createdAt: now, schemaVersion: 1 }, bad: {
    itemId: { long: big(401), number: 5 }, emoji: { long: big(65), empty: '', number: 5 }, createdAt: badTimes, schemaVersion: badVersions, extra: { field: 1 } } },
  comments: { id: `a_${item}`, doc: { itemId: item, authorId: 'a', text: 'hi', createdAt: now, reports: {}, schemaVersion: 1 }, bad: {
    text: { long: big(641), empty: '', number: 5 }, createdAt: badTimes, reports: { filled: { a: now }, text: 'x' }, replyTo: { number: 5 },
    schemaVersion: badVersions, extra: { field: 1 } } },
  cancellations: { doc: klass, more: { note: 'No prof' }, bad: {
    sessionId: { long: big(201), number: 5 }, classId: { long: big(201), number: 5 }, classLabel: { long: big(101), number: 5 }, ...classTimes,
    postedAt: badTimes, note: { long: big(641), number: 5 }, schemaVersion: badVersions, extra: { field: 1 } } },
}
for (const [name, { id: fixed, doc, server = [], more = {}, bad }] of Object.entries(documents)) {
  const write = (f, docID = fixed ?? `a_${++made}`) => {
    const w = create(`${crew}/${name}/${docID}`, f)
    return server.length ? stamped(w, ...server) : w
  }
  for (const [key, values] of Object.entries(bad)) {
    for (const [what, v] of Object.entries(values)) await check(`${name}: ${key}, ${what}`, false, 'a', write({ ...doc, [key]: v }))
  }
  for (const key of server) {
    for (const v of ['x', at(-30), now]) await check(`${name}: ${key} of its own`, false, 'a', ownTime(write(doc), key, v))
  }
  await check(`${name}: an id without end`, false, 'a', write(doc, `a_${big(500)}`))
  await check(`${name}: as the app sends it`, true, 'a', write({ ...doc, ...more }))
  if (!fixed) await check(`${name}: with nothing extra`, true, 'a', write(doc))
}
const again = { ...summary, minutesPresent: 60 }
await given(create(`${crew}/summaries/a_again`, { ...summary, updatedAt: at(-5) }))
await check('a class sent again', true, 'a', stamped({ update: { name: `${docs}/${crew}/summaries/a_again`, fields: fields(again) } }, 'updatedAt'))

// The post of a photo, sent with it.
const posting = more => {
  const path = `a_${++made}`
  return [stamped(create(`${crew}/photos/${path}`, photo), 'createdAt'),
    create(`${crew}/feed/${path}`, { authorId: 'a', type: 'photo', photoId: path, createdAt: at(-3), schemaVersion: 1, sessionId: 's', caption: 'hi', ...more })]
}
await check('a photo post', true, 'a', ...posting())
for (const [name, more] of Object.entries({
  'a long caption': { caption: big(641) }, 'a caption as number': { caption: 5 }, 'far ahead': { createdAt: at(3) }, 'a time as text': { createdAt: 'x' },
  'a long class': { sessionId: big(201) }, 'a version as text': { schemaVersion: 'x' }, 'an unknown field': { extra: 1 },
})) await check(`a photo post, ${name}`, false, 'a', ...posting(more))

// ---- What others add, and changes
const comment = `${crew}/comments/a_${item}`
await check('an edit', true, 'a', change(comment, { text: 'hey', editedAt: now }))
await check('an edit, far ahead', false, 'a', change(comment, { text: 'hey', editedAt: at(3) }))
await check('a report', true, 'b', change(comment, { reports: { b: now } }, ['reports.b']))
await check('a report as text', false, 'maker', change(comment, { reports: { maker: 'x' } }, ['reports.maker']))
await check('a report for somebody else', false, 'maker', change(comment, { reports: { late: now } }, ['reports.late']))
await check('deleted, a time as text', false, 'a', change(comment, { deletedAt: 'x' }))
await check('deleted', true, 'a', change(comment, { deletedAt: now }))
const free = `${crew}/cancellations/a_free`
await given(create(free, klass))
const challenge = (more = {}, vote = {}) =>
  change(free, { challenge: { challengerId: 'b', challengedAt: now, reason: 'It was on', ...more }, votes: { b: { keep: false, at: now, ...vote } } })
for (const [name, write] of Object.entries({
  'as text': change(free, { challenge: 'x', votes: { b: { keep: false, at: now } } }), 'a long reason': challenge({ reason: big(641) }),
  'far ahead': challenge({ challengedAt: at(3) }), 'an unknown field': challenge({ extra: 1 }), 'a vote far ahead': challenge({}, { at: at(3) }),
  'a vote with more in it': challenge({}, { extra: 1 }),
})) await check(`a challenge, ${name}`, false, 'b', write)
await check('a challenge', true, 'b', challenge())
await check('a vote', true, 'maker', change(free, { votes: { maker: { keep: true, at: now } } }, ['votes.maker']))
await check('a vote as text', false, 'maker', change(free, { votes: { maker: { keep: 'x', at: now } } }, ['votes.maker']))

finish()
