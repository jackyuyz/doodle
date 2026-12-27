import assert from 'node:assert/strict'
import { once } from 'node:events'
import { mkdtempSync, readFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { randomUUID } from 'node:crypto'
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
