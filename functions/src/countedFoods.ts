/**
 * Keeps a typed count a count: "2 bananas and 3 oranges" is 2 bananas and 3 oranges, whatever unit AI answers in.
 */
export type CountedFood = {
  count: number;
  /** What is counted, as typed: "bananas". */
  unit: string;
  /** Every word of the food in the singular, sizes left out. */
  words: string[];
};

type CountableItem = {
  name: string;
  servingAmount: number;
  servingUnit: string;
  servingItemsCount?: number;
  estimatedServings: number;
  estimatedItemCount?: number;
  calories: number;
  protein: number;
  nutrients: Record<string, number>;
  /** AI's calories for just one, to tell whether `calories` is for one or for all of them. */
  caloriesForOne?: number;
  /** How many servings AI said its calories were for, before they were divided by it. */
  statedServings?: number;
};

const NUMBER_WORDS: Record<string, number> = {
  a: 1, an: 1, one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10,
  eleven: 11, twelve: 12, dozen: 12, half: 0.5, "½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1 / 3, "⅔": 2 / 3
};

const WEIGHTS = new Set(["g", "gr", "gram", "kg", "kilogram", "mg", "oz", "ounce", "lb", "pound"]);
const VOLUMES = new Set([
  "ml", "milliliter", "millilitre", "l", "liter", "litre", "cup", "tbsp", "tablespoon", "tsp", "teaspoon", "fl", "floz",
  "pint", "quart", "gallon"
]);
/** Words that hold or measure a food, or aren't an amount to count. AI keeps those as typed. */
const NOT_COUNTED = new Set([
  "bowl", "plate", "can", "bottle", "glass", "handful", "scoop", "serving", "slice", "piece", "bag", "pack", "packet",
  "package", "container", "box", "jar", "stick", "side", "order", "bite", "sip", "splash", "pinch", "dash", "portion",
  "little", "bit", "lot", "few", "some", "big", "x", "percent", "calorie", "cal", "kcal", "inch"
]);
const SIZES = new Set(["small", "medium", "large", "extra", "jumbo", "whole", "of"]);
function singular(word: string): string {
  if (word.length < 4 || word.endsWith("ss") || !word.endsWith("s")) return word;
  if (word.endsWith("ies") && word.length > 5) return `${word.slice(0, -3)}y`;
  if (/(ches|shes|xes|oes|sses)$/.test(word)) return word.slice(0, -2);
  return word.slice(0, -1);
}

function wordsOf(text: string): string[] {
  return text.toLowerCase().split(/[^\p{L}\p{N}'’.\/½¼¾⅓⅔%-]+/u).map((word) => word.replace(/^[.'’-]+|[.'’-]+$/g, "")).filter(Boolean);
}

function numberIn(word: string | undefined): number | null {
  if (!word) return null;
  if (NUMBER_WORDS[word] !== undefined) return NUMBER_WORDS[word];
  const mixed = /^(\d+)([½¼¾⅓⅔])$/.exec(word);
  if (mixed) return Number(mixed[1]) + NUMBER_WORDS[mixed[2]];
  const fraction = /^(\d+)\/(\d+)$/.exec(word);
  // "80/20" is how lean ground beef is.
  if (fraction) return Number(fraction[1]) < Number(fraction[2]) ? Number(fraction[1]) / Number(fraction[2]) : null;
  return /^\d+(\.\d+)?$/.test(word) ? Number(word) : null;
}

/** The foods typed with a plain number in front, in order. */
export function countedFoods(text: string): CountedFood[] {
  return text.split(/[,;\n&+]|\band\b|\bplus\b|\bwith\b/i).flatMap((part) => {
    let words = wordsOf(part.replace(/^\s*(i\s+)?(just\s+)?(ate|had|have)\s+/i, ""));
    let count = numberIn(words[0]);
    if (count === null) return [];
    const isHalf = words[0] === "half";
    words = words.slice(1);
    // "half an avocado", "half a dozen eggs"
    if (isHalf && /^an?$/.test(words[0] ?? "")) words = words.slice(1);
    const next = numberIn(words[0]);
    if (next !== null) {
      if (words[0] === "dozen" || words[0] === "half") count *= next;
      else if (next < 1) count += next;
      else return [];
      words = words.slice(1);
    } else if (words[0] === "couple") {
      count = 2;
      words = words.slice(1);
    }
    words = words.filter((word) => !SIZES.has(word));
    if (words.length === 0 || count < 0.05 || count > 200) return [];
    // A measured amount anywhere means the number isn't the only one, as in "1 chicken breast 6 oz" or "4oz steak".
    const isMeasured = words.some((word) => {
      const bare = singular(word.replace(/^[\d.]+/, ""));
      return (WEIGHTS.has(bare) || VOLUMES.has(bare));
    });
    if (isMeasured || NOT_COUNTED.has(singular(words[0]))) return [];
    const last = words[words.length - 1];
    const plural = [...words].reverse().find((word) => singular(word) !== word);
    const unit = count > 1 && singular(last) === last && words.length > 1 ? plural ?? "pieces" : last;
    return [{ count, unit, words: words.map(singular) }];
  });
}

/** Added to the request, since a list of what to count is harder to overlook than a rule. */
export function countedFoodsPrompt(foods: CountedFood[]): string {
  if (foods.length === 0) return "";
  const lines = foods.map((food) =>
    `- ${food.count} ${food.unit} (servingAmount ${food.count}, servingUnit "${food.unit}", estimatedItemCount ${food.count})`);
  return [
    "The user counted these foods. Return them as counts, never as a weight or volume:",
    ...lines,
    "For each of them, set estimatedServings and nutritionForServings to 1, give calories, protein and nutrients for the whole count together, and add \"caloriesForOne\": the calories in just one."
  ].join("\n");
}

/**
 * What to multiply the item's calories by to get all of it. AI often gives the calories for all of them and still
 * says they are one of several servings, which would count them twice.
 */
function servingsEaten(item: CountableItem, count: number): number {
  const one = item.caloriesForOne;
  /** Undoes the division, for the calories as AI gave them. */
  const stated = item.statedServings ?? 1;
  if (one && one > 0 && item.calories > 0) {
    const difference = (servings: number) => Math.abs(Math.log((item.calories * servings) / (one * count)));
    return [stated, 1, item.estimatedServings, count].reduce((best, next) => (difference(next) < difference(best) - 0.01 ? next : best));
  }
  // It was asked for the calories of all of them.
  return stated;
}

/** Puts AI's answer in the counts that were typed. The calories and nutrients are for all of it. */
export function keepingCounts<Item extends CountableItem>(items: Item[], foods: CountedFood[], text: string): Item[] {
  const result = [...items];
  const taken = new Set<number>();
  const isOneFood = items.length === 1 && foods.length === 1 && !/[,;\n&+]|\band\b|\bplus\b|\bwith\b/i.test(text);

  for (const food of foods) {
    const key = singular(food.unit);
    let best = -1;
    let bestScore = -Infinity;
    items.forEach((item, index) => {
      if (taken.has(index)) return;
      const name = wordsOf(item.name).map(singular);
      const shared = food.words.filter((word) => name.includes(word)).length;
      if (!name.includes(key) && shared < food.words.length && !isOneFood) return;
      // "Banana" before "Banana bread".
      const extra = name.filter((word) => !food.words.includes(word)).length;
      const score = shared * 10 - extra;
      if (score > bestScore) [best, bestScore] = [index, score];
    });
    if (best < 0) continue;
    taken.add(best);

    const item = items[best];
    // "1 coffee" can stay 12 fl oz.
    if (wordsOf(item.servingUnit).some((word) => VOLUMES.has(singular(word)))) continue;
    const eaten = servingsEaten(item, food.count);
    // The app takes a serving below 1 as 1, so half an avocado is half of one serving.
    const servings = food.count < 1 ? food.count : 1;
    const scale = eaten / servings;
    const { caloriesForOne: _one, statedServings: _stated, ...rest } = item;
    result[best] = {
      ...(rest as Item),
      servingAmount: food.count < 1 ? 1 : food.count,
      servingUnit: food.unit,
      servingItemsCount: food.count < 1 ? 1 : food.count,
      estimatedServings: servings,
      estimatedItemCount: food.count,
      calories: Math.round(item.calories * scale),
      protein: Math.round(item.protein * scale),
      nutrients: Object.fromEntries(Object.entries(item.nutrients).map(([key, value]) => [key, Math.round(value * scale)]))
    };
  }
  return result.map((item) => {
    const { caloriesForOne: _one, statedServings: _stated, ...rest } = item;
    return rest as Item;
  });
}
