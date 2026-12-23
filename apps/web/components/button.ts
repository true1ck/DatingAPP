// Quiet bordered buttons with one black primary per view. 44px tall on small
// screens, 36px beside the sidebar.
const base =
  "inline-flex min-h-11 cursor-pointer items-center justify-center gap-2 rounded-chip border px-3.5 py-1.5 text-center text-[13.5px] font-medium side:min-h-9 disabled:cursor-default disabled:opacity-50";

export const button = {
  quiet: `${base} border-chip-line bg-paper text-ink hover:bg-soft`,
  primary: `${base} border-ink bg-ink text-paper hover:opacity-85`,
  danger: `${base} border-danger bg-paper text-danger hover:bg-soft`,
} as const;

export const textLink = "underline underline-offset-4";

export const input =
  "block w-full min-h-11 rounded-chip border border-field-line bg-paper px-3 py-2 text-base aria-invalid:border-danger side:min-h-9 side:text-[15px]";
