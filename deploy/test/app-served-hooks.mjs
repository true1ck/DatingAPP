// Hands the app's checks app-served-support.mjs and app-served-driver.mjs in place
// of the two modules they share.
const swaps = ["support", "driver"].map((name) => ({
  theirs: `/scripts/e2e/app/${name}.mjs`,
  ours: new URL(`./app-served-${name}.mjs`, import.meta.url).href,
}));

export async function resolve(specifier, context, nextResolve) {
  const found = await nextResolve(specifier, context);
  const swap = swaps.find(({ theirs }) => found.url.endsWith(theirs));
  return swap && context.parentURL !== swap.ours ? { ...found, url: swap.ours } : found;
}
