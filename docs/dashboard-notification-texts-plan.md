# Notification texts from the dashboard

Planned and built 2026-11-30. Decisions taken with the owner:

- **A pinned slot wins.** A message pinned to a day's morning or evening slot reaches every reader that day. Personal lines only fill the slots that aren't pinned.
- **Notifications first.** This release covers every lock-screen notification. In-app texts (milestones, memorizing lines, today's steps, board lines, prompts) come in phase 2.
- **Admins edit, moderators view.** Moderators see every text and its preview but can't change it.

## What changes for the reader

Nothing visible on its own. The wording stays the same until an admin edits it. After an edit, a phone picks up the new wording the next time the app refreshes its reminders. That happens on an open at most once every 6 hours (`minRefreshInterval`), and right away when the reader's reading changes the plan. Notifications already queued on a phone that isn't opened keep their old wording. Changing that would need server push (FCM, see phase 3).

The one change readers do see: **a pinned message now wins its slot.** Before, a signed-in reader who read yesterday got «حديث اليوم» in the morning even on a day with a pinned message.

## The catalog

`lib/data/notifications/notification_catalog.dart` lists every notification once. The app and the dashboard share the same Flutter code, so both read this list. Each entry has:

- `key`: a stable id stored in Firestore. Never rename one.
- `tag`: the dashboard filter it belongs to
- `label`: its name
- `when`: when it's sent and to whom
- `channel`: the Android channel name
- the default title and body
- `placeholders`: each with a sample value for the preview
- `canDisable` and `editable`

| Tag | Key | Default title | Default body | If switched off |
|---|---|---|---|---|
| الصباح والمساء | `slot_morning` | رسالة الصباح | (from the pool) | can't be switched off |
| الصباح والمساء | `slot_evening` | تأمل المساء | (from the pool) | can't be switched off |
| تقدّم القراءة | `reading_today` | حديث اليوم | «{الحديث}»، {المدة} تقريباً. | the pool message goes out |
| تقدّم القراءة | `reading_evening_streak` | لم نقرأ اليوم بعد | {الاستمرارية}. حديث قصير قبل النوم؟ | the pool message goes out |
| تقدّم القراءة | `reading_grace` | لا بأس | فاتك أمس، واستمراريتك كما هي. نكمل اليوم؟ | the pool message goes out |
| تقدّم القراءة | `reading_place_kept` | مكانك محفوظ | توقفنا عند «{الحديث}». نكمل حين يناسبك. | the pool message goes out |
| حصاد الأسبوع | `harvest` | حصاد الأسبوع | {أيام القراءة} و{دقائق الأسبوع} مع الحديث. الأسبوع الماضي كانت {دقائق الأسبوع الماضي}. | Friday gets an ordinary morning |
| حصاد الأسبوع | `harvest_first_week` | حصاد الأسبوع | {أيام القراءة} و{دقائق الأسبوع} مع الحديث. | Friday gets an ordinary morning |
| المراجعة | `review_due` | مراجعة قصيرة | هل ما زلت تذكر «{الحديث}»؟ دقيقة واحدة تكفي. | no review reminder |
| المراجعة | `review_late` | مراجعة تنتظرك | ما زالت مراجعة «{الحديث}» تنتظرك. دقيقة واحدة تكفي. | no follow-up |
| المراجعة | `reviews_due` | مراجعات اليوم | حان موعد مراجعة {العدد}، {أولها} «{الحديث}». | the first one is named alone |
| المشاركات | `approval_one` | قُبلت رسالتك، جزاك الله خيراً | (the reader's own message) | no notification |
| المشاركات | `approval_many` | قُبلت رسائلك، جزاك الله خيراً | عدد الرسائل المقبولة: {العدد} | no notification |
| المشاركات | `reach_100` | وصلت رسالتك إلى ١٠٠ قارئ | كلمة كتبتها في دقيقة، وما زالت تصل. | no notification |
| مدمجة | `bundled_1..3` | رسالة الصباح / تأمل المساء | the 3 built-in messages | read-only |

Notes:

- **Placeholder names are Arabic**, so they read naturally inside the Arabic text an admin edits.
- **Counted placeholders** render the whole counted phrase, with the grammar handled in code: `{الاستمرارية}` becomes «٥ أيام متتالية» and `{المدة}` becomes «دقيقتان». An admin never has to deal with Arabic dual and plural forms.
- **Hadith not found.** The review texts also have a version for when the hadith can't be named. It stays in code as the safety net.
- **Built-in messages (مدمجة)** only reach a phone that has never reached the server, so the dashboard shows them read-only.
- **No voice rules on the admin's words.** The defaults are held to the voice rules by the static checks; what an admin types is theirs.

## Data and rules

`settings/notificationTexts`:

```
version: 7                       // +1 on each save
texts: {
  reading_today: {enabled, title, body, updatedAt, updatedBy},
  …                              // only keys an admin has changed or switched off
}
```

A key that's missing means the default.

`firestore.rules` lets **only admins** write this doc, and only:

- **one text per write**, checked in full: known fields, `enabled` a bool, `title`/`body` strings of at most 300 characters, `updatedAt` a timestamp.
- **keys from the catalog's list.** A static check keeps that list equal to `kEditableNotificationKeys`.

Checking every stored text on each write ran past the rules engine's evaluation limit once three had been edited. The Firestore emulator showed this, which is why it's one text per write. The dashboard saves one at a time anyway.

`tool/verify_rules.py` has the same cases for the live project. It saves the live doc first and puts it back afterwards.

## App side

- **`NotificationTexts`** (pure Dart) lays the overrides over the defaults. Any template it can't use (an unknown `{name}`, empty, or too long) gets the default instead.
- **`NotificationTextsStore`** reads the doc on each reminder refresh (one read) and caches it on the phone.
- **The planner** reads `ReminderFacts.texts`. A switched-off line leaves the slot to the next line that fits, or to the pool.
- **The scheduler** loads the texts before planning. It takes the slot titles from them and skips the planner for a slot whose pin holds.
- **The approval watcher** uses the texts and their switches.

## Dashboard

The «رسائل التنبيه» tab is now **«التنبيهات»**, with chips: الكل · الصباح والمساء · تقدّم القراءة · حصاد الأسبوع · المراجعة · المشاركات · مدمجة.

- **الكل** lists every notification, marked «موقوف» or «معدّل».
- **الصباح والمساء** holds the existing pool and calendar, with the two slot titles above them. The calendar now says a pinned message reaches every reader.
- **Every other tag** shows one card per notification, with:
  - when it's sent and to whom
  - its channel
  - the on/off switch
  - title and body fields
  - chips that insert placeholders at the cursor
  - a live preview filled with sample values (a broken template shows what readers would actually get)
  - Save, «تراجع عن التعديل» to undo unsaved edits, and «استعادة النص الأصلي» to restore the default
  - who last changed it, and when
- **Moderators** see everything read-only.

## Still to do by the owner

- **Deploy the rules:** `firebase deploy --only firestore:rules`, then `python tool/verify_rules.py`. Until then, the current rules let any moderator write this doc.
- **Rebuild and deploy the dashboard**, so the tab appears.
- **Ship an app build**, so phones read the texts.

## Later

- **Phase 2, in-app texts**, the same mechanism with more tags:
  - إنجازات القراءة
  - إنجازات الحفظ
  - خطوات اليوم
  - لوحة الأسبوع
  - دعوات وأذونات
- **Phase 3, server push (FCM)**: sending a notification from the dashboard right away, and updating wording already queued on phones that aren't opened.
- **Email texts** (Cloud Functions) can join the same catalog later.
