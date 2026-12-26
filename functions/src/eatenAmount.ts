/**
 * The AI gives one amount, and nutrition for all of it. Asking it for a serving size, a number of servings and an
 * item count instead let them contradict each other, such as a 242 g apple with 242 servings.
 */
type RawItem = Record<string, unknown>;

const MEASURED_UNITS = new Set([
  "g", "gram", "grams", "kg", "oz", "ounce", "ounces", "lb", "lbs", "pound", "pounds", "ml", "l", "liter", "liters",
  "fl oz", "fluid ounce", "fluid ounces", "cup", "cups", "tbsp", "tablespoon", "tablespoons", "tsp", "teaspoon", "teaspoons"
]);

const positive = (value: unknown): number | undefined => {
  const number = typeof value === "string" ? Number(value) : value;
  return typeof number === "number" && Number.isFinite(number) && number > 0 ? number : undefined;
};

/**
 * The item with the serving fields the app reads. One that has them already is returned as it is.
 * @param isWritten The amount is a serving or total written in the picture, to be kept as written.
 */
export function withServingFields(item: RawItem, isWritten = false): RawItem {
  const amount = positive(item.amount);
  if (!amount) return item;
  const { amount: _amount, unit: rawUnit, servingItemsCount: _items, estimatedItemCount: _count, ...rest } = item;
  const unit = typeof rawUnit === "string" && rawUnit.trim() ? rawUnit.trim() : "serving";
  const isCounted = !MEASURED_UNITS.has(unit.toLowerCase()) && !/^servings?$/i.test(unit);
  // The app raises serving sizes below 1 to 1, so half of something is 0.5 servings of 1.
  const isPart = amount < 1 && !isWritten;
  const servingAmount = isPart ? 1 : amount;
  const servings = isWritten ? positive(item.estimatedServings) ?? 1 : 1;
  return {
    ...rest,
    servingAmount,
    servingUnit: unit,
    estimatedServings: isPart ? amount * servings : servings,
    nutritionForServings: isPart ? amount : 1,
    ...(isCounted ? { servingItemsCount: servingAmount, estimatedItemCount: amount * servings } : {})
  };
}

type Portion = {
  servingAmount: number;
  servingUnit: string;
  servingItemsCount?: number;
  estimatedServings: number;
  estimatedItemCount?: number;
};

/** How many times an item's own calories were eaten, and how much food that is. */
export function eatenPortion(item: Portion): { servings: number; amount: number; unit: string } {
  const servings = item.estimatedItemCount
    ? item.estimatedItemCount / (item.servingItemsCount ?? Math.max(item.servingAmount, 1))
    : item.estimatedServings;
  return {
    servings,
    amount: Math.round((item.estimatedItemCount ?? item.servingAmount * servings) * 100) / 100,
    unit: item.servingUnit
  };
}

/** Whether calories found on the web can be for the food in the photo, and not for another size or amount of it. */
export function isPlausibleLookup(found: number, seen: number): boolean {
  return found > 0 && (seen <= 0 || (found >= seen * 0.5 && found <= seen * 2));
}
