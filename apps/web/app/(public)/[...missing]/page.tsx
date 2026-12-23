import { notFound } from "next/navigation";

// With a layout per area there is no shared root, so unknown addresses come
// here to get the public "not found" page.
export default function Missing() {
  notFound();
}
