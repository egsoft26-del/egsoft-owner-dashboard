// الراوت من العنوان: العميل مايشوفش لوحة المالك أبداً، والجذر ما بيخمّنش طاولة.
// التشغيل: npm run test:route

import { test } from 'node:test'
import assert from 'node:assert/strict'
import {
  LAST_MENU_KEY,
  OWNER_HASH,
  deliveryHash,
  hashMenuOrderSlug,
  hashTableToken,
  lastMenuSlug,
  resolveRoute
} from '../src/lib/route.ts'

/** تخزين وهمي: نفس اللي المتصفح بيعمله، من غير متصفح. */
function store(entries = {}) {
  const keys = Object.keys(entries)
  return {
    length: keys.length,
    key: (i) => keys[i] ?? null,
    getItem: (k) => (k in entries ? entries[k] : null)
  }
}

const kind = (hash) => resolveRoute(hash).kind

test('الجذر بيفتح صفحة الاختيار، مش اللوجين ومش طاولة', () => {
  for (const hash of ['', '#', '#/', '#/home']) {
    assert.equal(kind(hash), 'home', `العنوان ${JSON.stringify(hash)}`)
  }
})

test('الجذر ما بيروحش لطاولة حتى لو الجهاز طلب من طاولة قبل كده', () => {
  // الطلب المحفوظ والمنيو المحفوظ مالهمش أي تأثير على الجذر
  const saved = store({
    'egsoft-table-order:9mmfq96hvq': JSON.stringify({ id: 'o1', savedAt: Date.now() }),
    [LAST_MENU_KEY]: 'nesta-menu'
  })
  assert.equal(lastMenuSlug(saved), 'nesta-menu')
  assert.deepEqual(resolveRoute(''), { kind: 'home' })
  assert.deepEqual(resolveRoute('#/'), { kind: 'home' })
})

test('رابط الطاولة بيفتح الطاولة، ورابط الدليفري بيفتح الطلب', () => {
  assert.deepEqual(resolveRoute('#/t/qy3wh8pjg4'), { kind: 'table', slug: 'qy3wh8pjg4' })
  assert.deepEqual(resolveRoute('#/menu/nesta-menu/order'), { kind: 'menu-order', slug: 'nesta-menu' })
  assert.deepEqual(resolveRoute('#/menu/nesta-menu'), { kind: 'menu', slug: 'nesta-menu' })
  assert.deepEqual(resolveRoute('#/c/abc123'), { kind: 'complaint' })
})

test('رابط الدليفري مالوش أي علاقة بالطاولات', () => {
  assert.equal(deliveryHash('nesta-menu'), '#/menu/nesta-menu/order')
  assert.equal(deliveryHash(''), '')
  const route = resolveRoute(deliveryHash('nesta-menu'))
  assert.equal(route.kind, 'menu-order')
  assert.equal(hashTableToken(deliveryHash('nesta-menu')), '')
  assert.equal(hashMenuOrderSlug(deliveryHash('nesta-menu')), 'nesta-menu')
})

test('لوحة المالك على عنوانها بس، وده العنوان الوحيد اللي بيفتحها', () => {
  assert.equal(kind(OWNER_HASH), 'owner')
  assert.equal(kind(OWNER_HASH + '/'), 'owner')
  const publicHashes = [
    '',
    '#',
    '#/',
    '#/home',
    '#/t/qy3wh8pjg4',
    '#/menu/nesta-menu',
    '#/menu/nesta-menu/order',
    '#/c/abc123',
    '#/login',
    '#/ownerx',
    '#/owner-login',
    '#/dashboard',
    '#/anything'
  ]
  for (const hash of publicHashes) {
    assert.notEqual(kind(hash), 'owner', `العنوان ${hash}`)
  }
})

test('عنوان مش معروف بيروح لصفحة الاختيار مش للوجين', () => {
  assert.equal(kind('#/login'), 'home')
  assert.equal(kind('#/dashboard'), 'home')
  assert.equal(kind('#/ownerx'), 'home')
})

test('تخزين بايظ مايكسرش الصفحة', () => {
  const broken = { length: 1, key: () => LAST_MENU_KEY, getItem: () => 'اسم غلط!' }
  assert.equal(lastMenuSlug(broken), '')
  assert.equal(lastMenuSlug(null), '')
})
