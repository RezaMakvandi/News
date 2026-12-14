import mongoose from 'mongoose';

/**
 * Small automation helper used by the Windows installer.
 *
 * It is intentionally independent of `.env`: the installer passes values
 * through environment variables and reads a single JSON object from stdout.
 *
 * Commands:
 *   probe              Detect whether local MongoDB requires authentication.
 *   create-local-users Create the first admin + app user on an unsecured
 *                      local MongoDB (localhost exception).
 *   ensure-app-user    Create or update the app user using admin credentials.
 *   verify             Verify that MONGODB_URI can authenticate and ping.
 */

const { MongoClient } = mongoose.mongo;
const command = process.argv[2];

const envValue = (key: string, fallback = ''): string =>
  (process.env[key] ?? fallback).trim();

const localAdminUri = envValue('MONGO_LOCAL_URI', 'mongodb://127.0.0.1:27017/admin');

const required = (key: string): string => {
  const value = envValue(key);
  if (!value) throw new Error(`${key} is required.`);
  return value;
};

const print = (value: unknown): void => {
  process.stdout.write(`${JSON.stringify(value)}\n`);
};

const isAuthError = (error: unknown): boolean =>
  typeof error === 'object' &&
  error !== null &&
  'code' in error &&
  (error as { code?: number }).code === 13;

const isUserExists = (error: unknown): boolean =>
  typeof error === 'object' &&
  error !== null &&
  'code' in error &&
  (error as { code?: number }).code === 51003;

const probe = async (): Promise<void> => {
  const client = new MongoClient(localAdminUri, { serverSelectionTimeoutMS: 5000 });
  try {
    await client.connect();
    try {
      await client.db('admin').command({ listDatabases: 1 });
      const adminUsers = (await client.db('admin').command({
        usersInfo: 1,
      })) as { users?: unknown[] };
      const appUsers = (await client.db('zoomit').command({
        usersInfo: 1,
      })) as { users?: unknown[] };
      print({
        ok: true,
        authEnabled: false,
        adminUserCount: adminUsers.users?.length ?? 0,
        appUserCount: appUsers.users?.length ?? 0,
      });
    } catch (error) {
      if (isAuthError(error)) {
        print({ ok: true, authEnabled: true });
        return;
      }
      throw error;
    }
  } finally {
    await client.close().catch(() => undefined);
  }
};

const createLocalUsers = async (): Promise<void> => {
  const adminUser = envValue('MONGO_ADMIN_USER', 'siteAdmin');
  const adminPass = required('MONGO_ADMIN_PASSWORD');
  const appUser = envValue('MONGO_APP_USER', 'news_app');
  const appPass = required('MONGO_APP_PASSWORD');
  const appDb = required('MONGO_APP_DB');

  const adminClient = new MongoClient(localAdminUri, { serverSelectionTimeoutMS: 5000 });
  try {
    await adminClient.connect();
    await adminClient.db('admin').command({
      createUser: adminUser,
      pwd: adminPass,
      roles: [
        { role: 'userAdminAnyDatabase', db: 'admin' },
        { role: 'dbAdminAnyDatabase', db: 'admin' },
        { role: 'readWriteAnyDatabase', db: 'admin' },
      ],
    });
  } finally {
    await adminClient.close().catch(() => undefined);
  }

  const localHost = new URL(localAdminUri).host;
  const authenticatedUri =
    `mongodb://${encodeURIComponent(adminUser)}:${encodeURIComponent(adminPass)}` +
    `@${localHost}/admin`;
  const authenticatedClient = new MongoClient(authenticatedUri, {
    serverSelectionTimeoutMS: 5000,
  });
  try {
    await authenticatedClient.connect();
    await authenticatedClient.db(appDb).command({
      createUser: appUser,
      pwd: appPass,
      roles: [{ role: 'readWrite', db: appDb }],
    });
  } finally {
    await authenticatedClient.close().catch(() => undefined);
  }

  print({ ok: true, adminUser, appUser, appDb });
};

const ensureAppUser = async (): Promise<void> => {
  const adminUser = envValue('MONGO_ADMIN_USER', 'siteAdmin');
  const adminPass = required('MONGO_ADMIN_PASSWORD');
  const appUser = envValue('MONGO_APP_USER', 'news_app');
  const appPass = required('MONGO_APP_PASSWORD');
  const appDb = required('MONGO_APP_DB');

  const localHost = new URL(localAdminUri).host;
  const uri =
    `mongodb://${encodeURIComponent(adminUser)}:${encodeURIComponent(adminPass)}` +
    `@${localHost}/admin`;
  const client = new MongoClient(uri, { serverSelectionTimeoutMS: 5000 });
  try {
    await client.connect();
    const appDatabase = client.db(appDb);
    try {
      await appDatabase.command({
        createUser: appUser,
        pwd: appPass,
        roles: [{ role: 'readWrite', db: appDb }],
      });
    } catch (error) {
      if (!isUserExists(error)) throw error;
      await appDatabase.command({
        updateUser: appUser,
        pwd: appPass,
        roles: [{ role: 'readWrite', db: appDb }],
      });
    }
    print({ ok: true, appUser, appDb });
  } finally {
    await client.close().catch(() => undefined);
  }
};

const verify = async (): Promise<void> => {
  const uri = required('MONGODB_URI');
  const client = new MongoClient(uri, { serverSelectionTimeoutMS: 10000 });
  try {
    await client.connect();
    const result = await client.db('admin').command({ ping: 1 });
    print({ ok: true, ping: result.ok });
  } finally {
    await client.close().catch(() => undefined);
  }
};

const main = async (): Promise<void> => {
  switch (command) {
    case 'probe':
      await probe();
      break;
    case 'create-local-users':
      await createLocalUsers();
      break;
    case 'ensure-app-user':
      await ensureAppUser();
      break;
    case 'verify':
      await verify();
      break;
    default:
      throw new Error(
        'Usage: node dist/scripts/mongo-bootstrap.js <probe|create-local-users|ensure-app-user|verify>',
      );
  }
};

main().catch((error) => {
  process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
  process.exit(1);
});
