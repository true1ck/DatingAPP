import { notFound } from "next/navigation";

// A mistyped portal address keeps the portal's menu and help.
export default function Missing() {
  notFound();
}
