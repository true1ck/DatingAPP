import { assertEquals } from "@std/assert";
import { publicBase, rebase } from "./public_url.ts";

const headers = (values: Record<string, string>) => new Headers(values);

Deno.test("the configured address wins, without its trailing slash", () => {
  assertEquals(
    publicBase(headers({ "x-forwarded-host": "evil.example" }), "https://api.mila.example/"),
    "https://api.mila.example",
  );
});

Deno.test("a public host is always https, whatever the proxy says", () => {
  assertEquals(
    publicBase(headers({ "x-forwarded-host": "api.mila.example", "x-forwarded-proto": "http" })),
    "https://api.mila.example",
  );
});

Deno.test("a development address keeps its scheme and port", () => {
  assertEquals(
    publicBase(headers({
      "x-forwarded-host": "127.0.0.1",
      "x-forwarded-port": "54321",
      "x-forwarded-proto": "http",
    })),
    "http://127.0.0.1:54321",
  );
  assertEquals(publicBase(headers({ host: "192.168.1.4:8000" })), "http://192.168.1.4:8000");
});

Deno.test("an unreadable host gives no address", () => {
  assertEquals(publicBase(headers({ host: "a b" })), null);
  assertEquals(publicBase(headers({ "x-forwarded-host": "a.example/path" })), null);
});

Deno.test("a signed link keeps its path and token on the public address", () => {
  assertEquals(
    rebase("http://kong:8000/storage/v1/object/sign/photos/a.jpg?token=t", "https://api.example"),
    "https://api.example/storage/v1/object/sign/photos/a.jpg?token=t",
  );
});
