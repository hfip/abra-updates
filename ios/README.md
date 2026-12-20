# أبرا OwnTV — نسخة آيفون وآيباد (iOS)

تطبيق iOS أصلي (SwiftUI) بروح أبرا OwnTV: مشغّل لقوائمك وإضافاتك أنت فقط.
**لا توجد قنوات ولا قوائم ولا مصادر محتوى مدمجة داخل التطبيق**؛ تضيف بنفسك
قائمة Xtream أو M3U (رابط أو ملف) وإضافات محتوى بروابط manifest الخاصة بها.
كتالوج Cinemeta العام يظهر للتصفح والبيانات الوصفية فقط، والمصادر تأتي
حصراً من إضافات المستخدم.

## المزايا

- قوائم متعددة Xtream/M3U مع تبديل القائمة النشطة واختبار اتصال، وكلمة
  مرور Xtream في Keychain فقط.
- رئيسية: تابع المشاهدة أولاً، مفضلة، أحدث أفلام/مسلسلات قائمتك، فئات البث.
- بث مباشر بفئات وشعارات وبحث عربي متسامح ودليل برامج الآن/التالي ومفضلة
  وترتيب فئات وقنوات يُحفظ فوراً.
- أفلام ومسلسلات بفئات وملصقات ومواسم وحلقات ومتابعة من موضعك وعلامة مشاهدة.
- إضافات محتوى Stremio يضيفها المستخدم: كتالوجات موسومة باسم الإضافة،
  بحث، ومصادر تُشغَّل مباشرة.
- مشغّل بمحركي VLC (افتراضي) وآبل مع تبديل داخل المشغّل، مسارات صوت وترجمة،
  أبعاد، سرعة، صورة داخل صورة لمشغّل آبل، وصوت بالخلفية.
- تعليق عربي فوق الصورة من قناة أي قائمة أو رابط أو ملف صوتي، إزاحة
  ±١/٥/١٠ ثوانٍ دون إيقاف الصورة، حفظ موازنة لكل زوج صورة+تعليق،
  وتنبيه اتصال واحد عند تطابق الاشتراك.
- تأخير صوت القناة نفسها: +٥ بضغطة و±٠٫٥ حتى ±١٥ ثانية، محفوظ لكل قناة.
- قنواتي الخمس: خانات تملؤها بنفسك، تشغيل رئيسي أو مصغّرة بصوتها فوق قناتك.
- بحث شامل، إعدادات محركات وبفر ومظهر، وسجل مشاكل منقّح قابل للنسخ.

## البناء

البناء عبر GitHub Actions (`.github/workflows/build-ios.yml`): عند دفع
تغييرات `ios/**` إلى `main` أو تشغيل يدوي، يُبنى IPA غير موقّع
(`AbraOwnTV-iOS`) على macOS مع XcodeGen وCocoaPods (MobileVLCKit 3.7.3).
وقّع الـIPA بشهادتك الخاصة قبل التثبيت. الحد الأدنى iOS 17.4، آيفون وآيباد.

محلياً على Mac:

```bash
brew install xcodegen cocoapods
bash ios/scripts/build_ipa.sh
```

## الترخيص

GPL-3.0. مبني على فكرة OwnTV مفتوح المصدر وتعديلات أبرا؛ كود هذه النسخة
مكتوب من الصفر لواجهة iOS. مكتبات VLC (MobileVLCKit/libVLC) برخصتها LGPL.

---

# Abra OwnTV — iPhone & iPad (iOS)

A native SwiftUI iOS app in the spirit of Abra OwnTV: a player for **your
own** playlists and addons only. **No channels, playlists, or content
sources are built in** — you add your own Xtream or M3U playlist (URL or
file) and your own Stremio addon manifest links. The public Cinemeta
catalog is shown for browsing/metadata only; streams come solely from
user-supplied addons.

Features: multiple playlists with Keychain-stored Xtream passwords,
continue watching first on Home, live TV with Arabic-tolerant search and
now/next EPG, movies/series with seasons/episodes and resume, user addons,
VLC (default) + AVPlayer engines with in-player switching, Arabic
commentary over the picture with ±1/5/10s shift and saved balance,
own-channel audio delay (+5 one-press, ±0.5 up to ±15s, per channel),
My Five Channels as main or mini overlay, global search, and a redacted
copyable problem log.

Build: GitHub Actions (`.github/workflows/build-ios.yml`) produces an
unsigned IPA artifact (`AbraOwnTV-iOS`) on macOS via XcodeGen + CocoaPods
(MobileVLCKit 3.7.3). Sign it with your own certificate before installing.
Minimum iOS 17.4, iPhone and iPad.

License: GPL-3.0, based on the open-source OwnTV concept and Abra
modifications; this iOS code is written from scratch. VLC libraries
(MobileVLCKit/libVLC) remain under their LGPL licence.
