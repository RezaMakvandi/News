import { connectDatabase, disconnectDatabase } from '../config/database.js';
import { env } from '../config/env.js';
import { Setting } from '../models/Setting.js';
import { User } from '../models/User.js';
import { logger } from '../utils/logger.js';
import { runMigrations } from './migrate.js';
import { settingsSeed } from './seedData.js';

/**
 * Production-safe database setup.
 *
 * Unlike `npm run seed` (demo articles, products and test users), this script
 * only creates the things a real site needs to start:
 *  - schema indexes, through the versioned migration runner;
 *  - default settings (without overwriting values an admin already changed);
 *  - one administrator account.
 *
 * Usage:
 *   npm run db:setup                  # dev, reads server/.env
 *   npm run db:setup:prod             # compiled build on the server
 *   npm run db:setup:prod -- --reset-admin-password
 *
 * Required environment variables:
 *   BOOTSTRAP_ADMIN_NAME (optional, defaults to "مدیر سایت")
 *   BOOTSTRAP_ADMIN_EMAIL
 *   BOOTSTRAP_ADMIN_PASSWORD (at least 8 characters)
 */

const resetAdminPassword = process.argv.includes('--reset-admin-password');

const seedDefaultSettings = async (): Promise<number> => {
  let created = 0;

  for (const seed of settingsSeed) {
    const result = await Setting.updateOne(
      { key: seed.key },
      { $setOnInsert: seed },
      { upsert: true },
    );
    created += result.upsertedCount ?? 0;
  }

  return created;
};

const ensureAdmin = async (): Promise<void> => {
  const email = env.bootstrapAdminEmail;
  const password = env.bootstrapAdminPassword;
  const name = env.bootstrapAdminName;

  if (!email || !password) {
    throw new Error(
      'BOOTSTRAP_ADMIN_EMAIL and BOOTSTRAP_ADMIN_PASSWORD must be set in .env before running db:setup.',
    );
  }
  if (password.length < 8) {
    throw new Error('BOOTSTRAP_ADMIN_PASSWORD must be at least 8 characters long.');
  }

  const existing = await User.findOne({ email });

  if (existing) {
    if (!resetAdminPassword) {
      logger.warn(
        `A user with ${email} already exists (role: ${existing.role}). No changes were made. ` +
          'Use --reset-admin-password to reset it.',
      );
      return;
    }

    existing.password = password;
    existing.role = 'admin';
    existing.status = 'active';
    await existing.save();
    logger.warn(`Admin password reset for ${email}`);
    return;
  }

  await User.create({
    name,
    email,
    password,
    role: 'admin',
    status: 'active',
  });
  logger.success(`Admin created: ${email}`);
};

const main = async (): Promise<void> => {
  await connectDatabase();

  try {
    logger.info('Running database migrations…');
    await runMigrations();

    const createdSettings = await seedDefaultSettings();
    logger.success(
      `Default settings: ${createdSettings} created, ` +
        `${settingsSeed.length - createdSettings} already present.`,
    );

    await ensureAdmin();
    logger.success('Database setup complete.');
  } finally {
    await disconnectDatabase();
  }
};

main().catch(async (error) => {
  logger.error('Database setup failed:', error);
  await disconnectDatabase().catch(() => undefined);
  process.exit(1);
});
