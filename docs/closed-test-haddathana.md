# Closed test for «حدّثنا» (com.prodktstudio.haddathana)

This is the new Play app (id 4974528568292921094). Its closed test starts the 12-testers / 14-days count again.

## The build

| | |
| --- | --- |
| File | `build/app/outputs/bundle/release/app-release.aab` (about 81 MB) |
| Built from | `main` at `c7c4558` (PRs #38, #39 and #40 merged) |
| Package | `com.prodktstudio.haddathana` |
| Version | 1.0.0, versionCode 1 |
| Label | حدّثنا |
| Signed by | upload key `haddathana-upload.jks`, SHA-1 `D6:62:0A:05:64:8E:3C:91:66:15:B3:34:B9:3F:DC:6D:73:25:F3:34` |
| Native debug symbols | included in the bundle, so Play needs no separate upload |

`flutter build appbundle` ends with "failed to strip debug symbols" on this PC. The Gradle build succeeds, and the message only means that Flutter's last check could not find `apkanalyzer`, which is not installed. The libraries in the bundle are stripped.

- **Release name:** `1.0.0 (1)`. Per the versioning rule, the Play release name matches versionName.
- **The next build is `1.0.1+2`.**

## Release notes (paste into Play, ar)

```
<ar>
أول إصدار باسم «حدّثنا»، وهو التطبيق الذي كان اسمه «طيِّب قلبك».
حسابك ومفضلتك ورحلتك كما هي، ادخل بالبريد نفسه أو بحساب Google نفسه.
وفيه أيضاً: تعديل الاسم والبريد من صفحة الحساب، وتذكير لمراجعة ما حفظته.
</ar>
```

## Play Console steps

1. **Test and release → Closed testing → Create track.** The name can be `Alpha`, like the old app.
2. **Testers:** tick the same email lists as the old app: Testers list, list 2, list3 and list 4. Set the feedback email to `prodktstudio@gmail.com`.
3. **Countries:** the same as the old app (178). "Select all" is the quickest.
4. **Create release:** upload the AAB, set the release name `1.0.0 (1)`, and paste the notes above.
5. **Store listing:** upload the icon `design/play-store/icon-512.png`, the feature graphic `design/play-store/feature-graphic-1024x500.png` and the phone screenshots.
6. **Publishing overview → Send for review.**

## Right after the first upload (before testers sign in)

Play re-signs the app with its own key, so Google sign-in only works once that key is in Firebase.

Done on 13 Dec 2026. Play lists three signing keys for this app, so all three pairs are registered in Firebase for Android app `1:305295927502:android:d7176815970f060cc8089f`, and `google-services.json` is refreshed:

| Key | SHA-1 | SHA-256 |
| --- | --- | --- |
| Previous signing key, first used 13 Dec 09:41 (in Digital Asset Links) | `BC:D6:AF:22:97:E1:4A:FC:6E:E7:2E:13:36:25:04:12:E7:81:7F:DB` | `4D:74:E1:77:…:87:F6:02:BE` |
| "In use" classical key | `5E:46:04:F9:F0:01:4A:5A:3E:A1:D9:2D:99:F8:D6:9F:E5:6C:A7:67` | `3B:86:0A:02:…:37:05:D1:6C` |
| "In use" post-quantum key | `1D:73:C8:DF:8B:B5:31:B2:B2:72:8A:0A:41:B9:7F:DB:D0:74:1F:BD` | `AA:71:26:65:…:EB:E8:D4:B8` |

Still to do once Google approves: install the app from Play on a device, check the signer with `apksigner verify --print-certs` on the installed APK, then try Google sign-in.

## Message to the testers (Arabic)

```
السلام عليكم ورحمة الله،

تطبيق «طيِّب قلبك» صار اسمه «حدّثنا»، وصار له رابط جديد في المتجر، لذلك نحتاج مساعدتكم مرة أخرى:

١. افتح هذا الرابط بنفس حساب Google المسجّل عندنا، واضغط «أصبح مختبِراً»:
https://play.google.com/apps/testing/com.prodktstudio.haddathana

٢. ثبّت «حدّثنا» من المتجر.

٣. ادخل بنفس البريد أو بحساب Google الذي كنت تستخدمه، وستجد مفضلتك ورحلتك كما هي.

٤. احذف «طيِّب قلبك» القديم، حتى لا تصلك التنبيهات مرتين.

ونرجو أن تُبقي التطبيق مثبّتاً أسبوعين على الأقل، فهذا شرط من Google قبل نشره للجميع.

جزاكم الله خيراً.
```

The opt-in link works only after Google approves the closed test. Release 1.0.0 was sent for review on 13 Dec 2026, to the four email lists (Testers list, list 2, list3, list 4) in 178 countries. Google approved and published it the same day, so both links are live: the web opt-in link above, and on Android `https://play.google.com/store/apps/details?id=com.prodktstudio.haddathana`.

## After that

- Count 14 days from when 12 or more testers have opted in, then apply for production.
- When most testers have moved over, unpublish the old app «طيِّب قلبك» and remove its Firebase Android app.
