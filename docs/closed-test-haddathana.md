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

1. **Test and release → App signing:** copy the SHA-1 and SHA-256 of the key Play really uses. The "Latest" copy buttons can show a key that is not used yet; see the 7 Dec note in the old app's history.
2. Add both to the Firebase Android app `1:305295927502:android:d7176815970f060cc8089f`, then refresh `android/app/google-services.json`.
3. Install the app from Play on a device. Check the signer with `apksigner verify --print-certs` on the installed APK, then try Google sign-in.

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

The opt-in link works only after Google approves the closed test.

## After that

- Count 14 days from when 12 or more testers have opted in, then apply for production.
- When most testers have moved over, unpublish the old app «طيِّب قلبك» and remove its Firebase Android app.
