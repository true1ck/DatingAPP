// Words for the page a member's trusted contact opens (docs/api.md, section 7).

export type SharedDate = {
  first_name: string;
  venue_name: string;
  venue_address: string;
  starts_at: string;
  duration_min: number;
  checkin: string;
  expires_at: string;
};

/** A share token is 24 URL-safe characters; anything else isn't worth a query. */
export function isShareToken(value: string): boolean {
  return /^[A-Za-z0-9_-]{16,64}$/.test(value);
}

export type CheckinWords = {
  headline: string;
  text: string;
  /** Whether to put the advice for a worried friend first. */
  worry: boolean;
};

export function checkinWords(state: string, name: string): CheckinWords {
  switch (state) {
    case "not_due":
      return {
        headline: "Not time to check in yet",
        text: `We ask ${name} to check in about 45 minutes after the date starts.`,
        worry: false,
      };
    case "waiting":
      return {
        headline: "No check-in yet",
        text: `We've asked ${name} to check in and haven't heard back. That is often just a phone in a bag.`,
        worry: true,
      };
    case "all_good":
      return { headline: "All good", text: `${name} checked in and said all is well.`, worry: false };
    case "left":
      return {
        headline: "Left, and fine",
        text: `${name} said they've left and are fine.`,
        worry: false,
      };
    case "following_up":
      return {
        headline: "We're following up",
        text: `Our team is trying to reach ${name}. You can call them too.`,
        worry: true,
      };
    default:
      return {
        headline: "No news",
        text: `We have nothing new about ${name}'s check-in.`,
        worry: true,
      };
  }
}
