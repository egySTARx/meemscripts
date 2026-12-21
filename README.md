# MeemScripts

[![Debian checks](https://github.com/egySTARx/meemscripts/actions/workflows/debian.yml/badge.svg?branch=main)](https://github.com/egySTARx/meemscripts/actions/workflows/debian.yml)
![Debian 12 and 13](https://img.shields.io/badge/Debian-12%20%7C%2013-A80030)
![Bash and Python](https://img.shields.io/badge/Bash%20%2B%20Python-3-265D77)

**[TechnoMeeM](https://technomeem.com) · أدوات إدارة خوادم Debian والشبكات**

جهّز خادمًا جديدًا، اضبط عنوان الشبكة، أو انتقل إلى إعداد خادم DNS. كل مهمة مستقلة، وتظهر خطوات التأكيد قبل تطبيق التغييرات الحساسة.

[دليل إعداد Debian](debian/README.md) · [دليل Technitium DNS](debian/technitium/README.md) · [الاختبارات](tests/check.sh) · [الإبلاغ عن مشكلة](https://github.com/egySTARx/meemscripts/issues)

## ابدأ من هنا

| المهمة | الأداة | متى تستخدمها؟ |
| --- | --- | --- |
| إعداد خادم Debian | [setup.sh](debian/setup.sh) | تثبيت الحزم الناقصة، SSH، عنوان ثابت، أدوات الضيف والوقت |
| تجهيز Proxmox أو VMware | [خطوات المضيف والضيف](debian/README.md#virtualization) | تفعيل xterm.js أو QEMU Guest Agent أو open-vm-tools |
| إعداد عنوان IPv4 قبل DNS | [static-ip.sh](debian/technitium/static-ip.sh) | متاح أيضًا من الخيار 5 في قائمة إعداد Debian |
| تثبيت Technitium | [install-technitium.sh](debian/technitium/install-technitium.sh) | بعد تثبيت عنوان الخادم ومراجعة المنافذ |
| السماح لشبكة باستخدام DNS | [allow-dns.py](debian/technitium/allow-dns.py) | راجع [حدود الوصول](debian/technitium/README.md) أولًا |

## تشغيل إعداد Debian

استخدم كونسول الـVM إن أمكن. ادخل بحساب root عبر `su -`. إذا لم يكن curl موجودًا، شغّل `apt-get update && apt-get install -y curl ca-certificates` أولًا.

الأوامر التالية تنزّل نسخة محددة وتتحقق من بصمتها. افتح الملف للمراجعة قبل تشغيله.

```bash
curl -fsSL https://raw.githubusercontent.com/egySTARx/meemscripts/66951bd16dfdaebdcc0a78924c9c4bb110a793dc/debian/setup.sh -o /root/meem-setup.sh &&
printf '%s  %s\n' '720d59d5690fa250be0b7336b30788bd183e84718787d1fe2a6681b4d3abc124' /root/meem-setup.sh | sha256sum -c - &&
bash /root/meem-setup.sh --status
```

بعد ظهور `OK` ومراجعة حالة الخادم، افتح القائمة التفاعلية.

```bash
bash /root/meem-setup.sh
```

> [!IMPORTANT]
> عند تجربة SSH افتح جلسة جديدة للتأكد ثم اكتب `KEEP` في الجلسة الأصلية. عند تغيير IPv4 اتصل بالعنوان الجديد ونفّذ `python3 /run/meem-ip/confirm` بصلاحية root خلال ثلاث دقائق. تعليمات الاسترجاع في [دليل Debian](debian/README.md#recovery).

## نطاق الدعم

- الإعداد التفاعلي مخصص لـ Debian 12 و13 مع systemd داخل VM أو على جهاز فعلي. لا تشغّله على مضيف Proxmox نفسه.
- يدعم تغيير IPv4 تكوين ifupdown البسيط بوصلة واحدة. يرفض التكوينات التي تديرها أدوات أخرى. بقية المهام مستقلة عن هذه الخطوة.
- الملفات القديمة في جذر المستودع باقية للتوافق. تجنّب استخدام `meemdeb.sh` كمدخل للإعداد الجديد فهو يشغّل تثبيت Webmin وZeroTier مباشرة. `meemradius.sh` فارغ حاليًا.
- راجع [سياسة الإبلاغ عن المشكلات الأمنية](SECURITY.md) قبل إرفاق سجلات أو صور.

## المساهمة والاختبار

شغّل `bash tests/check.sh` من نسخة المستودع. تتطلب الفحوص المحلية Bash وPython 3 وutil-linux. يستخدم اختبار OpenSSH مفاتيح مؤقتة متى توفر `sshd` ومجلد `/run/sshd`. تجري اختبارات GitHub داخل حاويات Debian معزولة. توثيق خطوات الاختبار الميداني موجود في [دليل التشغيل](debian/README.md#acceptance).

[موقع تكنوميم](https://technomeem.com) · [YouTube](https://www.youtube.com/@TechnoMeeM) · [Telegram](https://t.me/TechnoMeeM)
