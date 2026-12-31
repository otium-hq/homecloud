// Plays wger's phone app: the same sync core, and the app's own rules for signing in and sending entries (its connector.dart).
// Needs WGER, OWNER and PASSWORD. With CUT_OFF it dies once the home has an entry and before the phone knows that. FILE is the
// phone's database, so a phone keeps what it has from one call to the next.
//   phone.mjs FILE write KIND VALUE    an entry made without a connection
//   phone.mjs FILE see VALUE...        connect until the phone has these and nothing waits to be sent, then print all it has
import { randomUUID } from 'node:crypto';
import { existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { column, PowerSyncDatabase, Schema, Table } from '@powersync/node';

const PATIENCE = 180_000;
const [file, action, ...rest] = process.argv.slice(2);
const { WGER, OWNER, PASSWORD } = process.env;
const { text, real } = column;
const schema = new Schema({
  measurements_category: new Table({ metric_type: text }),
  measurements_measurement: new Table({ category_id: text, date: text, value: real, notes: text, source: text, extra_data: text }),
});

// Like the app: the password once, from then on what the home gave for it. When the home takes that back, the phone is signed
// out and asks for the password again
const SESSION = `${file}.session`;
async function signIn() {
  const kept = existsSync(SESSION) && readFileSync(SESSION, 'utf8');
  const reply = await fetch(`${WGER}/allauth/app/v1/${kept ? 'tokens/refresh' : 'auth/login'}`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(kept ? { refresh_token: kept } : { username: OWNER, password: PASSWORD }),
  });
  const { data, meta } = await reply.json();
  const { access_token, refresh_token } = kept ? (data ?? {}) : (meta ?? {});
  if (reply.status >= 500) throw new Error(`sign-in: ${reply.status}`);
  if (!access_token) {
    rmSync(SESSION, { force: true });
    console.error('signed out');
    process.exit(1);
  }
  writeFileSync(SESSION, refresh_token ?? kept);
  return access_token;
}

let token;
async function call(path, method = 'GET', body = undefined) {
  token ??= signIn().catch((error) => {
    token = undefined;
    throw error;
  });
  const headers = { authorization: `Bearer ${await token}`, 'content-type': 'application/json' };
  const reply = await fetch(`${WGER}/api/v2/${path}`, { method, headers, body: JSON.stringify(body) });
  if (!reply.ok) {
    token = undefined;
    throw new Error(`${path}: ${reply.status}`); // the entry stays on the phone and is sent again
  }
  return reply.json();
}

const connector = {
  async fetchCredentials() {
    const { token: pass, powersync_url } = await call('powersync-token');
    const alive = await fetch(`${powersync_url}probes/liveness`);
    if (!alive.ok) throw new Error(`${powersync_url}: ${alive.status}`);
    return { endpoint: powersync_url.replace(/\/$/, ''), token: pass }; // the app's Dart client takes the slash, this one doesn't
  },
  async uploadData(db) {
    const transaction = await db.getNextCrudTransaction();
    for (const { id, op, opData, table } of transaction?.crud ?? []) {
      const { category_id: category, ...others } = opData ?? {};
      const { error, details } = await call('upload-powersync-data', op, { table, data: { id, category, ...others } });
      if (error) throw new Error(`${error}: ${JSON.stringify(details)}`);
      if (process.env.CUT_OFF) process.kill(process.pid, 'SIGKILL');
    }
    await transaction?.complete();
  },
};

const db = new PowerSyncDatabase({ schema, database: { dbFilename: file, implementation: { type: 'node:sqlite' } } });
await db.init();
const readings = () => db.getAll(`SELECT metric_type AS kind, value FROM measurements_measurement m
  JOIN measurements_category c ON c.id = m.category_id ORDER BY date`);

if (action === 'write') {
  const [kind, value] = rest;
  const { id } = await db.get('SELECT id FROM measurements_category WHERE metric_type = ?', [kind]);
  await db.execute(
    `INSERT INTO measurements_measurement (id, category_id, date, value, notes, source, extra_data) VALUES (?, ?, ?, ?, '', 'user', '{}')`,
    [randomUUID(), id, new Date().toISOString(), Number(value)],
  );
} else {
  const start = Date.now();
  let answered = false;
  db.registerListener({ statusChanged: ({ lastSyncedAt }) => { answered ||= lastSyncedAt?.getTime() > start; } });
  db.connect(connector);
  const done = async () => {
    const values = (await readings()).map(({ value }) => value);
    return answered && rest.every((value) => values.includes(Number(value))) && !(await db.getNextCrudTransaction());
  };
  while (!(await done())) {
    if (Date.now() - start > PATIENCE) {
      console.error('the phone only has', await readings());
      process.exit(1);
    }
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  await db.disconnect();
}
console.log(JSON.stringify(await readings()));
await db.close();
