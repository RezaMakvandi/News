/**
 * Baseline migration for a fresh database.
 *
 * Index creation is normally handled by Mongoose's `autoIndex`, but relying on
 * that in production is fragile: it happens in the background at startup, on
 * every process, and can silently fail. This migration makes the first deploy
 * deterministic.
 */
import { ensureIndexes } from '../utils/indexes.js';

export const description = 'Create all indexes declared by the Mongoose schemas';

export const up = async (): Promise<void> => {
  await ensureIndexes();
};
