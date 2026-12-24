import { assertEquals, assertNotEquals } from "@std/assert";
import { addressBlock, addressKey } from "./code_requests.ts";

Deno.test("an IPv4 address is itself, an IPv6 one is its /64", () => {
  assertEquals(addressBlock("203.0.113.9"), "203.0.113.9");
  for (
    const address of [
      "2001:db8:1:2::1",
      "2001:DB8:0001:0002:ffff:ffff:ffff:ffff",
      "2001:db8:1:2:0:0:0:9",
    ]
  ) {
    assertEquals(addressBlock(address), "2001:db8:1:2::/64", address);
  }
  assertEquals(addressBlock("2001:db8::1"), "2001:db8:0:0::/64");
  assertEquals(addressBlock("::1"), "0:0:0:0::/64");
  assertEquals(addressBlock("fe80::1%eth0"), "fe80:0:0:0::/64");
  // An IPv4 address written as IPv6 does not put all of IPv4 in one block.
  assertEquals(addressBlock("::ffff:203.0.113.9"), "203.0.113.9");
  assertEquals(addressBlock("::ffff:cb00:7109"), "203.0.113.9");
  assertEquals(addressBlock("not:an:address:::"), "not:an:address:::");
});

Deno.test("the whole of a /64 counts as one address", async () => {
  Deno.env.set("PHONE_HASH_SECRET", "a test secret");
  assertEquals(await addressKey("2001:db8:1:2::1"), await addressKey("2001:db8:1:2:9:9:9:9"));
  assertNotEquals(await addressKey("2001:db8:1:2::1"), await addressKey("2001:db8:1:3::1"));
});
