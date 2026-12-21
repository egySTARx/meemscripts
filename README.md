# MeemScripts · TechnoMeeM Server Toolkit

[![Debian checks](https://github.com/egySTARx/meemscripts/actions/workflows/debian.yml/badge.svg?branch=main)](https://github.com/egySTARx/meemscripts/actions/workflows/debian.yml)
![Debian 12 and 13](https://img.shields.io/badge/Debian-12%20%7C%2013-A80030)
![Bash and Python](https://img.shields.io/badge/Bash%20%2B%20Python-3-265D77)

**[TechnoMeeM](https://technomeem.com) · أدوات إدارة خوادم Debian والشبكات**

ثبّت الأمر `meem` مرة واحدة لفتح قائمة من 20 مهمة على Debian. تعرض القائمة اسم الخادم وعنوان IPv4 والذاكرة المتاحة واستخدام القرص. اختر المهمة التي تحتاجها فقط. تبقى جلسات SSH العادية كما هي.

[دليل إعداد Debian](debian/README.md) · [دليل Technitium DNS](debian/technitium/README.md) · [الاختبارات](tests/check.sh) · [الإبلاغ عن مشكلة](https://github.com/egySTARx/meemscripts/issues)

## ابدأ من هنا

| المهمة | الأداة | متى تستخدمها؟ |
| --- | --- | --- |
| إعداد خادم Debian | [setup.sh](debian/setup.sh) | إعداد الشبكة وSSH والمستخدمين والجدار الناري وSwap وDocker والوقت وأدوات الضيف |
| تجهيز Proxmox أو VMware | [خطوات المضيف والضيف](debian/README.md#virtualization) | تفعيل xterm.js أو QEMU Guest Agent أو open-vm-tools |
| إعداد عنوان IPv4 قبل DNS | [static-ip.sh](debian/technitium/static-ip.sh) | متاح أيضًا من الخيار 5 في قائمة إعداد Debian |
| تثبيت Technitium | [install-technitium.sh](debian/technitium/install-technitium.sh) | بعد تثبيت عنوان الخادم ومراجعة المنافذ |
| السماح لشبكة باستخدام DNS | [allow-dns.py](debian/technitium/allow-dns.py) | راجع [حدود الوصول](debian/technitium/README.md) أولًا |

## تثبيت الأمر meem أو تحديثه

استخدم كونسول الـVM إن أمكن. ادخل بحساب root عبر `su -`. إذا لم يكن curl موجودًا، شغّل `apt-get update && apt-get install -y curl ca-certificates` أولًا.

الأوامر التالية تنزّل نسخة محددة وتتحقق من بصمتها. افتح الملف للمراجعة قبل تشغيله.

```bash
curl -fsSL https://raw.githubusercontent.com/egySTARx/meemscripts/6ce3fe17f87fc4bff1e6a03e2cf119dce98dbc81/debian/setup.sh -o /root/meem-setup.sh &&
printf '%s  %s\n' '687d263129b83d2a7d88d0b44736a39fc7f757881764aa12e1c5fc5eb591fbde' /root/meem-setup.sh | sha256sum -c - &&
bash /root/meem-setup.sh --status
```

بعد ظهور `OK` ومراجعة حالة الخادم ثبّت الأمر وافتح القائمة.

```bash
bash /root/meem-setup.sh --install && meem
```

| الأمر | الوظيفة |
| --- | --- |
| `meem` | فتح القائمة من أي مجلد، أو عرض تجربة عنوان IP المعلّقة |
| `meem status` | فحص حالة الخادم |
| `meem confirm` | حفظ عنوان IPv4 الجديد بعد تجربة الاتصال |
| `meem rollback` | الرجوع الفوري قبل تأكيد التجربة |
| `meem --uninstall` | إزالة الأمر دون إلغاء تغييرات النظام |

من مستخدم إداري استخدم `sudo meem`. لا تفتح القائمة تلقائيًا عند تسجيل الدخول. تبقى متاحة في `/usr/local/bin/meem`.

> [!IMPORTANT]
> عند تجربة SSH افتح جلسة جديدة للتأكد ثم اكتب `KEEP` في الجلسة الأصلية. عند تغيير IPv4 اتصل بالعنوان الجديد وشغّل `meem confirm` بصلاحية root خلال ثلاث دقائق، أو افتح `meem` واضغط `y` للحفظ أو `r` للرجوع. تعليمات الاسترجاع في [دليل Debian](debian/README.md#recovery).

## نطاق الدعم

- الإعداد التفاعلي مخصص لـ Debian 12 و13 مع systemd داخل VM أو على جهاز فعلي. لا تشغّله على مضيف Proxmox نفسه.
- يدعم تغيير IPv4 تكوين ifupdown البسيط بوصلة واحدة. يرفض التكوينات التي تديرها أدوات أخرى. بقية المهام مستقلة عن هذه الخطوة.
- الملفات القديمة في جذر المستودع باقية للتوافق. تجنّب استخدام `meemdeb.sh` كمدخل للإعداد الجديد فهو يشغّل تثبيت Webmin وZeroTier مباشرة. `meemradius.sh` فارغ حاليًا.
- راجع [سياسة الإبلاغ عن المشكلات الأمنية](SECURITY.md) قبل إرفاق سجلات أو صور.

## المساهمة والاختبار

شغّل `bash tests/check.sh` من نسخة المستودع. تتطلب الفحوص المحلية Bash وPython 3 وutil-linux وAPT وopenssh-client. يستخدم اختبار OpenSSH مفاتيح مؤقتة متى توفر `sshd` ومجلد `/run/sshd`. تجري اختبارات GitHub داخل حاويات Debian معزولة. توثيق خطوات الاختبار الميداني موجود في [دليل التشغيل](debian/README.md#acceptance).

[موقع تكنوميم](https://technomeem.com) · [YouTube](https://www.youtube.com/@TechnoMeeM) · [Telegram](https://t.me/TechnoMeeM)
