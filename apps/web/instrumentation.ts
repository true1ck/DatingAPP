import type { Instrumentation } from "next";
import { reported, sendReport } from "./lib/report.ts";

/** Errors thrown while the server renders a page, answers a route or runs an action. */
export const onRequestError: Instrumentation.onRequestError = async (error, _request, context) => {
  // The route's file path ("/s/[token]"), never the address asked for.
  await sendReport(reported(error), { service: "web", function: context.routePath });
};
