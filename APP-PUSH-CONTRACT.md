# عقد الرفع بين تطبيق الفرع ولوحة المالك

اللوحة ما بتخترعش أرقام. اللي بيوصلها من التطبيق هو اللي بتعرضه، وأي حاجة ما وصلتش
بتقول «الفرع ما بعتش»، ما تقولش «صفر».

كل الدوال بتتنادى من التطبيق بمفتاح الرفع (`branches.ingest_key`) وبرقم الجهاز
المعتمد للفرع (`p_machine_id`). أي رفعة من جهاز غير معتمد بترجع خطأ، ومفيش أي كتابة.

كل الرفعات idempotent: نفس الرفعة مرتين بتعدّل نفس الصف، ما بتكررش.

---

## 1) الملخص الساعي (شغال اليوم)

`ingest_hourly_summary(p_branch_id uuid, p_ingest_key text, p_bucket_hour timestamptz, p_payload jsonb, p_machine_id text)`

`p_payload`:

```json
{
  "currency": "EGP",
  "business_date": "2026-12-30",
  "sales_total": 1811.0,
  "orders_count": 7,
  "payments": { "cash": 1200.0, "card": 500.0, "wallet": 111.0 },
  "collected_total": 1811.0,
  "delivery_commissions_total": 0,
  "cancelled_orders": 1,
  "cancelled_amount": 60.0,
  "open_tables": 3,
  "running_delivery": 1,
  "expenses": [{ "category": "بقالة", "amount": 120.0 }],
  "expenses_total": 120.0,
  "discounts_total": 35.0,
  "returns": [{ "id": "r1", "amount": 45.0, "kind": "refund", "at": "2026-12-30T14:05:00+02:00" }],
  "returns_count": 1,
  "returns_amount": 45.0,
  "top_items": [{ "name": "فطيرة فراخ", "qty": 4, "amount": 1120.0 }]
}
```

متى: كل ساعة، وفورًا بعد أي حركة مهمة (قفل يوم، إلغاء، مرتجع).
ملاحظة: لو `payments` مش موجود، اللوحة بتقول «تقسيمة طرق الدفع مش موضحة»، ما بتقولش كارت صفر.
ملاحظة: `discounts_total` هو مجموع خصومات كل الطلبات المسجلة في الساعة. لو الحقل مش مبعوت خالص، اللوحة بتقول «الفرع ما بعتش إجمالي الخصومات»؛ لو مبعوت بـ 0، بتعرض 0 لأنه رقم محسوب. العمود في القاعدة `hourly_summaries.discounts_total` (من غير default، عشان «مش مبعوت» تفضل null).

---

## 2) الحضور (الدالة موجودة، ومحتاجة تتنادى)

`ingest_attendance(p_branch_id uuid, p_ingest_key text, p_work_date date, p_staff jsonb, p_attendance jsonb, p_machine_id text)`

```json
{
  "p_staff": [
    { "external_id": "emp-1", "name": "أحمد", "role": "كاشير" }
  ],
  "p_attendance": [
    {
      "name": "أحمد",
      "check_in_at": "2026-12-30T10:02:00+02:00",
      "check_out_at": null,
      "status": "present",
      "late_minutes": 2
    }
  ]
}
```

قواعد:
- **الاسم هو المفتاح**: صف الحضور بيتطابق مع الموظف بنفس الاسم داخل نفس الفرع،
  فلازم الاسم في `p_attendance` يطابق `name` في `p_staff` حرفيًا.
- `status`: `present` أو `absent` أو `late`.
- `check_out_at` سيبها `null` لحد ما الموظف يسجّل انصراف.
- متى: عند كل تسجيل حضور أو انصراف، ومرة مع كل رفعة ساعة (نفس اليوم، نفس الصفوف).

---

## 3) الدرج (جديد)

`ingest_drawer(p_branch_id uuid, p_ingest_key text, p_business_date date, p_drawer jsonb, p_machine_id text)`

```json
{
  "opened_at": "2026-12-30T10:00:00+02:00",
  "opened_by": "أحمد",
  "opening_float": 200.0,
  "expected": 1411.0,
  "counted": 1405.0,
  "closed_at": null,
  "closed_by": null,
  "note": null
}
```

قواعد:
- صف واحد لكل فرع في كل يوم تشغيلي (upsert على `branch_id + business_date`).
- أي حقل مش موجود في `p_drawer` بيسيب قيمته القديمة زي ما هي، فممكن تبعت
  `{ "opened_at": …, "opening_float": … }` وقت الفتح، وبعدها `{ "expected": …, "counted": …, "closed_at": …, "closed_by": … }` وقت القفل.
- `expected`: المتوقع في الدرج لحظة القفل (كاش المبيعات + العهدة − المصروفات النقدية).
- `counted`: اللي الكاشير عده فعليًا.
- `closed_at` فاضي = الدرج لسه مفتوح، واللوحة بتعرضه «مفتوح».
- متى: عند فتح الدرج، عند القفل، ومرة مع كل رفعة ساعة (نفس الحالة).

---

## اللي اللوحة بتعمله بالبيانات دي

| الحالة | اللي بتظهر في اللوحة |
| --- | --- |
| وصل صف درج | المتوقع / المعدود / الفرق، والوقت، ومفتوح ولا اتقفل |
| ما وصلش صف درج | «الفرع ما بعتش بيانات الدرج النهاردة» |
| وصل موظفين وحضور | «X حاضر من Y» لكل موظف |
| ما وصلش موظفين | «الفرع ما بعتش حضور النهاردة» |
| مبيعات بدون `payments` | «تقسيمة طرق الدفع مش موضحة» |
