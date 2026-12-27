import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { gzipSync } from "node:zlib";
import { answerFoodList, readFoodList } from "../lib/foodList.js";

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
