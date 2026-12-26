// One address for the whole trial: the member app under /app/, the website,
// and the API, with live updates. One address means one link to open, and in a
// Codespace one forwarded port that stays private to its owner.
import { createReadStream, existsSync, statSync } from "node:fs";
import { createServer, request as send } from "node:http";
import { connect } from "node:net";
import { extname, join, normalize } from "node:path";

const API_PATHS = /^\/(auth\/v1|rest\/v1|storage\/v1|functions\/v1|realtime\/v1|graphql\/v1)(\/|$)/;
const TYPES = {
  ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".mjs": "text/javascript",
  ".json": "application/json", ".wasm": "application/wasm", ".png": "image/png",
  ".jpg": "image/jpeg", ".svg": "image/svg+xml", ".ttf": "font/ttf", ".otf": "font/otf",
  ".ico": "image/x-icon", ".css": "text/css",
};

/**
 * @param {{port: number, apiPort: number, webPort: number, app: string,
 *   publicHost: string, https: boolean,
 *   pages: (url: URL) => Promise<{status?: number, headers?: object, body?: string} | null>}} options
 */
export function serve({ port, apiPort, webPort, app, publicHost, https, pages }) {
  const target = (request) => {
    const api = API_PATHS.test(request.url);
    const headers = { ...request.headers };
    if (api) {
      headers.host = `127.0.0.1:${apiPort}`;
    } else {
      // What the website reads, as the real install's proxy sets it.
      headers["x-forwarded-host"] = publicHost;
      headers["x-forwarded-proto"] = https ? "https" : "http";
      headers["x-mila-client-ip"] = "127.0.0.1";
    }
    return { host: "127.0.0.1", port: api ? apiPort : webPort, headers };
  };

  const appFile = (pathname, response) => {
    const path = normalize(decodeURIComponent(pathname.slice("/app".length)));
    let file = join(app, path);
    if (!file.startsWith(app) || !existsSync(file) || statSync(file).isDirectory()) {
      file = join(app, "index.html");
    }
    response.writeHead(200, {
      "content-type": TYPES[extname(file)] ?? "application/octet-stream",
      "cache-control": "no-cache",
    });
    createReadStream(file).pipe(response);
  };

  const server = createServer(async (request, response) => {
    try {
      const url = new URL(request.url, "http://trial");
      const page = await pages(url);
      if (page) {
        response.writeHead(page.status ?? 200, page.headers ?? { "content-type": TYPES[".html"] });
        return response.end(page.body ?? "");
      }
      if (url.pathname === "/app") {
        response.writeHead(302, { location: "/app/" });
        return response.end();
      }
      if (url.pathname.startsWith("/app/")) return appFile(url.pathname, response);
      const onward = send(
        { ...target(request), method: request.method, path: request.url },
        (answer) => {
          response.writeHead(answer.statusCode, answer.headers);
          answer.pipe(response);
        },
      );
      onward.on("error", () => {
        if (!response.headersSent) response.writeHead(502);
        response.end("Still starting. Try again in a moment.");
      });
      request.pipe(onward);
    } catch (error) {
      console.error(error.message);
      if (!response.headersSent) response.writeHead(500);
      response.end();
    }
  });

  // Live updates come over a WebSocket.
  server.on("upgrade", (request, socket, head) => {
    const { host, port: to, headers } = target(request);
    const upstream = connect(to, host, () => {
      const lines = Object.entries(headers).flatMap(([name, value]) =>
        [value].flat().map((v) => `${name}: ${v}`)
      );
      upstream.write(`${request.method} ${request.url} HTTP/1.1\r\n${lines.join("\r\n")}\r\n\r\n`);
      upstream.write(head);
      socket.pipe(upstream).pipe(socket);
    });
    upstream.on("error", () => socket.destroy());
    socket.on("error", () => upstream.destroy());
  });

  return new Promise((resolve, reject) => {
    server.on("error", reject);
    // This machine only. A Codespace forwards it to its owner.
    server.listen(port, "127.0.0.1", () => resolve(server));
  });
}
