# Common foods

Builds `Calorie Tracker/Canopy/CommonFoods.tsv`, the everyday, prepared and restaurant foods search shows without a connection.

1. Download and unzip the [OpenNutrition dataset](https://www.opennutrition.app/download) (made with 2025.1).
2. Run `python3 build.py <path to opennutrition_foods.tsv> usda.json "../../Calorie Tracker/Canopy/CommonFoods.tsv"`.

- `picks.txt`: the foods shown first for common words.
- `usda.tsv`: USDA foods that fill gaps, mostly cooked meat and grains, with their values in `usda.json`.
- `drop.txt`: OpenNutrition entries left out because their numbers are wrong.

## License

`CommonFoods.tsv` contains information from [OpenNutrition](https://www.opennutrition.app), made available under the
Open Database License (`LICENSE-ODbL.txt`, `LICENSE-DbCL.txt`), and is shared under the same license. Every screen that shows the data, and any
App Store listing, must credit OpenNutrition with a link. USDA FoodData Central values are in the public domain.
