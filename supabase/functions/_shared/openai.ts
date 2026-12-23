// Embeddings for written interview answers. The model and size must match
// interview_answers.embedding (vector(1536)).
export async function embed(
  apiKey: string,
  input: string[],
  fetchFn: typeof fetch = fetch,
): Promise<number[][]> {
  const response = await fetchFn("https://api.openai.com/v1/embeddings", {
    method: "POST",
    headers: { authorization: `Bearer ${apiKey}`, "content-type": "application/json" },
    body: JSON.stringify({ model: "text-embedding-3-small", input }),
    signal: AbortSignal.timeout(20_000),
  });
  // The request holds members' own words, so log the status and nothing else.
  if (!response.ok) throw new Error(`embeddings request failed: ${response.status}`);
  const body: { data: { index: number; embedding: number[] }[] } = await response.json();
  const vectors = body.data.sort((a, b) => a.index - b.index).map((d) => d.embedding);
  if (vectors.length !== input.length || vectors.some((v) => v.length !== 1536)) {
    throw new Error("embeddings response has the wrong shape");
  }
  return vectors;
}
