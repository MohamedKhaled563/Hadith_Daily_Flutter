# Notification texts from the dashboard — plan

2026-11-30. Decisions taken with the owner:

- **A pinned slot wins.** A message pinned to a day's morning or evening slot reaches every reader that day. Personal lines only fill the slots that aren't pinned.
- **Notifications first.** This release covers every lock-screen notification. In-app texts (milestones, memorizing lines, today's steps, board lines, prompts) come in phase 2.
- **Admins edit, moderators view.** Moderators see every text and its preview but can't change it.

## What changes for the reader

Nothing visible on its own. The wording stays the same until an admin edits it. After an edit, a phone picks up the new wording the next time the app opens and refreshes. That happens at most once every 6 hours per open (`minRefreshInterval`), and right away when the reader's reading changes the plan. Notifications already queued on a phone that isn't opened keep their old wording. Changing that would need server push (FCM, see phase 3).

## The catalog (one source for app and dashboard)

There's a new file, `lib/data/notifications/notification_catalog.dart`. The dashboard is built from the same Flutter code (`main_dashboard.dart`), so the app and the dashboard read the same list. Each entry has:

- `key`: a stable id stored in Firestore
- `tag`: the tag it's filtered under in the dashboard
- `label`: an Arabic name, and a line saying **when it's sent and to whom**
- `channel`: the Android channel it's sent on
- the default `title` and `body`: today's wording from `JourneyCopy`, rewritten as templates
- `placeholders`: each with a sample value for the preview
- `canDisable`: whether it can be switched off for everyone

| Tag | Key | Default title | Default body (template) | Placeholders | If switched off |
|---|---|---|---|---|---|
| الصباح والمساء | `slot_morning` | رسالة الصباح | (from the pool) | — | can't be switched off |
| الصباح والمساء | `slot_evening` | تأمل المساء | (from the pool) | — | can't be switched off |
| تقدّم القراءة | `reading_today` | حديث اليوم | «{hadith}»، {minutes} تقريباً. | hadith, minutes | the pool message goes out instead |
| تقدّم القراءة | `reading_evening_streak` | لم نقرأ اليوم بعد | {streak}. حديث قصير قبل النوم؟ | streak | the pool message goes out instead |
| تقدّم القراءة | `reading_grace` | لا بأس | فاتك أمس، واستمراريتك كما هي. نكمل اليوم؟ | — | the pool message goes out instead |
| تقدّم القراءة | `reading_place_kept` | مكانك محفوظ | توقفنا عند «{hadith}». نكمل حين يناسبك. | hadith | the pool message goes out instead |
| حصاد الأسبوع | `harvest` | حصاد الأسبوع | {days} و{minutes} مع الحديث. الأسبوع الماضي كانت {lastWeekMinutes}. | days, minutes, lastWeekMinutes | the pool message goes out instead |
| حصاد الأسبوع | `harvest_first_week` | (same as `harvest`) | {days} و{minutes} مع الحديث. | days, minutes | the pool message goes out instead |
| المراجعة | `review_due` | مراجعة قصيرة | هل ما زلت تذكر «{hadith}»؟ دقيقة واحدة تكفي. | hadith | no review reminder |
| المراجعة | `review_late` | مراجعة تنتظرك | ما زالت مراجعة «{hadith}» تنتظرك. دقيقة واحدة تكفي. | hadith | no follow-up reminder |
| المراجعة | `reviews_due` | مراجعات اليوم | حان موعد مراجعة {count}، {first} «{hadith}». | count, first, hadith | no review reminder |
| المشاركات | `approval_one` | قُبلت رسالتك، جزاك الله خيراً | (the reader's own message, not editable) | — | no approval notification |
| المشاركات | `approval_many` | قُبلت رسائلك، جزاك الله خيراً | عدد الرسائل المقبولة: {count} | count | no approval notification |
| المشاركات | `reach_100` | وصلت رسالتك إلى ١٠٠ قارئ | كلمة كتبتها في دقيقة، وما زالت تصل. | — | no notification |
| مدمجة | `fallback_1..3` | رسالة الصباح / تأمل المساء | the 3 built-in messages | — | **read-only**, see below |

Notes:

- **Counted placeholders** render the whole counted phrase, with the grammar handled in code: `{streak}` becomes «٣ أيام متتالية», `{minutes}` becomes «دقيقتان», `{count}` becomes «حديثين». An admin never has to deal with Arabic dual and plural forms.
- **Hadith not found.** The review texts also have a version for when the hadith can't be named. It's kept in code as the safety net, not shown in the dashboard.
- **Built-in messages (مدمجة)** are only used on a phone that has never reached the server, so a dashboard edit can't reach them. The dashboard shows them, marked «تتغيّر مع تحديث التطبيق».

## Data and rules

There's one new document, `settings/notificationTexts`: one cheap read per refresh, readable by everyone like the other `settings/` docs.

```
version: 7                       // +1 on each save
texts: {
  reading_today: {enabled: true, title: '…', body: '…', updatedAt, updatedBy},
  …                              // only the keys an admin has changed or switched off
}
```

A key that's missing means the default from the catalog.

`firestore.rules`: `settings/{settingId}` currently lets moderators write any settings doc. I'll add a carve-out so that **only admins** may write `notificationTexts`, and only with valid content:

- keys from a fixed list
- `title`/`body` strings of at most 300 characters
- `enabled` must be a bool
- `version` must be an int

I'll add cases to `tool/verify_rules.py` for an admin write, a moderator who is refused, and a malformed doc that is refused. Deploying the rules is a separate step, and I'll ask before doing it.

## App side

1. **`NotificationTexts`** (new, in `lib/data/notifications/`): it loads the doc and caches it in SharedPreferences, the same way the pool is cached in `_loadPool`. It falls back to the cache, then to the catalog defaults, and never throws. `render(key, values)` fills the placeholders. It **falls back to the default** for any template that:
   - names a placeholder that type doesn't have,
   - comes out empty, or
   - is over the length limit.

   So a typo in the dashboard can't send a broken notification.
2. **Planner stays pure.** `ReminderFacts` gets a `texts` field, and `planReminder` / `planReviewReminder` call `texts.render(...)` instead of `JourneyCopy.*`. A switched-off type returns null, so the slot goes back to the pool (or, for reviews, nothing goes out). `JourneyCopy`'s notification methods become the catalog's defaults, so the existing planner tests keep passing as they are.
3. **Pin wins.** In `NotificationScheduler.reschedule`, a slot pinned in `settings/notificationSchedule` for that day skips `planner` and uses the pinned pool message. The morning and evening titles come from `slot_morning` / `slot_evening`.
4. **Approvals and reach**: `SubmissionApprovalWatcher` uses `texts` for its titles and bodies, and honours their switches.
5. **Refresh**: texts are loaded inside `reschedule` next to the pool and schedule, so no new refresh path is needed.

## Dashboard side

The «رسائل التنبيه» tab is renamed **«التنبيهات»** and gets a row of tag chips at the top:

**الكل · الصباح والمساء · تقدّم القراءة · حصاد الأسبوع · المراجعة · المشاركات · مدمجة**

- **الصباح والمساء** shows today's pool and calendar as they are, plus the two editable slot titles. The calendar gets one line: «الرسالة المثبتة تصل إلى جميع القراء ذلك اليوم».
- **Every other tag** shows one card per text, with:
  - the tag, the name, and the «متى يصل ولمن» line
  - the Android channel it's sent on
  - the on/off switch
  - title and body fields with chips that insert placeholders
  - a **live preview** drawn as a phone notification, filled with sample values
  - «استعادة النص الأصلي» (restore the default)
  - who last edited it, and when
- **Moderators** see everything read-only.
- **Saving** writes only the changed keys and bumps `version` in the same write. A bad template is caught before saving, with a message the admin can act on: «العنصر {xyz} غير معروف لهذا التنبيه».
- **No voice rules are enforced on the admin's own words.** The static checks keep covering the defaults in code.

## Tests

- **Catalog**: every default renders with its own sample values and uses only its declared placeholders. The static voice checks cover the defaults.
- **`NotificationTexts`**: covers the following.
  - overrides, switches, and an unknown placeholder or empty template falling back to the default
  - a corrupt cache falling back to the defaults
  - offline use falling back to the cache
- **Planner suite**: an overridden wording comes through, and a switched-off type falls back to the pool (or no review).
- **Scheduler suite**: a pinned day keeps the pool message for a signed-in reader who has a personal line due, an unpinned day still gets the personal line, and the slot titles come from texts.
- **Approval suite**: overridden titles are used, and a switched-off approval or reach sends nothing.
- **Dashboard**: a widget test for filtering by tag, the read-only view for moderators, and template validation.
- **Rules**: `tool/verify_rules.py` against the emulator.

## Order of work

0. **Land the review-reminder work** that's uncommitted on `main` first. This plan builds on its separate review reminder. It goes on its own branch and PR.
1. Catalog, `NotificationTexts`, and tests.
2. Planner, scheduler (including pin wins), and approval watcher wired to texts, with tests.
3. Rules and `verify_rules.py`.
4. The dashboard «التنبيهات» tab with tags, cards and preview.
5. Run on the test phone as a signed-in reader. Edit a text in the dashboard, reopen the app, and confirm the new wording is queued. Check that a pinned day beats «حديث اليوم».
6. One branch and PR for steps 1–5. Deploy the rules after the owner says yes.

## Later

- **Phase 2, in-app texts**, the same mechanism with more tags:
  - إنجازات القراءة: the five milestones stay the owner's words, now editable
  - إنجازات الحفظ
  - خطوات اليوم
  - لوحة الأسبوع
  - دعوات وأذونات
- **Phase 3, server push (FCM)**: sending a notification from the dashboard right away, and updating wording already queued on phones that aren't opened. The project is on Blaze now, so this is possible, but it's a separate piece of work (FCM setup, APNs, a function to send).
- **Email texts** (Cloud Functions) can join the same catalog later.
