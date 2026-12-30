import assert from 'node:assert/strict'
import { once } from 'node:events'
import { copyFileSync, existsSync, mkdtempSync, readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { randomUUID } from 'node:crypto'
import { DatabaseSync } from 'node:sqlite'
import test from 'node:test'
import { WebSocket } from 'ws'
import { backupRelay, restoreRelay, verifyBackup } from './archive.ts'
import { createRelay } from './server.ts'

test('auth, fan-out, duplicate retry, restart and ordered replay', { timeout: 15000 }, async t => {
  const dir = mkdtempSync(join(tmpdir(), 'doodle-relay-'))
  const host = '127.0.0.1'
  let relay = createRelay(dir, host, 0)
  t.after(() => relay.close())
  const connect = (token = relay.pair(host).split('|')[3]) => {
    const addr = relay.server.address()
    assert(addr && typeof addr !== 'string')
    return new WebSocket('wss://' + host + ':' + addr.port + '/sync', {
      ca: readFileSync(join(dir, 'tls.cert')),
      headers: { Authorization: 'Bearer ' + token },
    })
  }
  const read = async (socket: WebSocket) => JSON.parse((await once(socket, 'message'))[0].toString())
  const hello = async (socket: WebSocket, seq: number) => {
    await once(socket, 'open')
    socket.send(JSON.stringify({ kind: 'hello', seq }))
    return read(socket)
  }
  await once(relay.listen(), 'listening')
  await assert.rejects(once(connect('wrong'), 'open'))
  const a = connect()
  assert.equal((await hello(a, 0)).kind, 'ready')
  const b = connect()
  assert.equal((await hello(b, 0)).kind, 'ready')
  const op = { kind: 'push', operation: randomUUID(), payload: 'YWJj' }
  const both = Promise.all([read(a), read(b)])
  a.send(JSON.stringify(op))
  const [ack, remote] = await both
  assert.deepEqual(ack, remote)
  assert.equal(ack.seq, 1)
  a.send(JSON.stringify(op))
  assert.deepEqual(await read(a), ack)
  relay.close()
  relay = createRelay(dir, host, 0)
  await once(relay.listen(), 'listening')
  const c = connect()
  assert.deepEqual(await hello(c, 0), ack)
  const d = connect()
  assert.deepEqual(await hello(d, 1), { kind: 'ready', seq: 1 })
})

test('upgrade preserves the original shared page when new journals are created', { timeout: 15000 }, async t => {
  const dir = mkdtempSync(join(tmpdir(), 'doodle-upgrade-'))
  const host = '127.0.0.1'
  const original = mkdtempSync(join(tmpdir(), 'doodle-identity-'))
  createRelay(original, host, 0).close()
  for (const name of ['tls.key', 'tls.cert', 'token']) copyFileSync(join(original, name), join(dir, name))
  const file = join(dir, 'relay.sqlite')
  const legacy = new DatabaseSync(file)
  legacy.exec('CREATE TABLE changes (seq INTEGER PRIMARY KEY, operation TEXT UNIQUE NOT NULL, payload TEXT NOT NULL)')
  const operation = randomUUID()
  legacy.prepare('INSERT INTO changes VALUES (1, ?, ?)').run(operation, 'YWJj')
  legacy.close()

  const relay = createRelay(dir, host, 0)
  t.after(() => relay.close())
  await once(relay.listen(), 'listening')
  const addr = relay.server.address()
  assert(addr && typeof addr !== 'string')
  const hello = async (path: string) => {
    const socket = new WebSocket(`wss://${host}:${addr.port}${path}`, {
      ca: readFileSync(join(dir, 'tls.cert')),
      headers: { Authorization: 'Bearer ' + relay.pair(host).split('|')[3] },
    })
    await once(socket, 'open')
    socket.send(JSON.stringify({ kind: 'hello', seq: 0 }))
    return JSON.parse((await once(socket, 'message'))[0].toString())
  }
  assert.deepEqual(await hello('/sync/' + randomUUID()), { kind: 'ready', seq: 0 })
  assert.deepEqual(await hello('/sync'), { kind: 'change', seq: 1, operation, payload: 'YWJj' })
})

test('each page has its own replay cursor, acknowledgments and history', { timeout: 15000 }, async t => {
  const dir = mkdtempSync(join(tmpdir(), 'doodle-pages-'))
  const host = '127.0.0.1'
  const relay = createRelay(dir, host, 0)
  t.after(() => relay.close())
  const addr = relay.listen()
  await once(addr, 'listening')
  const info = addr.address()
  assert(info && typeof info !== 'string')
  const connect = (suffix: string) => new WebSocket(`wss://${host}:${info.port}/sync${suffix}`, {
    ca: readFileSync(join(dir, 'tls.cert')),
    headers: { Authorization: 'Bearer ' + relay.pair(host).split('|')[3] }
  })
  const read = async (socket: WebSocket) => JSON.parse((await once(socket, 'message'))[0].toString())
  const joinPage = async (suffix: string) => {
    const client = connect(suffix)
    await once(client, 'open')
    client.send(JSON.stringify({ kind: 'hello', seq: 0 }))
    return client
  }
  await assert.rejects(once(connect('/arbitrary'), 'open'))
  const a = '/' + randomUUID(), b = '/' + randomUUID()
  const op = randomUUID()
  for (const suffix of [a, b, '']) {
    const socket = await joinPage(suffix)
    assert.deepEqual(await read(socket), { kind: 'ready', seq: 0 })
    const payload = Buffer.from('test' + suffix).toString('base64')
    socket.send(JSON.stringify({ kind: 'push', operation: op, payload }))
    const ack = await read(socket)
    assert.deepEqual(ack, { kind: 'change', seq: 1, operation: op, payload })
    const probe = async (seq: number, operation: string) => {
      const check = connect(suffix)
      await once(check, 'open')
      check.send(JSON.stringify({ kind: 'check', seq, operation }))
      return read(check)
    }
    assert.deepEqual(await probe(1, op), { kind: 'verified', seq: 1 })
    assert.deepEqual(await probe(1, randomUUID()), { kind: 'historyMismatch', seq: 1 })
    assert.deepEqual(await probe(2, op), { kind: 'historyMismatch', seq: 1 })
    const replay = await joinPage(suffix.toUpperCase())
    assert.deepEqual(await read(replay), ack)
  }
})

test('live backup, verified restore into a fresh directory and replay with the original pairing', async t => {
  const root = mkdtempSync(join(tmpdir(), 'doodle-archives-'))
  const dir = join(root, 'service')
  const host = '127.0.0.1'
  const relay = createRelay(dir, host, 0)
  const pairing = relay.pair(host)
  const channel = randomUUID(), op = randomUUID()
  const db = new DatabaseSync(join(dir, 'relay.sqlite'))
  try {
    db.prepare('INSERT INTO changes VALUES (1, ?, ?)').run(randomUUID(), 'YWJj')
    db.prepare('INSERT INTO document_changes VALUES (?, 1, ?, ?)').run(channel, op, 'ZGVm')
    const snapshot = await backupRelay(dir, root)
    db.prepare('INSERT INTO changes VALUES (2, ?, ?)').run(randomUUID(), 'Z2hp')
    assert.deepEqual(readdirSync(snapshot).sort(), ['manifest.json', 'relay.sqlite'])
    const manifest = await verifyBackup(snapshot)
    assert.equal(manifest.entries, 2)
    assert.equal(manifest.channels, 2)
    assert.throws(() => createRelay(snapshot, host, 0), /Incomplete/)
    await assert.rejects(restoreRelay(snapshot, dir, dir), /EEXIST/)
    const wrong = join(root, 'unrelated')
    createRelay(wrong, host, 0).close()
    const target = join(root, 'recovered')
    await assert.rejects(restoreRelay(snapshot, wrong, target), /Wrong relay identity/)
    assert(!existsSync(target))
    await restoreRelay(snapshot, dir, target)
    const restored = createRelay(target, host, 0)
    t.after(() => restored.close())
    assert(restored.pair(host) === pairing)
    await once(restored.listen(), 'listening')
    const address = restored.server.address()
    assert(address && typeof address !== 'string')
    const socket = new WebSocket('wss://' + host + ':' + address.port + '/sync/' + channel, {
      ca: readFileSync(join(dir, 'tls.cert')),
      headers: { Authorization: 'Bearer ' + pairing.split('|')[3] },
    })
    await once(socket, 'open')
    socket.send(JSON.stringify({ kind: 'hello', seq: 0 }))
    const message = JSON.parse((await once(socket, 'message'))[0].toString())
    assert.deepEqual(message, { kind: 'change', seq: 1, operation: op, payload: 'ZGVm' })
    writeFileSync(join(snapshot, 'relay.sqlite'), 'corrupted')
    await assert.rejects(restoreRelay(snapshot, dir, join(root, 'damaged')), /changed snapshot/)
    assert(!existsSync(join(root, 'damaged')))
    db.prepare('INSERT INTO document_changes VALUES (?, 3, ?, ?)').run(channel, randomUUID(), 'Z2hp')
    await assert.rejects(backupRelay(dir, root), /Incomplete relay history/)
  } finally {
    db.close()
    relay.close()
  }
})

test('partial relay state must never silently create replacement credentials', () => {
  const dir = mkdtempSync(join(tmpdir(), 'doodle-incomplete-'))
  writeFileSync(join(dir, 'relay.sqlite'), 'existing')
  assert.throws(() => createRelay(dir, '127.0.0.1', 0), /Incomplete/)
  assert.deepEqual(readdirSync(dir), ['relay.sqlite'])
})
