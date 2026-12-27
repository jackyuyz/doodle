// Synthetic clock probes on the private test LAN. No notebook traffic on this port.
import dgram from 'node:dgram'
const host = process.env.DOODLE_HOST
if (!/^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(host)) throw Error('Set a private IPv4 address')
const socket = dgram.createSocket('udp4')
socket.on('message', (packet, peer) => {
  if (packet.length !== 16 || packet.readUInt32BE(0) !== 0x5030434c) return
  packet.writeDoubleLE(Date.now(), 8)
  socket.send(packet, peer.port, peer.address)
})
socket.bind(18791, host)
