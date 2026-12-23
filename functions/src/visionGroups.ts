/** Which photos show the same food, worked out from the "images" list the vision model returns. */
export type VisionGroupCheck = {
  /** Image numbers (from 1) to analyze again, one array per food. */
  retry: number[][];
  /** Whether each item can be kept, in item order. */
  keep: boolean[];
};

function asRecord(value: unknown): Record<string, unknown> {
  return value && typeof value === "object" ? value as Record<string, unknown> : {};
}

/** Group key for each image. Photos of one food share a key; images without food have none. */
function groupKeys(records: unknown[], imageCount: number): Array<string | null> {
  const byImage = new Map(records.map(asRecord).map((record): [unknown, Record<string, unknown>] => [record.image, record]));
  const leaders: number[] = [];
  const labelCalories = new Map<number, number>();
  const keys: Array<string | null> = [];

  for (let image = 1; image <= imageCount; image += 1) {
    const record = byImage.get(image) ?? {};
    const same = record.sameFoodAs;
    const isEarlierImage = typeof same === "number" && Number.isInteger(same) && same >= 1 && same < image;
    const leader = isEarlierImage ? leaders[same - 1] : image;
    leaders.push(leader);

    if (record.kind === "none") {
      keys.push(null);
      continue;
    }
    let key = String(leader);
    const calories = record.labelCalories;
    if (record.kind === "nutrition_label" && typeof calories === "number" && Number.isFinite(calories)) {
      // Labels with different calories are different products, even if the model called them the same.
      const known = labelCalories.get(leader);
      if (known === undefined) labelCalories.set(leader, calories);
      else if (known !== calories) key = `${leader}:${calories}`;
    }
    keys.push(key);
  }
  return keys;
}

/**
 * Finds foods the model skipped, or merged with a different food. Every item touching such a food is
 * dropped along with it, so analyzing it again cannot count anything twice. An empty image list means a
 * food that is in no photo, which is always kept.
 */
export function checkVisionGroups(
  records: unknown,
  itemImages: Array<number[] | undefined>,
  imageCount: number
): VisionGroupCheck {
  // Without the list there is nothing to check against, and guessing could split angles of one food.
  if (!Array.isArray(records) || records.length === 0) {
    return { retry: [], keep: itemImages.map(() => true) };
  }

  const keys = groupKeys(records, imageCount);
  const groups = new Map<string, number[]>();
  keys.forEach((key, index) => {
    if (key !== null) groups.set(key, [...(groups.get(key) ?? []), index + 1]);
  });

  const itemGroups = itemImages.map((images) => [
    ...new Set((images ?? []).map((image) => keys[image - 1]).filter((key): key is string => typeof key === "string"))
  ]);
  const covered = new Set(itemGroups.flat());
  const invalid = new Set([...groups.keys()].filter((key) => !covered.has(key)));
  for (const touched of itemGroups) {
    if (touched.length > 1) touched.forEach((key) => invalid.add(key));
  }
  // An item that names no photo could belong to any of them.
  if (itemImages.some((images) => !images)) {
    for (const key of groups.keys()) invalid.add(key);
  }

  return {
    retry: [...invalid].map((key) => groups.get(key) ?? []),
    keep: itemImages.map((images, index) =>
      invalid.size === 0 || (images !== undefined && !itemGroups[index].some((key) => invalid.has(key))))
  };
}
