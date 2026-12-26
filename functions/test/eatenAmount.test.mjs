import assert from "node:assert/strict";
import { test } from "node:test";
import { eatenPortion, isPlausibleLookup, withServingFields } from "../lib/eatenAmount.js";

/** Calories the app logs for all of it. */
const total = (item) => (item.calories / item.nutritionForServings) * eatenPortion(item).servings;

test("nutrition is for the whole amount, however it is measured", () => {
  for (const [amount, unit] of [[242, "g"], [6, "cookies"], [1, "sandwich"], [2, "servings"], [0.5, "avocado"], [0.5, "cup"]]) {
    const item = withServingFields({ name: "Food", amount, unit, calories: 320 });
    assert.equal(total(item), 320, `${amount} ${unit}`);
    assert.equal(eatenPortion(item).amount, amount, `${amount} ${unit}`);
    assert.ok(item.servingAmount >= 1);
  }
});

test("contradicting serving fields are ignored", () => {
  const item = withServingFields({ amount: 6, unit: "cookies", calories: 320, estimatedServings: 2, estimatedItemCount: 12 });
  assert.equal(total(item), 320);
});

test("a label keeps its serving size and how many were eaten", () => {
  const item = withServingFields({ amount: 0.5, unit: "cup", calories: 100, estimatedServings: 2 }, true);
  assert.equal(item.servingAmount, 0.5);
  assert.equal(total(item), 200);
  assert.equal(total(withServingFields({ amount: 3, unit: "cookies", calories: 160, estimatedServings: 2 }, true)), 320);
});

test("items in the older shape are left alone", () => {
  const item = { servingAmount: 1, servingUnit: "egg", estimatedServings: 3, calories: 72 };
  assert.equal(withServingFields(item), item);
});

test("a lookup for another amount is not used", () => {
  assert.ok(isPlausibleLookup(410, 380));
  assert.ok(isPlausibleLookup(410, 0));
  assert.ok(!isPlausibleLookup(4100, 410));
  assert.ok(!isPlausibleLookup(290, 600));
  assert.ok(!isPlausibleLookup(0, 400));
});
