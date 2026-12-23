// Erases accounts whose 30 days are up. Files go first, then the database in one
// transaction, so a run that fails halfway is finished by a later one.

export interface EraseDeps {
  /** Account ids now due; each is handed out once an hour at most. */
  claim(): Promise<string[]>;
  removeFiles(userId: string): Promise<void>;
  erase(userId: string): Promise<void>;
}

export async function eraseDue(deps: EraseDeps): Promise<{ erased: number; failed: number }> {
  let erased = 0;
  let failed = 0;
  for (let batch = 0; batch < 20; batch++) {
    const due = await deps.claim();
    if (due.length === 0) break;
    for (const userId of due) {
      try {
        await deps.removeFiles(userId);
        await deps.erase(userId);
        erased++;
      } catch (error) {
        console.error("erase_failed", error instanceof Error ? error.message : "unknown");
        failed++;
      }
    }
  }
  return { erased, failed };
}
