import assert from 'node:assert/strict'
import { once } from 'node:events'
import { mkdtempSync, readFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { randomUUID } from 'node:crypto'
import { DatabaseSync } from 'node:sqlite'
import test from 'node:test'
import { WebSocket } from 'ws'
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
    const replay = await joinPage(suffix.toUpperCase())
    assert.deepEqual(await read(replay), ack)
  }
})
