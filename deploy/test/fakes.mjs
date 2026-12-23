// The vendor stand-ins (tools/fakes) in a test install's container. The
// end-to-end scripts give them the API address they use from the host to call
// back on (the Razorpay webhook), so that address is forwarded to the gateway.
import net from "node:net";

net
  .createServer((from) => {
    const to = net.connect(8000, "api-gw");
    from.pipe(to).pipe(from);
    from.on("error", () => to.destroy());
    to.on("error", () => from.destroy());
  })
  .listen(55421, "127.0.0.1");

await import("/fakes/server.mjs");
