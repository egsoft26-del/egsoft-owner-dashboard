import { createClient } from '@supabase/supabase-js'
import { readFileSync } from 'node:fs'
const cfg = JSON.parse(readFileSync('/tmp/live-config.json', 'utf8'))
const supabase = createClient(cfg.supabaseUrl, cfg.supabasePublishableKey, { realtime: { params: { eventsPerSecond: 20 } } })
const channelName = 'egsoft-latency-probe-' + Math.random().toString(36).slice(2, 8)
const channel = supabase.channel(channelName, { config: { broadcast: { self: false } } })
const samples = []
let sentAt = 0
const done = new Promise(resolve => {
  channel.on('broadcast', { event: 'order' }, () => {
    if (sentAt) samples.push(Date.now() - sentAt)
    if (samples.length >= 3) resolve()
  })
  channel.subscribe(async status => {
    if (status !== 'SUBSCRIBED') return
    for (let i = 0; i < 3; i++) {
      await new Promise(r => setTimeout(r, 400))
      sentAt = Date.now()
      await channel.send({ type: 'broadcast', event: 'order', payload: { probe: i } })
    }
  })
})
const timeout = new Promise(r => setTimeout(() => r('timeout'), 15000))
await Promise.race([done, timeout])
console.log(JSON.stringify({ samples, note: samples.length ? 'round trip on the same realtime channel path the app uses' : 'no echo received' }))
await supabase.removeChannel(channel)
process.exit(0)
