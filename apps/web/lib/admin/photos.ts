import { createClient } from "@/lib/supabase/server";

/** Short-lived links, signed with the reviewer's own token. */
export async function signedPhotoUrls(paths: string[]): Promise<Map<string, string>> {
  if (paths.length === 0) return new Map();
  const supabase = await createClient();
  const { data, error } = await supabase.storage.from("photos").createSignedUrls(paths, 600);
  if (error) throw new Error(`could not sign photo links: ${error.message}`);
  return new Map(data.flatMap((d) => (d.path && d.signedUrl ? [[d.path, d.signedUrl]] : [])));
}
