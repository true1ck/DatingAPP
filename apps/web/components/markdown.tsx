import { marked } from "marked";

/**
 * A text from packages/copy. Only our own files come through here; values put
 * into them have markup removed first (lib/legal.ts).
 */
export function Markdown({ source }: { source: string }) {
  const html = marked.parse(source, { async: false });
  return <div className="prose" dangerouslySetInnerHTML={{ __html: html }} />;
}
