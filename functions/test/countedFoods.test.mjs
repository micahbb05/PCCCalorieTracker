import assert from "node:assert/strict";
import { test } from "node:test";
import { countedFoods, countedFoodsPrompt, keepingCounts } from "../lib/countedFoods.js";

const counts = (text) => countedFoods(text).map((food) => `${food.count} ${food.unit}`).join(", ");
const item = (name, servingAmount, servingUnit, estimatedServings, calories) => ({
  name, servingAmount, servingUnit, estimatedServings, calories, protein: 1, nutrients: { calories, g_carbs: 27 }
});
const kept = (text, ...items) => keepingCounts(items, countedFoods(text), text)
  .map((i) => `${i.servingAmount * i.estimatedServings} ${i.servingUnit} ${Math.round(i.calories * i.estimatedServings)}`).join(", ");

test("a number in front of a food is a count", () => {
  assert.equal(counts("2 bananas and 3 oranges"), "2 bananas, 3 oranges");
  assert.equal(counts("1 banana"), "1 banana");
  assert.equal(counts("3 large potatoes"), "3 potatoes");
  assert.equal(counts("I ate two eggs, a banana & half an avocado"), "2 eggs, 1 banana, 0.5 avocado");
  assert.equal(counts("1 1/2 apples"), "1.5 apples");
  assert.equal(counts("a couple of eggs"), "2 eggs");
  assert.equal(counts("half a dozen eggs"), "6 eggs");
  assert.equal(counts("2 chicken breasts"), "2 breasts");
});

test("measured amounts and foods with no number aren't", () => {
  for (const text of [
    "banana", "potatoes", "120 g banana", "120g banana", "6 oz chicken", "1 cup rice", "2 tbsp peanut butter", "a bowl of pasta",
    "2 slices of pizza", "1 chicken breast 6 oz", "80/20 ground beef", "2% milk", "a little rice", "20 g protein bar"
  ]) assert.equal(counts(text), "", text);
});

const one = (caloriesForOne, food) => ({ ...food, caloriesForOne });

test("calories for all of them aren't counted again", () => {
  // Seen on the phone as 420 and 558.
  assert.equal(kept("2 bananas", item("bananas", 1, "bananas", 2, 210)), "2 bananas 210");
  assert.equal(kept("3 oranges", item("oranges", 131, "g", 3, 186)), "3 oranges 186");
  assert.equal(kept("2 bananas", one(105, item("bananas", 1, "bananas", 2, 210))), "2 bananas 210");
  assert.equal(kept("2 bananas", item("Banana", 2, "bananas", 2, 210)), "2 bananas 210");
  assert.equal(kept("2 bananas", item("Bananas", 236, "g", 1, 210)), "2 bananas 210");
});

test("calories for one are multiplied", () => {
  assert.equal(kept("2 bananas and 3 oranges", one(105, item("Banana", 118, "g", 2, 105)), one(62, item("Orange, raw", 131, "g", 3, 62))), "2 bananas 210, 3 oranges 186");
  assert.equal(kept("2 bananas", one(105, item("Banana", 1, "banana", 1, 105))), "2 bananas 210");
  // Divided by the servings AI said they were for.
  assert.equal(kept("2 bananas", { ...item("Banana", 1, "banana", 2, 105), statedServings: 2 }), "2 bananas 210");
  assert.equal(kept("2 bananas", { ...item("Banana", 2, "bananas", 1, 105), statedServings: 2 }), "2 bananas 210");
  assert.equal(kept("half an avocado", one(320, item("Avocado", 1, "avocado", 0.5, 320))), "0.5 avocado 160");
  assert.equal(kept("half an avocado", one(320, item("Avocado", 100, "g", 1, 160))), "0.5 avocado 160");
  assert.equal(kept("1 banana", item("Banana", 118, "g", 1, 105)), "1 banana 105");
});

test("other foods stay as they are", () => {
  assert.equal(kept("2 bananas and banana bread", item("Banana bread", 80, "g", 1, 260), item("Banana", 236, "g", 1, 210)), "80 g 260, 2 bananas 210");
  assert.equal(kept("2 eggs and 100 g rice", item("Egg", 2, "eggs", 1, 144), item("Rice", 100, "g", 1, 130)), "2 eggs 144, 100 g 130");
  assert.equal(kept("banana", item("Banana", 118, "g", 1, 105)), "118 g 105");
  assert.equal(kept("1 coffee", item("Coffee", 12, "fl oz", 1, 5)), "12 fl oz 5");
});

test("nutrients follow the calories, and the notes to ourselves are left out", () => {
  const [banana] = keepingCounts([one(105, item("Banana", 118, "g", 2, 105))], countedFoods("2 bananas"), "2 bananas");
  assert.deepEqual(banana.nutrients, { calories: 210, g_carbs: 54 });
  assert.equal("caloriesForOne" in banana, false);
});

test("AI is told what to count", () => {
  assert.equal(countedFoodsPrompt([]), "");
  assert.match(countedFoodsPrompt(countedFoods("2 bananas")), /2 bananas \(servingAmount 2, servingUnit "bananas", estimatedItemCount 2\)/);
});
