import { assertEquals, assertRejects } from "@std/assert";
import { embed } from "./openai.ts";

const vector = (n: number) => Array(1536).fill(n);

Deno.test("returns vectors in the order asked", async () => {
  const reply: typeof fetch = () =>
    Promise.resolve(Response.json({
      data: [{ index: 1, embedding: vector(2) }, { index: 0, embedding: vector(1) }],
    }));
  const [first, second] = await embed("k", ["a", "b"], reply);
  assertEquals([first[0], second[0]], [1, 2]);
});

Deno.test("fails loudly on an error or a short vector", async () => {
  const refused: typeof fetch = () => Promise.resolve(new Response("no", { status: 429 }));
  await assertRejects(() => embed("k", ["a"], refused), Error, "429");
  const short: typeof fetch = () =>
    Promise.resolve(Response.json({ data: [{ index: 0, embedding: [1] }] }));
  await assertRejects(() => embed("k", ["a"], short), Error, "shape");
});
