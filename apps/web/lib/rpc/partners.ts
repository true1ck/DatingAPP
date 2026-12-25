/** Shapes of the partner and event RPCs (docs/api.md, sections 10 and 11). */

export type EventStatus = "draft" | "waiting_approval" | "live" | "past" | "cancelled";

export type PartnerEvent = {
  event_id: string;
  title: string;
  description: string | null;
  image_path: string | null;
  starts_at: string;
  ends_at: string;
  venue_id: string | null;
  venue_name: string | null;
  /** The café isn't taking events that day: no new names. */
  venue_shut?: boolean;
  capacity: number;
  age_min: number | null;
  age_max: number | null;
  target_women_share: number | null;
  price_paise: number;
  status: EventStatus;
  review_note: string | null;
  /** A live event only: what is waiting for approval, or being written. */
  change: EventChange | null;
  counts: {
    going: number;
    waitlisted: number;
    checked_in: number;
    /** Null below five going. */
    women: number | null;
    men: number | null;
    nonbinary: number | null;
  };
  /** Null until picks close; `mutual` is null when fewer than five checked in. */
  picks: { made: number; mutual: number | null } | null;
};

export type EventChange = {
  status: "draft" | "waiting_approval";
  title: string;
  description: string | null;
  image_path: string | null;
  starts_at: string;
  ends_at: string;
  venue_id: string | null;
  venue_name: string | null;
  capacity: number;
  age_min: number | null;
  age_max: number | null;
  target_women_share: number | null;
  price_paise: number;
};

export type Guest = {
  /** Means nothing anywhere else. */
  guest_ref: string;
  first_name: string;
  initial: string | null;
  verified: boolean;
  status: "going" | "waitlisted";
  checked_in_at: string | null;
};

export type CheckedIn = {
  first_name: string;
  initial: string | null;
  checked_in_at: string;
  already: boolean;
};

export type Figures = {
  members_brought: number;
  verified: number;
  passes: number;
  share_paise: number;
};

export type PartnerKind = "event_host" | "run_club" | "matchmaker" | "cafe" | "community";

export type Dashboard = {
  partner: {
    id: string;
    name: string;
    kind: PartnerKind;
    city_code: string;
    share_bps: number;
    share_months: number;
    /** All four checks done. */
    vetted: boolean;
    on_hold: boolean;
    /** False: members can't see this host's events. */
    events_visible: boolean;
  };
  month: Figures;
  all_time: Figures;
  /** `url` is null until the site's address is set. */
  referral: { code: string; url: string | null } | null;
  upcoming: PartnerEvent[];
};

export type PartnerCode = {
  code: string;
  event_id: string | null;
  uses: number;
  max_uses: number | null;
  is_active: boolean;
  url: string | null;
  /** The host's own name for it. */
  label?: string;
  /** Switched off by the host, who can switch it on again. */
  can_switch_on?: boolean;
};

export type LedgerLine = {
  id: string;
  at: string;
  kind: "share" | "reversal";
  amount_paise: number;
};

export type Ledger = {
  /** `month` is its first day, "2026-12-01". */
  months: { month: string; total_paise: number }[];
  lines: LedgerLine[];
};

export type Vetting = {
  video_call: boolean;
  two_references: boolean;
  venue_permission: boolean;
  code_of_conduct: boolean;
  note: string | null;
  by: string;
  at: string;
};

export type AdminPartner = {
  id: string;
  name: string;
  kind: PartnerKind;
  city_code: string;
  contact_email: string;
  share_bps: number;
  share_months: number;
  is_active: boolean;
  vetted_at: string | null;
  vetting: Vetting | null;
  live: boolean;
  /** Hidden from members by an open report from one of their events. */
  held: boolean;
  created_at: string;
  users: number;
  events: number;
  /** Their cafés, with the first dates booked and other hosts' events at each. */
  cafes: {
    id: string;
    name: string;
    is_active: boolean;
    booked_dates: number;
    other_events?: { title: string; host: string; starts_at: string }[];
  }[];
};

export type PartnerUser = {
  user_id: string;
  email: string;
  added_at: string;
  last_sign_in_at: string | null;
};

export type WaitingEvent = {
  event_id: string;
  title: string;
  description: string | null;
  image_url: string | null;
  partner: { id: string; name: string; kind: PartnerKind; live: boolean; vetted: boolean };
  city_code: string;
  venue: { id: string; name: string; area: string; address: string } | null;
  /** Set when the place is run by a partner other than the host. */
  place?: { partner: string; can_be_told: boolean } | null;
  starts_at: string;
  ends_at: string;
  capacity: number;
  age_min: number | null;
  age_max: number | null;
  target_women_share: number | null;
  price_paise: number;
  is_test: boolean;
  submitted_at: string;
  /** The café isn't taking events on the day it would be on. */
  venue_shut?: boolean;
  /** So approving waits for the café's yes. */
  approve_held?: boolean;
  /** First-date times on offer at the café while it runs. */
  first_dates?: { starts_at: string; booked: number; capacity: number }[];
  /** A change to an event members already see; the values are the proposed ones. */
  change_of_live: boolean;
  /** Which of them differ from the live event. */
  changed: string[] | null;
};

/** An approved event that isn't over yet (`admin_events`). */
export type LiveEvent = {
  event_id: string;
  title: string;
  city_code: string;
  host: { id: string; name: string };
  venue_name: string;
  starts_at: string;
  ends_at: string;
  capacity: number;
  going: number;
  waitlisted: number;
  change_waiting: boolean;
  /** The café isn't taking events that day. */
  venue_shut?: boolean;
  is_test: boolean;
};
