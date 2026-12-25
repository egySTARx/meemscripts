# MikroTik Speedtest | TechnoMeeM

[تحميل ملف التثبيت](https://raw.githubusercontent.com/egySTARx/meemscripts/main/MikroTik-Speedtest/install.rsc) · [ملف الإزالة](https://raw.githubusercontent.com/egySTARx/meemscripts/main/MikroTik-Speedtest/remove.rsc) · [فيديو الشرح](https://youtu.be/BRGQ0xwue-I) · [تكنوميم](https://technomeem.com)

يفتح السرعة أثناء اختبار **Ookla Speedtest** و**Fast.com** ويترك باقي الاستخدام على سرعة الباقة. يعمل على RouterOS 6 و7 على IPv4، وتحتاج إلى ملف **install.rsc** فقط.

> وضّح للمشتركين أن الاختبار يقيس السعة المتاحة لسيرفر الاختبار وقد يتجاوز سرعة الباقة. الاختبار يستهلك البيانات وقد يؤثر على باقي المشتركين. لا يغيّر السكريبت أسعار الباقات أو الكوتة أو المصادقة.

## ركّبت النسخة القديمة؟

النسخة السابقة لم تكن تفتح السرعة. نزّل **remove.rsc الجديد** وشغّله أولًا، ثم ثبّت النسخة الجديدة. ملف الإزالة القديم يترك بعض العناوين على RouterOS 7. أما النسخة السعودية الأقدم TMST فلها ملف إزالة مستقل.

## قبل التركيب

- مخصص للشبكات التي تُطبّق السرعات عبر Simple Queues. لا يتجاوز Queue Tree أو حدود المزود أو الواي فاي.
- تم اختباره في معمل على RouterOS 6.48.7 و7.23.7 مع Hotspot. لم يتم اختباره مع PPPoE أو على راوتر فعلي، فجرّبه على راوتر واحد قبل باقي الشبكة.
- خذ نسخة احتياطية وتأكد أن DNS يعمل على الراوتر.
- **FastTrack:** لو مفعّل يجب استثناء مرور الاختبار منه في الاتجاهين. يعرض السكريبت تحذيرًا ولا يغيّر FastTrack.
- يشمل Ookla العملاء على 10.0.0.0/8 و172.16.0.0/12 و192.168.0.0/16. ويشمل Fast.com أيضًا 100.64.0.0/10. لا يشمل IPv6.

## التركيب

ارفع install.rsc إلى Files في WinBox ثم نفّذ الأمر من Terminal. يستغرق ثوانٍ.

```routeros
/import file-name=install.rsc
```

## التحقق

```routeros
/log print where message~"TMM-OOKLA skipped"
/ip firewall mangle print stats where comment~"^TMM-"
/queue simple print stats where name~"^TMM-"
```

- شغّل الاختبار وتأكد أن عدادات كيو **TMM-OOKLA** أو **TMM-FAST** تزيد. زيادة عدادات mangle وحدها لا تكفي.
- كيو المشترك الجديد تنزل فوق كيو السكريبت عند تسجيل الدخول. المهمة المجدولة **TMM-ORDER** تعيد الترتيب كل 10 ثوانٍ، فانتظر قليلًا بعد الدخول ثم اختبر.
- لا تغيّر max-limit إلى 0/0. يتخطى RouterOS الكيو التي بلا حد. القيمة 4G تعمل كسقف مرتفع.

## المواقع المدعومة

| الموقع | الحالة |
|---|---|
| Speedtest.net وتطبيق Ookla | 389 خادمًا في 22 دولة عربية |
| Fast.com | يعمل، ويُفتح لمدة دقيقتين |
| باقي المواقع | تقيس سرعة الباقة |

- **Ookla:** لو اختار المشترك خادمًا خارج القائمة سيقيس سرعة باقته. المطابقة بالعنوان والمنفذ 8080. القائمة ثابتة ومأخوذة من [قائمة stas-sl المجتمعية](https://gist.github.com/stas-sl/eecfbf3ba2497d1171dcb28cc0fb73ee) وتحتاج مراجعة دورية.
- **Fast.com:** يستخدم خوادم Netflix نفسها. لذلك تُفتح السرعة للمشترك دقيقتين فقط بعد اتصاله بالموقع، ويستفيد Netflix منها خلال الدقيقتين. لو المزود لديه خادم Netflix داخلي بعنوان مختلف فقد لا يعمل.

## الإزالة

```routeros
/import file-name=remove.rsc
```

© 2026 [TechnoMeeM](https://technomeem.com)
