import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import mongoose from 'mongoose';
import { connectDatabase, disconnectDatabase } from '../config/database.js';
import { logger } from '../utils/logger.js';

/**
 * Minimal, versioned migration runner.
 *
 * Each file in `src/migrations` that matches `NNN-description.ts` exports an
 * async `up()` function. Applied files are recorded in the `_migrations`
 * collection, so every migration runs exactly once per database.
 *
 * Rules:
 *  - Never edit a migration that has already been applied; add a new one.
 *  - Make migrations idempotent when possible (a failed deploy can be retried).
 *  - Back up the database before running migrations on a customer server.
 */

const MIGRATIONS_COLLECTION = '_migrations';
const MIGRATION_FILE = /^\d{3,}[-_].*\.(?:js|ts)$/;

type MigrationRecord = {
  _id: string;
  appliedAt: Date;
  durationMs: number;
};

const migrationsDir = (): string => {
  const currentDir = path.dirname(fileURLToPath(import.meta.url));
  return path.resolve(currentDir, '..', 'migrations');
};

const listMigrationFiles = (): string[] => {
  const directory = migrationsDir();
  if (!fs.existsSync(directory)) return [];

  return fs
    .readdirSync(directory)
    .filter((file) => MIGRATION_FILE.test(file) && !file.endsWith('.d.ts'))
    .sort((a, b) => a.localeCompare(b, 'en'));
};

const migrationsCollection = () => {
  const db = mongoose.connection.db;
  if (!db) throw new Error('MongoDB is not connected.');
  return db.collection<MigrationRecord>(MIGRATIONS_COLLECTION);
};

/** Runs every migration that has not been applied to the current database. */
export const runMigrations = async (): Promise<string[]> => {
  const files = listMigrationFiles();
  if (!files.length) {
    logger.warn(`No migrations found in ${migrationsDir()}`);
    return [];
  }

  const applied = new Set(
    (await migrationsCollection()
      .find({}, { projection: { _id: 1 } })
      .toArray())
      .map((record) => record._id),
  );
  const pending = files.filter((file) => !applied.has(file));

  if (!pending.length) {
    logger.info('Database is up to date — no pending migrations.');
    return [];
  }

  logger.info(`Pending migrations: ${pending.length}`);
  for (const file of pending) {
    const startedAt = Date.now();
    const fileUrl = pathToFileURL(path.join(migrationsDir(), file)).href;
    logger.info(`Applying ${file}…`);

    const migration = (await import(fileUrl)) as { up?: () => Promise<void> };
    if (typeof migration.up !== 'function') {
      throw new Error(`Migration ${file} must export an async up() function.`);
    }

    await migration.up();
    const durationMs = Date.now() - startedAt;
    await migrationsCollection().insertOne({
      _id: file,
      appliedAt: new Date(),
      durationMs,
    });
    logger.success(`Applied ${file} (${durationMs} ms)`);
  }

  return pending;
};

const isDirectRun = (): boolean => {
  const entry = process.argv[1];
  if (!entry) return false;
  return path.resolve(entry) === path.resolve(fileURLToPath(import.meta.url));
};

if (isDirectRun()) {
  const main = async () => {
    await connectDatabase();
    try {
      await runMigrations();
    } finally {
      await disconnectDatabase();
    }
  };

  main().catch(async (error) => {
    logger.error('Migration failed:', error);
    await disconnectDatabase().catch(() => undefined);
    process.exit(1);
  });
}
