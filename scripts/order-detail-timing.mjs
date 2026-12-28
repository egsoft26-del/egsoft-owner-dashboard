// قياس فتح تفاصيل الأوردر الملغي: قبل وبعد.
// التشغيل: npm run timing:order-detail
//
// بيقيس حاجتين:
//   1) الشاشة: أول رسم للورقة (React render) — قبل: مفيش غير السبينر، بعد: القيمة
//      والسبب ظاهرين. الرقم بيتقاس بالمللي ثانية على نفس المكوّن الحقيقي.
//   2) البيانات: امتى الرد بيوصل من الجهاز — محاكاة بساعة وهمية للكود القديم
//      (نايم ثانيتين قبل أول سؤال، وبيسأل كل ثانيتين) وللجديد (أول سؤال فورًا).

import { execFileSync } from 'node:child_process'
import { mkdirSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { build } from 'esbuild'
import { pollOrderDetail, pollDelay } from '../src/lib/orderDetailCore.ts'

const ROOT = new URL('..', import.meta.url).pathname
const TMP = join(ROOT, 'src', 'components')
const STUB_PATH = join(ROOT, 'src', 'lib', '.timing-orderDetail.ts')

const RECORD = {
  id: 'r1',
  kind: 'cancel',
  reference: 'INV-1042',
  amount: 110,
  reason: 'العميل غيّر رأيه',
  by: 'منى',
  at: '2026-12-28T18:25:00+02:00',
  branchId: 'b1',
  date: '2026-12-28'
}

const STUB = `
export const canLoadOrderDetail = () => true
export const peekOrderDetail = () => null
export const loadOrderDetail = () => new Promise(() => {})
export const clearOrderDetailCache = () => {}
`

const ENTRY = `
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { OrderDetailSheet } from './.timing-sheet'

export const render = (record) =>
  renderToStaticMarkup(createElement(OrderDetailSheet, {
    record,
    branchName: 'فرع المنصورة',
    currency: 'EGP',
    onClose: () => {}
  }))
`

/** بيبني مكوّن واحد (القديم أو الجديد) ويعرضه بمصدر بيانات واقف: الجهاز مش بيرد. */
async function loadSheet(sheetSource) {
  mkdirSync(TMP, { recursive: true })
  writeFileSync(STUB_PATH, STUB)
  writeFileSync(join(TMP, '.timing-sheet.tsx'), sheetSource)
  writeFileSync(join(TMP, '.timing-entry.tsx'), ENTRY)
  const stubPath = STUB_PATH
  const out = join(TMP, '.timing-bundle.mjs')
  await build({
    entryPoints: [join(TMP, '.timing-entry.tsx')],
    outfile: out,
    bundle: true,
    format: 'esm',
    platform: 'node',
    jsx: 'automatic',
    external: ['react', 'react-dom', 'react-dom/server'],
    absWorkingDir: ROOT,
    nodePaths: [join(ROOT, 'node_modules')],
    logLevel: 'error',
    plugins: [
      {
        name: 'stub-order-detail',
        setup(buildApi) {
          buildApi.onResolve({ filter: /(^|\/)orderDetail$/ }, () => ({ path: stubPath }))
        }
      }
    ]
  })
  return import(pathToFileURL(out).href + '?v=' + Date.now())
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b)
  const mid = Math.floor(sorted.length / 2)
  return sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
}

function timeRender(render, runs = 80) {
  for (let index = 0; index < 10; index += 1) render(RECORD)
  const samples = []
  let html = ''
  for (let index = 0; index < runs; index += 1) {
    const started = process.hrtime.bigint()
    html = render(RECORD)
    samples.push(Number(process.hrtime.bigint() - started) / 1e6)
  }
  return { ms: median(samples), html }
}

// الكود القديم من آخر كوميت على main: نايم ثانيتين قبل أول سؤال، وبيسأل كل ثانيتين.
async function oldDeviceWait(answerAtMs, timeoutMs = 25000) {
  let t = 0
  let asked = 0
  const deadline = timeoutMs
  const call = async (name) => {
    asked += 1
    if (name === 'request_order_detail') return { ok: true, request_id: 'req' }
    return t >= answerAtMs ? { ok: true, status: 'answered', detail: {} } : { ok: true, status: 'pending' }
  }
  await call('request_order_detail')
  while (t < deadline) {
    t += 2000
    if (t >= deadline) break
    const result = await call('order_detail_result')
    if (result.status === 'answered') return { at: t, asked }
  }
  return { at: null, asked }
}

async function newDeviceWait(answerAtMs, timeoutMs = 30000) {
  let t = 0
  const deps = {
    now: () => t,
    sleep: (ms) => {
      t += ms
      return Promise.resolve()
    },
    call: async (name) => {
      if (name === 'request_order_detail') return { ok: true, request_id: 'req' }
      return t >= answerAtMs ? { ok: true, status: 'answered', detail: {} } : { ok: true, status: 'pending' }
    }
  }
  // نفس الكود اللي بيشتغل في الشاشة، بس بمحاكاة رد الجهاز
  const detail = { found: true, order: { id: 'x' } }
  deps.call = async (name) => {
    if (name === 'request_order_detail') return { ok: true, request_id: 'req' }
    return t >= answerAtMs ? { ok: true, status: 'answered', detail } : { ok: true, status: 'pending' }
  }
  const result = await pollOrderDetail(deps, { branchId: 'b1', invoiceRef: 'INV-1042', businessDate: '2026-12-28' }, { timeoutMs })
  return { at: result.state === 'ready' ? t : null, result: result.state }
}

const oldSource = execFileSync('git', ['show', 'HEAD:src/components/OrderDetailSheet.tsx'], {
  cwd: ROOT,
  encoding: 'utf8'
})
const newSource = execFileSync('cat', [join(ROOT, 'src/components/OrderDetailSheet.tsx')], { encoding: 'utf8' })

const oldSheet = await loadSheet(oldSource)
const newSheet = await loadSheet(newSource)
const oldPaint = timeRender(oldSheet.render)
const newPaint = timeRender(newSheet.render)

for (const file of ['.timing-sheet.tsx', '.timing-entry.tsx', '.timing-bundle.mjs']) rmSync(join(TMP, file), { force: true })
rmSync(STUB_PATH, { force: true })

const has = (html, needle) => html.includes(needle)
const scenarios = [
  ['الجهاز رد على طول (0.5 ث)', 500],
  ['الجهاز رد بعد 3 ثواني', 3000],
  ['الجهاز رد بعد 5 ثواني', 5000],
  ['الجهاز رد بعد 12 ثانية', 12000],
  ['الجهاز ما ردّش خالص', Infinity]
]

const rows = []
for (const [label, answerAt] of scenarios) {
  const before = await oldDeviceWait(answerAt)
  const after = await newDeviceWait(answerAt)
  rows.push({ label, before, after })
}

const fmt = (value) => (value === null ? '—' : value >= 1000 ? (value / 1000).toFixed(1) + ' ث' : Math.round(value) + 'ms')

console.log('\n=== الشاشة: أول رسم للورقة (الجهاز مش بيرد) ===')
console.log(`قبل: ${fmt(oldPaint.ms)} — اللي ظاهر: ${has(oldPaint.html, 'بنجيب تفاصيل الأوردر') ? 'سبينر وبس' : '؟'}`)
console.log(`      فيه القيمة؟ ${has(oldPaint.html, '110') ? 'أيوه' : 'لأ'} · فيه السبب؟ ${has(oldPaint.html, 'العميل غيّر رأيه') ? 'أيوه' : 'لأ'}`)
console.log(`بعد: ${fmt(newPaint.ms)} — فيه القيمة؟ ${has(newPaint.html, '110') ? 'أيوه' : 'لأ'} · فيه السبب؟ ${has(newPaint.html, 'العميل غيّر رأيه') ? 'أيوه' : 'لأ'}`)
console.log(`      فيه هيكل مكان الأصناف؟ ${has(newPaint.html, 'od-skel-line') ? 'أيوه' : 'لأ'}`)

console.log('\n=== البيانات: امتى التفاصيل الكاملة بتوصل ===')
console.log('الحالة'.padEnd(28), 'قبل'.padEnd(12), 'بعد')
for (const { label, before, after } of rows) {
  console.log(label.padEnd(28), fmt(before.at).padEnd(12), fmt(after.at))
}
console.log('\nأول سؤال: قبل بعد 2000ms (نايم قبل ما يسأل)، بعد: فورًا.')
console.log('أول ٦ سؤالات: قبل 12000ms، بعد', pollDelay(0) + pollDelay(1) + pollDelay(2) + pollDelay(3) + pollDelay(4) + pollDelay(5) + 'ms')
