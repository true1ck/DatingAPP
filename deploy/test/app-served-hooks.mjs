// Hands the app's checks app-served-support.mjs in place of their support module.
const theirs = "/scripts/e2e/app/support.mjs";
const ours = new URL("./app-served-support.mjs", import.meta.url).href;

export async function resolve(specifier, context, nextResolve) {
  const found = await nextResolve(specifier, context);
  return found.url.endsWith(theirs) && context.parentURL !== ours ? { ...found, url: ours } : found;
}
