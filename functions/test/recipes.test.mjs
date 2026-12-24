import assert from "node:assert/strict";
import { test } from "node:test";
import { describeRecipe, parseRecipe, parseRecipeText } from "../lib/recipes.js";
import { parseJobPayload } from "../lib/aiJobs.js";

const key = (raw) => (raw === "junk" ? null : raw);

test("only a recipe response is read as a recipe", () => {
  assert.equal(parseRecipeText(JSON.stringify({ mode: "nutrition_label", items: [{ name: "Oats" }] })), null);
  assert.equal(parseRecipeText(JSON.stringify({ mode: "stated_macros", recipe: { ingredients: ["2 eggs"] } })), null);
  assert.equal(parseRecipeText(JSON.stringify({ mode: "recipe", recipe: { name: "Chili", ingredients: [] } })), null);
  assert.equal(parseRecipeText("not json"), null);
  const recipe = parseRecipeText(JSON.stringify({
    mode: "recipe", recipe: { name: " Chili ", servings: "6", caloriesPerServing: 330, ingredients: ["2 lb beef", 3, ""] }
  }));
  assert.deepEqual(recipe, { name: "Chili", servings: 6, statedCaloriesPerServing: 330, ingredients: ["2 lb beef"] });
  assert.equal(describeRecipe(recipe), "Chili\nServes 6\nCalories per serving: 330\nIngredients:\n- 2 lb beef");
});

test("ingredients are cleaned, and unknown nutrients stay out", () => {
  const recipe = parseRecipe(JSON.stringify({ recipe: { name: "Chili", servings: 0, ingredients: [
    { name: "Beef", amount: 2, unit: "LB", calories: 1600.4, nutrients: { g_protein: 180.6, mg_sodium: null, junk: 4, calories: 9 } },
    { amount: 2 }, null, { name: "Salt" }
  ] } }), key);
  assert.deepEqual(recipe, { name: "Chili", ingredients: [
    { name: "Beef", amount: 2, unit: "lb", calories: 1600, nutrients: { g_protein: 181 } },
    { name: "Salt", amount: 1, unit: "serving", calories: 0, nutrients: {} }
  ] });
});

test("no recipe is told apart from a broken response", () => {
  assert.equal(parseRecipe('{"recipe":null}', key), null);
  assert.equal(parseRecipe("{", key), undefined);
  assert.equal(parseRecipe('{"items":[]}', key), undefined);
});

test("recipe jobs need text, and photos say whether recipes are welcome", () => {
  assert.equal(parseJobPayload({ kind: "recipe", recipeText: "  " }), "Missing recipeText.");
  assert.equal(parseJobPayload({ kind: "recipe", recipeText: "x".repeat(30000), images: [] }).recipeText.length, 20000);
  const images = [{ imageBase64: "AAAA", mimeType: "image/jpeg" }];
  assert.equal(parseJobPayload({ kind: "photo", images, acceptsRecipes: true }).acceptsRecipes, true);
  assert.equal("acceptsRecipes" in parseJobPayload({ kind: "photo", images }), false);
});
