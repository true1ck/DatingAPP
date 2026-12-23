// Every verification result, from whichever provider, goes through one SQL
// function.
import type { SupabaseClient } from "@supabase/supabase-js";
import { fromPostgres } from "./db.ts";
import type { VerificationResult } from "./verification.ts";

export interface Applied {
  outcome: "passed" | "failed" | "underage" | "duplicate" | "unknown";
  user_id?: string;
  verification_id?: string;
}

export async function applyResult(db: SupabaseClient, r: VerificationResult): Promise<Applied> {
  const { data, error } = await db.rpc("apply_verification_result", {
    p_provider_ref: r.ref,
    p_passed: r.passed,
    p_liveness: r.liveness,
    p_face_score: r.faceScore,
    p_name_match: r.nameMatch,
    p_dob: r.dob,
    p_doc_last4: r.docLast4,
    p_legal_name: r.legalName,
    p_gender: r.gender,
    p_failure_reason: r.failureReason,
  });
  if (error) throw fromPostgres(error);
  return data as Applied;
}
