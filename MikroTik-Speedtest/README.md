# MikroTik Speedtest | TechnoMeeM

[مولّد الأمر على الموقع](https://technomeem.com/tools/mikrotik-speedtest/) · [ملف التثبيت](https://raw.githubusercontent.com/egySTARx/meemscripts/main/MikroTik-Speedtest/install.rsc) · [ملف الإزالة](https://raw.githubusercontent.com/egySTARx/meemscripts/main/MikroTik-Speedtest/remove.rsc) · [فيديو الشرح](https://youtu.be/BRGQ0xwue-I)

أثناء اختبار **Speedtest.net (Ookla)** أو **Fast.com** يستطيع السكريبت أن:

1. يفتح سرعة الاختبار فوق سرعة الباقة.
2. يُخرج الاختبار من خط إنترنت تختاره، مثل خط آخر بجانب ستارلينك.

باقي الاستخدام يبقى على سرعة الباقة والخط العادي. يعمل على RouterOS 6 و7 وعلى IPv4.

> وضّح للمشتركين أن النتيجة تقيس السعة المتاحة لسيرفر الاختبار وقد تتجاوز سرعة الباقة. الاختبار يستهلك البيانات وقد يؤثر على باقي المشتركين. لا يغيّر السكريبت أسعار الباقات أو الكوتة أو المصادقة.

## التركيب بأمر واحد

خذ نسخة احتياطية، ثم الصق الأمر في Terminal على الراوتر.

فتح السرعة فقط:

```routeros
/tool fetch url="https://raw.githubusercontent.com/egySTARx/meemscripts/main/MikroTik-Speedtest/install.rsc" dst-path=tmm-speedtest.rsc; /import tmm-speedtest.rsc
```

فتح السرعة مع إخراج الاختبار من خط محدد:

```routeros
:global tmLine "ether2"; :global tmGate "192.168.1.1"; /tool fetch url="https://raw.githubusercontent.com/egySTARx/meemscripts/main/MikroTik-Speedtest/install.rsc" dst-path=tmm-speedtest.rsc; /import tmm-speedtest.rsc
```

| الخيار | المعنى |
|---|---|
| `tmLine` | منفذ الخط الذي تخرج منه الاختبارات، أو اسم واجهة PPPoE |
| `tmGate` | بوابة الخط. لا تكتبها إذا كان الخط PPPoE أو DHCP client على الراوتر |
| `tmMax` | سقف مشترك لكل من يختبر في الوقت نفسه لكل موقع، مثل `"200M"`. بدونه لا يوجد سقف عملي |
| `tmBoost "no"` | اختيار الخط فقط وإبقاء الاختبار على سرعة الباقة |

- أعد تشغيل الأمر لتغيير الخيارات. يحذف السكريبت تركيبه السابق أولًا، ومنه النسخ القديمة. حذف النسخة العالمية القديمة قد يستغرق دقائق.
- على RouterOS 7.20 أو أحدث أضف `check-certificate=yes` إلى أمر fetch للتحقق من مصدر الملف.
- النسخة السعودية الأقدم TMST لها ملف إزالة مستقل.

## الإزالة

```routeros
/tool fetch url="https://raw.githubusercontent.com/egySTARx/meemscripts/main/MikroTik-Speedtest/remove.rsc" dst-path=tmm-remove.rsc; /import tmm-remove.rsc
```

## قبل التركيب

- مخصص للشبكات التي تُطبّق السرعات عبر Simple Queues، مع Hotspot أو PPPoE. لا يتجاوز Queue Tree أو حدود المزود أو الواي فاي.
- تم اختباره في معمل على RouterOS 6.48.7 و7.23.7 مع Hotspot وPPPoE وخطّين ودمج PCC. لم يتم اختباره على راوتر فعلي، فجرّبه على راوتر واحد قبل باقي الشبكة.
- الخط الذي تختاره يجب أن يكون مضبوطًا ويعمل. عند سقوطه تخرج الاختبارات من الخط العادي.
- **FastTrack:** المشترك الذي يشمله FastTrack لا يمر على Simple Queues ولا على هذا السكريبت. يعرض السكريبت تحذيرًا ولا يغيّر FastTrack.
- لا يشمل IPv6. لو المشترك يستخدم IPv6 فقد يخرج الاختبار منه.

## التحقق

```routeros
/log print where message~"TMM-OOKLA skipped"
/queue simple print stats where name~"^TMM-"
/ip firewall mangle print stats where comment~"^TMM-"
```

- أثناء الاختبار تزيد عدادات **TMM-OOKLA** أو **TMM-FAST** في Queues، ويزيد مرور الخط المختار في Interfaces.
- كيو المشترك تنزل فوق كيو السكريبت عند تسجيل الدخول. المهمة **TMM-ORDER** تعيد الترتيب كل 10 ثوانٍ، فانتظر قليلًا بعد الدخول ثم اختبر.
- لا تغيّر max-limit إلى 0/0. يتخطى RouterOS الكيو التي بلا حد.

## المواقع المدعومة

| الموقع | الحالة |
|---|---|
| Speedtest.net وتطبيق Ookla | 389 خادمًا في 22 دولة عربية |
| Fast.com | يعمل، ويُفتح لمدة دقيقتين |
| باقي المواقع | تقيس سرعة الباقة وتخرج من الخط العادي |

- **Ookla:** أي خادم خارج القائمة يقيس سرعة الباقة. القائمة ثابتة ومأخوذة من [قائمة stas-sl المجتمعية](https://gist.github.com/stas-sl/eecfbf3ba2497d1171dcb28cc0fb73ee) وتحتاج مراجعة دورية.
- **Fast.com:** يستخدم خوادم Netflix نفسها. لذلك تُفتح السرعة للمشترك دقيقتين بعد اتصاله بالموقع، ويستفيد Netflix منها خلالهما. لو المزود لديه خادم Netflix داخلي بعنوان مختلف فقد لا يعمل.

© 2026 [TechnoMeeM](https://technomeem.com)
