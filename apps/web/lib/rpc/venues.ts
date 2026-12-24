/** Shapes of the café RPCs (docs/api.md, section 11, "Cafés"). */

export type AdminVenue = {
  id: string;
  name: string;
  address: string;
  /** The area's name. */
  area: string;
  area_id: string;
  city_code: string;
  lat: number | null;
  lng: number | null;
  first_date_menu: string | null;
  photo_path: string | null;
  partner_id: string | null;
  partner_name: string | null;
  /** Who booking mail goes to; the partner's addresses when there is none. */
  contact_name: string | null;
  contact_email: string | null;
  contact_phone: string | null;
  can_be_told: boolean;
  is_active: boolean;
  is_test: boolean;
  created_at: string;
  /** Places still free in the next seven days. */
  free_slots_7d: number;
};

export type AdminSlot = {
  id: string;
  starts_at: string;
  duration_min: number;
  capacity: number;
  booked: number;
  cancelled_at: string | null;
};

/** What `admin_venue_slots_bulk` answers. The total is null for a test café. */
export type SlotsAdded = {
  created: number;
  skipped: number;
  free_next_7_days: number | null;
};
