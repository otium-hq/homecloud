// vaultwarden-account.mjs make EMAIL NAME    make an account with the password on stdin
// vaultwarden-account.mjs change EMAIL       give it a new password: on stdin the new one, then all that it may have now, a line
//                                            each. With the new one in place it only looks whether that opens everything
//
// The password opens the account's key, and that opens every login. So a new password means wrapping the same key again.
// Only Bitwarden's own code encrypts here (https://github.com/bitwarden/sdk-internal, BITWARDEN is its file).
import { pbkdf2Sync } from "node:crypto";
import { readFileSync } from "node:fs";
const { default: { PublicKeyEncryptionAlgorithm, PureCrypto } } = await import(process.env.BITWARDEN);

const ROUNDS = 600_000; // Bitwarden's default
const KDF = { pBKDF2: { iterations: ROUNDS } };
const [command, address, name] = process.argv.slice(2);
const email = address.toLowerCase(); // as Bitwarden's apps do; the key depends on it
const base64 = (bytes) => Buffer.from(bytes).toString("base64");

// What signs in: the server never gets the password
const hash = (password) => base64(pbkdf2Sync(PureCrypto.derive_kdf_material(Buffer.from(password), Buffer.from(email), KDF), password, 1, 32, "sha256"));

const halves = (password, key) => {
  const shared = { kdf: { kdfType: 0, iterations: ROUNDS }, salt: email };
  return [
    { ...shared, masterPasswordAuthenticationHash: hash(password) },
    { ...shared, masterKeyWrappedUserKey: PureCrypto.encrypt_user_key_with_master_password(key, password, email, KDF) },
  ];
};

const ask = async (path, { form, json, session } = {}) => {
  const answer = await fetch(process.env.VAULT + path, {
    method: form || json ? "POST" : "GET",
    body: form ? new URLSearchParams(form) : json && JSON.stringify(json),
    headers: {
      Accept: "application/json",
      "Bitwarden-Client-Version": "2026.11.2", // it refuses apps that don't say theirs
      ...(json && { "Content-Type": "application/json" }),
      ...(session && { Authorization: `Bearer ${session.access_token}` }),
    },
  });
  const words = await answer.text();
  if (!answer.ok) throw Object.assign(new Error(`${path}: ${answer.status} ${words.slice(0, 300)}`), { wrong: words.includes("Username or password is incorrect") });
  return words && JSON.parse(words);
};

// null when it's not the password
const signIn = (password) =>
  ask("/identity/connect/token", { form: {
    grant_type: "password", username: email, password: hash(password), scope: "api offline_access",
    client_id: "web", deviceType: 21, deviceIdentifier: "0f1e2d3c-0000-4000-8000-000000000001", deviceName: "home",
  } }).catch((error) => { if (error.wrong) return null; throw error; });

const keyOf = (session, password) => PureCrypto.decrypt_user_key_with_master_password(session.Key, password, email, KDF);

const make = async (password) => {
  const key = PureCrypto.make_user_key_aes256_cbc_hmac();
  const own = PureCrypto.make_public_key_encryption_private_key(PublicKeyEncryptionAlgorithm.RsaOaepSha1);
  const [masterPasswordAuthentication, masterPasswordUnlock] = halves(password, key);
  await ask("/identity/accounts/register/finish", { json: {
    email, masterPasswordAuthentication, masterPasswordUnlock,
    emailVerificationToken: await ask("/identity/accounts/register/send-verification-email", { json: { email, name } }),
    userAsymmetricKeys: {
      publicKey: base64(PureCrypto.derive_public_key_encryption_public_key(own)),
      encryptedPrivateKey: PureCrypto.wrap_public_key_encryption_private_key(own, key),
    },
  } });
};

// Signs in and opens the account's own key and a login. Throws when that doesn't work
const look = async (password) => {
  const session = await signIn(password);
  if (!session) throw new Error("the vault doesn't open with that password");
  const key = keyOf(session, password);
  PureCrypto.unwrap_public_key_encryption_private_key(session.PrivateKey, key);
  const { ciphers } = await ask("/api/sync?excludeDomains=true", { session });
  const opens = (login) => {
    try {
      return PureCrypto.symmetric_decrypt_string(login.name, login.key ? PureCrypto.unwrap_symmetric_key(login.key, key) : key);
    } catch { return null; }
  };
  if (ciphers.length && !ciphers.some(opens)) throw new Error("the vault opens, but no login in it can be read");
  return { session, key };
};

const change = async (password, known) => {
  let old;
  for (const one of known) if (await signIn(one)) { old = one; break; }
  if (!old) throw new Error("no password that the home knows opens the vault");
  // Reason: all that can go wrong has to go wrong before this. Vaultwarden signs every app out with the change, and an app
  // that's out no longer has its copy of the logins
  const { session, key } = await look(old);
  const [authenticationData, unlockData] = halves(password, key);
  if (base64(PureCrypto.decrypt_user_key_with_master_password(unlockData.masterKeyWrappedUserKey, password, email, KDF)) !== base64(key)) throw new Error("the new password doesn't open the key");
  await ask("/api/accounts/password", { session, json: { masterPasswordHash: hash(old), authenticationData, unlockData } });
};

const [password, ...known] = readFileSync(0, "utf8").split("\n").filter(Boolean);
if (command === "make") await make(password);
else {
  if (!(await signIn(password))) await change(password, known);
  await look(password);
}
