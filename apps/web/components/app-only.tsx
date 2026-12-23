import { AppLinkButtons } from "./app-link";

/**
 * For a link into someone's own account. The page says nothing about what the
 * address points at.
 */
export function AppOnly({ title, text, path }: { title: string; text: string; path: string }) {
  return (
    <div className="max-w-xl space-y-6">
      <h1 className="font-serif text-[40px] leading-none wide:text-[52px]">{title}</h1>
      <p>{text}</p>
      <AppLinkButtons path={path} />
    </div>
  );
}
