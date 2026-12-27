import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { gunzipSync, gzipSync } from "node:zlib";
import { answerFoodList, foodListChanges, foodListMessage, readFoodList } from "../lib/foodList.js";

const saved = (text) => {
  const path = join(mkdtempSync(join(tmpdir(), "food-list-")), "foods.tsv.gz");
  writeFileSync(path, gzipSync(text));
  return path;
};
const list = readFoodList(saved("#v 2026122602\n# Credit\nid\tBroccoli\n"));

test("an older app gets the whole list", () => {
  const zipped = answerFoodList(list, { version: "2026122601", format: "2" }, true);
  assert.equal(zipped.status, 200);
  assert.equal(zipped.headers["Content-Encoding"], "gzip");
  assert.equal(zipped.headers["X-Food-List-Version"], "2026122602");
  const plain = answerFoodList(list, { format: "2" }, false);
  assert.equal(plain.headers["Content-Encoding"], undefined);
  assert.match(plain.body.toString(), /Broccoli/);
});

test("nothing is sent to an app that is up to date or can't read the list", () => {
  assert.equal(answerFoodList(list, { version: "2026122602", format: "2" }, true).status, 204);
  assert.equal(answerFoodList(list, { version: "2027010101", format: "2" }, true).status, 204);
  assert.equal(answerFoodList(list, { version: "0", format: "1" }, true).status, 204);
  assert.equal(answerFoodList(list, { version: "x", format: "2" }, true).status, 400);
  assert.equal(answerFoodList(list, {}, true).status, 400);
});

test("a list without a version isn't used", () => {
  assert.throws(() => readFoodList(saved("# Credit\n")));
});

/** The same steps as `FoodListChanges.apply` in the app. */
const applied = (from, changes) => {
  const old = from.split("\n");
  return changes.split("\n").flatMap((line) => {
    if (line.startsWith("+")) return [line.slice(1)];
    const [start, count] = line.slice(1).split(" ").map(Number);
    return old.slice(start, start + count);
  }).join("\n");
};

test("changes rebuild the new list exactly", () => {
  const old = "#v 1\n# Credit\na\tApple\nb\tBread\nc\tCorn\nc\tCorn\nd\tDates\n";
  for (const next of [
    "#v 2\n# Credit\na\tApple\nb\tBread, white\nc\tCorn\nc\tCorn\nd\tDates\ne\tEgg\n",
    "#v 2\n# Credit\nd\tDates\na\tApple\nc\tCorn\n",
    "#v 2\n# Credit\n=1 2\n+plus\n\nCrème brûlée",
    old,
  ]) assert.equal(applied(old, foodListChanges(old, next)), next);
  assert.equal(foodListChanges(old, old.replace("#v 1", "#v 2")), "+#v 2\n=1 7");
});

test("an app that asks for changes gets only those", () => {
  const changes = gzipSync("+#v 2026122602\n=1 2");
  const zipped = answerFoodList(list, { version: "2026122601", format: "2" }, true, changes);
  assert.equal(zipped.headers["X-Food-List-Changes-From"], "2026122601");
  assert.equal(zipped.headers["X-Food-List-SHA256"], list.sha256);
  assert.equal(gunzipSync(zipped.body).toString(), "+#v 2026122602\n=1 2");
  assert.equal(answerFoodList(list, { version: "2026122601", format: "2" }, false, changes).body.toString(), "+#v 2026122602\n=1 2");
  assert.equal(answerFoodList(list, { version: "2026122602", format: "2" }, true, changes).status, 204);
});

test("the push is silent and names the version", () => {
  const message = foodListMessage(2026122801, 0);
  assert.equal(message.topic, "food-list-2");
  assert.deepEqual(message.data, { foodList: "2026122801" });
  assert.equal(message.apns.headers["apns-push-type"], "background");
  assert.equal(message.apns.headers["apns-priority"], "5");
  assert.equal(message.notification, undefined);
});
