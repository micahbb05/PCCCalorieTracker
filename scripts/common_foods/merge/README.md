# Merged food list

Builds the app's food list from `../base.tsv` (OpenNutrition) and USDA's downloads. `../publish.sh` runs it.

    python3 build.py <folder> <output.tsv> [<report.txt>]

`<folder>` holds the unzipped downloads:

- `on/`: OpenNutrition 2025.1
- `sr/`: USDA SR Legacy, 2018-04
- `fndds/`: USDA FNDDS 2021-2023, 2024-10-31
- `found/`: USDA Foundation Foods, 2026-04-30 (the 2026-10-29 download is missing `food.csv` and `food_nutrient.csv`)

## Hand-made lists

- `fixes.txt`: OpenNutrition foods whose values were clearly wrong, and the USDA food that replaces them
- `adds.txt`: USDA foods to add, with the name to show and other names. Ones already listed aren't added twice.
- `brands.txt`: popular packaged foods to add
- `rename.txt`: clearer names

## Columns

The first 14 are the same as in `../base.tsv`. The rest say how else a food can be measured:

15. What a plain number counts: `banana` for "2 bananas"
16. What each unit weighs, as `name=amount|name=amount`, in g, or ml for drinks. `g=` is how many ml one gram takes up.
17. Check: `checked` (already verified by hand in `../verified.tsv` or `../restaurant_additions.tsv`), `usda` (USDA's values), `agrees` (OpenNutrition's, within 12% of USDA's calories), `label` (package label), `bad weight` (a restaurant item listed as lighter than its own protein, carbs and fat, so it can't be weighed), or empty (not checked)

Meat and fish are shown in oz, other foods in g (never cups), drinks in fl oz, and a few liquids with no known weight in tbsp or tsp. Restaurant items stay at 1 item.

## License

OpenNutrition is under the ODbL, so a published list made from it has to be offered under the same license, with credit. USDA data is public domain.
