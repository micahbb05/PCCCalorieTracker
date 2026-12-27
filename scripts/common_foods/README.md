# Common foods

The everyday, prepared and restaurant foods the app searches without a connection.

The list is `Calorie Tracker/Canopy/CommonFoods.tsv`. A copy comes with the app, and the server's `foodList` function sends newer ones. The app asks once a day, checks the download, saves it and searches it from then on.

## Changing it

1. Edit the files here or in `merge/`.
2. After changing the files here, build the first half: download the [OpenNutrition dataset](https://www.opennutrition.app/download) (made with 2025.1) and run `python3 build.py <path to opennutrition_foods.tsv> usda.json base.tsv`.
3. Run `./publish.sh <folder of downloads>`. It merges in USDA's foods (see `merge/README.md`), raises the version, checks the list and saves it in Firebase (`foodList/current` and `foodListParts`), where the `foodList` function reads it. Nothing is deployed.
4. Commit `CommonFoods.tsv` and `version.txt`.

To undo a bad list, restore the old `CommonFoods.tsv` and run `./publish.sh` without a folder. It gets a higher version, so apps take it. If the columns change in a way older apps can't read, raise `FOOD_LIST_FORMAT` in `functions/src/foodList.ts` and `format` in `CommonFoodsUpdate.swift`.

## Foods people send

When someone has chosen to share, the app sends foods they type or scan to the `submitFoods` function, which puts them in `foodQueue`. `NIGHTLY.md` tells the nightly reviewer how to decide on them with `nightly.py`. Added foods are kept in `foodAdditions`, so publishing the whole list keeps them. Their ids start with `user-`.

## Files

- `picks.txt`: the foods shown first for common words.
- `usda.tsv`: USDA foods that fill gaps, mostly cooked meat and grains, with their values in `usda.json`.
- `drop.txt`: OpenNutrition entries left out because their numbers are wrong.

## License

`CommonFoods.tsv` contains information from [OpenNutrition](https://www.opennutrition.app), made available under the
Open Database License (`LICENSE-ODbL.txt`, `LICENSE-DbCL.txt`), and is shared under the same license. Every screen that shows the data, and any
App Store listing, must credit OpenNutrition with a link. USDA FoodData Central values are in the public domain.

## Verified servings

`verified.tsv` replaces complete serving profiles after matching the ID, food, brand, size, amount and unit. The metric quantity uses the catalog's existing unit (g or mL). Energy and nutrients are per serving, in the app's column order. A dash means unavailable. The original search ranking, IDs and aliases stay intact.

Sources checked December 26, 2026

- [USDA FoodData Central](https://fdc.nal.usda.gov/download-datasets/) — SR Legacy (April 2018) and Foundation Foods (April 2025) for the three onions. The last column gives the FDC ID. Scale per-100-g data by edible serving weight. Use vitamin A in mcg RAE and vitamin D in mcg. Plain foods without sweeteners have zero added sugars. Generic servings include whole strawberries, chopped broccoli, fresh parsley, and long-grain enriched white rice. Portion weights are typical estimates.
- [Chick-fil-A nutrition guide](https://www.chick-fil-a.com/nutrition-allergens) — US standard menu builds, including default accompaniments in reported totals. Use the size-specific row when available. The five-count nuggets use the kids' entrée serving.
- [In-N-Out nutrition guide](https://www.in-n-out.com/menu/nutrition-info) — standard burgers with onion and spread, and 15 fl oz shakes.

When updating a serving, verify the preparation and portion against its source before changing the entire row. Do not copy missing nutrients from a different recipe.

## Additional foods

These files extend the catalog without replacing OpenNutrition IDs. The build rejects duplicate IDs, duplicate menu sizes and incomplete macros.

- `usda_additions.tsv` uses [USDA SR Legacy](https://fdc.nal.usda.gov/fdc-datasets/FoodData_Central_sr_legacy_food_csv_2018-04.zip). Each row includes the FDC ID and original description for checking the preparation. The nutrient column follows `KEYS` in build.py. Calories and nutrients are per 100 g and scale to the edible weight of the specified serving. Defaults use 4 oz for meats and seafood, 2 oz for dry foods, and USDA cup weights or 100 g for vegetables and cooked grains. Raw weights are for logging ingredients.
- `restaurant_additions.tsv` uses the [Chick-fil-A US nutrition guide](https://www.chick-fil-a.com/nutrition-allergens) and [Arby's US nutrition guide, October 2026](https://assets.ctfassets.net/30q5w5l98nbx/42zLskOHOxnHbSVYO98X47/eb5b661b4d42295aaf804a8f6a150b13/Arbys_Nutritional_and_Allergen_OCT_2026.pdf). Values apply to the entire stated portion, including multi-piece orders. Weights are grams even for drinks. Sodium and cholesterol are in mg. Other nutrients are in grams. Some options are seasonal or available only at select locations.
