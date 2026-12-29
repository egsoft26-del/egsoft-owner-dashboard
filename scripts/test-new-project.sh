#!/usr/bin/env bash
# تجهيز مشروع Supabase جديد للاختبار الكامل.
#
# الاستخدام:
#   scripts/test-new-project.sh "postgresql://postgres.<ref>:<password>@<host>:5432/postgres" \
#                               "https://<ref>.supabase.co" "sb_publishable_..."
#
# اللي بيعمله:
#   1) بينفّذ مجلد setup/ بالترتيب على المشروع (psql، مرة واحدة، وكل ملف آمن للتكرار).
#   2) بيكتب رابط المشروع والمفتاح المنشور في dist/config.json.
#   3) بيعمل zip جاهز للرفع: egsoft-site-test.zip.
# مفيش أي حاجة بتتغير في مشروع تاني، ومفيش أي نشر بيحصل من هنا.
set -euo pipefail
DB_URL="${1:?connection string مطلوب}"
SITE_URL="${2:?رابط المشروع مطلوب}"
PUB_KEY="${3:?المفتاح المنشور مطلوب}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"

echo "== 1/3 تنفيذ ملفات setup/ على المشروع"
for file in "$HERE"/setup/[0-9][0-9]-*.sql; do
  printf '   %s ... ' "$(basename "$file")"
  psql "$DB_URL" -X -q -v ON_ERROR_STOP=1 -f "$file" >/dev/null
  echo ok
done

echo "== 2/3 كتابة config.json"
python3 - "$HERE/dist/config.json" "$SITE_URL" "$PUB_KEY" <<'PY'
import json, sys
path, url, key = sys.argv[1], sys.argv[2].rstrip('/'), sys.argv[3].strip()
with open(path, 'w', encoding='utf-8') as fh:
    json.dump({"supabaseUrl": url, "supabasePublishableKey": key, "turnstileSiteKey": ""}, fh, ensure_ascii=False, indent=2)
print('   ', path, '->', url)
PY

echo "== 3/3 عمل الـzip"
rm -f "$HERE/egsoft-site-test.zip"
python3 - "$HERE/dist" "$HERE/egsoft-site-test.zip" <<'PY'
import os, sys, zipfile
root, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
    for base, _, files in os.walk(root):
        for name in files:
            full = os.path.join(base, name)
            z.write(full, os.path.relpath(full, root))
print('   ', out, os.path.getsize(out), 'bytes')
PY

echo "خلاص. ارفع egsoft-site-test.zip على أي استضافة، والمشروع متظبط عليه."
