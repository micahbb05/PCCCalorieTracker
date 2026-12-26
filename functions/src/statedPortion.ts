export type StatedPortion = { servingAmount: number; servingUnit: string };

const WHOLE_SERVING: StatedPortion = { servingAmount: 1, servingUnit: "serving" };

/** Written units, and what the app is given for each. Installed app versions can't scale other weights or volumes. */
const MEASURES: Array<{ names: string[]; unit: string; scale: number }> = [
  { names: ["g", "gr", "gram", "grams", "gm", "gms"], unit: "g", scale: 1 },
  { names: ["kg", "kgs", "kilogram", "kilograms", "kilo", "kilos"], unit: "g", scale: 1000 },
  { names: ["oz", "ounce", "ounces"], unit: "oz", scale: 1 },
  { names: ["lb", "lbs", "pound", "pounds"], unit: "oz", scale: 16 },
  { names: ["cup", "cups"], unit: "cups", scale: 1 },
  { names: ["tbsp", "tbsps", "tablespoon", "tablespoons"], unit: "tbsp", scale: 1 },
  { names: ["tsp", "tsps", "teaspoon", "teaspoons"], unit: "tsp", scale: 1 }
];

const GRAMS_PER_UNIT: Record<string, number> = { g: 1, oz: 28.3495 };

/**
 * The amount written next to stated calories, or one serving when there is none the app can use.
 * It only describes the stated total, which is never rescaled.
 */
export function statedPortion(
  amount: number,
  unit: string,
  macroGrams: number,
  isCountUnit: (unit: string) => boolean
): StatedPortion {
  const written = unit.trim().toLowerCase().replace(/\.$/, "");
  const measure = MEASURES.find(({ names }) => names.includes(written));
  if (!measure && !isCountUnit(written)) return WHOLE_SERVING;

  const servingAmount = Math.round(amount * (measure?.scale ?? 1) * 100) / 100;
  const servingUnit = measure?.unit ?? written;
  // The app raises amounts below 1 to 1, which would show a wrong amount.
  if (!Number.isFinite(servingAmount) || servingAmount < 1) return WHOLE_SERVING;
  // A food can't weigh less than its macros, so this number was something else, like grams of protein.
  const grams = GRAMS_PER_UNIT[servingUnit];
  if (grams && servingAmount * grams < macroGrams * 0.95) return WHOLE_SERVING;
  return { servingAmount, servingUnit };
}
