// A share with the range the true rate may lie in (95%), for counts taken over documents. Medicines on one document
// share its handwriting, scan and prescriber, so ten errors on one page tell less than ten on ten pages. Nothing here
// is random: the same counts always give the same range.
const Z = 1.959964;

/** The 97.5% point of Student's t (Cornish-Fisher expansion): a wider range when there are few documents. */
function tValue(degrees) {
  const z = Z;
  return z + (z ** 3 + z) / (4 * degrees) + (5 * z ** 5 + 16 * z ** 3 + 3 * z) / (96 * degrees ** 2);
}

/**
 * clusters: one {count, of} per document. Returns count, of, share, documents (those with anything to count) and low
 * and high:
 * - Wilson's interval on the number of independent medicines the set is worth: the number counted divided by the
 *   design effect (how much more the documents differ from one another than chance would make them, at least 1).
 * - Nothing seen (0 of n): low 0 and high the largest rate that would still give no case 1 time in 20, counting each
 *   document once: 1 - 0.05^(1/documents), also given as largestStillPossible. All of n: the mirror image.
 * - The range is never narrower at an end than that: one case seen cannot give a lower ceiling than none.
 */
export function shareWithRange(clusters) {
  const used = clusters.filter((cluster) => cluster.of > 0);
  const documents = used.length;
  const of = used.reduce((sum, cluster) => sum + cluster.of, 0);
  const count = used.reduce((sum, cluster) => sum + cluster.count, 0);
  if (of === 0) return { count: 0, of: 0, share: null, low: null, high: null, documents: 0 };
  const share = count / of;
  const base = { count, of, share };
  if (documents === 1) return { ...base, low: 0, high: 1, documents, ...(count === 0 ? { largestStillPossible: 1 } : {}) };
  const unseen = 1 - 0.05 ** (1 / documents);
  if (count === 0) return { ...base, low: 0, high: unseen, documents, largestStillPossible: unseen };
  if (count === of) return { ...base, low: 1 - unseen, high: 1, documents };
  const between = used.reduce((sum, cluster) => sum + (cluster.count - share * cluster.of) ** 2, 0)
    * (documents / (documents - 1)) / of ** 2;
  const designEffect = Math.max(1, between / (share * (1 - share) / of));
  const n = of / designEffect;
  const t = tValue(documents - 1);
  const centre = (share + t * t / (2 * n)) / (1 + t * t / n);
  const half = (t / (1 + t * t / n)) * Math.sqrt(share * (1 - share) / n + t * t / (4 * n * n));
  return { ...base, low: Math.min(Math.max(0, centre - half), 1 - unseen), high: Math.max(Math.min(1, centre + half), unseen),
    documents };
}
