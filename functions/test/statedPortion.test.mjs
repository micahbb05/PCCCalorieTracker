import assert from "node:assert/strict";
import { test } from "node:test";
import { statedPortion } from "../lib/statedPortion.js";

const isCount = (unit) => ["taco", "tacos", "slices"].includes(unit);
const portion = (amount, unit, macroGrams = 0) => {
  const { servingAmount, servingUnit } = statedPortion(amount, unit, macroGrams, isCount);
  return `${servingAmount} ${servingUnit}`;
};

test("a written amount is kept", () => {
  assert.equal(portion(232, "g", 107), "232 g");
  assert.equal(portion(232, "Grams"), "232 g");
  assert.equal(portion(8, "oz."), "8 oz");
  assert.equal(portion(1.5, "cups"), "1.5 cups");
  assert.equal(portion(3, "tacos"), "3 tacos");
});

test("weights the app can't scale are converted", () => {
  assert.equal(portion(0.5, "lb"), "8 oz");
  assert.equal(portion(1.2, "kg"), "1200 g");
});

test("anything else stays one serving", () => {
  assert.equal(portion(1, "serving"), "1 serving");
  assert.equal(portion(2, "bowls"), "1 serving");
  assert.equal(portion(0.5, "cup"), "1 serving");
  assert.equal(portion(NaN, "g"), "1 serving");
});

test("a weight below the food's own macros is not its weight", () => {
  assert.equal(portion(57, "g", 107), "1 serving");
});
