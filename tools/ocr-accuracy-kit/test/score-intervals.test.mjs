// The ranges given with each share: medicines on one document are not independent.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { shareWithRange } from '../lib/intervals.mjs';

const clusters = (list) => list.map(([count, of]) => ({ count, of }));
const repeat = (n, pair) => Array.from({ length: n }, () => pair);

test('count, denominator, share and range; the same input always gives the same range', () => {
  const input = clusters([...repeat(90, [0, 1]), ...repeat(10, [1, 1])]);
  const result = shareWithRange(input);
  assert.deepEqual([result.count, result.of, result.share, result.documents], [10, 100, 0.1, 100]);
  assert.ok(result.low > 0.04 && result.low < 0.07 && result.high > 0.16 && result.high < 0.19, JSON.stringify(result));
  assert.deepEqual(shareWithRange(input), result);
});

test('errors bunched on a few documents give a wider range than the same errors spread out', () => {
  const spread = shareWithRange(clusters([...repeat(20, [1, 5]), ...repeat(20, [0, 5])]));
  const bunched = shareWithRange(clusters([...repeat(4, [5, 5]), ...repeat(36, [0, 5])]));
  assert.equal(spread.share, bunched.share);
  assert.ok(bunched.high - bunched.low > 1.5 * (spread.high - spread.low));
});

test('none seen: the largest rate still possible, from the number of documents, not of medicines', () => {
  const none = shareWithRange(clusters(repeat(100, [0, 5])));
  assert.equal(none.low, 0);
  assert.ok(Math.abs(none.high - (1 - 0.05 ** (1 / 100))) < 1e-9, 'about 3 in 100 documents');
  assert.equal(none.largestStillPossible, none.high);
  const one = shareWithRange(clusters([[1, 5], ...repeat(99, [0, 5])]));
  assert.ok(one.high >= none.high, 'seeing one error never gives a lower ceiling than seeing none');
  assert.equal(one.largestStillPossible, undefined);
  const all = shareWithRange(clusters(repeat(100, [5, 5])));
  assert.equal(all.high, 1);
  assert.ok(Math.abs(all.low - 0.05 ** (1 / 100)) < 1e-9);
});

test('documents with nothing to count do not add certainty; one document alone says nothing about others', () => {
  const none = shareWithRange(clusters([...repeat(10, [0, 5]), ...repeat(500, [0, 0])]));
  assert.equal(none.documents, 10);
  assert.ok(none.high > 0.25);
  const single = shareWithRange(clusters([[3, 9]]));
  assert.deepEqual([single.low, single.high], [0, 1]);
  assert.deepEqual(shareWithRange([]), { count: 0, of: 0, share: null, low: null, high: null, documents: 0 });
});
