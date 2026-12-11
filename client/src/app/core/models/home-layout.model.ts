/**
 * Home page layout configuration.
 *
 * An ordered list of sections stored under the `homeLayout` setting and edited
 * (drag & drop) from the admin panel. Each section maps to a block renderer on
 * the public home page — including blocks that surface shop products.
 */

export interface SliderSlide {
  /** Image URL for the slide. */
  image: string;
  /** Optional link opened when the slide is clicked. */
  link?: string;
  /** Alt text for the image. */
  alt?: string;
}

export type HomeSectionType =
  | 'hero'
  | 'breaking_ticker'
  | 'featured_articles'
  | 'latest_articles'
  | 'category_articles'
  | 'tag_articles'
  | 'popular_articles'
  | 'breaking_articles'
  | 'products'
  | 'amazing_offers'
  | 'amazing_products'
  | 'amazing'
  | 'special_offers'
  | 'product_categories'
  | 'tags_cloud'
  | 'shop_banner'
  | 'newsletter'
  | 'html'
  | 'image_slider'
  | 'slider';

export type HomeSectionCols = 1 | 2 | 3 | 4;

const aliasToCanonical: Record<string, HomeSectionType> = {
  amazing: 'amazing_offers',
  amazing_products: 'amazing_offers',
  amazingOffers: 'amazing_offers',
  special_offers: 'amazing_offers',
  specials: 'amazing_offers',
};

export interface HomeSection {
  /** Stable id so drag & drop can track the block. */
  id: string;
  type: HomeSectionType;
  /** Optional heading override. */
  title?: string;
  /** Optional lead text shown under the heading. */
  subtitle?: string;
  /** Number of items to fetch/display. */
  limit?: number;
  /** Grid column count for card-based blocks. */
  columns?: HomeSectionCols;
  /**
   * Relative width on a 12-column grid. Consecutive sections that fit on the
   * same row are shown side by side (e.g. 8 + 4 gives a main column + sidebar).
   * Defaults to 12 (full width).
   */
  width?: number;
  /** Hidden sections are skipped when rendering. */
  enabled?: boolean;
  /** News category slug (for `category_articles`). */
  categorySlug?: string;
  /** Tag slug (for `tag_articles`). */
  tagSlug?: string;
  /** Shop category slug (for `products`). */
  productCategory?: string;
  /** Product sort key (for `products`). */
  sort?: string;
  /** Only discounted products (for `products`). */
  onSale?: boolean;
  /** Only featured products (for `products`). */
  featured?: boolean;
  /** Only amazing products (for `products`). */
  amazing?: boolean;
  /** Show a "view all" link in the block header. */
  showCta?: boolean;
  ctaLabel?: string;
  ctaHref?: string;
  /** Raw HTML for the `html` block. */
  html?: string;
  /** Slides for the `image_slider` block. */
  slides?: SliderSlide[];
  /** Whether the slider loops automatically. */
  loop?: boolean;
  /** Auto-advance interval in milliseconds. */
  interval?: number;
  /** Show the breaking ticker at the top of the site (full width, no gap with header). */
  topTicker?: boolean;
  /** Alias for topTicker. */
  top?: boolean;
  /** Alias for topTicker. */
  showAtTop?: boolean;
  /** Alias for topTicker. */
  topMode?: boolean;
  /** Alias for topTicker. */
  fullWidthTop?: boolean;
  /** Animate the ticker items (marquee). */
  animated?: boolean;
  /** Alias for animated. */
  marquee?: boolean;
  /** Alias for animated. */
  scrolling?: boolean;
  /** Alias for animated. */
  autoScroll?: boolean;
}

export interface HomeSectionDef {
  type: HomeSectionType;
  label: string;
  icon: string;
  description: string;
  /** Sensible defaults merged into a freshly added section. */
  defaults: Partial<HomeSection>;
}

/** Catalogue of available blocks shown in the admin "add section" list. */
export const HOME_SECTION_DEFS: HomeSectionDef[] = [
  {
    type: 'hero',
    label: 'سرتیتر اصلی',
    icon: 'image',
    description: 'خبر ویژه بههمراه چند خبر کنار آن.',
    defaults: {},
  },
  {
    type: 'breaking_ticker',
    label: 'نوار خبری',
    icon: 'bell',
    description: 'نوار خبری زیر هدر سایت (خبرهای فوری).',
    defaults: { title: 'خبر فوری', limit: 10, showCta: false },
  },
  {
    type: 'featured_articles',
    label: 'اخبار ویژه',
    icon: 'star',
    description: 'شبکهای از اخبار ویژهسازیشده.',
    defaults: {
      title: 'گزارشهای ویژه',
      limit: 4,
      columns: 4,
      showCta: true,
      ctaLabel: 'مشاهده همه',
      ctaHref: '/search',
    },
  },
  {
    type: 'latest_articles',
    label: 'تازه ترین اخبار',
    icon: 'file',
    description: 'آخرین اخبار منتشرشده.',
    defaults: {
      title: 'تازه ترین اخبار',
      limit: 8,
      columns: 4,
      showCta: true,
      ctaLabel: 'آرشیو کامل اخبار',
      ctaHref: '/search',
    },
  },
  {
    type: 'category_articles',
    label: 'اخبار یک دسته',
    icon: 'folder',
    description: 'آخرین اخبار یک دسته بندی مشخص.',
    defaults: {
      title: 'اخبار دسته',
      limit: 4,
      columns: 4,
      categorySlug: '',
      showCta: true,
      ctaLabel: 'مشاهده همه',
      ctaHref: '/search',
    },
  },
  {
    type: 'tag_articles',
    label: 'اخبار یک برچسب',
    icon: 'tag',
    description: 'آخرین اخبار مرتبط با یک برچسب.',
    defaults: { title: 'اخبار برچسب', limit: 4, columns: 4, tagSlug: '', showCta: false },
  },
  {
    type: 'popular_articles',
    label: 'پربازدیدترینها',
    icon: 'chart',
    description: 'پر بازدیدترین اخبار دو هفته اخیر.',
    defaults: { title: 'پربازدیدترینها', limit: 6, columns: 3, showCta: false },
  },
  {
    type: 'breaking_articles',
    label: 'خبرهای فوری',
    icon: 'bell',
    description: 'فهرست خبرهای فوری (breaking).',
    defaults: { title: 'خبرهای فوری', limit: 5, showCta: false },
  },
  {
    type: 'products',
    label: 'محصولات فروشگاه',
    icon: 'package',
    description: 'نمایش کالاهای فروشگاه (جدید، پرفروش، تخفیفدار...).',
    defaults: {
      title: 'جدیدترین کالاها',
      limit: 4,
      columns: 4,
      sort: 'newest',
      showCta: true,
      ctaLabel: 'مشاهده فروشگاه',
      ctaHref: '/shop/products',
    },
  },
  {
    type: 'amazing_offers',
    label: 'پیشنهادات شگفت انگیز',
    icon: 'star',
    description: 'نمایش کالاهایی که بهعنوان شگفت انگیز تعریف شدهاند.',
    defaults: {
      title: 'پیشنهادات شگفت انگیز',
      limit: 10,
      columns: 4,
      amazing: true,
      sort: 'newest',
      showCta: true,
      ctaLabel: 'مشاهده همه',
      ctaHref: '/shop/products?amazing=true',
    },
  },
  {
    type: 'product_categories',
    label: 'دسته بندی محصولات',
    icon: 'grid',
    description: 'کاشیهای دسته بندی کالاهای فروشگاه.',
    defaults: {
      title: 'دسته بندی محصولات',
      limit: 8,
      columns: 4,
      showCta: true,
      ctaLabel: 'همه محصولات',
      ctaHref: '/shop/products',
    },
  },
  {
    type: 'tags_cloud',
    label: 'برچسبهای داغ',
    icon: 'tag',
    description: 'ابری از پرکاربردترین برچسبها.',
    defaults: { title: 'برچسبهای داغ', limit: 14 },
  },
  {
    type: 'shop_banner',
    label: 'بنر فروشگاه',
    icon: 'store',
    description: 'بنر تبلیغاتی با پیوند به فروشگاه.',
    defaults: {
      title: 'فروشگاه کالای دیجیتال',
      subtitle: 'جدیدترین گجتها با گارانتی معتبر و ارسال سریع.',
      ctaLabel: 'ورود به فروشگاه',
      ctaHref: '/shop',
    },
  },
  {
    type: 'newsletter',
    label: 'خبرنامه',
    icon: 'mail',
    description: 'فراخوان عضویت در خبرنامه.',
    defaults: {
      title: 'خبرنامه',
      subtitle: 'مهمترین خبرهای فناوری روز را در ایمیل خود دریافت کنید.',
      ctaLabel: 'عضویت در خبرنامه',
      ctaHref: '/contact',
    },
  },
  {
    type: 'html',
    label: 'محتوای دلخواه (HTML)',
    icon: 'file',
    description: 'بلوک HTML آزاد برای بنر یا متن دلخواه.',
    defaults: { html: '' },
  },
  {
    type: 'image_slider',
    label: 'اسلایدر تصویر',
    icon: 'image',
    description: 'نمایش چند تصویر به صورت لوپ با امکان لینک برای هر تصویر.',
    defaults: { slides: [], loop: true, interval: 4000 },
  },
];

export const HOME_SECTION_DEF_MAP: Record<string, HomeSectionDef> = Object.fromEntries(
  HOME_SECTION_DEFS.map((def) => [def.type, def]),
);

/** Sections shown on a fresh install (headlines kept intentionally article-first). */
export const HOME_LAYOUT_DEFAULT: HomeSection[] = [
  { id: 'hero', type: 'hero', enabled: true, width: 12 },
  {
    id: 'featured_articles',
    type: 'featured_articles',
    enabled: true,
    ...HOME_SECTION_DEF_MAP['featured_articles'].defaults,
  },
  {
    id: 'latest_articles',
    type: 'latest_articles',
    enabled: true,
    ...HOME_SECTION_DEF_MAP['latest_articles'].defaults,
  },
  {
    id: 'products',
    type: 'products',
    enabled: true,
    ...HOME_SECTION_DEF_MAP['products'].defaults,
  },
  {
    id: 'popular_articles',
    type: 'popular_articles',
    enabled: true,
    width: 8,
    ...HOME_SECTION_DEF_MAP['popular_articles'].defaults,
  },
  {
    id: 'tags_cloud',
    type: 'tags_cloud',
    enabled: true,
    width: 4,
    ...HOME_SECTION_DEF_MAP['tags_cloud'].defaults,
  },
];

/** Width presets offered in the admin editor (12-column grid). */
export const HOME_WIDTH_OPTIONS: { value: number; label: string; icon: string }[] = [
  { value: 12, label: 'تمام عرض', icon: 'list' },
  { value: 9, label: 'عرض ۳/۴', icon: 'grid' },
  { value: 8, label: 'عرض ۲/۳', icon: 'grid' },
  { value: 6, label: 'نصف', icon: 'grid' },
  { value: 4, label: 'عرض ۱/۳', icon: 'grid' },
  { value: 3, label: 'یکچهارم', icon: 'grid' },
];

export function sectionWidth(section: HomeSection): number {
  const width = Number(section.width);
  if (!Number.isFinite(width) || width <= 0) return 12;
  return Math.min(12, Math.max(1, Math.round(width)));
}

/**
 * Groups sections into rows that share horizontal space. A row keeps accepting
 * sections while their combined width stays within 12 columns; sections that
 * would overflow start a new row (they never wrap on their own).
 */
export function layoutRows(sections: HomeSection[]): HomeSection[][] {
  const rows: HomeSection[][] = [];
  let current: HomeSection[] = [];
  let used = 0;

  for (const section of sections) {
    const width = sectionWidth(section);
    if (current.length && (used + width > 12 || width === 12 || used === 12)) {
      rows.push(current);
      current = [];
      used = 0;
    }
    current.push(section);
    used += width;
  }

  if (current.length) rows.push(current);
  return rows;
}

export function sectionMeta(type: HomeSectionType): HomeSectionDef {
  const resolved = (aliasToCanonical[type] ?? type) as HomeSectionType;
  return HOME_SECTION_DEF_MAP[resolved] ?? HOME_SECTION_DEF_MAP[type] ?? HOME_SECTION_DEFS[0];
}

/** Creates a new section instance with defaults applied. */
export function newHomeSection(type: HomeSectionType): HomeSection {
  return {
    id: `s_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 7)}`,
    type,
    enabled: true,
    ...sectionMeta(type).defaults,
  };
}

/** Narrows unknown input to a valid section list, dropping malformed entries. */
export function normalizeHomeLayout(value: unknown): HomeSection[] {
  if (!Array.isArray(value)) return [];
  return value
    .filter((item): item is Record<string, unknown> => !!item && typeof item === 'object')
    .map((item, index) => {
      const rawType = String(item['type'] ?? '');
      const aliasMap: Record<string, HomeSectionType> = {
        ticker: 'breaking_ticker',
        news_ticker: 'breaking_ticker',
        breakingTicker: 'breaking_ticker',
        amazing: 'amazing_offers',
        amazing_products: 'amazing_offers',
        amazingOffers: 'amazing_offers',
        special_offers: 'amazing_offers',
        specials: 'amazing_offers',
      };
      const type = (aliasMap[rawType] ?? rawType) as HomeSectionType;
      const def = HOME_SECTION_DEF_MAP[type];
      if (!def) return null;
      return {
        ...def.defaults,
        ...item,
        id: String(item['id'] ?? `s${index}`),
        type,
        enabled: item['enabled'] !== false,
      } as HomeSection;
    })
    .filter((item): item is HomeSection => item !== null);
}

/** True when the setting holds at least one known section. */
export function hasHomeLayout(value: unknown): boolean {
  return normalizeHomeLayout(value).length > 0;
}

/** Default layout for the store (shop) home page. */
export const SHOP_HOME_LAYOUT_DEFAULT: HomeSection[] = [
  {
    id: 'shop_banner',
    type: 'shop_banner',
    enabled: true,
    width: 12,
    ...HOME_SECTION_DEF_MAP['shop_banner'].defaults,
  },
  {
    id: 'product_categories',
    type: 'product_categories',
    enabled: true,
    width: 12,
    ...HOME_SECTION_DEF_MAP['product_categories'].defaults,
  },
  {
    id: 'featured_products',
    type: 'products',
    enabled: true,
    width: 12,
    title: 'پیشنهاد ویژه',
    limit: 4,
    columns: 4,
    featured: true,
    sort: 'newest',
    showCta: true,
    ctaLabel: 'مشاهده همه',
    ctaHref: '/shop/products',
  },
  {
    id: 'amazing_products',
    type: 'products',
    enabled: true,
    width: 12,
    title: 'پیشنهادات شگفت انگیز',
    limit: 10,
    columns: 4,
    amazing: true,
    sort: 'newest',
    showCta: true,
    ctaLabel: 'مشاهده همه',
    ctaHref: '/shop/products?amazing=true',
  },
  {
    id: 'sale_products',
    type: 'products',
    enabled: true,
    width: 12,
    title: 'تخفیفدارها',
    limit: 4,
    columns: 4,
    onSale: true,
    sort: 'newest',
    showCta: true,
    ctaLabel: 'مشاهده همه',
    ctaHref: '/shop/products',
  },
  {
    id: 'best_sellers',
    type: 'products',
    enabled: true,
    width: 12,
    title: 'پرفروشترینها',
    limit: 4,
    columns: 4,
    sort: 'popular',
    showCta: true,
    ctaLabel: 'مشاهده همه',
    ctaHref: '/shop/products',
  },
  {
    id: 'latest_products',
    type: 'products',
    enabled: true,
    width: 12,
    title: 'جدیدترین محصولات',
    limit: 4,
    columns: 4,
    sort: 'newest',
    showCta: true,
    ctaLabel: 'مشاهده همه',
    ctaHref: '/shop/products',
  },
];
