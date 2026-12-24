import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import { visitorHeaders } from "@/lib/client-ip";
import { contentSecurityPolicy } from "@/lib/csp";
import { onMilaHost, sessionCookieOptions, siteUrl, supabaseEnv } from "@/lib/env";
import { isProtectedPath, isStaffAction, usesSession } from "@/lib/paths";

// Gives every page its script policy, and keeps the session fresh where one is
// used. Deciding what someone may see is done in the pages and actions.
export async function proxy(request: NextRequest) {
  const { pathname } = request.nextUrl;
  const { url, publicUrl, key } = supabaseEnv();
  const nonce = Buffer.from(crypto.randomUUID()).toString("base64");
  const csp = contentSecurityPolicy({
    nonce,
    apiOrigin: new URL(publicUrl).origin,
    secure: siteUrl().startsWith("https://"),
    dev: process.env.NODE_ENV === "development",
  });

  // Next reads the nonce for its own scripts from these request headers.
  const forward = () => {
    const headers = new Headers(request.headers);
    headers.set("x-nonce", nonce);
    headers.set("content-security-policy", csp);
    return NextResponse.next({ request: { headers } });
  };
  let response = forward();

  if (usesSession(pathname)) {
    const supabase = createServerClient(url, key, {
      cookieOptions: sessionCookieOptions(),
      global: { headers: visitorHeaders(request.headers, onMilaHost()) },
      cookies: {
        getAll: () => request.cookies.getAll(),
        setAll: (toSet) => {
          for (const { name, value } of toSet) request.cookies.set(name, value);
          response = forward();
          for (const { name, value, options } of toSet) response.cookies.set(name, value, options);
        },
      },
    });

    // Verifies the token and refreshes it if it has expired.
    const { data } = await supabase.auth.getClaims();

    const staffAction = isStaffAction(pathname, request.method, request.headers);
    if (!data && isProtectedPath(pathname) && !staffAction) {
      const redirect = NextResponse.redirect(new URL("/login", request.url));
      for (const cookie of response.cookies.getAll()) redirect.cookies.set(cookie);
      response = redirect;
    }
    response.headers.set("Cache-Control", "private, no-store");
    response.headers.set("X-Robots-Tag", "noindex");
  }

  // A shared date: kept nowhere, listed nowhere, and its address sent nowhere.
  if (pathname.startsWith("/s/")) {
    response.headers.set("Cache-Control", "no-store");
    response.headers.set("X-Robots-Tag", "noindex, nofollow");
    response.headers.set("Referrer-Policy", "no-referrer");
  }

  response.headers.set("Content-Security-Policy", csp);
  return response;
}

export const config = {
  matcher: ["/((?!_next/static|_next/image|favicon.ico).*)"],
};
