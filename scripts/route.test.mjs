// الراوت من العنوان: العميل مايشوفش لوحة المالك أبداً، والجذر بيفتح آخر طاولة.
// التشغيل: npm run test:route

import { test } from 'node:test'
import assert from 'node:assert/strict'
import {
  LAST_MENU_KEY,
  LAST_TABLE_KEY,
  OWNER_HASH,
  ORDER_STORE_PREFIX,
  lastTableToken,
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

const kind = (hash, s = null) => resolveRoute(hash, s).route.kind

test('الجذر من غير أي حاجة محفوظة بيفتح صفحة العميل، مش اللوجين', () => {
  for (const hash of ['', '#', '#/', '#/home']) {
    assert.equal(kind(hash, store()), 'home', `العنوان ${JSON.stringify(hash)}`)
    assert.equal(kind(hash, null), 'home')
  }
})

test('الجذر ومعاه طاولة محفوظة بيفتح صفحة الطاولة ويصلّح العنوان', () => {
  const s = store({ [LAST_TABLE_KEY]: '9mmfq96hvq' })
  for (const hash of ['', '#', '#/', '#/home']) {
    const { route, redirect } = resolveRoute(hash, s)
    assert.deepEqual(route, { kind: 'table', slug: '9mmfq96hvq' })
    assert.equal(redirect, '#/t/9mmfq96hvq')
  }
})

test('طلب محفوظ على الجهاز بيفتح طاولته، وأحدث طلب هو اللي بيكسب', () => {
  const s = store({
    [ORDER_STORE_PREFIX + 'oldtable1']: JSON.stringify({ id: 'o1', savedAt: 1000 }),
    [ORDER_STORE_PREFIX + 'newtable2']: JSON.stringify({ id: 'o2', savedAt: 5000 }),
    [ORDER_STORE_PREFIX + 'midtable3']: JSON.stringify({ id: 'o3', savedAt: 3000 })
  })
  assert.equal(lastTableToken(s), 'newtable2')
  assert.deepEqual(resolveRoute('#/', s).route, { kind: 'table', slug: 'newtable2' })
})

test('من غير طاولة: الجذر بيفتح آخر منيو اتفتح على الجهاز', () => {
  const s = store({ [LAST_MENU_KEY]: 'nesta-menu' })
  const { route, redirect } = resolveRoute('#/', s)
  assert.deepEqual(route, { kind: 'menu', slug: 'nesta-menu' })
  assert.equal(redirect, '#/menu/nesta-menu')
})

test('الروابط اللي على الأكود المطبوع والمنيو بتفضل زي ما هي', () => {
  assert.equal(kind('#/t/qy3wh8pjg4'), 'table')
  assert.equal(kind('#/menu/nesta-menu'), 'menu')
  assert.equal(kind('#/menu/nesta-menu/order'), 'menu-order')
  assert.equal(kind('#/c/abc123'), 'complaint')
  assert.equal(kind('#/menu/vrmk3yyc'), 'menu')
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
    assert.notEqual(kind(hash, store({ [LAST_TABLE_KEY]: 'qy3wh8pjg4' })), 'owner', `العنوان ${hash}`)
  }
})

test('عنوان مش معروف بيروح لصفحة العميل مش للوجين', () => {
  assert.equal(kind('#/login'), 'home')
  assert.equal(kind('#/dashboard'), 'home')
  assert.equal(kind('#/ownerx'), 'home')
})

test('تخزين بايظ مايكسرش الصفحة', () => {
  const s = store({
    [ORDER_STORE_PREFIX + 'table1']: '{مش جيسون',
    [LAST_TABLE_KEY]: 'طاولة غلط'
  })
  assert.equal(lastTableToken(s), 'table1')
  const broken = { length: 1, key: () => ORDER_STORE_PREFIX + 'table1', getItem: () => '{' }
  assert.equal(lastTableToken(broken), 'table1')
})
