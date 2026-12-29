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
  menuSlugFromAddress,
  menuOrderSlugFromAddress,
  tableTokenFromAddress,
  complaintTokenFromAddress,
  resolveRoute,
  routeFromPath,
  canonicalPath,
  upgradeHashAddress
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

test('المسارات الحقيقية: كل صفحة ليها مسارها بس', () => {
  assert.deepEqual(routeFromPath('/table/9mmfq96hvq'), { kind: 'table', slug: '9mmfq96hvq' })
  assert.deepEqual(routeFromPath('/order/nesta-menu'), { kind: 'menu-order', slug: 'nesta-menu' })
  assert.deepEqual(routeFromPath('/menu/nesta-menu'), { kind: 'menu', slug: 'nesta-menu' })
  assert.deepEqual(routeFromPath('/owner'), { kind: 'owner' })
  assert.deepEqual(routeFromPath('/c/abc123'), { kind: 'complaint' })
  assert.equal(routeFromPath('/'), null)
  assert.equal(routeFromPath('/anything-else'), null)
  // الطاولة ما تفتحش صفحة الدليفري والعكس
  assert.notEqual(routeFromPath('/table/x')?.kind, routeFromPath('/order/x')?.kind)
})

test('العنوان القديم بالـ# بيتحوّل للمسار الجديد', () => {
  assert.equal(upgradeHashAddress('/', '#/t/9mmfq96hvq'), '/table/9mmfq96hvq')
  assert.equal(upgradeHashAddress('/', '#/menu/nesta-menu/order'), '/order/nesta-menu')
  assert.equal(upgradeHashAddress('/', '#/menu/nesta-menu'), '/menu/nesta-menu')
  assert.equal(upgradeHashAddress('/', '#/owner'), '/owner')
  // المسار الجديد ما بيتحوّلش تاني
  assert.equal(upgradeHashAddress('/table/9mmfq96hvq', ''), '')
  // الجذر بيفضل زي ما هو
  assert.equal(upgradeHashAddress('/', ''), '')
})

test('canonicalPath بيرجّع نفس المسار اللي بيتقرا منه', () => {
  for (const path of ['/table/abc123', '/order/nesta-menu', '/menu/nesta-menu', '/owner']) {
    const route = routeFromPath(path)
    assert.ok(route, path)
    assert.equal(canonicalPath(route), path)
  }
})

test('الصفحات بتقرا سلاجها من المسار، والـhash احتياطي', () => {
  assert.equal(menuSlugFromAddress('/menu/nesta-menu', ''), 'nesta-menu')
  assert.equal(menuSlugFromAddress('/', '#/menu/nesta-menu'), 'nesta-menu')
  assert.equal(menuOrderSlugFromAddress('/order/nesta-menu', ''), 'nesta-menu')
  assert.equal(menuOrderSlugFromAddress('/', '#/menu/nesta-menu/order'), 'nesta-menu')
  assert.equal(tableTokenFromAddress('/table/qy3wh8pjg4', ''), 'qy3wh8pjg4')
  assert.equal(tableTokenFromAddress('/', '#/t/qy3wh8pjg4'), 'qy3wh8pjg4')
  assert.equal(complaintTokenFromAddress('/c/abc123', ''), 'abc123')
  assert.equal(complaintTokenFromAddress('/', '#/c/abc123'), 'abc123')
})

test('مسار صفحة تانية ما بياخدش سلاج من الـhash', () => {
  assert.equal(menuSlugFromAddress('/owner', '#/menu/nesta-menu'), '')
  assert.equal(tableTokenFromAddress('/menu/nesta-menu', '#/t/qy3wh8pjg4'), '')
})
