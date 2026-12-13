/**
 * Email confirmation by code, for accounts made with an email and password.
 *
 * Why this runs here and not on the phone: anything inside the app can be read
 * or changed by someone determined enough. If the phone made the code it could
 * be read straight out of the app, and if the phone could mark an account
 * verified anyone could skip the step. So the code is made, stored (as an
 * HMAC, never in the clear), emailed and checked here, and only the Admin SDK
 * here can set `emailVerified`.
 *
 * Google and Apple sign-ins never come through this: those providers have
 * already verified the address.
 *
 * The same machinery resets a forgotten password: a code to the address,
 * typed in the app with the new password (sendPasswordResetCode,
 * resetPasswordWithCode), and changes a signed-in account's address
 * (sendEmailChangeCode, confirmEmailChange).
 *
 * Firestore docs this owns (all closed to clients by the catch-all rule):
 *   emailCodes/{uid}               the live code's HMAC, expiry, attempts, sends
 *   passwordResetCodes/{emailHash} the same for a reset, keyed by address
 *   emailChangeCodes/{uid}         the same for a change of address
 *   emailCodeIps/{ipHash}          one network address's sends in the last day
 *   _emulatorEmailCodes            emulator only: where a test reads the mail
 */
import {initializeApp} from "firebase-admin/app";
import {getAuth, UserRecord} from "firebase-admin/auth";
import {FieldValue, getFirestore, Timestamp} from "firebase-admin/firestore";
import {setGlobalOptions} from "firebase-functions/options";
import {CallableRequest, HttpsError, onCall} from "firebase-functions/https";
import {onSchedule} from "firebase-functions/scheduler";
import {defineSecret, defineString} from "firebase-functions/params";
import * as logger from "firebase-functions/logger";
import nodemailer, {Transporter} from "nodemailer";

import {
  accountWaitMs,
  CODE_TTL_MS,
  DAY,
  MINUTE,
  hashCode,
  ipWaitMs,
  isAcceptablePassword,
  isCodeShaped,
  MAX_ATTEMPTS,
  maskEmail,
  newCode,
  normalizeEmail,
  recentSends,
  RESEND_COOLDOWN_MS,
  sameHash,
  shortHash,
} from "./codes.js";
import {
  buildCodeEmail,
  buildEmailChangeEmail,
  buildEmailChangedNotice,
  buildProviderEmail,
  buildResetEmail,
  Mail,
  SENDER_NAME,
} from "./email.js";

initializeApp();

// A ceiling on parallel instances: if someone hammers these endpoints the
// bill and the Gmail account's sending limit are protected by the per-account
// and per-address caps first, and by this as a last resort.
setGlobalOptions({region: "us-central1", maxInstances: 5});

const GMAIL_APP_PASSWORD = defineSecret("GMAIL_APP_PASSWORD");
const OTP_PEPPER = defineSecret("OTP_PEPPER");
const MAIL_USER = defineString("MAIL_USER");
const CLEANUP_CREATED_AFTER = defineString("CLEANUP_CREATED_AFTER", {
  default: "",
});

const isEmulator = process.env.FUNCTIONS_EMULATOR === "true";

/** "Change email" is only offered on an account this young. */
const DISCARDABLE_FOR_MS = DAY;
/** Unverified accounts older than this are removed by the nightly cleanup. */
const UNVERIFIED_GRACE_MS = 7 * DAY;

const db = () => getFirestore();
const codeRef = (uid: string) => db().collection("emailCodes").doc(uid);

async function requireUser(request: CallableRequest): Promise<UserRecord> {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Sign in first.");
  }
  return getAuth().getUser(request.auth.uid);
}

function isPasswordAccount(user: UserRecord): boolean {
  return user.providerData.some((p) => p.providerId === "password");
}

function callerIp(request: CallableRequest): string {
  return request.rawRequest.ip ?? "unknown";
}

// ------------------------------------------------------------- send ----

let transport: Transporter | undefined;

/**
 * Sends [mail] to [to]. In the emulator nothing is sent: the mail lands in
 * _emulatorEmailCodes/{testKey} for the end-to-end test to read.
 */
async function deliver(
  testKey: string,
  to: string,
  mail: Mail,
  code = "",
): Promise<void> {
  if (isEmulator) {
    await db()
      .collection("_emulatorEmailCodes")
      .doc(testKey)
      .set({code, to, subject: mail.subject});
    return;
  }
  transport ??= nodemailer.createTransport({
    host: "smtp.gmail.com",
    port: 465,
    secure: true,
    auth: {
      user: MAIL_USER.value(),
      // Google shows app passwords in groups of four; spaces are cosmetic.
      pass: GMAIL_APP_PASSWORD.value().replace(/\s+/g, ""),
    },
  });
  await transport.sendMail({
    from: {name: SENDER_NAME, address: MAIL_USER.value()},
    to,
    subject: mail.subject,
    text: mail.text,
    html: mail.html,
  });
}

/**
 * Emails a new code to the signed-in account's own address.
 *
 * Returns one of:
 *   {status: "sent", resendAfterSeconds, expiresInSeconds}
 *   {status: "wait", retryAfterSeconds}   a limit applies; nothing was sent
 *   {status: "verified"}                  nothing to do
 *
 * There is deliberately no way to ask for a code to *another* address: an
 * endpoint like that would let anyone use the app's sender to flood strangers'
 * inboxes, which is how a sender ends up in everyone's spam folder.
 */
export const sendEmailCode = onCall(
  {secrets: [GMAIL_APP_PASSWORD, OTP_PEPPER]},
  async (request) => {
    const user = await requireUser(request);
    if (user.emailVerified) return {status: "verified"};
    if (!user.email || !isPasswordAccount(user)) {
      throw new HttpsError(
        "failed-precondition",
        "Only email and password accounts confirm by code.",
      );
    }

    const email = user.email;
    const now = Date.now();
    const code = newCode();
    const hash = hashCode(OTP_PEPPER.value(), user.uid, email, code);
    const ipRef = db()
      .collection("emailCodeIps")
      .doc(shortHash(callerIp(request)));

    const waitMs = await db().runTransaction(async (tx) => {
      const [codeSnap, ipSnap] = await tx.getAll(codeRef(user.uid), ipRef);
      const sends = recentSends(codeSnap.get("sends"), now);
      const ipSends = recentSends(ipSnap.get("sends"), now);
      const wait = Math.max(
        accountWaitMs(sends, now),
        ipWaitMs(ipSends, now),
      );
      if (wait > 0) return wait;

      tx.set(codeRef(user.uid), {
        hash,
        email,
        expiresAt: Timestamp.fromMillis(now + CODE_TTL_MS),
        attempts: 0,
        sends: [...sends, now],
      });
      tx.set(ipRef, {
        sends: [...ipSends, now],
        expiresAt: Timestamp.fromMillis(now + DAY),
      });
      return 0;
    });

    if (waitMs > 0) {
      return {status: "wait", retryAfterSeconds: Math.ceil(waitMs / 1000)};
    }

    try {
      await deliver(user.uid, email, buildCodeEmail(code), code);
    } catch (error) {
      logger.error("Confirmation email failed", {
        uid: user.uid,
        to: maskEmail(email),
        error: String(error),
      });
      throw new HttpsError("unavailable", "The email could not be sent.");
    }

    logger.info("Confirmation code sent", {
      uid: user.uid,
      to: maskEmail(email),
    });
    return {
      status: "sent",
      resendAfterSeconds: RESEND_COOLDOWN_MS / 1000,
      expiresInSeconds: CODE_TTL_MS / 1000,
    };
  },
);

// ----------------------------------------------------------- verify ----

type Check =
  | {status: "match"}
  | {status: "wrong"; attemptsLeft: number}
  | {status: "expired" | "too-many-attempts" | "no-code"};

/**
 * Checks a code the reader typed and, if it is right, marks the account's
 * email verified. The phone then refreshes its ID token so the security
 * rules see `email_verified: true` straight away.
 *
 * Returns one of:
 *   {status: "verified"}
 *   {status: "wrong", attemptsLeft}
 *   {status: "expired" | "too-many-attempts" | "no-code"}  ask for a new code
 */
export const verifyEmailCode = onCall(
  {secrets: [OTP_PEPPER]},
  async (request) => {
    const user = await requireUser(request);
    if (user.emailVerified) return {status: "verified"};

    const code = (request.data as {code?: unknown} | null)?.code;
    if (!isCodeShaped(code)) {
      throw new HttpsError("invalid-argument", "The code is six digits.");
    }
    if (!user.email) {
      throw new HttpsError("failed-precondition", "This account has no email.");
    }

    const email = user.email;
    const now = Date.now();
    const ref = codeRef(user.uid);

    // In a transaction so parallel guesses are counted one by one: the
    // attempt is recorded before the answer is known, and a burst of
    // requests cannot get more than MAX_ATTEMPTS tries at one code.
    const check = await db().runTransaction<Check>(async (tx) => {
      const snap = await tx.get(ref);
      const stored = snap.get("hash");
      if (typeof stored !== "string") return {status: "no-code"};

      // The code went to a different address than the account has now.
      if (snap.get("email") !== email) {
        tx.update(ref, {hash: FieldValue.delete()});
        return {status: "no-code"};
      }
      const expiresAt = snap.get("expiresAt") as Timestamp | undefined;
      if (!expiresAt || expiresAt.toMillis() <= now) {
        return {status: "expired"};
      }
      const attempts = Number(snap.get("attempts") ?? 0);
      if (attempts >= MAX_ATTEMPTS) return {status: "too-many-attempts"};

      if (sameHash(hashCode(OTP_PEPPER.value(), user.uid, email, code), stored)) {
        return {status: "match"};
      }
      tx.update(ref, {attempts: attempts + 1});
      const attemptsLeft = MAX_ATTEMPTS - attempts - 1;
      return attemptsLeft > 0
        ? {status: "wrong", attemptsLeft}
        : {status: "too-many-attempts"};
    });

    if (check.status !== "match") return check;

    await getAuth().updateUser(user.uid, {emailVerified: true});
    await ref.delete();
    logger.info("Email confirmed by code", {uid: user.uid});
    return {status: "verified"};
  },
);

// --------------------------------------------------- password reset ----
//
// Replaces Firebase's own reset email (English template, a link to a
// firebaseapp.com page) with the same six-digit code as sign-up: sent from the
// app's address, in Arabic, typed in the app together with the new password.
//
// Neither call needs a signed-in user, so both are written for strangers:
// - Every answer is the same whether or not the address has an account, so
//   this can't be used to find out who uses the app.
// - Limits are kept per address (hashed), whether or not it has an account,
//   plus the shared per-network cap, so nobody can flood an inbox.
// - Codes are HMAC'd under "reset:<uid>", so a sign-up code can never be
//   replayed here or the other way round.

const resetRef = (email: string) =>
  db().collection("passwordResetCodes").doc(shortHash(email));

function signInProvider(user: UserRecord): "Google" | "Apple" | null {
  const ids = user.providerData.map((p) => p.providerId);
  if (ids.includes("google.com")) return "Google";
  if (ids.includes("apple.com")) return "Apple";
  return null;
}

async function findUser(email: string): Promise<UserRecord | null> {
  try {
    return await getAuth().getUserByEmail(email);
  } catch (error) {
    if ((error as {code?: string}).code === "auth/user-not-found") return null;
    throw error;
  }
}

/**
 * Emails a reset code to [email] if it belongs to a password account; a
 * Google or Apple account gets a short note saying how it signs in instead;
 * an unknown address gets nothing. The answer is the same in all three cases:
 *   {status: "sent", resendAfterSeconds, expiresInSeconds}
 *   {status: "wait", retryAfterSeconds}
 */
export const sendPasswordResetCode = onCall(
  {secrets: [GMAIL_APP_PASSWORD, OTP_PEPPER]},
  async (request) => {
    const email = normalizeEmail(
      (request.data as {email?: unknown} | null)?.email,
    );
    if (!email) {
      throw new HttpsError("invalid-argument", "A valid email is needed.");
    }

    const user = await findUser(email);
    const hasPassword = user !== null && isPasswordAccount(user);
    const now = Date.now();
    const code = newCode();
    const ref = resetRef(email);
    const ipRef = db()
      .collection("emailCodeIps")
      .doc(shortHash(callerIp(request)));

    const waitMs = await db().runTransaction(async (tx) => {
      const [snap, ipSnap] = await tx.getAll(ref, ipRef);
      const sends = recentSends(snap.get("sends"), now);
      const ipSends = recentSends(ipSnap.get("sends"), now);
      const wait = Math.max(
        accountWaitMs(sends, now),
        ipWaitMs(ipSends, now),
      );
      if (wait > 0) return wait;

      tx.set(ref, {
        sends: [...sends, now],
        ...(hasPassword
          ? {
            uid: user!.uid,
            hash: hashCode(OTP_PEPPER.value(), `reset:${user!.uid}`, email, code),
            expiresAt: Timestamp.fromMillis(now + CODE_TTL_MS),
            attempts: 0,
          }
          : {}),
      });
      tx.set(ipRef, {
        sends: [...ipSends, now],
        expiresAt: Timestamp.fromMillis(now + DAY),
      });
      return 0;
    });

    if (waitMs > 0) {
      return {status: "wait", retryAfterSeconds: Math.ceil(waitMs / 1000)};
    }

    const provider = user && !hasPassword ? signInProvider(user) : null;
    try {
      if (hasPassword) {
        await deliver(`reset-${user!.uid}`, email, buildResetEmail(code), code);
      } else if (provider) {
        await deliver(`reset-${user!.uid}`, email, buildProviderEmail(provider));
      }
    } catch (error) {
      logger.error("Password reset email failed", {
        to: maskEmail(email),
        error: String(error),
      });
      throw new HttpsError("unavailable", "The email could not be sent.");
    }

    logger.info("Password reset requested", {
      to: maskEmail(email),
      outcome: hasPassword ? "code" : provider ? "provider-note" : "no-account",
    });
    return {
      status: "sent",
      resendAfterSeconds: RESEND_COOLDOWN_MS / 1000,
      expiresInSeconds: CODE_TTL_MS / 1000,
    };
  },
);

/**
 * Sets a new password if the code is right. Also marks the address verified
 * (the reader just proved they read its inbox) and signs the account out on
 * every other device, in case the reset is happening because someone else
 * knew the old password.
 *
 * Returns one of:
 *   {status: "reset"}
 *   {status: "wrong", attemptsLeft}
 *   {status: "expired" | "too-many-attempts" | "no-code"}
 */
export const resetPasswordWithCode = onCall(
  {secrets: [OTP_PEPPER]},
  async (request) => {
    const data = (request.data ?? {}) as {
      email?: unknown;
      code?: unknown;
      newPassword?: unknown;
    };
    const email = normalizeEmail(data.email);
    const code = data.code;
    const newPassword = data.newPassword;
    if (!email || !isCodeShaped(code)) {
      throw new HttpsError("invalid-argument", "Email and a six-digit code.");
    }
    if (!isAcceptablePassword(newPassword)) {
      throw new HttpsError("invalid-argument", "Password must be 8 to 128.");
    }

    const now = Date.now();
    const ref = resetRef(email);
    const check = await db().runTransaction<Check & {uid?: string}>(
      async (tx) => {
        const snap = await tx.get(ref);
        const stored = snap.get("hash");
        const uid = snap.get("uid");
        if (typeof stored !== "string" || typeof uid !== "string") {
          return {status: "no-code"};
        }
        const expiresAt = snap.get("expiresAt") as Timestamp | undefined;
        if (!expiresAt || expiresAt.toMillis() <= now) {
          return {status: "expired"};
        }
        const attempts = Number(snap.get("attempts") ?? 0);
        if (attempts >= MAX_ATTEMPTS) return {status: "too-many-attempts"};

        const expected = hashCode(OTP_PEPPER.value(), `reset:${uid}`, email, code);
        if (sameHash(expected, stored)) return {status: "match", uid};

        tx.update(ref, {attempts: attempts + 1});
        const attemptsLeft = MAX_ATTEMPTS - attempts - 1;
        return attemptsLeft > 0
          ? {status: "wrong", attemptsLeft}
          : {status: "too-many-attempts"};
      },
    );

    if (check.status !== "match") return check;

    // The account must still be the one the code was sent for.
    const user = await getAuth().getUser(check.uid!).catch(() => null);
    if (!user || user.email?.toLowerCase() !== email) {
      await ref.delete();
      return {status: "no-code"};
    }

    await getAuth().updateUser(user.uid, {
      password: newPassword,
      emailVerified: true,
    });
    await getAuth().revokeRefreshTokens(user.uid);
    await ref.delete();
    logger.info("Password reset by code", {uid: user.uid});
    return {status: "reset"};
  },
);

// ---------------------------------------------------- email change ----
//
// A signed-in email/password account moves to a new address. The reader
// types their current password first (the app signs in again with it just
// before asking), so a phone left unlocked is not enough to take the account.
// The code goes to the *new* address, which proves the reader reads it, and
// the old address is told once the change is made.
//
// Sending to an address the account does not have yet is what sendEmailCode
// refuses to do, so the same per-account and per-network limits apply here,
// and only to an account that has just proved its password.

const changeRef = (uid: string) => db().collection("emailChangeCodes").doc(uid);

/** How long after typing the password a code may still be asked for. */
const RECENT_SIGN_IN_MS = 15 * MINUTE;

function signedInRecently(request: CallableRequest): boolean {
  const authTime = Number(request.auth?.token.auth_time ?? 0) * 1000;
  return Date.now() - authTime <= RECENT_SIGN_IN_MS;
}

/**
 * Emails a code to [newEmail], for the signed-in password account.
 *
 * Returns one of:
 *   {status: "sent", resendAfterSeconds, expiresInSeconds}
 *   {status: "wait", retryAfterSeconds}   a limit applies; nothing was sent
 *   {status: "taken"}                     another account has that address
 *   {status: "same"}                      it is already this account's address
 * and fails with permission-denied when the password was not typed recently.
 */
export const sendEmailChangeCode = onCall(
  {secrets: [GMAIL_APP_PASSWORD, OTP_PEPPER]},
  async (request) => {
    const user = await requireUser(request);
    if (!user.email || !isPasswordAccount(user)) {
      throw new HttpsError(
        "failed-precondition",
        "Only email and password accounts change their address here.",
      );
    }
    if (!signedInRecently(request)) {
      throw new HttpsError("permission-denied", "Type the password again.");
    }
    const newEmail = normalizeEmail(
      (request.data as {newEmail?: unknown} | null)?.newEmail,
    );
    if (!newEmail) {
      throw new HttpsError("invalid-argument", "A valid email is needed.");
    }
    if (newEmail === user.email.toLowerCase()) return {status: "same"};
    if (await findUser(newEmail)) return {status: "taken"};

    const now = Date.now();
    const code = newCode();
    const ref = changeRef(user.uid);
    const ipRef = db()
      .collection("emailCodeIps")
      .doc(shortHash(callerIp(request)));

    const waitMs = await db().runTransaction(async (tx) => {
      const [snap, ipSnap] = await tx.getAll(ref, ipRef);
      const sends = recentSends(snap.get("sends"), now);
      const ipSends = recentSends(ipSnap.get("sends"), now);
      const wait = Math.max(
        accountWaitMs(sends, now),
        ipWaitMs(ipSends, now),
      );
      if (wait > 0) return wait;

      tx.set(ref, {
        hash: hashCode(OTP_PEPPER.value(), `change:${user.uid}`, newEmail, code),
        email: newEmail,
        expiresAt: Timestamp.fromMillis(now + CODE_TTL_MS),
        attempts: 0,
        sends: [...sends, now],
      });
      tx.set(ipRef, {
        sends: [...ipSends, now],
        expiresAt: Timestamp.fromMillis(now + DAY),
      });
      return 0;
    });

    if (waitMs > 0) {
      return {status: "wait", retryAfterSeconds: Math.ceil(waitMs / 1000)};
    }

    try {
      await deliver(`change-${user.uid}`, newEmail, buildEmailChangeEmail(code), code);
    } catch (error) {
      logger.error("Email change code failed", {
        uid: user.uid,
        to: maskEmail(newEmail),
        error: String(error),
      });
      throw new HttpsError("unavailable", "The email could not be sent.");
    }

    logger.info("Email change code sent", {uid: user.uid, to: maskEmail(newEmail)});
    return {
      status: "sent",
      resendAfterSeconds: RESEND_COOLDOWN_MS / 1000,
      expiresInSeconds: CODE_TTL_MS / 1000,
    };
  },
);

/**
 * Moves the account to the address the code was sent to, if the code is
 * right. The new address counts as confirmed (the code proved its inbox),
 * the users/{uid} mirror follows, and the old address gets a short notice.
 *
 * Returns one of:
 *   {status: "changed", email}
 *   {status: "wrong", attemptsLeft}
 *   {status: "taken"}   another account took the address in the meantime
 *   {status: "expired" | "too-many-attempts" | "no-code"}
 */
export const confirmEmailChange = onCall(
  {secrets: [GMAIL_APP_PASSWORD, OTP_PEPPER]},
  async (request) => {
    const user = await requireUser(request);
    const code = (request.data as {code?: unknown} | null)?.code;
    if (!isCodeShaped(code)) {
      throw new HttpsError("invalid-argument", "The code is six digits.");
    }

    const now = Date.now();
    const ref = changeRef(user.uid);
    const check = await db().runTransaction<Check & {email?: string}>(
      async (tx) => {
        const snap = await tx.get(ref);
        const stored = snap.get("hash");
        const email = snap.get("email");
        if (typeof stored !== "string" || typeof email !== "string") {
          return {status: "no-code"};
        }
        const expiresAt = snap.get("expiresAt") as Timestamp | undefined;
        if (!expiresAt || expiresAt.toMillis() <= now) {
          return {status: "expired"};
        }
        const attempts = Number(snap.get("attempts") ?? 0);
        if (attempts >= MAX_ATTEMPTS) return {status: "too-many-attempts"};

        const expected = hashCode(OTP_PEPPER.value(), `change:${user.uid}`, email, code);
        if (sameHash(expected, stored)) return {status: "match", email};

        tx.update(ref, {attempts: attempts + 1});
        const attemptsLeft = MAX_ATTEMPTS - attempts - 1;
        return attemptsLeft > 0
          ? {status: "wrong", attemptsLeft}
          : {status: "too-many-attempts"};
      },
    );

    if (check.status !== "match") return check;

    const newEmail = check.email!;
    const oldEmail = user.email;
    try {
      await getAuth().updateUser(user.uid, {email: newEmail, emailVerified: true});
    } catch (error) {
      if ((error as {code?: string}).code === "auth/email-already-exists") {
        await ref.delete();
        return {status: "taken"};
      }
      throw error;
    }
    await ref.delete();
    await db().collection("users").doc(user.uid).set({email: newEmail}, {merge: true});
    logger.info("Email changed by code", {uid: user.uid, to: maskEmail(newEmail)});

    if (oldEmail) {
      try {
        await deliver(
          `change-notice-${user.uid}`,
          oldEmail,
          buildEmailChangedNotice(maskEmail(newEmail)),
        );
      } catch (error) {
        // The change is made; a notice that did not go out is only logged.
        logger.error("Email change notice failed", {
          uid: user.uid,
          to: maskEmail(oldEmail),
          error: String(error),
        });
      }
    }
    return {status: "changed", email: newEmail};
  },
);

// ---------------------------------------------------------- discard ----

/**
 * Everything an email account owns that is keyed by its uid, so it can be
 * removed with the account. Mirrors the app's AccountDeletionService for the
 * parts an account can have before its email is confirmed.
 */
async function deleteAccountData(uid: string): Promise<void> {
  const names = await db()
    .collection("usernames")
    .where("uid", "==", uid)
    .get();
  await Promise.all(names.docs.map((doc) => doc.ref.delete()));
  await db().recursiveDelete(db().collection("users").doc(uid));
  await db().collection("scores").doc(uid).delete();
  await codeRef(uid).delete();
  await changeRef(uid).delete();
}

/**
 * Deletes a brand-new account whose email turned out to be wrong, so the
 * reader can sign up again with the right one and keep the same name. Done
 * here rather than with `User.delete()` on the phone, which can demand a
 * fresh sign-in first, the last thing someone stuck on a typo needs.
 *
 * Only for an unverified email account less than a day old: an older account
 * may have history worth keeping, and goes through the normal account
 * deletion in settings instead.
 */
export const discardUnverifiedAccount = onCall(async (request) => {
  const user = await requireUser(request);
  const age = Date.now() - Date.parse(user.metadata.creationTime);
  if (user.emailVerified || !isPasswordAccount(user) || age > DISCARDABLE_FOR_MS) {
    throw new HttpsError(
      "failed-precondition",
      "Only a new, unconfirmed email account can be discarded this way.",
    );
  }
  await deleteAccountData(user.uid);
  await getAuth().deleteUser(user.uid);
  logger.info("Unconfirmed account discarded", {uid: user.uid});
  return {status: "deleted"};
});

// ---------------------------------------------------------- cleanup ----

/**
 * Nightly: removes email accounts nobody confirmed within a week, which frees
 * the address and the display name they were holding.
 *
 * Off until CLEANUP_CREATED_AFTER (functions/.env) is set, and it only ever
 * looks at accounts created on or after that date. Older accounts were made
 * by app versions with no code screen and are never removed by this.
 */
export const cleanupUnverifiedAccounts = onSchedule(
  {schedule: "every day 03:30", timeZone: "Africa/Cairo"},
  async () => {
    const startsFrom = Date.parse(CLEANUP_CREATED_AFTER.value());
    if (Number.isNaN(startsFrom)) {
      logger.info("Unverified-account cleanup is off");
      return;
    }
    const createdBefore = Date.now() - UNVERIFIED_GRACE_MS;
    let removed = 0;
    let pageToken: string | undefined;
    do {
      const page = await getAuth().listUsers(1000, pageToken);
      for (const user of page.users) {
        const created = Date.parse(user.metadata.creationTime);
        const passwordOnly =
          user.providerData.length === 1 &&
          user.providerData[0].providerId === "password";
        if (
          user.emailVerified ||
          !passwordOnly ||
          created < startsFrom ||
          created > createdBefore
        ) {
          continue;
        }
        await deleteAccountData(user.uid);
        await getAuth().deleteUser(user.uid);
        removed++;
      }
      pageToken = page.pageToken;
    } while (pageToken);
    logger.info("Unverified-account cleanup done", {removed});
  },
);
