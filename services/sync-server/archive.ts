import { createHash } from 'node:crypto'
import { chmodSync, constants, copyFileSync, createReadStream, existsSync, mkdirSync, mkdtempSync,
  readFileSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { fileURLToPath } from 'node:url'
import { readIdentity } from './server.ts'

const filename = 'relay.sqlite'

async function digest(file: string) {
  const hash = createHash('sha256')
  for await (const chunk of createReadStream(file)) hash.update(chunk)
  return hash.digest('hex')
}

function inspect(file: string) {
  const db = new DatabaseSync(file, { readOnly: true })
  try {
    if (db.prepare('PRAGMA quick_check').get()?.quick_check !== 'ok') throw Error('Damaged database')
    const legacy = db.prepare('SELECT count(*) AS n, min(seq) AS first, max(seq) AS last FROM changes').get()!
    const streams = db.prepare('SELECT count(*) AS n, min(seq) AS first, max(seq) AS last FROM document_changes GROUP BY channel')
    let entries = 0, channels = 0
    function count(row: typeof legacy) {
      if (row.first !== 1 || row.last !== row.n) throw Error('Incomplete relay history')
      entries += Number(row.n)
      channels++
    }
    if (legacy.n) count(legacy)
    for (const row of streams.iterate()) count(row)
    return { entries, channels }
  } finally { db.close() }
}

// VACUUM INTO reads a consistent snapshot, including committed WAL transactions.
// Keep credentials out of the archive. The manifest is written last.
export async function backupRelay(source: string, parent: string) {
  const { identity } = readIdentity(source)
  const db = new DatabaseSync(join(source, filename), { readOnly: true })
  let snapshot: string
  try {
    mkdirSync(parent, { recursive: true, mode: 0o700 })
    snapshot = mkdtempSync(join(parent, 'doodle-'))
    db.prepare('VACUUM INTO ?').run(join(snapshot, filename))
  } finally { db.close() }
  const file = join(snapshot, filename)
  chmodSync(file, 0o600)
  const manifest = { version: 1, created: new Date().toISOString(), identity, ...inspect(file), sha256: await digest(file) }
  writeFileSync(join(snapshot, 'manifest.json'), JSON.stringify(manifest) + '\n', { mode: 0o600, flag: 'wx' })
  return snapshot
}

export async function verifyBackup(snapshot: string) {
  const file = join(snapshot, filename)
  const manifest = JSON.parse(readFileSync(join(snapshot, 'manifest.json'), 'utf8'))
  if (manifest.version !== 1 || !/^[0-9a-f]{64}$/.test(manifest.identity)
      || existsSync(file + '-wal') || existsSync(file + '-journal') || await digest(file) !== manifest.sha256) {
    throw Error('Invalid or changed snapshot')
  }
  const { entries, channels } = inspect(file)
  if (entries !== manifest.entries || channels !== manifest.channels) throw Error('Journal counts differ')
  return { entries, channels, identity: manifest.identity, sha256: manifest.sha256 }
}

export async function restoreRelay(snapshot: string, identityDir: string, destination: string) {
  const verified = await verifyBackup(snapshot)
  const { identity, token, cert, key } = readIdentity(identityDir)
  if (identity !== verified.identity) throw Error('Wrong relay identity')
  mkdirSync(destination, { mode: 0o700 })
  const target = join(destination, filename)
  copyFileSync(join(snapshot, filename), target, constants.COPYFILE_EXCL)
  chmodSync(target, 0o600)
  if (await digest(target) !== verified.sha256) throw Error('Restored file differs from snapshot')
  for (const [name, data] of Object.entries({ 'tls.cert': cert, 'tls.key': key, token })) {
    writeFileSync(join(destination, name), data, { mode: 0o600, flag: 'wx' })
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === resolve(process.argv[1])) {
  process.umask(0o077)
  const [action, ...args] = process.argv.slice(2)
  if (action === 'backup' && args.length === 2) {
    console.log(await backupRelay(args[0], args[1]))
  } else if (action === 'verify' && args.length === 1) {
    const { entries, channels } = await verifyBackup(args[0])
    console.log('Verified', entries, 'changes in', channels, 'journals')
  } else if (action === 'restore' && args.length === 3) {
    await restoreRelay(args[0], args[1], args[2])
    console.log('Restored to', args[2], '· relay remains stopped')
  } else {
    throw Error('Expected backup SOURCE PARENT, verify SNAPSHOT or restore SNAPSHOT IDENTITY NEW_DIRECTORY')
  }
}
