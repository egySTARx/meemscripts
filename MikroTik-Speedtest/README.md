# TechnoMeeM | MikroTik Speedtest

[technomeem.com](https://technomeem.com) · [فيديو الشرح](https://youtu.be/BRGQ0xwue-I)

نسخة تجريبية لـ RouterOS 6.49.x و7 على IPv4. اشرح للمشترك أن القياس يبيّن السعة المتاحة لسيرفر الاختبار وقد يتجاوز سرعة الاشتراك. الاختبار ممكن يزاحم المشتركين ويستهلك الكوتة.

## التثبيت

1. خذ نسخة احتياطية. احذف النسخة السعودية القديمة بأداة إزالتها إن كانت مثبتة بعد التأكد من وجود محددات السرعة الأصلية.
2. افتح install.rsc وبدّل CHANGE-ME بعنوان جهاز اختبار مثل 10.10.0.25/32 ثم استخدم شبكة العملاء الفعلية مثل 10.10.0.0/24 بعد نجاح التجربة وإزالة تثبيت الاختبار. اختر نطاقًا واحدًا لا يشمل الإدارة. إذا كانت لديك عدة شبكات استخدم البادئة المشتركة فقط إن كانت مخصصة بالكامل للعملاء.
3. ارفع الملف في WinBox ثم نفّذ الأوامر التالية من Terminal.

```routeros
/import file-name=install.rsc
/queue simple print stats where name="TMM-OOKLA"
/ip firewall mangle print stats where comment~"^TMM-OOKLA"
/ip firewall address-list print where list="TMM-AUTO"
```

## اختيار السيرفرات

الوضع التلقائي يتعلم عنوان الوجهة 5 دقائق عندما يظهر اسم ينتهي بـ .ooklaserver.net في TLS على TCP 8080 أو 5060 بأي بلد. الاسم يرسله العميل ويمكن تزويره، وقد تستفيد اتصالات أخرى لنفس العنوان والمنفذين من الاستثناء. في الشبكات التجارية يفضل ضبط learnTLS على false واستخدام قائمة موثوقة فقط. لا يعتمد الاكتشاف على اسم موقع speedtest.net. بعض التطبيقات لا ترسل SNI ظاهرًا وقد يختلف اسم السيرفر أو يتجزأ الاتصال.

لإضافة سيرفر موثوق استخدم اسم المضيف الفعلي مكان المثال التالي، من غير البورت.

```routeros
/ip firewall address-list add list=TMM-SERVERS address=server.example.org comment="manual"
```

### تجهيز قائمة عالمية أو حسب البلد

شغّل الأداة على كمبيوتر فيه Python 3.9 أو أحدث. اختر أمرًا واحدًا. الأول لكل الدول المتاحة والثاني مثال لاختيار مصر والسعودية والثالث لملف محلي بأعمدة cc وhost مثل test.example.org:8080.

```bash
python3 servers.py
python3 servers.py EG SA
python3 servers.py --csv reviewed.csv
```

الأداة تقرأ [قائمة مجتمعية](https://gist.github.com/stas-sl/eecfbf3ba2497d1171dcb28cc0fb73ee) وتولّد servers.rsc محليًا. التغطية والحداثة وتوفر الرابط غير مضمونة. راجع الأسماء والـ DNS قبل الاستيراد، فقد تتغير ملكية النطاقات. آلاف الأسماء تستهلك ذاكرة وطلبات DNS. ابدأ بعدد صغير. ارفع الملف الناتج ثم نفذ أمر الاستيراد مرة واحدة. عند التحديث فقط نفذ أمر الحذف قبل إعادة الاستيراد.

```routeros
/ip firewall address-list remove [find where list="TMM-SERVERS" and comment="TMM-OOKLA CSV | technomeem.com"]
/import file-name=servers.rsc
```

## التحقق والتراجع

- يعتمد على Simple Queues الحالية من Hotspot أو PPPoE أو RADIUS. يضيف كيو واحدة للحزم المطابقة بلا حد. لا يغير البروفايلات ولا إعدادات المصادقة ولا يضيف PCQ.
- راجع ترتيب Simple Queues بعد دخول مشترك جديد. يجب أن تسبق TMM-OOKLA الكيو المطابقة للعميل. لو بروفايل المشترك يضيف الكيو في البداية، راجع insert-queue-before في البروفايل أو أعد ترتيب الكيو من WinBox. السكريبت لا يفرض الترتيب دوريًا.
- تأكد من استثناء الشبكة من FastTrack في الاتجاهين. قد تمنع قواعد mangle سابقة الوصول للقواعد الجديدة أو تغيّر قواعد لاحقة علامة الحزمة. لا يستبدل السكريبت علامات موجودة. راجع أي سياسات تعتمد على no-mark. لا يغير علامات الاتصال والتوجيه.
- اختبر رفع وتنزيل ملف عادي ثم شغّل Ookla وراقب زيادة عدادات الكيو في الاتجاهين. كرر بعد إعادة اتصال PPPoE أو Hotspot. تأكد من بقاء التحميل العادي محدودًا أثناء الاختبار. إذا زادت عدادات mangle فقط فراجع ترتيب الكيو والعلامات والشبكة.
- لا يتجاوز حدود Queue Tree أو مزود الخدمة أو الواي فاي. لا يشمل Fast.com أو IPv6 أو UDP. لا توجد ضمانات لكل السيرفرات. لم تُختبر النسخة على راوتر فعلي.
- للإزالة ارفع remove.rsc ونفذ الأمر التالي. تبقى إضافاتك اليدوية وتنتهي العناوين المؤقتة خلال خمس دقائق.

```routeros
/import file-name=remove.rsc
```

[Simple Queues](https://help.mikrotik.com/docs/spaces/ROS/pages/328088/Queues) · [TLS Host](https://help.mikrotik.com/docs/spaces/ROS/pages/250708064/Common+Firewall+Matchers+and+Actions)

© 2026 TechnoMeeM — https://technomeem.com
