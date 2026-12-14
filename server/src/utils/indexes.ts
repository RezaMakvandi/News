import { Article } from '../models/Article.js';
import { Brand } from '../models/Brand.js';
import { Cart } from '../models/Cart.js';
import { Category } from '../models/Category.js';
import { Comment } from '../models/Comment.js';
import { Coupon } from '../models/Coupon.js';
import { Media } from '../models/Media.js';
import { MediaFolder } from '../models/MediaFolder.js';
import { Message } from '../models/Message.js';
import { Order } from '../models/Order.js';
import { Page } from '../models/Page.js';
import { Product } from '../models/Product.js';
import { ProductCategory } from '../models/ProductCategory.js';
import { Review } from '../models/Review.js';
import { Setting } from '../models/Setting.js';
import { Subscriber } from '../models/Subscriber.js';
import { Tag } from '../models/Tag.js';
import { User } from '../models/User.js';
import { Wishlist } from '../models/Wishlist.js';
import { logger } from './logger.js';

/**
 * Every model whose schema declares indexes. Keep this list in sync when a new
 * model is added; the baseline migration and any later index migration rely on
 * it to create indexes deterministically instead of relying on Mongoose's
 * background `autoIndex` behaviour.
 */
type IndexableModel = {
  modelName: string;
  createIndexes: () => Promise<unknown>;
};

const models: IndexableModel[] = [
  Article,
  Brand,
  Cart,
  Category,
  Comment,
  Coupon,
  Media,
  MediaFolder,
  Message,
  Order,
  Page,
  Product,
  ProductCategory,
  Review,
  Setting,
  Subscriber,
  Tag,
  User,
  Wishlist,
];

/**
 * Creates all indexes declared by the schemas. Missing indexes are created;
 * existing indexes are left untouched (unlike `syncIndexes`, which can drop
 * indexes that are no longer declared in the schema).
 */
export const ensureIndexes = async (): Promise<void> => {
  for (const model of models) {
    await model.createIndexes();
    logger.info(`Indexes ready: ${model.modelName}`);
  }
};
