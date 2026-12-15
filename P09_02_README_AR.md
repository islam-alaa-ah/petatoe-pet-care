# PETATOE CRM — P09.02 | Integration Foundation

**Baseline:** 18.56.159 / 185759 (full ZIP uploaded 2026-12-15).  
**Target:** 18.56.160 / 185760.  
**Gate:** SOURCE_READY — SQL_APPLY_AND_LIVE_UI_TEST_REQUIRED.  
**Production operation:** Manual only. No Daftra calls are implemented in this release.

## نطاق التغيير
- تبويب رئيسي واحد باسم DAFTRA & Business Intelligence، و8 شاشات تأسيسية داخل نظام التنقل الحالي. الشاشات السبع غير الخاصة بالإعدادات تعرض نطاق الوظائف القادمة فقط (لا بيانات وهمية، لا أزرار عمليات مالية).
- شاشة إعدادات مركزية، وضع Manual افتراضيًا، وحفظ اختيار Simulation باعتباره تفضيلًا فقط. Live Integration غير قابل للاختيار أو الحفظ؛ القيمة الفعلية التي يعيدها الخادم دائمًا manual وlive_ready=false. محرك المحاكاة ومحرك الاتصال الفعلي ليسا ضمن هذه المرحلة.
- 18 مفتاح صلاحية: 8 شاشات + 10 عمليات مستقبلية (مخططة وغير قابلة للتنفيذ حاليًا). لا تمنح الـMigration أي دور قائم غير super_admin صلاحيات جديدة. تظل الصلاحيات الحالية دون تغيير. شاشة إعدادات التكامل تتطلب view للقراءة وview+edit للحفظ؛ RPC يتحقق مرة أخرى.
- جدول إعداد مركزي singleton وrevision للقفل التفاؤلي مع قفل الصف، وجدول تاريخ تغييرات الوضع. حفظ التغيير والسجل في نفس المعاملة؛ لا طلبات مكررة تلقائيًا. إلغاء صلاحيات الوصول المباشر للجداول من anon/authenticated، وتفعيل RLS. لا توجد أسرار أو مفاتيح دفترة في الملفات.
- كل الأجزاء التشغيلية الحالية للمواعيد والفواتير والمرتجعات والتحصيل والمخزون غير معدلة. ملفات CSS الجديدة محددة النطاق؛ ترجمة عربية/إنجليزية عبر القاموس المركزي. لا تحميل لإعدادات التكامل قبل الدخول إلى شاشتها.

## تطبيق التحديث — بالترتيب
1. خذ نسخة احتياطية من التطبيق وقاعدة البيانات. تأكد أن النسخة المنشورة فعليًا 18.56.159؛ لا ترفع الحزمة فوق نسخة مختلفة. افحص hashes في P09_02_MANIFEST.json.
2. افتح Supabase SQL Editor في مشروع PETATOE الصحيح. شغّل `supabase/verification/p09_02_precheck.sql` **قراءة فقط**: يجب وجود app_screens, role_screen_permissions, app_role, has_screen_permission(text,text). في أول تطبيق يجب عدم وجود مفاتيح P09 أو الجداول/RPC الجديدة. إذا ظهرت تعارضات أو غابت الاعتماديات، توقف ولا تطبق SQL.
3. بعد مراجعة نتائج الفحص، شغّل `supabase/migrations/phase_p09_02_daftra_foundation.sql` فقط. لا تشغّل migrations تاريخية ولا ملفات verification/rollback معًا.
4. شغّل `supabase/verification/p09_02_verify.sql`: توقع 18 مفتاحًا نشطًا؛ سجل واحد manual/revision=0 في أول تطبيق؛ لا صلاحيات جديدة لأدوار غير super_admin؛ RLS=true وanon_select=false وauth_direct_select=false وauth_direct_update=false؛ anon_execute=false وauth_execute=true للـRPC. لا يمنح هذا فحصًا فعليًا لهويات المستخدمين، لذلك يلزم اختبار الخطوة 6 أيضًا.
5. ارفع ملفات التطبيق فقط من جذر ZIP إلى المسارات المطابقة في المستودع الحالي. لا تنشر ملفات الاختبار وSQL والتوثيق باعتبارها ملفات Web runtime؛ نفّذ SQL من SQL Editor بشكل منفصل. ارفع index.html, version.json, package.json, service-worker.js, assets/js/app.js, assets/js/localization-center.js, assets/js/pwa.js, assets/js/daftra-foundation.js, assets/css/daftra-foundation.css. حدّث التطبيق إلى 18.56.160 وتحقق من Cache Token.
6. اختبار فعلي: سجل Super Admin، تحقق من التبويب وشاشة الإعدادات، احفظ simulation ثم manual وتأكد من قراءة الوضع المحفوظ وفعليًا manual. تحقق من القيد في daftra_mode_audit. بحساب دون صلاحية لا يظهر التبويب؛ بحساب view-only يظهر الإعداد دون حفظ؛ بحساب view+edit يمكن حفظ الوضع. اختبر تعارض حفظ من نافذتين، وانقطاع الاتصال، والكمبيوتر/الموبايل وLight/Dark وAR/EN، والتنقل والتشغيل اليدوي للمواعيد والفواتير دون إصدار مستندات اختبار حقيقية. لا تمنح العمليات المخططة أذونات قبل المراحل الخاصة بها.

## نتائج الاختبار المحلي
- JavaScript syntax: 5/5.
- P09 foundation Node tests: 10 سيناريوهات باستخدام mock RPC + فحص عقد المسارات والصلاحيات وSQL (لا يمثل تشغيل PostgreSQL).
- Permission matrix full authority 12/12; Permission matrix authority 11/11; role-agnostic 12/12; invoice conversion 8/8; VAT inclusive 7/7.
- Navigation/header 9/10: شرط مطابقة إصدار رابط petatoe-navigation-shell.css مع version.json يفشل في baseline أيضًا؛ لم يتم تعديل CSS القديم لأنه خارج النطاق.
- تعذر فتح صفحة Chromium المحلية بسبب ERR_BLOCKED_BY_ADMINISTRATOR. الاختبار المرئي واختبار SQL الفعلي/Production والاتصال المستقل بدفترة لم تتم. لا تعتمد الإصدار كتشغيل نهائي قبل الاختبار.
- مقارنة SHA-256 مع جميع 1,377 ملفًا من النسخة المستلمة: لا حذف؛ 7 ملفات أصلية معدلة و7 إضافات تنفيذية/اختبار/SQL. الملفات الأخرى مطابقة. ملفات توثيق الحزمة إضافية.

## التراجع
في حالة مشكلة، ارفع ملفات الاستعادة الموجودة في ZIP rollback أولًا (7 ملفات أصلية من baseline 18.56.159). بعد التحقق من عودة التطبيق، شغل `supabase/verification/p09_02_rollback.sql` فقط إن كان SQL P09.02 مطبقًا ولم يتم تطبيق مراحل P09 لاحقة؛ يقوم بسحب تنفيذ RPC وتجميد مفاتيح P09 فقط ويحفظ الجداول والسجل والصلاحيات السابقة للمراجعة. لا يعيد تفعيل الحزمة تلقائيًا؛ إعادة تطبيق بعد rollback تحتاج مراجعة لتفعيل المفاتيح ومنح RPC. لا حذف للبيانات أو الجداول. الملفات الجديدة تصبح غير مستدعاة بعد استرجاع index وservice worker. تحقق من أن التطبيق عاد إلى 18.56.159؛ قد تحتاج تحديث المتصفح/إعادة تحميله إذا بقيت نسخة PWA مخزنة. لا تطبق rollback الخاص بهذه المرحلة فوق مراحل لاحقة.

## المرحلة التالية
P09.03 — Secure Integration Engine & Idempotency، بعد اعتماد واجهة التأسيس وقواعد SQL. فحص API مستقل ومفاتيح الخادم ومرجع العمليات قبل أي اتصال كتابة. لا تغيير في دفترة خلال P09.02.
