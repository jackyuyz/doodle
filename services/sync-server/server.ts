import { randomBytes, timingSafeEqual, X509Certificate } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { DatabaseSync } from 'node:sqlite'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:https'
import { homedir } from 'node:os'
import { join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { WebSocketServer, WebSocket } from 'ws'

const maxFrame = 8 * 1024 * 1024

// One durable room per directory. The server never interprets a user's ink.
export function createRelay(dir: string, host: string, port: number) {
  mkdirSync(dir, { recursive: true, mode: 0o700 })
  const path = (file: string) => join(dir, file)
  if (!existsSync(path('tls.key')) && !existsSync(path('tls.cert'))) {
    execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:3072', '-nodes',
      '-keyout', path('tls.key'), '-out', path('tls.cert'), '-days', '365',
      '-subj', '/CN=localhost', '-addext', 'subjectAltName=DNS:localhost,IP:127.0.0.1'], { stdio: 'ignore' })
  }
  if (!existsSync(path('token'))) {
    writeFileSync(path('token'), randomBytes(32).toString('hex'), { mode: 0o600, flag: 'wx' })
  }
  const token = readFileSync(path('token'), 'utf8')
  if (!/^[a-f0-9]{64}$/.test(token)) throw Error('Invalid relay token file')
  const auth = Buffer.from('Bearer ' + token)
  const cert = readFileSync(path('tls.cert'))
  const pin = new X509Certificate(cert).fingerprint256.replaceAll(':', '').toLowerCase()
  const pair = (address: string, servicePort = port) => [address, servicePort, pin, token].join('|')
  const db = new DatabaseSync(path('relay.sqlite'))
  db.exec(`PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;
    CREATE TABLE IF NOT EXISTS changes (
      seq INTEGER PRIMARY KEY, operation TEXT UNIQUE NOT NULL, payload TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS document_changes (
      channel TEXT NOT NULL, seq INTEGER NOT NULL, operation TEXT NOT NULL, payload TEXT NOT NULL,
      PRIMARY KEY(channel, seq), UNIQUE(channel, operation)
    )`)
  const channelAppend = db.prepare('INSERT INTO document_changes(channel,seq,operation,payload) VALUES (?,?,?,?)')
  const channelLookup = db.prepare('SELECT seq,operation,payload FROM document_changes WHERE channel=? AND operation=?')
  const channelLatest = db.prepare('SELECT coalesce(max(seq),0) AS seq FROM document_changes WHERE channel=?')
  const channelHistory = db.prepare('SELECT seq,operation,payload FROM document_changes WHERE channel=? AND seq>? ORDER BY seq LIMIT 1')
  const append = db.prepare('INSERT INTO changes(operation,payload) VALUES (?,?)')
  const lookup = db.prepare('SELECT * FROM changes WHERE operation=?')
  const latest = db.prepare('SELECT coalesce(max(seq),0) AS seq FROM changes')
  const history = db.prepare('SELECT * FROM changes WHERE seq>? ORDER BY seq LIMIT 1')
  const server = createServer({ cert, key: readFileSync(path('tls.key')), minVersion: 'TLSv1.2' },
    (_, res) => res.writeHead(404).end())
  const ws = new WebSocketServer({ noServer: true, maxPayload: maxFrame, perMessageDeflate: false })
  server.on('upgrade', (req, socket, head) => {
    const supplied = Buffer.from(req.headers.authorization ?? '')
    if (!/^\/sync(?:\/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})?$/i.test(req.url ?? '') || req.headers.origin || supplied.length !== auth.length
        || !timingSafeEqual(supplied, auth) || ws.clients.size >= 16) {
      socket.destroy()
      return
    }
    ws.handleUpgrade(req, socket, head, client => ws.emit('connection', client, req))
  })
  // Bound the replay queue per connection. A client's cursor is advanced on
  // disk by the client only after its SQLite transaction succeeds.
  const pump = new Map<WebSocket, (source: string) => void>()
  ws.on('connection', (client, request) => {
    const channel = request.url!.slice(6).toLowerCase()
    const lastSequence = () => Number((channel ? channelLatest.get(channel) : latest.get())!.seq)
    const status = () => {
      if (process.env.DOODLE_STATS) console.log('Connected streams', ws.clients.size)
    }
    status()
    let cursor = -1
    let ready = false
    let sending = false
    function sendMissing() {
      if (cursor < 0 || sending || client.readyState !== WebSocket.OPEN) return
      const rows = channel ? channelHistory.all(channel, cursor) : history.all(cursor)
      if (!rows.length) {
        if (!ready) client.send(JSON.stringify({ kind: 'ready', seq: cursor }))
        ready = true
        return
      }
      sending = true
      const row = rows[0]
      client.send(JSON.stringify({ kind: 'change', ...row }), err => {
        if (err) return client.terminate()
        cursor = Number(row.seq)
        sending = false
        sendMissing()
      })
    }
    pump.set(client, source => { if (source === channel) sendMissing() })
    client.on('error', () => client.terminate())
    client.on('close', () => { pump.delete(client); status() })
    client.on('message', (data, binary) => {
      try {
        if (binary) throw Error()
        const m = JSON.parse(data.toString())
        if (cursor < 0 && m.kind === 'hello' && Number.isSafeInteger(m.seq)
            && m.seq >= 0 && m.seq <= lastSequence()) {
          cursor = m.seq
          sendMissing()
          return
        }
        if (!ready || m.kind !== 'push' || typeof m.operation !== 'string'
            || !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(m.operation)
            || typeof m.payload !== 'string' || !m.payload.length || m.payload.length > maxFrame - 512
            || Buffer.from(m.payload, 'base64').toString('base64') !== m.payload) throw Error()
        const existing = channel ? channelLookup.get(channel, m.operation) : lookup.get(m.operation)
        if (existing) {
          if (existing.payload !== m.payload) throw Error()
          if (Number(existing.seq) <= cursor) client.send(JSON.stringify({ kind: 'change', ...existing }))
          return
        }
        const sequence = lastSequence() + 1
        if (channel) channelAppend.run(channel, sequence, m.operation, m.payload)
        else append.run(m.operation, m.payload)
        if (process.env.DOODLE_STATS) console.log('Change', sequence, 'bytes', Buffer.byteLength(m.payload, 'base64'))
        for (const wake of pump.values()) wake(channel)
      } catch { client.close(1008, 'Invalid request') }
    })
  })
  return {
    server, pair, listen: () => server.listen(port, host),
    close: () => {
      for (const peer of ws.clients) peer.terminate()
      ws.close()
      server.close()
      db.close()
    },
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === resolve(process.argv[1])) {
  process.umask(0o077)
  const dir = process.env.DOODLE_HOME || join(homedir(), 'Library/Application Support/DoodleSync')
  const host = process.env.DOODLE_HOST || '127.0.0.1'
  const port = Number(process.env.DOODLE_PORT || 8787)
  const relay = createRelay(dir, host, port)
  const address = process.env.DOODLE_ADDRESS || host
  const file = join(dir, 'Doodle.doodlepair')
  relay.listen().on('listening', () => {
    writeFileSync(file, relay.pair(address), { mode: 0o600 })
    console.log('Doodle relay listening on', host, port, '· private pairing file', file)
  })
  process.once('SIGTERM', relay.close)
  process.once('SIGINT', relay.close)
}
