"""Exercises the deployed firestore.rules against real allow/deny cases.

Unlike the Admin SDK (which ignores security rules entirely), this mints a
custom token for a throwaway test uid, exchanges it for a real ID token via
the Identity Toolkit REST API, and issues raw Firestore REST calls with
that token — the same path a signed-in client goes through, so a PASS here
means the rule actually enforces what its comment in firestore.rules says.

There's no Firebase Rules Unit Testing SDK here (that's a Node package;
this project has no Node tooling) — this is the from-scratch equivalent,
kept as a plain script so it's easy to re-run after any rules change.

    python tool/verify_rules.py

Requires: pip install firebase-admin requests
"""

from __future__ import annotations

import sys
import time
import uuid
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")

ROOT = Path(__file__).resolve().parent.parent
SERVICE_ACCOUNT_KEY = ROOT / "secrets" / "service-account.json"
PROJECT = "hadithdaily-5fc06"
API_KEY = "AIzaSyA1jc9xLvrPYS-Svye4q8zXAhAAUhPZbj0"  # web app key, public by design

import firebase_admin
import google.auth
import google.auth.transport.requests
import requests
from firebase_admin import auth, credentials

cred = credentials.Certificate(str(SERVICE_ACCOUNT_KEY))
app = firebase_admin.initialize_app(cred)

FIRESTORE_URL = (
    f"https://firestore.googleapis.com/v1/projects/{PROJECT}"
    "/databases/(default)/documents"
)

# Admin/bootstrap writes below go over plain REST with the service account's
# own OAuth token rather than the google-cloud-firestore (gRPC) client:
# service-account-authenticated requests bypass security rules the same way
# regardless of transport, and some sandboxes only allow outbound HTTPS, not
# raw gRPC — REST keeps this script portable to those.
_admin_creds, _ = google.auth.load_credentials_from_file(
    str(SERVICE_ACCOUNT_KEY),
    scopes=["https://www.googleapis.com/auth/cloud-platform"],
)
_admin_creds.refresh(google.auth.transport.requests.Request())


def admin_headers() -> dict:
    return {"Authorization": f"Bearer {_admin_creds.token}"}


def admin_set(collection: str, doc_id: str, fields: dict) -> None:
    requests.patch(
        f"{FIRESTORE_URL}/{collection}/{doc_id}",
        json={"fields": _encode_fields(fields)},
        headers=admin_headers(),
    ).raise_for_status()


def admin_update(collection: str, doc_id: str, fields: dict) -> None:
    mask = "&".join(f"updateMask.fieldPaths={k}" for k in fields)
    requests.patch(
        f"{FIRESTORE_URL}/{collection}/{doc_id}?{mask}",
        json={"fields": _encode_fields(fields)},
        headers=admin_headers(),
    ).raise_for_status()


def admin_delete(collection: str, doc_id: str) -> None:
    requests.delete(f"{FIRESTORE_URL}/{collection}/{doc_id}", headers=admin_headers())

_passed = 0
_failed = 0


def check(label: str, got_ok: bool, want_ok: bool) -> None:
    global _passed, _failed
    ok = got_ok == want_ok
    _passed += ok
    _failed += not ok
    status = "PASS" if ok else "FAIL"
    verb = "allowed" if got_ok else "denied"
    expect = "allow" if want_ok else "deny"
    print(f"[{status}] {label} — {verb} (expected {expect})")


def test_email(uid: str) -> str:
    return f"{uid}@example.test"


def id_token_for(uid: str, verified: bool = True) -> str:
    # Phase 21: shared writes need email_verified in the token, which a bare
    # custom token never carries. So the throwaway account is given an
    # address (and, by default, a confirmed one) before signing in; the ID
    # token then carries email and email_verified like a real reader's.
    try:
        auth.update_user(uid, email=test_email(uid), email_verified=verified)
    except auth.UserNotFoundError:
        auth.create_user(uid=uid, email=test_email(uid), email_verified=verified)
    custom_token = auth.create_custom_token(uid).decode()
    resp = requests.post(
        f"https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key={API_KEY}",
        json={"token": custom_token, "returnSecureToken": True},
    )
    resp.raise_for_status()
    return resp.json()["idToken"]


def rest_headers(id_token: str | None) -> dict:
    return {"Authorization": f"Bearer {id_token}"} if id_token else {}


def create_doc(collection: str, fields: dict, id_token: str | None) -> requests.Response:
    body = {"fields": _encode_fields(fields)}
    return requests.post(
        f"{FIRESTORE_URL}/{collection}", json=body, headers=rest_headers(id_token)
    )


def _encode_value(v):
    if isinstance(v, bool):
        return {"booleanValue": v}
    if isinstance(v, int):
        return {"integerValue": str(v)}
    if isinstance(v, str):
        return {"stringValue": v}
    if isinstance(v, dict):
        return {"mapValue": {"fields": _encode_fields(v)}}
    if isinstance(v, list):
        return {"arrayValue": {"values": [_encode_value(item) for item in v]}}
    raise TypeError(type(v))


def _encode_fields(fields: dict) -> dict:
    return {k: _encode_value(v) for k, v in fields.items()}


def sweep_test_messages() -> None:
    """Removes anything a previous interrupted run left in communityMessages."""
    resp = requests.get(
        f"{FIRESTORE_URL}/communityMessages",
        params={"pageSize": 300},
        headers=admin_headers(),
    )
    if resp.status_code != 200:
        return
    for doc in resp.json().get("documents", []):
        author = doc.get("fields", {}).get("authorName", {}).get("stringValue")
        if author == "Rules Test":
            doc_id = doc["name"].rsplit("/", 1)[-1]
            admin_delete("communityMessages", doc_id)
            print(f"  (swept a leftover test message: {doc_id})")


def commit_create(path: str, fields: dict, id_token: str) -> requests.Response:
    """Creates a doc with `createdAt` set to the server's request time, the
    REST equivalent of FieldValue.serverTimestamp()."""
    name = f"projects/{PROJECT}/databases/(default)/documents/{path}"
    return requests.post(
        f"{FIRESTORE_URL}:commit",
        json={
            "writes": [
                {
                    "update": {"name": name, "fields": _encode_fields(fields)},
                    "updateTransforms": [
                        {"fieldPath": "createdAt", "setToServerValue": "REQUEST_TIME"}
                    ],
                    "currentDocument": {"exists": False},
                }
            ]
        },
        headers=rest_headers(id_token),
    )


def verify_phase_21(uid_a: str, token_a: str) -> None:
    """An unconfirmed email account can read and keep its own things, but
    cannot do anything other readers would see; and nobody can write an
    address that isn't their own."""
    uid_c = f"rules-test-c-{uuid.uuid4().hex[:8]}"
    token_c = id_token_for(uid_c, verified=False)
    try:
        resp = create_doc(
            "communityMessages",
            {
                "authorUid": uid_c,
                "authorName": "غير مؤكد",
                "message": "رسالة اختبار",
                "hadithNumber": 1,
                "status": "pending",
                "likeCount": 0,
            },
            token_c,
        )
        check("unconfirmed account submits a community post", resp.status_code == 200, False)

        resp = create_doc(
            "feedbackMessages",
            {
                "authorUid": uid_c,
                "userName": "غير مؤكد",
                "userEmail": test_email(uid_c),
                "message": "ملاحظة",
                "read": False,
            },
            token_c,
        )
        check("unconfirmed account sends feedback", resp.status_code == 200, False)

        resp = create_doc(
            "feedbackMessages",
            {
                "authorUid": uid_a,
                "userName": "منتحل",
                "userEmail": "someone.else@example.com",
                "message": "ملاحظة",
                "read": False,
            },
            token_a,
        )
        check("feedback 'from' an address that isn't yours", resp.status_code == 200, False)

        resp = commit_create(
            f"users/{uid_c}",
            {"displayName": "مستخدم", "email": "ceo@example.com"},
            token_c,
        )
        check("profile doc with someone else's address", resp.status_code == 200, False)

        resp = commit_create(
            f"users/{uid_c}",
            {"displayName": "مستخدم", "email": test_email(uid_c)},
            token_c,
        )
        check("unconfirmed account creates its own profile doc", resp.status_code == 200, True)
    finally:
        admin_delete("users", uid_c)
        try:
            auth.delete_user(uid_c)
        except auth.UserNotFoundError:
            pass


def verify_notification_texts(uid_a: str, token_a: str, token_admin: str) -> None:
    """settings/notificationTexts: admins write it, nobody else, and only in
    the shape notification_catalog.dart reads.

    This is the live doc the phones read, so whatever is there is saved first
    and put back afterwards, exactly as it was."""
    print("\n== settings/notificationTexts (admin-only notification words) ==")
    url = f"{FIRESTORE_URL}/settings/notificationTexts"
    saved = requests.get(url, headers=admin_headers())
    original = saved.json().get("fields") if saved.status_code == 200 else None

    def put(fields: dict, token: str | None) -> requests.Response:
        return requests.patch(
            url, json={"fields": fields}, headers=rest_headers(token)
        )

    def text(**entry) -> dict:
        return {"mapValue": {"fields": entry}}

    def doc(texts: dict, **extra) -> dict:
        return {
            "version": {"integerValue": "1"},
            "texts": {"mapValue": {"fields": texts}},
            **extra,
        }

    today = text(
        enabled={"booleanValue": True},
        title={"stringValue": "حديث اليوم"},
        body={"stringValue": "«{الحديث}»، {المدة} تقريباً."},
        updatedAt={"timestampValue": "2026-11-30T08:00:00Z"},
        updatedBy={"stringValue": "admin@test"},
    )
    valid = doc({"reading_today": today})

    # Each write may change one text only, so the cases start from no doc.
    admin_delete("settings", "notificationTexts")
    try:
        resp = requests.get(url)
        check("anyone reads the notification texts", resp.status_code in (200, 404), True)

        check("admin saves notification texts", put(valid, token_admin).status_code == 200, True)
        check("ordinary reader saves notification texts", put(valid, token_a).status_code == 200, False)
        check("signed-out client saves notification texts", put(valid, None).status_code == 200, False)

        admin_update("users", uid_a, {"role": "moderator"})
        try:
            check("moderator saves notification texts", put(valid, token_a).status_code == 200, False)
            resp = requests.delete(url, headers=rest_headers(token_a))
            check("moderator deletes notification texts", resp.status_code == 200, False)
        finally:
            admin_update("users", uid_a, {"role": "user"})

        # Each on top of the saved text, so only the one thing named is wrong.
        bad = {
            "a key the app does not know": doc({"reading_today": today, "made_up": text(title={"stringValue": "x"})}),
            "a title over 300 characters": doc({"reading_today": text(title={"stringValue": "ا" * 301})}),
            "a switch that is not a bool": doc({"reading_today": today, "reach_100": text(enabled={"stringValue": "no"})}),
            "an unknown field in a text": doc({"reading_today": today, "reach_100": text(color={"stringValue": "red"})}),
            "an unknown top-level field": doc({"reading_today": today}, extra={"stringValue": "x"}),
            "a version that is not a number": {
                "version": {"stringValue": "1"},
                "texts": {"mapValue": {"fields": {"reading_today": today}}},
            },
        }
        for label, fields in bad.items():
            check(f"admin saves notification texts with {label}", put(fields, token_admin).status_code == 200, False)

        # A second text on top of the first, the way the dashboard saves.
        both = doc({"reading_today": today, "reach_100": text(enabled={"booleanValue": False})})
        check("admin switches off a second notification", put(both, token_admin).status_code == 200, True)
        three = doc({
            "reading_today": today,
            "review_due": text(title={"stringValue": "مراجعة"}),
            "review_late": text(title={"stringValue": "مراجعة"}),
        })
        check("admin changes two texts in one write", put(three, token_admin).status_code == 200, False)

        resp = requests.delete(url, headers=rest_headers(token_admin))
        check("admin deletes notification texts", resp.status_code == 200, True)
    finally:
        if original is None:
            admin_delete("settings", "notificationTexts")
        else:
            requests.patch(
                url, json={"fields": original}, headers=admin_headers()
            ).raise_for_status()
            print("  (put the live notification texts back as they were)")


def main() -> int:
    uid_a = f"rules-test-a-{uuid.uuid4().hex[:8]}"
    uid_b = f"rules-test-b-{uuid.uuid4().hex[:8]}"
    uid_admin = f"rules-test-admin-{uuid.uuid4().hex[:8]}"

    # roleOf() in firestore.rules (phase 11) does get(users/{uid}) for the
    # caller's own role — in the real app every signed-in user always has
    # that doc (AuthService._ensureUserDoc creates it at sign-in), so these
    # throwaway test accounts need the same bootstrap or every isModerator()/
    # isAdmin() check below would hit a missing document instead of a real
    # allow/deny decision.
    admin_set("users", uid_a, {"email": "a@test", "role": "user"})
    admin_set("users", uid_b, {"email": "b@test", "role": "user"})
    admin_set("users", uid_admin, {"email": "admin@test", "role": "admin"})

    token_a = id_token_for(uid_a)
    token_b = id_token_for(uid_b)
    token_admin = id_token_for(uid_admin)

    print("== users/{uid} role management (phase 11) ==")

    # An admin promoting someone else to moderator — allowed.
    resp = requests.patch(
        f"{FIRESTORE_URL}/users/{uid_b}?updateMask.fieldPaths=role",
        json={"fields": _encode_fields({"role": "moderator"})},
        headers=rest_headers(token_admin),
    )
    check("admin promotes another user to moderator", resp.status_code == 200, True)
    # Put it back so later checks start from a known 'user' state.
    admin_update("users", uid_b, {"role": "user"})

    # A plain (non-admin) user trying to promote someone else — denied.
    resp = requests.patch(
        f"{FIRESTORE_URL}/users/{uid_b}?updateMask.fieldPaths=role",
        json={"fields": _encode_fields({"role": "admin"})},
        headers=rest_headers(token_a),
    )
    check("non-admin tries to promote another user", resp.status_code == 200, False)

    # A moderator (not admin) trying to promote someone else — denied;
    # only isAdmin() may change role, isModerator() isn't enough.
    admin_update("users", uid_a, {"role": "moderator"})
    resp = requests.patch(
        f"{FIRESTORE_URL}/users/{uid_b}?updateMask.fieldPaths=role",
        json={"fields": _encode_fields({"role": "admin"})},
        headers=rest_headers(token_a),
    )
    check("moderator (non-admin) tries to promote another user", resp.status_code == 200, False)
    admin_update("users", uid_a, {"role": "user"})

    # An admin trying to change their OWN role — denied (self-demotion
    # lockout guard: uid != request.auth.uid in the rule).
    resp = requests.patch(
        f"{FIRESTORE_URL}/users/{uid_admin}?updateMask.fieldPaths=role",
        json={"fields": _encode_fields({"role": "user"})},
        headers=rest_headers(token_admin),
    )
    check("admin tries to change their own role", resp.status_code == 200, False)

    # A user renaming themselves — still allowed (unrelated to role).
    resp = requests.patch(
        f"{FIRESTORE_URL}/users/{uid_a}?updateMask.fieldPaths=displayName",
        json={"fields": _encode_fields({"displayName": "Renamed"})},
        headers=rest_headers(token_a),
    )
    check("user renames themselves", resp.status_code == 200, True)

    print("\n== usernames (phase 13) ==")

    # Signed-out client checking availability of an unclaimed name — allowed
    # (this is the whole point: the sign-up screen has no account yet).
    resp = requests.get(f"{FIRESTORE_URL}/usernames/ahmed-test", headers=rest_headers(None))
    check("signed-out user reads an unclaimed name", resp.status_code == 200, False)
    # A 404 from Firestore's GET is still an "allowed read of a missing doc"
    # rather than a permission error — confirm that's actually why it failed.
    if resp.status_code != 200:
        check("...and it's a 404 (missing), not permission-denied", resp.status_code == 404, True)

    # User A claims a name for themselves — allowed.
    resp = requests.patch(
        f"{FIRESTORE_URL}/usernames/ahmed-test",
        json={"fields": _encode_fields({"uid": uid_a})},
        headers=rest_headers(token_a),
    )
    check("user claims a username for their own uid", resp.status_code == 200, True)

    # Signed-out client can now see the name is taken.
    resp = requests.get(f"{FIRESTORE_URL}/usernames/ahmed-test", headers=rest_headers(None))
    check("signed-out user reads a claimed name", resp.status_code == 200, True)

    # User B tries to claim the same name — must be denied (already exists,
    # and update is blocked outright).
    resp = requests.patch(
        f"{FIRESTORE_URL}/usernames/ahmed-test",
        json={"fields": _encode_fields({"uid": uid_b})},
        headers=rest_headers(token_b),
    )
    check("second user claims an already-taken username", resp.status_code == 200, False)

    # User B claims someone else's uid on a fresh name — must be denied.
    resp = requests.patch(
        f"{FIRESTORE_URL}/usernames/impersonated-test",
        json={"fields": _encode_fields({"uid": uid_a})},
        headers=rest_headers(token_b),
    )
    check("claim a fresh username with someone else's uid", resp.status_code == 200, False)

    # Unauthenticated claim attempt — must be denied.
    resp = requests.patch(
        f"{FIRESTORE_URL}/usernames/anon-test",
        json={"fields": _encode_fields({"uid": uid_a})},
        headers=rest_headers(None),
    )
    check("claim a username while signed out", resp.status_code == 200, False)

    # Rules block update outright, and allow delete only to the uid that
    # holds the name (see the account-deletion section at the end) — clean up
    # through the service account's own admin access, which bypasses rules
    # entirely, so a re-run doesn't find these names already claimed.
    for name in ("ahmed-test", "impersonated-test", "anon-test"):
        admin_delete("usernames", name)

    print("\n== notificationMessages (phase 12) ==")

    # A moderator/admin creating a valid notification message — allowed.
    resp = create_doc(
        "notificationMessages",
        {"text": "رسالة تنبيه قصيرة", "order": 0, "active": True},
        token_admin,
    )
    check("moderator/admin creates a notification message", resp.status_code == 200, True)
    notif_doc_name = resp.json().get("name") if resp.status_code == 200 else None

    # A plain user creating one — denied.
    resp = create_doc(
        "notificationMessages",
        {"text": "محاولة غير مصرح بها", "order": 1, "active": True},
        token_a,
    )
    check("plain user creates a notification message", resp.status_code == 200, False)

    # Oversized text (phase 12 hardening) — denied.
    resp = create_doc(
        "notificationMessages",
        {"text": "x" * 301, "order": 2, "active": True},
        token_admin,
    )
    check("notification message text over 300 chars", resp.status_code == 200, False)

    # Any signed-in user can read the pool — every device needs it to
    # schedule its own notifications.
    if notif_doc_name:
        notif_doc_id = notif_doc_name.rsplit("/", 1)[-1]
        resp = requests.get(
            f"{FIRESTORE_URL}/notificationMessages/{notif_doc_id}",
            headers=rest_headers(token_a),
        )
        check("signed-in user reads a notification message", resp.status_code == 200, True)

        resp = requests.delete(
            f"{FIRESTORE_URL}/notificationMessages/{notif_doc_id}",
            headers=rest_headers(token_admin),
        )
        check("moderator/admin deletes a notification message", resp.status_code == 200, True)

    # Signed-out read — allowed, and deliberately so. This case used to expect
    # a deny, written when the app still had a sign-in wall. Guest browsing
    # removed that wall, and the notification scheduler runs on a guest device
    # too: with the read closed, every guest silently fell back to the bundled
    # message pool. The assertion that matters now is the write, below.
    resp = requests.get(f"{FIRESTORE_URL}/notificationMessages", headers=rest_headers(None))
    check("signed-out user lists notification messages", resp.status_code == 200, True)

    print("\n== phase 16: dailyMessages/notificationMessages moderator-creates/admin-edits ==")

    # uid_a plays moderator for this section only — demoted back to 'user'
    # at the end so later sections (which assume uid_a starts as 'user')
    # aren't affected.
    admin_update("users", uid_a, {"role": "moderator"})
    token_a_mod = id_token_for(uid_a)

    # A moderator creating a dailyMessages doc — still allowed (unchanged).
    resp = create_doc(
        "dailyMessages",
        {"hadithNumber": 1, "arabic": "رسالة يومية من مشرف", "order": 150},
        token_a_mod,
    )
    check("moderator creates a dailyMessages doc", resp.status_code == 200, True)
    daily_doc_name = resp.json().get("name") if resp.status_code == 200 else None

    if daily_doc_name:
        daily_doc_id = daily_doc_name.rsplit("/", 1)[-1]

        # A moderator (non-admin) editing that doc — must now be denied.
        resp = requests.patch(
            f"{FIRESTORE_URL}/dailyMessages/{daily_doc_id}?updateMask.fieldPaths=arabic",
            json={"fields": _encode_fields({"arabic": "تعديل من مشرف"})},
            headers=rest_headers(token_a_mod),
        )
        check("moderator (non-admin) edits an existing dailyMessages doc", resp.status_code == 200, False)

        # A moderator (non-admin) deleting that doc — must now be denied.
        resp = requests.delete(
            f"{FIRESTORE_URL}/dailyMessages/{daily_doc_id}", headers=rest_headers(token_a_mod)
        )
        check("moderator (non-admin) deletes an existing dailyMessages doc", resp.status_code == 200, False)

        # An admin editing that same doc — still allowed.
        resp = requests.patch(
            f"{FIRESTORE_URL}/dailyMessages/{daily_doc_id}?updateMask.fieldPaths=arabic",
            json={"fields": _encode_fields({"arabic": "تعديل من مدير"})},
            headers=rest_headers(token_admin),
        )
        check("admin edits an existing dailyMessages doc", resp.status_code == 200, True)

        # An admin deleting it — allowed (cleanup).
        resp = requests.delete(
            f"{FIRESTORE_URL}/dailyMessages/{daily_doc_id}", headers=rest_headers(token_admin)
        )
        check("admin deletes a dailyMessages doc", resp.status_code == 200, True)

    # A moderator creating a notificationMessages doc — still allowed.
    resp = create_doc(
        "notificationMessages",
        {"text": "رسالة تنبيه من مشرف", "order": 5, "active": True},
        token_a_mod,
    )
    check("moderator creates a notificationMessages doc", resp.status_code == 200, True)
    notif_doc_name2 = resp.json().get("name") if resp.status_code == 200 else None

    if notif_doc_name2:
        notif_doc_id2 = notif_doc_name2.rsplit("/", 1)[-1]

        # A moderator (non-admin) editing it — must now be denied.
        resp = requests.patch(
            f"{FIRESTORE_URL}/notificationMessages/{notif_doc_id2}?updateMask.fieldPaths=text",
            json={"fields": _encode_fields({"text": "تعديل من مشرف"})},
            headers=rest_headers(token_a_mod),
        )
        check("moderator (non-admin) edits an existing notificationMessages doc", resp.status_code == 200, False)

        # A moderator (non-admin) deleting it — must now be denied.
        resp = requests.delete(
            f"{FIRESTORE_URL}/notificationMessages/{notif_doc_id2}", headers=rest_headers(token_a_mod)
        )
        check("moderator (non-admin) deletes an existing notificationMessages doc", resp.status_code == 200, False)

        # An admin deleting it — allowed (cleanup).
        resp = requests.delete(
            f"{FIRESTORE_URL}/notificationMessages/{notif_doc_id2}", headers=rest_headers(token_admin)
        )
        check("admin deletes a notificationMessages doc", resp.status_code == 200, True)

    admin_update("users", uid_a, {"role": "user"})

    print("\n== communityMessages create ==")

    # An interrupted run leaves its pending submission behind, and it
    # then sits in the real moderation queue looking like a real
    # submission. The happy path still deletes it below; this makes a
    # crashed run heal itself on the next one rather than needing
    # someone to notice it in the dashboard.
    sweep_test_messages()

    # Valid pending submission by its own author — should be allowed.
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_a,
            "authorName": "Rules Test",
            "hadithNumber": 7,
            "message": "رسالة اختبار صالحة",
            "status": "pending",
            "likeCount": 0,
        },
        token_a,
    )
    check("valid pending create by own author", resp.status_code == 200, True)
    created_name = resp.json().get("name") if resp.status_code == 200 else None

    # Claiming someone else's uid as author — must be denied.
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_b,
            "authorName": "Rules Test",
            "hadithNumber": 7,
            "message": "انتحال هوية",
            "status": "pending",
            "likeCount": 0,
        },
        token_a,
    )
    check("create claiming another uid as author", resp.status_code == 200, False)

    # Creating already-approved — must be denied.
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_a,
            "authorName": "Rules Test",
            "hadithNumber": 7,
            "message": "محاولة تجاوز المراجعة",
            "status": "approved",
            "likeCount": 0,
        },
        token_a,
    )
    check("create pre-approved", resp.status_code == 200, False)

    # Message over the 2000-char cap — must be denied (phase 10 hardening).
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_a,
            "authorName": "Rules Test",
            "hadithNumber": 7,
            "message": "x" * 2001,
            "status": "pending",
            "likeCount": 0,
        },
        token_a,
    )
    check("create with oversized message (>2000 chars)", resp.status_code == 200, False)

    # hadithNumber outside 1..42 — must be denied.
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_a,
            "authorName": "Rules Test",
            "hadithNumber": 999,
            "message": "رقم حديث غير موجود",
            "status": "pending",
            "likeCount": 0,
        },
        token_a,
    )
    check("create with out-of-range hadithNumber", resp.status_code == 200, False)

    # Unauthenticated create — must be denied.
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_a,
            "authorName": "Rules Test",
            "hadithNumber": 7,
            "message": "بدون تسجيل دخول",
            "status": "pending",
            "likeCount": 0,
        },
        None,
    )
    check("create while signed out", resp.status_code == 200, False)

    # Phase 14: a moderator/admin creating a communityMessages doc directly
    # from the dashboard's Excel bulk-edit tab — already-approved, no
    # authorUid-matches-caller constraint, likeCount doesn't have to be 0.
    # This is the case the plain-author branch above deliberately blocks.
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_a,
            "authorName": "من الإكسل",
            "hadithNumber": 3,
            "message": "أُضيفت مباشرة من لوحة الإشراف",
            "status": "approved",
            "likeCount": 5,
        },
        token_admin,
    )
    check("moderator creates a pre-approved community message via Excel", resp.status_code == 200, True)
    excel_created_name = resp.json().get("name") if resp.status_code == 200 else None
    if excel_created_name:
        admin_delete("communityMessages", excel_created_name.rsplit("/", 1)[-1])

    # A plain (non-moderator) user attempting the same already-approved,
    # someone-else's-uid shape a moderator just used above — must still be
    # denied; only isModerator() unlocks that branch.
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_b,
            "authorName": "محاولة غير مصرح بها",
            "hadithNumber": 3,
            "message": "محاولة انتحال صلاحية المشرف",
            "status": "approved",
            "likeCount": 5,
        },
        token_a,
    )
    check("non-moderator tries the moderator-only pre-approved create shape", resp.status_code == 200, False)

    # Phase 22: only a moderator decides whether a post is also one of
    # رسائل اليوم, so an author's submission may not carry the flag at all.
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_a,
            "authorName": "Rules Test",
            "hadithNumber": 7,
            "message": "محاولة دخول رسائل اليوم",
            "status": "pending",
            "likeCount": 0,
            "inDailyMessages": True,
        },
        token_a,
    )
    check("author submits a post already marked for رسائل اليوم", resp.status_code == 200, False)

    # A moderator's direct create may set it, but only as a bool.
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_a,
            "authorName": "من الإكسل",
            "hadithNumber": 3,
            "message": "علم غير منطقي",
            "status": "approved",
            "likeCount": 0,
            "inDailyMessages": "yes",
        },
        token_admin,
    )
    check("moderator create with a non-bool inDailyMessages", resp.status_code == 200, False)
    if resp.status_code == 200:
        admin_delete("communityMessages", resp.json()["name"].rsplit("/", 1)[-1])

    if created_name:
        doc_id = created_name.rsplit("/", 1)[-1]

        print("\n== communityMessages read/update/delete ==")

        # Another signed-in user reading a still-pending message that isn't
        # theirs — must be denied (only approved/own/moderator can read).
        resp = requests.get(f"{FIRESTORE_URL}/communityMessages/{doc_id}", headers=rest_headers(token_b))
        check("read someone else's pending message", resp.status_code == 200, False)

        # The like subcollection: user B liking user A's (still pending —
        # doesn't matter, likes only checks auth+uid) message — allowed.
        resp = requests.patch(
            f"{FIRESTORE_URL}/communityMessages/{doc_id}/likes/{uid_b}",
            json={"fields": {}},
            headers=rest_headers(token_b),
        )
        check("like as the signed-in uid matching the doc id", resp.status_code == 200, True)

        # User B trying to write a like doc keyed by someone else's uid —
        # must be denied.
        resp = requests.patch(
            f"{FIRESTORE_URL}/communityMessages/{doc_id}/likes/{uid_a}",
            json={"fields": {}},
            headers=rest_headers(token_b),
        )
        check("like doc keyed by a different uid than the caller", resp.status_code == 200, False)

        # Clean up the like.
        requests.delete(
            f"{FIRESTORE_URL}/communityMessages/{doc_id}/likes/{uid_b}",
            headers=rest_headers(token_b),
        )

        def patch_post(fields: dict, token: str) -> requests.Response:
            mask = "&".join(f"updateMask.fieldPaths={k}" for k in fields)
            return requests.patch(
                f"{FIRESTORE_URL}/communityMessages/{doc_id}?{mask}",
                json={"fields": _encode_fields(fields)},
                headers=rest_headers(token),
            )

        # Phase 22: the author may still fix the text of a pending post...
        resp = patch_post({"message": "نص معدّل قبل المراجعة"}, token_a)
        check("author edits the text of own pending post", resp.status_code == 200, True)

        # ...but not approve it. Before phase 22 nothing stopped this.
        resp = patch_post({"status": "approved"}, token_a)
        check("author approves own pending post", resp.status_code == 200, False)

        # ...nor put it into رسائل اليوم.
        resp = patch_post({"inDailyMessages": True}, token_a)
        check("author marks own pending post for رسائل اليوم", resp.status_code == 200, False)

        # A moderator approving into رسائل اليوم — allowed.
        admin_update("users", uid_b, {"role": "moderator"})
        token_b_mod = id_token_for(uid_b)
        resp = patch_post({"status": "approved", "inDailyMessages": True}, token_b_mod)
        check("moderator approves a post into رسائل اليوم", resp.status_code == 200, True)

        # ...and taking it out again later, leaving it a share.
        resp = patch_post({"inDailyMessages": False}, token_b_mod)
        check("moderator takes a post out of رسائل اليوم", resp.status_code == 200, True)
        admin_update("users", uid_b, {"role": "user"})

        # A reader who is not staff — denied, even on an approved post.
        resp = patch_post({"inDailyMessages": True}, token_b)
        check("reader marks someone's approved post for رسائل اليوم", resp.status_code == 200, False)

        # Author deletes their own still-pending submission — allowed.
        resp = requests.delete(
            f"{FIRESTORE_URL}/communityMessages/{doc_id}", headers=rest_headers(token_a)
        )
        check("author deletes own pending submission", resp.status_code == 200, True)

    print("\n== bulkChangeRequests (phase 15) ==")

    # Both test accounts act as moderators for this section — a request
    # submitted by one moderator must stay invisible to another, and only
    # an admin may decide (approve/reject) or delete one.
    admin_update("users", uid_a, {"role": "moderator"})
    admin_update("users", uid_b, {"role": "moderator"})

    sample_sheets = {
        "dailyMessages": {
            "collection": "dailyMessages",
            "label": "رسائل اليوم",
            "creates": [{"hadithNumber": 1, "arabic": "نص", "order": 101}],
            "updates": [],
            "deletes": [],
            "invalidRowCount": 0,
            "addsServerTimestamp": False,
        },
    }

    # A moderator submitting their own pending request — allowed.
    resp = create_doc(
        "bulkChangeRequests",
        {
            "status": "pending",
            "submittedByUid": uid_a,
            "submittedByEmail": "a@test",
            "totalChanges": 11,
            "sheets": sample_sheets,
        },
        token_a,
    )
    check("moderator submits own bulk change request", resp.status_code == 200, True)
    request_name = resp.json().get("name") if resp.status_code == 200 else None

    # Submitting on someone else's behalf — must be denied.
    resp = create_doc(
        "bulkChangeRequests",
        {
            "status": "pending",
            "submittedByUid": uid_b,
            "submittedByEmail": "b@test",
            "totalChanges": 11,
            "sheets": sample_sheets,
        },
        token_a,
    )
    check("submit a bulk change request claiming another uid", resp.status_code == 200, False)

    # Submitting already-approved (skipping review) — must be denied.
    resp = create_doc(
        "bulkChangeRequests",
        {
            "status": "approved",
            "submittedByUid": uid_a,
            "submittedByEmail": "a@test",
            "totalChanges": 11,
            "sheets": sample_sheets,
        },
        token_a,
    )
    check("submit a bulk change request pre-approved", resp.status_code == 200, False)

    if request_name:
        request_id = request_name.rsplit("/", 1)[-1]

        # The submitting moderator reads their own request — allowed.
        resp = requests.get(
            f"{FIRESTORE_URL}/bulkChangeRequests/{request_id}", headers=rest_headers(token_a)
        )
        check("submitting moderator reads their own request", resp.status_code == 200, True)

        # A different moderator reads it — must be denied (not theirs, not admin).
        resp = requests.get(
            f"{FIRESTORE_URL}/bulkChangeRequests/{request_id}", headers=rest_headers(token_b)
        )
        check("another moderator reads someone else's request", resp.status_code == 200, False)

        # An admin reads it — allowed.
        resp = requests.get(
            f"{FIRESTORE_URL}/bulkChangeRequests/{request_id}", headers=rest_headers(token_admin)
        )
        check("admin reads a pending request", resp.status_code == 200, True)

        # The submitting moderator tries to approve their own request — must
        # be denied; only an admin may decide it.
        resp = requests.patch(
            f"{FIRESTORE_URL}/bulkChangeRequests/{request_id}"
            "?updateMask.fieldPaths=status&updateMask.fieldPaths=reviewedByUid",
            json={"fields": _encode_fields({"status": "approved", "reviewedByUid": uid_a})},
            headers=rest_headers(token_a),
        )
        check("moderator tries to approve their own request", resp.status_code == 200, False)

        # An admin tries to tamper with the staged payload instead of just
        # deciding it — must be denied (update is restricted to the review
        # fields only).
        resp = requests.patch(
            f"{FIRESTORE_URL}/bulkChangeRequests/{request_id}?updateMask.fieldPaths=totalChanges",
            json={"fields": _encode_fields({"totalChanges": 999})},
            headers=rest_headers(token_admin),
        )
        check("admin tries to edit the staged payload instead of the status", resp.status_code == 200, False)

        # An admin approves it properly — allowed.
        resp = requests.patch(
            f"{FIRESTORE_URL}/bulkChangeRequests/{request_id}"
            "?updateMask.fieldPaths=status&updateMask.fieldPaths=reviewedByUid",
            json={"fields": _encode_fields({"status": "approved", "reviewedByUid": uid_admin})},
            headers=rest_headers(token_admin),
        )
        check("admin approves a pending request", resp.status_code == 200, True)

        # The (non-admin) submitting moderator tries to delete it — denied.
        resp = requests.delete(
            f"{FIRESTORE_URL}/bulkChangeRequests/{request_id}", headers=rest_headers(token_a)
        )
        check("moderator tries to delete a request", resp.status_code == 200, False)

        # An admin deletes it — allowed (cleanup).
        resp = requests.delete(
            f"{FIRESTORE_URL}/bulkChangeRequests/{request_id}", headers=rest_headers(token_admin)
        )
        check("admin deletes a request", resp.status_code == 200, True)

    admin_update("users", uid_a, {"role": "user"})
    admin_update("users", uid_b, {"role": "user"})

    # ------------------------------------------------------- account deletion
    # The four rules widened so AccountDeletionService can wipe an account
    # from the client (there are no Cloud Functions on the Spark plan). Each
    # one is paired with the deny case that proves its guard actually holds —
    # a rule that lets you delete your own thing is only correct if it stops
    # you deleting someone else's.
    print("\n== account deletion (self-service) ==")

    # -- usernames: release your own claim, never anyone else's --------------
    admin_set("usernames", "deltest-a", {"uid": uid_a})
    admin_set("usernames", "deltest-b", {"uid": uid_b})

    resp = requests.delete(
        f"{FIRESTORE_URL}/usernames/deltest-b", headers=rest_headers(token_a)
    )
    check("release a username claimed by someone else", resp.status_code == 200, False)

    resp = requests.delete(
        f"{FIRESTORE_URL}/usernames/deltest-a", headers=rest_headers(None)
    )
    check("release a username while signed out", resp.status_code == 200, False)

    resp = requests.delete(
        f"{FIRESTORE_URL}/usernames/deltest-a", headers=rest_headers(token_a)
    )
    check("release your own username claim", resp.status_code == 200, True)

    # Update is still closed, which is what keeps the create-only claim a
    # race-free lock — widening delete must not have loosened that.
    resp = requests.patch(
        f"{FIRESTORE_URL}/usernames/deltest-b",
        json={"fields": _encode_fields({"uid": uid_a})},
        headers=rest_headers(token_b),
    )
    check("overwrite your own username claim", resp.status_code == 200, False)

    admin_delete("usernames", "deltest-a")
    admin_delete("usernames", "deltest-b")

    # -- communityMessages: an author may now delete an APPROVED post -------
    approved_id = None
    resp = create_doc(
        "communityMessages",
        {
            "authorUid": uid_a,
            "authorName": "كاتب الاختبار",
            "hadithNumber": 1,
            "message": "رسالة اختبار للحذف",
            "status": "pending",
            "likeCount": 0,
        },
        token_a,
    )
    if resp.status_code == 200:
        approved_id = resp.json()["name"].rsplit("/", 1)[-1]
        # Approve it out of band, so this tests the status the old rule
        # refused rather than the pending one it already allowed.
        admin_update("communityMessages", approved_id, {"status": "approved"})

        resp = requests.delete(
            f"{FIRESTORE_URL}/communityMessages/{approved_id}",
            headers=rest_headers(token_b),
        )
        check("non-author deletes an approved post", resp.status_code == 200, False)

        resp = requests.delete(
            f"{FIRESTORE_URL}/communityMessages/{approved_id}",
            headers=rest_headers(token_a),
        )
        check("author deletes own approved post", resp.status_code == 200, True)
    else:
        check("author deletes own approved post (setup failed)", False, True)

    # -- feedbackMessages: an author may read and delete their own ----------
    feedback_id = None
    resp = create_doc(
        "feedbackMessages",
        {
            "authorUid": uid_a,
            "userName": "كاتب الاختبار",
            "userEmail": test_email(uid_a),
            "message": "ملاحظة اختبار",
            "read": False,
        },
        token_a,
    )
    check("send feedback from your own address", resp.status_code == 200, True)
    if resp.status_code == 200:
        feedback_id = resp.json()["name"].rsplit("/", 1)[-1]

        resp = requests.get(
            f"{FIRESTORE_URL}/feedbackMessages/{feedback_id}",
            headers=rest_headers(token_b),
        )
        check("read someone else's feedback", resp.status_code == 200, False)

        resp = requests.get(
            f"{FIRESTORE_URL}/feedbackMessages/{feedback_id}",
            headers=rest_headers(token_a),
        )
        check("read your own feedback", resp.status_code == 200, True)

        resp = requests.delete(
            f"{FIRESTORE_URL}/feedbackMessages/{feedback_id}",
            headers=rest_headers(token_b),
        )
        check("delete someone else's feedback", resp.status_code == 200, False)

        resp = requests.delete(
            f"{FIRESTORE_URL}/feedbackMessages/{feedback_id}",
            headers=rest_headers(token_a),
        )
        check("delete your own feedback", resp.status_code == 200, True)
    else:
        check("delete your own feedback (setup failed)", False, True)

    print("\n== confirmed email (phase 21) ==")
    verify_phase_21(uid_a, token_a)

    # -- notificationMessages: readable without an account -------------------
    # The app lost its sign-in wall, and the scheduler needs this pool on a
    # guest device or every guest silently falls back to the bundled one.
    resp = requests.get(
        f"{FIRESTORE_URL}/notificationMessages", headers=rest_headers(None)
    )
    check("read the notification pool while signed out", resp.status_code == 200, True)

    # Writing it is still staff-only, which is the half that matters.
    resp = create_doc(
        "notificationMessages",
        {"text": "محاولة", "order": 0, "active": True},
        token_a,
    )
    check("non-moderator creates a notification message", resp.status_code == 200, False)

    # -- contentReports: App Store 1.2, the reporting half --------------------
    # The doc id is `<postId>_<uid>` on purpose: it makes a second report of
    # the same post by the same reader overwrite the first, so the row count a
    # moderator sees is the number of *people* who objected, and nobody can
    # inflate it. The rule enforces that shape rather than trusting the client
    # to build the id correctly.
    report_post = f"post-{uuid.uuid4().hex[:8]}"
    report_id = f"{report_post}_{uid_a}"

    def put_report(doc_id: str, fields: dict, token: str | None):
        return requests.patch(
            f"{FIRESTORE_URL}/contentReports/{doc_id}",
            json={"fields": _encode_fields(fields)},
            headers=rest_headers(token),
        )

    good = {
        "postId": report_post,
        "reporterUid": uid_a,
        "reason": "offensive",
        "note": "",
        "status": "open",
    }

    resp = put_report(report_id, good, None)
    check("report a post while signed out", resp.status_code == 200, False)

    # Filing under someone else's name, which is what a harassment campaign
    # would need in order to work.
    resp = put_report(
        f"{report_post}_{uid_b}", {**good, "reporterUid": uid_b}, token_a
    )
    check("file a report in someone else's name", resp.status_code == 200, False)

    # Right uid in the body, wrong id — the stuffing case: one account
    # writing many rows against the same post.
    resp = put_report(f"{report_post}_extra", good, token_a)
    check("stuff extra reports on one post", resp.status_code == 200, False)

    resp = put_report(report_id, {**good, "note": "ن" * 501}, token_a)
    check("report with an oversized note", resp.status_code == 200, False)

    resp = put_report(report_id, {**good, "status": "resolved"}, token_a)
    check("open a report already marked resolved", resp.status_code == 200, False)

    resp = put_report(report_id, good, token_a)
    check("report a post", resp.status_code == 200, True)

    # Changing your mind about the reason is a refile of the same row.
    resp = put_report(report_id, {**good, "reason": "misattributed"}, token_a)
    check("refile your own open report", resp.status_code == 200, True)

    resp = put_report(report_id, {**good, "reporterUid": uid_b}, token_b)
    check("overwrite someone else's report", resp.status_code == 200, False)

    resp = requests.get(
        f"{FIRESTORE_URL}/contentReports/{report_id}", headers=rest_headers(token_a)
    )
    check("read your own report back", resp.status_code == 200, False)

    resp = requests.get(
        f"{FIRESTORE_URL}/contentReports/{report_id}",
        headers=rest_headers(token_admin),
    )
    check("moderator reads a report", resp.status_code == 200, True)

    resp = requests.delete(
        f"{FIRESTORE_URL}/contentReports/{report_id}", headers=rest_headers(token_a)
    )
    check("reporter deletes their own report", resp.status_code == 200, False)

    resp = requests.delete(
        f"{FIRESTORE_URL}/contentReports/{report_id}",
        headers=rest_headers(token_admin),
    )
    check("moderator clears a report", resp.status_code == 200, True)

    # -- the report queue the dashboard streams ------------------------------
    # ContentReportsPage cannot be exercised from here (moderator sign-in),
    # so what it stands on is proven instead: the ordered query, which needs
    # the status+createdAt composite index, and the two writes its buttons
    # make.
    queue_post = f"post-{uuid.uuid4().hex[:8]}"
    queue_id = f"{queue_post}_{uid_a}"
    put_report(
        queue_id,
        {
            "postId": queue_post,
            "reporterUid": uid_a,
            "reason": "offensive",
            "note": "",
            "status": "open",
        },
        token_a,
    )

    # The exact shape of the page's stream. Without the index this returns
    # FAILED_PRECONDITION, which is the failure that would leave a moderator
    # looking at an error instead of a queue.
    resp = requests.post(
        f"{FIRESTORE_URL}:runQuery",
        json={
            "structuredQuery": {
                "from": [{"collectionId": "contentReports"}],
                "where": {
                    "fieldFilter": {
                        "field": {"fieldPath": "status"},
                        "op": "EQUAL",
                        "value": {"stringValue": "open"},
                    }
                },
                "orderBy": [
                    {
                        "field": {"fieldPath": "createdAt"},
                        "direction": "DESCENDING",
                    }
                ],
            }
        },
        headers=rest_headers(token_admin),
    )
    check(
        "moderator streams the open-report queue (needs the index)",
        resp.status_code == 200,
        True,
    )

    resp = requests.post(
        f"{FIRESTORE_URL}:runQuery",
        json={
            "structuredQuery": {
                "from": [{"collectionId": "contentReports"}],
                "where": {
                    "fieldFilter": {
                        "field": {"fieldPath": "status"},
                        "op": "EQUAL",
                        "value": {"stringValue": "open"},
                    }
                },
            }
        },
        headers=rest_headers(token_a),
    )
    # A denied runQuery comes back 200 with no documents rather than 403, so
    # this asserts on the payload: a reader must not be able to enumerate who
    # reported what.
    check(
        "ordinary reader streams the report queue",
        resp.status_code == 200
        and any("document" in row for row in resp.json()),
        False,
    )

    # "المشاركة سليمة" — close the report, leave the message alone.
    resp = requests.patch(
        f"{FIRESTORE_URL}/contentReports/{queue_id}"
        "?updateMask.fieldPaths=status&updateMask.fieldPaths=resolvedBy",
        json={
            "fields": {
                "status": {"stringValue": "dismissed"},
                "resolvedBy": {"stringValue": uid_admin},
            }
        },
        headers=rest_headers(token_admin),
    )
    check("moderator dismisses a report", resp.status_code == 200, True)

    # "إخفاء المشاركة" — the other button also writes to communityMessages,
    # setting the status the community feed already filters out.
    hidden_id = f"queue-hide-{uuid.uuid4().hex[:8]}"
    admin_set(
        "communityMessages",
        hidden_id,
        {
            "authorUid": uid_b,
            "authorName": "قارئ",
            "hadithNumber": 1,
            "message": "رسالة مُبلَّغ عنها",
            "status": "approved",
            "likeCount": 0,
        },
    )
    resp = requests.patch(
        f"{FIRESTORE_URL}/communityMessages/{hidden_id}"
        "?updateMask.fieldPaths=status",
        json={"fields": {"status": {"stringValue": "rejected"}}},
        headers=rest_headers(token_admin),
    )
    check("moderator hides a reported message", resp.status_code == 200, True)

    resp = requests.patch(
        f"{FIRESTORE_URL}/communityMessages/{hidden_id}"
        "?updateMask.fieldPaths=status",
        json={"fields": {"status": {"stringValue": "rejected"}}},
        headers=rest_headers(token_a),
    )
    check("ordinary reader hides a message", resp.status_code == 200, False)

    admin_delete("communityMessages", hidden_id)
    requests.delete(
        f"{FIRESTORE_URL}/contentReports/{queue_id}",
        headers=rest_headers(token_admin),
    )

    verify_notification_texts(uid_a, token_a, token_admin)

    # -- users/{uid}: delete your own profile doc, never someone else's -----
    # Done last for uid_a, because roleOf() reads this doc and every check
    # above depends on it existing.
    resp = requests.delete(
        f"{FIRESTORE_URL}/users/{uid_b}", headers=rest_headers(token_a)
    )
    check("delete someone else's profile doc", resp.status_code == 200, False)

    resp = requests.delete(
        f"{FIRESTORE_URL}/users/{uid_a}", headers=rest_headers(token_a)
    )
    check("delete your own profile doc", resp.status_code == 200, True)

    for uid in (uid_a, uid_b, uid_admin):
        admin_delete("users", uid)
        try:
            auth.delete_user(uid)
        except auth.UserNotFoundError:
            pass

    print(f"\n{_passed} passed, {_failed} failed")
    return 1 if _failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
