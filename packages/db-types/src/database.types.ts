
export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[]

export type Database = {
  
  "public": {
          Tables: {
            "access_changes": {
                  Row: {
                    "action": string,"attempts": number,"claimed_at": string | null,"created_at": string,"done_at": string | null,"error": string | null,"id": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "action": string,"attempts"?: number,"claimed_at"?: string | null,"created_at"?: string,"done_at"?: string | null,"error"?: string | null,"id"?: string,"user_id": string
                  }
                  Update: {
                    "action"?: string,"attempts"?: number,"claimed_at"?: string | null,"created_at"?: string,"done_at"?: string | null,"error"?: string | null,"id"?: string,"user_id"?: string
                  }
                  Relationships: [
                    
                  ]
                },"app_config": {
                  Row: {
                    "description": string,"is_public": boolean,"key": string,"updated_at": string,"value": NonNullable<Json>
                  }
                  ComputedFields: never
                  Insert: {
                    "description"?: string,"is_public"?: boolean,"key": string,"updated_at"?: string,"value": NonNullable<Json>
                  }
                  Update: {
                    "description"?: string,"is_public"?: boolean,"key"?: string,"updated_at"?: string,"value"?: NonNullable<Json>
                  }
                  Relationships: [
                    
                  ]
                },"area_travel_minutes": {
                  Row: {
                    "from_area": string,"minutes": number,"refreshed_at": string,"source": string,"to_area": string
                  }
                  ComputedFields: never
                  Insert: {
                    "from_area": string,"minutes": number,"refreshed_at"?: string,"source"?: string,"to_area": string
                  }
                  Update: {
                    "from_area"?: string,"minutes"?: number,"refreshed_at"?: string,"source"?: string,"to_area"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "area_travel_minutes_from_area_fkey"
      columns: ["from_area"]
isOneToOne: false
      referencedRelation: "areas"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "area_travel_minutes_to_area_fkey"
      columns: ["to_area"]
isOneToOne: false
      referencedRelation: "areas"
      referencedColumns: ["id"]
    }
                  ]
                },"areas": {
                  Row: {
                    "centroid": unknown,"city_code": string,"id": string,"name": string
                  }
                  ComputedFields: never
                  Insert: {
                    "centroid": unknown,"city_code": string,"id"?: string,"name": string
                  }
                  Update: {
                    "centroid"?: unknown,"city_code"?: string,"id"?: string,"name"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "areas_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    }
                  ]
                },"audit_log": {
                  Row: {
                    "action": string,"actor_id": string | null,"actor_kind": string,"created_at": string,"id": number,"meta": Json | null,"target_id": string | null,"target_type": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "action": string,"actor_id"?: string | null,"actor_kind": string,"created_at"?: string,"id"?: never,"meta"?: Json | null,"target_id"?: string | null,"target_type"?: string | null
                  }
                  Update: {
                    "action"?: string,"actor_id"?: string | null,"actor_kind"?: string,"created_at"?: string,"id"?: never,"meta"?: Json | null,"target_id"?: string | null,"target_type"?: string | null
                  }
                  Relationships: [
                    
                  ]
                },"banned_faces": {
                  Row: {
                    "banned_at": string,"banned_user_id": string,"birth_year": number | null,"city_code": string | null,"claimed_at": string | null,"face_id": string | null,"gender": Database["public"]['Enums']["gender"] | null,"id": string,"image_path": string | null,"removed_at": string | null,"tries": number
                  }
                  ComputedFields: never
                  Insert: {
                    "banned_at"?: string,"banned_user_id": string,"birth_year"?: number | null,"city_code"?: string | null,"claimed_at"?: string | null,"face_id"?: string | null,"gender"?: Database["public"]['Enums']["gender"] | null,"id"?: string,"image_path"?: string | null,"removed_at"?: string | null,"tries"?: number
                  }
                  Update: {
                    "banned_at"?: string,"banned_user_id"?: string,"birth_year"?: number | null,"city_code"?: string | null,"claimed_at"?: string | null,"face_id"?: string | null,"gender"?: Database["public"]['Enums']["gender"] | null,"id"?: string,"image_path"?: string | null,"removed_at"?: string | null,"tries"?: number
                  }
                  Relationships: [
                    
                  ]
                },"blocked_phones": {
                  Row: {
                    "created_at": string,"expires_at": string,"phone_hash": string,"reason": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"expires_at": string,"phone_hash": string,"reason": string
                  }
                  Update: {
                    "created_at"?: string,"expires_at"?: string,"phone_hash"?: string,"reason"?: string
                  }
                  Relationships: [
                    
                  ]
                },"blocks": {
                  Row: {
                    "blocked_id": string,"blocker_id": string,"created_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "blocked_id": string,"blocker_id": string,"created_at"?: string
                  }
                  Update: {
                    "blocked_id"?: string,"blocker_id"?: string,"created_at"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "blocks_blocked_id_fkey"
      columns: ["blocked_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "blocks_blocked_id_fkey"
      columns: ["blocked_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "blocks_blocked_id_fkey"
      columns: ["blocked_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "blocks_blocker_id_fkey"
      columns: ["blocker_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "blocks_blocker_id_fkey"
      columns: ["blocker_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "blocks_blocker_id_fkey"
      columns: ["blocker_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"breach_notices": {
                  Row: {
                    "audience_key": string,"created_at": string,"created_by": string | null,"emails": number,"everyone": boolean,"id": string,"members": number,"message": string,"subject": string,"texts": number
                  }
                  ComputedFields: never
                  Insert: {
                    "audience_key": string,"created_at"?: string,"created_by"?: string | null,"emails": number,"everyone": boolean,"id"?: string,"members": number,"message": string,"subject": string,"texts": number
                  }
                  Update: {
                    "audience_key"?: string,"created_at"?: string,"created_by"?: string | null,"emails"?: number,"everyone"?: boolean,"id"?: string,"members"?: number,"message"?: string,"subject"?: string,"texts"?: number
                  }
                  Relationships: [
                    
                  ]
                },"cafe_attendance": {
                  Row: {
                    "came": boolean,"date_id": string,"marked_at": string,"marked_by": string | null,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "came": boolean,"date_id": string,"marked_at"?: string,"marked_by"?: string | null,"user_id": string
                  }
                  Update: {
                    "came"?: boolean,"date_id"?: string,"marked_at"?: string,"marked_by"?: string | null,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "cafe_attendance_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "dates"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "cafe_attendance_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "kpi_intros"
      referencedColumns: ["date_id"]
    },{
      foreignKeyName: "cafe_attendance_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "cafe_attendance_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "cafe_attendance_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"cafe_closed_days": {
                  Row: {
                    "day": string,"partner_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "day": string,"partner_id": string
                  }
                  Update: {
                    "day"?: string,"partner_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "cafe_closed_days_partner_id_fkey"
      columns: ["partner_id"]
isOneToOne: false
      referencedRelation: "partners"
      referencedColumns: ["id"]
    }
                  ]
                },"chat_rules": {
                  Row: {
                    "first_day_only": boolean,"flag": string,"id": number,"is_active": boolean,"pattern": string,"risk": string
                  }
                  ComputedFields: never
                  Insert: {
                    "first_day_only"?: boolean,"flag": string,"id"?: never,"is_active"?: boolean,"pattern": string,"risk": string
                  }
                  Update: {
                    "first_day_only"?: boolean,"flag"?: string,"id"?: never,"is_active"?: boolean,"pattern"?: string,"risk"?: string
                  }
                  Relationships: [
                    
                  ]
                },"chat_screens": {
                  Row: {
                    "attempts": number,"claimed_at": string | null,"message_id": string,"queued_at": string,"screened_at": string | null,"verdict": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "attempts"?: number,"claimed_at"?: string | null,"message_id": string,"queued_at"?: string,"screened_at"?: string | null,"verdict"?: string | null
                  }
                  Update: {
                    "attempts"?: number,"claimed_at"?: string | null,"message_id"?: string,"queued_at"?: string,"screened_at"?: string | null,"verdict"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "chat_screens_message_id_fkey"
      columns: ["message_id"]
isOneToOne: true
      referencedRelation: "messages"
      referencedColumns: ["id"]
    }
                  ]
                },"checked_photos": {
                  Row: {
                    "checked_at": string,"photo_ids": (string)[],"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "checked_at"?: string,"photo_ids": (string)[],"user_id": string
                  }
                  Update: {
                    "checked_at"?: string,"photo_ids"?: (string)[],"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "checked_photos_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "checked_photos_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "checked_photos_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"cities": {
                  Row: {
                    "code": string,"created_at": string,"is_open": boolean,"max_male_share": number,"name": string,"require_pair_review": boolean,"timezone": string,"weekly_matching_open": boolean,"weekly_matching_since": string | null,"admin_city_json": Json | null
                  }
                  ComputedFields: "admin_city_json"
                  Insert: {
                    "code": string,"created_at"?: string,"is_open"?: boolean,"max_male_share"?: number,"name": string,"require_pair_review"?: boolean,"timezone"?: string,"weekly_matching_open"?: boolean,"weekly_matching_since"?: string | null
                  }
                  Update: {
                    "code"?: string,"created_at"?: string,"is_open"?: boolean,"max_male_share"?: number,"name"?: string,"require_pair_review"?: boolean,"timezone"?: string,"weekly_matching_open"?: boolean,"weekly_matching_since"?: string | null
                  }
                  Relationships: [
                    
                  ]
                },"consents": {
                  Row: {
                    "created_at": string,"granted": boolean,"id": string,"notice_facts": Json | null,"notice_version": string,"notice_words": string | null,"purpose": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"granted": boolean,"id"?: string,"notice_facts"?: Json | null,"notice_version": string,"notice_words"?: string | null,"purpose": string,"user_id": string
                  }
                  Update: {
                    "created_at"?: string,"granted"?: boolean,"id"?: string,"notice_facts"?: Json | null,"notice_version"?: string,"notice_words"?: string | null,"purpose"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "consents_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "consents_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "consents_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"conversation_reads": {
                  Row: {
                    "conversation_id": string,"read_at": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "conversation_id": string,"read_at"?: string,"user_id": string
                  }
                  Update: {
                    "conversation_id"?: string,"read_at"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "conversation_reads_conversation_id_fkey"
      columns: ["conversation_id"]
isOneToOne: false
      referencedRelation: "conversations"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "conversation_reads_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "conversation_reads_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "conversation_reads_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"conversations": {
                  Row: {
                    "a_id": string,"b_id": string,"closed_at": string | null,"closes_at": string | null,"date_id": string,"extended": boolean,"id": string,"opened_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "a_id": string,"b_id": string,"closed_at"?: string | null,"closes_at"?: string | null,"date_id": string,"extended"?: boolean,"id"?: string,"opened_at"?: string
                  }
                  Update: {
                    "a_id"?: string,"b_id"?: string,"closed_at"?: string | null,"closes_at"?: string | null,"date_id"?: string,"extended"?: boolean,"id"?: string,"opened_at"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "conversations_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "conversations_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "conversations_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "conversations_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "conversations_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "conversations_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "conversations_date_id_fkey"
      columns: ["date_id"]
isOneToOne: true
      referencedRelation: "dates"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "conversations_date_id_fkey"
      columns: ["date_id"]
isOneToOne: true
      referencedRelation: "kpi_intros"
      referencedColumns: ["date_id"]
    }
                  ]
                },"data_requests": {
                  Row: {
                    "attempts": number,"base_url": string | null,"claimed_at": string | null,"completed_at": string | null,"error": string | null,"file_path": string | null,"id": string,"kind": Database["public"]['Enums']["data_request_kind"],"requested_at": string,"requested_by": string | null,"status": string,"user_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "attempts"?: number,"base_url"?: string | null,"claimed_at"?: string | null,"completed_at"?: string | null,"error"?: string | null,"file_path"?: string | null,"id"?: string,"kind": Database["public"]['Enums']["data_request_kind"],"requested_at"?: string,"requested_by"?: string | null,"status"?: string,"user_id"?: string | null
                  }
                  Update: {
                    "attempts"?: number,"base_url"?: string | null,"claimed_at"?: string | null,"completed_at"?: string | null,"error"?: string | null,"file_path"?: string | null,"id"?: string,"kind"?: Database["public"]['Enums']["data_request_kind"],"requested_at"?: string,"requested_by"?: string | null,"status"?: string,"user_id"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "data_requests_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "data_requests_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "data_requests_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"date_cancellations": {
                  Row: {
                    "cancelled_at": string,"date_id": string,"late": boolean,"paused_until": string | null,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "cancelled_at"?: string,"date_id": string,"late": boolean,"paused_until"?: string | null,"user_id": string
                  }
                  Update: {
                    "cancelled_at"?: string,"date_id"?: string,"late"?: boolean,"paused_until"?: string | null,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "date_cancellations_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "date_cancellations_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "date_cancellations_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"date_checkins": {
                  Row: {
                    "answer": string | null,"answered_at": string | null,"claimed_at": string | null,"claimed_by": string | null,"date_id": string,"due_at": string,"escalated_at": string | null,"followup_at": string | null,"id": string,"outcome": string | null,"outside_window": boolean,"priority": Database["public"]['Enums']["report_priority"] | null,"reason": string | null,"reminded_at": string | null,"resolution_note": string | null,"resolved_at": string | null,"resolved_by": string | null,"respond_by": string | null,"user_id": string,"safety_checkin_item": Json | null
                  }
                  ComputedFields: "safety_checkin_item"
                  Insert: {
                    "answer"?: string | null,"answered_at"?: string | null,"claimed_at"?: string | null,"claimed_by"?: string | null,"date_id": string,"due_at": string,"escalated_at"?: string | null,"followup_at"?: string | null,"id"?: string,"outcome"?: string | null,"outside_window"?: boolean,"priority"?: Database["public"]['Enums']["report_priority"] | null,"reason"?: string | null,"reminded_at"?: string | null,"resolution_note"?: string | null,"resolved_at"?: string | null,"resolved_by"?: string | null,"respond_by"?: string | null,"user_id": string
                  }
                  Update: {
                    "answer"?: string | null,"answered_at"?: string | null,"claimed_at"?: string | null,"claimed_by"?: string | null,"date_id"?: string,"due_at"?: string,"escalated_at"?: string | null,"followup_at"?: string | null,"id"?: string,"outcome"?: string | null,"outside_window"?: boolean,"priority"?: Database["public"]['Enums']["report_priority"] | null,"reason"?: string | null,"reminded_at"?: string | null,"resolution_note"?: string | null,"resolved_at"?: string | null,"resolved_by"?: string | null,"respond_by"?: string | null,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "date_checkins_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "dates"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "date_checkins_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "kpi_intros"
      referencedColumns: ["date_id"]
    },{
      foreignKeyName: "date_checkins_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "date_checkins_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "date_checkins_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"dates": {
                  Row: {
                    "a_showed": boolean | null,"account_closed_by": string | null,"asked_round": number | null,"b_showed": boolean | null,"book_by": string | null,"cancel_kind": string | null,"cancel_reason": string | null,"cancelled_at": string | null,"cancelled_by": string | null,"confirmed_at": string | null,"created_at": string,"declined_slot_ids": (string)[],"held_by": string | null,"held_until": string | null,"id": string,"intro_id": string,"meet_again_both": boolean | null,"mutual_at": string | null,"no_slots_since": string | null,"offered_slot_ids": (string)[],"offers_round": number,"pay_by": string | null,"payer_id": string | null,"picked_by": string | null,"released_by": string | null,"released_how": string | null,"released_slot_id": string | null,"seen_slot_ids": (string)[],"slot_id": string | null,"status": Database["public"]['Enums']["date_status"],"times_requested": number,"times_requested_by": (string)[],"turned_down_slot_ids": (string)[],"updated_at": string,"withdrawn_slot_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "a_showed"?: boolean | null,"account_closed_by"?: string | null,"asked_round"?: number | null,"b_showed"?: boolean | null,"book_by"?: string | null,"cancel_kind"?: string | null,"cancel_reason"?: string | null,"cancelled_at"?: string | null,"cancelled_by"?: string | null,"confirmed_at"?: string | null,"created_at"?: string,"declined_slot_ids"?: (string)[],"held_by"?: string | null,"held_until"?: string | null,"id"?: string,"intro_id": string,"meet_again_both"?: boolean | null,"mutual_at"?: string | null,"no_slots_since"?: string | null,"offered_slot_ids": (string)[],"offers_round"?: number,"pay_by"?: string | null,"payer_id"?: string | null,"picked_by"?: string | null,"released_by"?: string | null,"released_how"?: string | null,"released_slot_id"?: string | null,"seen_slot_ids"?: (string)[],"slot_id"?: string | null,"status"?: Database["public"]['Enums']["date_status"],"times_requested"?: number,"times_requested_by"?: (string)[],"turned_down_slot_ids"?: (string)[],"updated_at"?: string,"withdrawn_slot_id"?: string | null
                  }
                  Update: {
                    "a_showed"?: boolean | null,"account_closed_by"?: string | null,"asked_round"?: number | null,"b_showed"?: boolean | null,"book_by"?: string | null,"cancel_kind"?: string | null,"cancel_reason"?: string | null,"cancelled_at"?: string | null,"cancelled_by"?: string | null,"confirmed_at"?: string | null,"created_at"?: string,"declined_slot_ids"?: (string)[],"held_by"?: string | null,"held_until"?: string | null,"id"?: string,"intro_id"?: string,"meet_again_both"?: boolean | null,"mutual_at"?: string | null,"no_slots_since"?: string | null,"offered_slot_ids"?: (string)[],"offers_round"?: number,"pay_by"?: string | null,"payer_id"?: string | null,"picked_by"?: string | null,"released_by"?: string | null,"released_how"?: string | null,"released_slot_id"?: string | null,"seen_slot_ids"?: (string)[],"slot_id"?: string | null,"status"?: Database["public"]['Enums']["date_status"],"times_requested"?: number,"times_requested_by"?: (string)[],"turned_down_slot_ids"?: (string)[],"updated_at"?: string,"withdrawn_slot_id"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "dates_account_closed_by_fkey"
      columns: ["account_closed_by"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_account_closed_by_fkey"
      columns: ["account_closed_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_account_closed_by_fkey"
      columns: ["account_closed_by"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_cancelled_by_fkey"
      columns: ["cancelled_by"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_cancelled_by_fkey"
      columns: ["cancelled_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_cancelled_by_fkey"
      columns: ["cancelled_by"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_held_by_fkey"
      columns: ["held_by"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_held_by_fkey"
      columns: ["held_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_held_by_fkey"
      columns: ["held_by"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_intro_id_fkey"
      columns: ["intro_id"]
isOneToOne: true
      referencedRelation: "introductions"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_intro_id_fkey"
      columns: ["intro_id"]
isOneToOne: true
      referencedRelation: "kpi_intros"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_payer_id_fkey"
      columns: ["payer_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_payer_id_fkey"
      columns: ["payer_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_payer_id_fkey"
      columns: ["payer_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_picked_by_fkey"
      columns: ["picked_by"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_picked_by_fkey"
      columns: ["picked_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_picked_by_fkey"
      columns: ["picked_by"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_released_by_fkey"
      columns: ["released_by"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_released_by_fkey"
      columns: ["released_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_released_by_fkey"
      columns: ["released_by"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_released_slot_id_fkey"
      columns: ["released_slot_id"]
isOneToOne: false
      referencedRelation: "venue_slots"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_slot_id_fkey"
      columns: ["slot_id"]
isOneToOne: false
      referencedRelation: "venue_slots"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dates_withdrawn_slot_id_fkey"
      columns: ["withdrawn_slot_id"]
isOneToOne: false
      referencedRelation: "venue_slots"
      referencedColumns: ["id"]
    }
                  ]
                },"devices": {
                  Row: {
                    "app_version": string | null,"fcm_token": string,"id": string,"last_seen_at": string,"platform": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "app_version"?: string | null,"fcm_token": string,"id"?: string,"last_seen_at"?: string,"platform": string,"user_id": string
                  }
                  Update: {
                    "app_version"?: string | null,"fcm_token"?: string,"id"?: string,"last_seen_at"?: string,"platform"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "devices_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "devices_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "devices_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"drop_views": {
                  Row: {
                    "run_id": string,"seen_at": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "run_id": string,"seen_at"?: string,"user_id": string
                  }
                  Update: {
                    "run_id"?: string,"seen_at"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "drop_views_run_id_fkey"
      columns: ["run_id"]
isOneToOne: false
      referencedRelation: "match_runs"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "drop_views_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "drop_views_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "drop_views_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"email_checks": {
                  Row: {
                    "code_hash": string,"email": string,"expires_at": string,"tries": number,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "code_hash": string,"email": string,"expires_at": string,"tries"?: number,"user_id": string
                  }
                  Update: {
                    "code_hash"?: string,"email"?: string,"expires_at"?: string,"tries"?: number,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "email_checks_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "email_checks_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "email_checks_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"erased_blocks": {
                  Row: {
                    "blocker_id": string,"expires_at": string,"phone_key": string
                  }
                  ComputedFields: never
                  Insert: {
                    "blocker_id": string,"expires_at"?: string,"phone_key": string
                  }
                  Update: {
                    "blocker_id"?: string,"expires_at"?: string,"phone_key"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "erased_blocks_blocker_id_fkey"
      columns: ["blocker_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "erased_blocks_blocker_id_fkey"
      columns: ["blocker_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "erased_blocks_blocker_id_fkey"
      columns: ["blocker_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"erased_suspensions": {
                  Row: {
                    "expires_at": string,"phone_key": string,"reason": string | null,"suspended_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "expires_at"?: string,"phone_key": string,"reason"?: string | null,"suspended_at": string
                  }
                  Update: {
                    "expires_at"?: string,"phone_key"?: string,"reason"?: string | null,"suspended_at"?: string
                  }
                  Relationships: [
                    
                  ]
                },"erasures": {
                  Row: {
                    "erased_at": string,"user_id_hash": string
                  }
                  ComputedFields: never
                  Insert: {
                    "erased_at"?: string,"user_id_hash": string
                  }
                  Update: {
                    "erased_at"?: string,"user_id_hash"?: string
                  }
                  Relationships: [
                    
                  ]
                },"event_picks": {
                  Row: {
                    "created_at": string,"event_id": string,"picked_id": string,"picker_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"event_id": string,"picked_id": string,"picker_id": string
                  }
                  Update: {
                    "created_at"?: string,"event_id"?: string,"picked_id"?: string,"picker_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "event_picks_event_id_fkey"
      columns: ["event_id"]
isOneToOne: false
      referencedRelation: "events"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "event_picks_picked_id_fkey"
      columns: ["picked_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "event_picks_picked_id_fkey"
      columns: ["picked_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "event_picks_picked_id_fkey"
      columns: ["picked_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "event_picks_picker_id_fkey"
      columns: ["picker_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "event_picks_picker_id_fkey"
      columns: ["picker_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "event_picks_picker_id_fkey"
      columns: ["picker_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"event_rsvps": {
                  Row: {
                    "checked_in_at": string | null,"created_at": string,"event_id": string,"guest_ref": string,"status": string,"ticket_code": string,"user_id": string,"waitlisted_at": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "checked_in_at"?: string | null,"created_at"?: string,"event_id": string,"guest_ref"?: string,"status"?: string,"ticket_code"?: string,"user_id": string,"waitlisted_at"?: string | null
                  }
                  Update: {
                    "checked_in_at"?: string | null,"created_at"?: string,"event_id"?: string,"guest_ref"?: string,"status"?: string,"ticket_code"?: string,"user_id"?: string,"waitlisted_at"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "event_rsvps_event_id_fkey"
      columns: ["event_id"]
isOneToOne: false
      referencedRelation: "events"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "event_rsvps_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "event_rsvps_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "event_rsvps_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"events": {
                  Row: {
                    "age_max": number | null,"age_min": number | null,"approved_at": string | null,"cancel_reason": string | null,"cancelled_at": string | null,"capacity": number,"city_code": string,"created_at": string,"description": string | null,"ends_at": string,"id": string,"image_path": string | null,"is_test": boolean,"partner_id": string,"pending_change": Json | null,"pending_submitted_at": string | null,"picks_close_at": string,"price_paise": number,"review_note": string | null,"shut_cleared": (string)[],"starts_at": string,"submitted_at": string | null,"target_women_share": number | null,"title": string,"venue_id": string | null,"venue_shut_at": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "age_max"?: number | null,"age_min"?: number | null,"approved_at"?: string | null,"cancel_reason"?: string | null,"cancelled_at"?: string | null,"capacity": number,"city_code": string,"created_at"?: string,"description"?: string | null,"ends_at": string,"id"?: string,"image_path"?: string | null,"is_test"?: boolean,"partner_id": string,"pending_change"?: Json | null,"pending_submitted_at"?: string | null,"picks_close_at": string,"price_paise"?: number,"review_note"?: string | null,"shut_cleared"?: (string)[],"starts_at": string,"submitted_at"?: string | null,"target_women_share"?: number | null,"title": string,"venue_id"?: string | null,"venue_shut_at"?: string | null
                  }
                  Update: {
                    "age_max"?: number | null,"age_min"?: number | null,"approved_at"?: string | null,"cancel_reason"?: string | null,"cancelled_at"?: string | null,"capacity"?: number,"city_code"?: string,"created_at"?: string,"description"?: string | null,"ends_at"?: string,"id"?: string,"image_path"?: string | null,"is_test"?: boolean,"partner_id"?: string,"pending_change"?: Json | null,"pending_submitted_at"?: string | null,"picks_close_at"?: string,"price_paise"?: number,"review_note"?: string | null,"shut_cleared"?: (string)[],"starts_at"?: string,"submitted_at"?: string | null,"target_women_share"?: number | null,"title"?: string,"venue_id"?: string | null,"venue_shut_at"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "events_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    },{
      foreignKeyName: "events_partner_id_fkey"
      columns: ["partner_id"]
isOneToOne: false
      referencedRelation: "partners"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "events_venue_id_fkey"
      columns: ["venue_id"]
isOneToOne: false
      referencedRelation: "venues"
      referencedColumns: ["id"]
    }
                  ]
                },"face_matches": {
                  Row: {
                    "banned_face_id": string,"found_at": string,"selfie_id": string,"similarity": number
                  }
                  ComputedFields: never
                  Insert: {
                    "banned_face_id": string,"found_at"?: string,"selfie_id": string,"similarity": number
                  }
                  Update: {
                    "banned_face_id"?: string,"found_at"?: string,"selfie_id"?: string,"similarity"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "face_matches_banned_face_id_fkey"
      columns: ["banned_face_id"]
isOneToOne: false
      referencedRelation: "banned_faces"
      referencedColumns: ["id"]
    }
                  ]
                },"fairness_checks": {
                  Row: {
                    "checked_at": string,"city_code": string,"month": string,"report": NonNullable<Json>
                  }
                  ComputedFields: never
                  Insert: {
                    "checked_at"?: string,"city_code": string,"month": string,"report": NonNullable<Json>
                  }
                  Update: {
                    "checked_at"?: string,"city_code"?: string,"month"?: string,"report"?: NonNullable<Json>
                  }
                  Relationships: [
                    {
      foreignKeyName: "fairness_checks_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    }
                  ]
                },"feature_flags": {
                  Row: {
                    "city_code": string | null,"enabled": boolean,"key": string,"updated_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "city_code"?: string | null,"enabled"?: boolean,"key": string,"updated_at"?: string
                  }
                  Update: {
                    "city_code"?: string | null,"enabled"?: boolean,"key"?: string,"updated_at"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "feature_flags_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    }
                  ]
                },"feedback": {
                  Row: {
                    "answer_by": string | null,"comment": string | null,"created_at": string,"date_id": string,"felt_safe": boolean | null,"matched_profile": string | null,"meet_again": string | null,"no_show_outcome": string | null,"showed_up": boolean | null,"user_id": string,"was_there": boolean | null
                  }
                  ComputedFields: never
                  Insert: {
                    "answer_by"?: string | null,"comment"?: string | null,"created_at"?: string,"date_id": string,"felt_safe"?: boolean | null,"matched_profile"?: string | null,"meet_again"?: string | null,"no_show_outcome"?: string | null,"showed_up"?: boolean | null,"user_id": string,"was_there"?: boolean | null
                  }
                  Update: {
                    "answer_by"?: string | null,"comment"?: string | null,"created_at"?: string,"date_id"?: string,"felt_safe"?: boolean | null,"matched_profile"?: string | null,"meet_again"?: string | null,"no_show_outcome"?: string | null,"showed_up"?: boolean | null,"user_id"?: string,"was_there"?: boolean | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "feedback_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "dates"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "feedback_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "kpi_intros"
      referencedColumns: ["date_id"]
    },{
      foreignKeyName: "feedback_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "feedback_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "feedback_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"held_profile_text": {
                  Row: {
                    "company": string | null,"education": string | null,"job_title": string | null,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "company"?: string | null,"education"?: string | null,"job_title"?: string | null,"user_id": string
                  }
                  Update: {
                    "company"?: string | null,"education"?: string | null,"job_title"?: string | null,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "held_profile_text_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "held_profile_text_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "held_profile_text_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"host_health": {
                  Row: {
                    "disk_used_percent": number,"last_backup_at": string | null,"only_row": boolean,"reported_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "disk_used_percent": number,"last_backup_at"?: string | null,"only_row"?: boolean,"reported_at"?: string
                  }
                  Update: {
                    "disk_used_percent"?: number,"last_backup_at"?: string | null,"only_row"?: boolean,"reported_at"?: string
                  }
                  Relationships: [
                    
                  ]
                },"idempotency_keys": {
                  Row: {
                    "created_at": string,"endpoint": string,"key": string,"response": NonNullable<Json>,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"endpoint": string,"key": string,"response": NonNullable<Json>,"user_id": string
                  }
                  Update: {
                    "created_at"?: string,"endpoint"?: string,"key"?: string,"response"?: NonNullable<Json>,"user_id"?: string
                  }
                  Relationships: [
                    
                  ]
                },"interview_answers": {
                  Row: {
                    "choice_ids": (string)[] | null,"embedded_at": string | null,"embedding": string | null,"question_id": string,"scale_value": number | null,"updated_at": string,"user_id": string,"written": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "choice_ids"?: (string)[] | null,"embedded_at"?: string | null,"embedding"?: string | null,"question_id": string,"scale_value"?: number | null,"updated_at"?: string,"user_id": string,"written"?: string | null
                  }
                  Update: {
                    "choice_ids"?: (string)[] | null,"embedded_at"?: string | null,"embedding"?: string | null,"question_id"?: string,"scale_value"?: number | null,"updated_at"?: string,"user_id"?: string,"written"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "interview_answers_question_id_fkey"
      columns: ["question_id"]
isOneToOne: false
      referencedRelation: "interview_questions"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "interview_answers_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "interview_answers_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "interview_answers_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"interview_questions": {
                  Row: {
                    "feature": string,"id": string,"is_active": boolean,"kind": string,"options": Json | null,"question": string,"sort": number
                  }
                  ComputedFields: never
                  Insert: {
                    "feature": string,"id": string,"is_active"?: boolean,"kind": string,"options"?: Json | null,"question": string,"sort": number
                  }
                  Update: {
                    "feature"?: string,"id"?: string,"is_active"?: boolean,"kind"?: string,"options"?: Json | null,"question"?: string,"sort"?: number
                  }
                  Relationships: [
                    
                  ]
                },"intro_responses": {
                  Row: {
                    "id": string,"intro_id": string,"kind": Database["public"]['Enums']["response_kind"],"note": string | null,"note_moderation": Database["public"]['Enums']["moderation_status"] | null,"pass_reason": Database["public"]['Enums']["pass_reason"] | null,"responded_at": string,"target_id": string | null,"target_question": string | null,"target_type": Database["public"]['Enums']["yes_target"] | null,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "id"?: string,"intro_id": string,"kind": Database["public"]['Enums']["response_kind"],"note"?: string | null,"note_moderation"?: Database["public"]['Enums']["moderation_status"] | null,"pass_reason"?: Database["public"]['Enums']["pass_reason"] | null,"responded_at"?: string,"target_id"?: string | null,"target_question"?: string | null,"target_type"?: Database["public"]['Enums']["yes_target"] | null,"user_id": string
                  }
                  Update: {
                    "id"?: string,"intro_id"?: string,"kind"?: Database["public"]['Enums']["response_kind"],"note"?: string | null,"note_moderation"?: Database["public"]['Enums']["moderation_status"] | null,"pass_reason"?: Database["public"]['Enums']["pass_reason"] | null,"responded_at"?: string,"target_id"?: string | null,"target_question"?: string | null,"target_type"?: Database["public"]['Enums']["yes_target"] | null,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "intro_responses_intro_id_fkey"
      columns: ["intro_id"]
isOneToOne: false
      referencedRelation: "introductions"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "intro_responses_intro_id_fkey"
      columns: ["intro_id"]
isOneToOne: false
      referencedRelation: "kpi_intros"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "intro_responses_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "intro_responses_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "intro_responses_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"introductions": {
                  Row: {
                    "a_id": string,"b_id": string,"city_code": string,"closed_at": string | null,"created_at": string,"expires_at": string | null,"final_score": number | null,"id": string,"is_explore": boolean,"mutual_at": string | null,"note_for_a": string | null,"note_for_b": string | null,"reviewed_at": string | null,"reviewed_by": string | null,"run_id": string | null,"sent_at": string | null,"source": string,"status": Database["public"]['Enums']["intro_status"]
                  }
                  ComputedFields: never
                  Insert: {
                    "a_id": string,"b_id": string,"city_code": string,"closed_at"?: string | null,"created_at"?: string,"expires_at"?: string | null,"final_score"?: number | null,"id"?: string,"is_explore"?: boolean,"mutual_at"?: string | null,"note_for_a"?: string | null,"note_for_b"?: string | null,"reviewed_at"?: string | null,"reviewed_by"?: string | null,"run_id"?: string | null,"sent_at"?: string | null,"source"?: string,"status"?: Database["public"]['Enums']["intro_status"]
                  }
                  Update: {
                    "a_id"?: string,"b_id"?: string,"city_code"?: string,"closed_at"?: string | null,"created_at"?: string,"expires_at"?: string | null,"final_score"?: number | null,"id"?: string,"is_explore"?: boolean,"mutual_at"?: string | null,"note_for_a"?: string | null,"note_for_b"?: string | null,"reviewed_at"?: string | null,"reviewed_by"?: string | null,"run_id"?: string | null,"sent_at"?: string | null,"source"?: string,"status"?: Database["public"]['Enums']["intro_status"]
                  }
                  Relationships: [
                    {
      foreignKeyName: "introductions_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    },{
      foreignKeyName: "introductions_run_id_fkey"
      columns: ["run_id"]
isOneToOne: false
      referencedRelation: "match_runs"
      referencedColumns: ["id"]
    }
                  ]
                },"invited_emails": {
                  Row: {
                    "created_at": string,"email": string,"invited_by": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"email": string,"invited_by"?: string | null
                  }
                  Update: {
                    "created_at"?: string,"email"?: string,"invited_by"?: string | null
                  }
                  Relationships: [
                    
                  ]
                },"invites": {
                  Row: {
                    "code": string,"created_at": string,"expires_at": string,"inviter_id": string | null,"redeemed_at": string | null,"redeemed_by": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "code"?: string,"created_at"?: string,"expires_at"?: string,"inviter_id"?: string | null,"redeemed_at"?: string | null,"redeemed_by"?: string | null
                  }
                  Update: {
                    "code"?: string,"created_at"?: string,"expires_at"?: string,"inviter_id"?: string | null,"redeemed_at"?: string | null,"redeemed_by"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "invites_inviter_id_fkey"
      columns: ["inviter_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "invites_inviter_id_fkey"
      columns: ["inviter_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "invites_inviter_id_fkey"
      columns: ["inviter_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "invites_redeemed_by_fkey"
      columns: ["redeemed_by"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "invites_redeemed_by_fkey"
      columns: ["redeemed_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "invites_redeemed_by_fkey"
      columns: ["redeemed_by"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"match_run_pool": {
                  Row: {
                    "run_id": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "run_id": string,"user_id": string
                  }
                  Update: {
                    "run_id"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "match_run_pool_run_id_fkey"
      columns: ["run_id"]
isOneToOne: false
      referencedRelation: "match_runs"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "match_run_pool_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "match_run_pool_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "match_run_pool_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"match_runs": {
                  Row: {
                    "city_code": string,"drop_done_at": string | null,"error": string | null,"finished_at": string | null,"id": string,"kind": string,"pairs_considered": number | null,"pairs_proposed": number | null,"params": NonNullable<Json>,"pool_size": number | null,"sent_at": string | null,"settled_at": string | null,"started_at": string,"status": string,"week_start": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "city_code": string,"drop_done_at"?: string | null,"error"?: string | null,"finished_at"?: string | null,"id"?: string,"kind": string,"pairs_considered"?: number | null,"pairs_proposed"?: number | null,"params": NonNullable<Json>,"pool_size"?: number | null,"sent_at"?: string | null,"settled_at"?: string | null,"started_at"?: string,"status"?: string,"week_start"?: string | null
                  }
                  Update: {
                    "city_code"?: string,"drop_done_at"?: string | null,"error"?: string | null,"finished_at"?: string | null,"id"?: string,"kind"?: string,"pairs_considered"?: number | null,"pairs_proposed"?: number | null,"params"?: NonNullable<Json>,"pool_size"?: number | null,"sent_at"?: string | null,"settled_at"?: string | null,"started_at"?: string,"status"?: string,"week_start"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "match_runs_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    }
                  ]
                },"messages": {
                  Row: {
                    "body": string,"conversation_id": string,"created_at": string,"deleted_at": string | null,"delivered_at": string | null,"flag_reasons": (string)[] | null,"flagged": boolean,"held": boolean,"id": string,"released_at": string | null,"sender_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "body": string,"conversation_id": string,"created_at"?: string,"deleted_at"?: string | null,"delivered_at"?: string | null,"flag_reasons"?: (string)[] | null,"flagged"?: boolean,"held"?: boolean,"id": string,"released_at"?: string | null,"sender_id": string
                  }
                  Update: {
                    "body"?: string,"conversation_id"?: string,"created_at"?: string,"deleted_at"?: string | null,"delivered_at"?: string | null,"flag_reasons"?: (string)[] | null,"flagged"?: boolean,"held"?: boolean,"id"?: string,"released_at"?: string | null,"sender_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "messages_conversation_id_fkey"
      columns: ["conversation_id"]
isOneToOne: false
      referencedRelation: "conversations"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "messages_sender_id_fkey"
      columns: ["sender_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "messages_sender_id_fkey"
      columns: ["sender_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "messages_sender_id_fkey"
      columns: ["sender_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"moderation_escalations": {
                  Row: {
                    "created_at": string,"queue_id": string,"report_id": string,"staff_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"queue_id": string,"report_id": string,"staff_id"?: string | null
                  }
                  Update: {
                    "created_at"?: string,"queue_id"?: string,"report_id"?: string,"staff_id"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "moderation_escalations_queue_id_fkey"
      columns: ["queue_id"]
isOneToOne: true
      referencedRelation: "moderation_queue"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "moderation_escalations_report_id_fkey"
      columns: ["report_id"]
isOneToOne: false
      referencedRelation: "reports"
      referencedColumns: ["id"]
    }
                  ]
                },"moderation_queue": {
                  Row: {
                    "auto_labels": Json | null,"created_at": string,"decided_at": string | null,"decided_by": string | null,"id": string,"item_id": string,"item_type": string,"reason": string,"status": Database["public"]['Enums']["moderation_status"],"user_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "auto_labels"?: Json | null,"created_at"?: string,"decided_at"?: string | null,"decided_by"?: string | null,"id"?: string,"item_id": string,"item_type": string,"reason": string,"status"?: Database["public"]['Enums']["moderation_status"],"user_id"?: string | null
                  }
                  Update: {
                    "auto_labels"?: Json | null,"created_at"?: string,"decided_at"?: string | null,"decided_by"?: string | null,"id"?: string,"item_id"?: string,"item_type"?: string,"reason"?: string,"status"?: Database["public"]['Enums']["moderation_status"],"user_id"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "moderation_queue_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "moderation_queue_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "moderation_queue_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"notice_told": {
                  Row: {
                    "changed_at": string,"facts": NonNullable<Json>,"only_row": boolean
                  }
                  ComputedFields: never
                  Insert: {
                    "changed_at"?: string,"facts": NonNullable<Json>,"only_row"?: boolean
                  }
                  Update: {
                    "changed_at"?: string,"facts"?: NonNullable<Json>,"only_row"?: boolean
                  }
                  Relationships: [
                    
                  ]
                },"notification_settings": {
                  Row: {
                    "events": boolean,"reminders": boolean,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "events"?: boolean,"reminders"?: boolean,"user_id": string
                  }
                  Update: {
                    "events"?: boolean,"reminders"?: boolean,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "notification_settings_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "notification_settings_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "notification_settings_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"notification_templates": {
                  Row: {
                    "body": string,"category": string,"channel": Database["public"]['Enums']["notif_channel"],"critical": boolean,"dlt_template_id": string | null,"kind": string,"route": string | null,"title": string
                  }
                  ComputedFields: never
                  Insert: {
                    "body": string,"category"?: string,"channel"?: Database["public"]['Enums']["notif_channel"],"critical"?: boolean,"dlt_template_id"?: string | null,"kind": string,"route"?: string | null,"title": string
                  }
                  Update: {
                    "body"?: string,"category"?: string,"channel"?: Database["public"]['Enums']["notif_channel"],"critical"?: boolean,"dlt_template_id"?: string | null,"kind"?: string,"route"?: string | null,"title"?: string
                  }
                  Relationships: [
                    
                  ]
                },"notifications": {
                  Row: {
                    "attempts": number,"body": string | null,"channel": Database["public"]['Enums']["notif_channel"],"claimed_at": string | null,"critical": boolean,"dedupe_key": string | null,"error": string | null,"fallback_sent_at": string | null,"id": string,"kind": string,"listed_at": string | null,"next_attempt_at": string | null,"payload": NonNullable<Json>,"read_at": string | null,"route": string | null,"scheduled_for": string,"sent_at": string | null,"title": string | null,"user_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "attempts"?: number,"body"?: string | null,"channel": Database["public"]['Enums']["notif_channel"],"claimed_at"?: string | null,"critical"?: boolean,"dedupe_key"?: string | null,"error"?: string | null,"fallback_sent_at"?: string | null,"id"?: string,"kind": string,"listed_at"?: string | null,"next_attempt_at"?: string | null,"payload": NonNullable<Json>,"read_at"?: string | null,"route"?: string | null,"scheduled_for"?: string,"sent_at"?: string | null,"title"?: string | null,"user_id"?: string | null
                  }
                  Update: {
                    "attempts"?: number,"body"?: string | null,"channel"?: Database["public"]['Enums']["notif_channel"],"claimed_at"?: string | null,"critical"?: boolean,"dedupe_key"?: string | null,"error"?: string | null,"fallback_sent_at"?: string | null,"id"?: string,"kind"?: string,"listed_at"?: string | null,"next_attempt_at"?: string | null,"payload"?: NonNullable<Json>,"read_at"?: string | null,"route"?: string | null,"scheduled_for"?: string,"sent_at"?: string | null,"title"?: string | null,"user_id"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "notifications_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "notifications_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "notifications_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"ops_alerts": {
                  Row: {
                    "acked_at": string | null,"acked_by": string | null,"context": NonNullable<Json>,"created_at": string,"dedupe_key": string,"id": string,"kind": string,"next_send_at": string | null,"resolved_at": string | null,"sent_count": number,"severity": string,"text": string
                  }
                  ComputedFields: never
                  Insert: {
                    "acked_at"?: string | null,"acked_by"?: string | null,"context"?: NonNullable<Json>,"created_at"?: string,"dedupe_key": string,"id"?: string,"kind": string,"next_send_at"?: string | null,"resolved_at"?: string | null,"sent_count"?: number,"severity": string,"text": string
                  }
                  Update: {
                    "acked_at"?: string | null,"acked_by"?: string | null,"context"?: NonNullable<Json>,"created_at"?: string,"dedupe_key"?: string,"id"?: string,"kind"?: string,"next_send_at"?: string | null,"resolved_at"?: string | null,"sent_count"?: number,"severity"?: string,"text"?: string
                  }
                  Relationships: [
                    
                  ]
                },"pair_scores": {
                  Row: {
                    "a_id": string,"b_id": string,"final": number,"mutual": number,"parts": NonNullable<Json>,"run_id": string,"score_ab": number,"score_ba": number
                  }
                  ComputedFields: never
                  Insert: {
                    "a_id": string,"b_id": string,"final": number,"mutual": number,"parts": NonNullable<Json>,"run_id": string,"score_ab": number,"score_ba": number
                  }
                  Update: {
                    "a_id"?: string,"b_id"?: string,"final"?: number,"mutual"?: number,"parts"?: NonNullable<Json>,"run_id"?: string,"score_ab"?: number,"score_ba"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "pair_scores_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "pair_scores_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "pair_scores_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "pair_scores_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "pair_scores_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "pair_scores_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "pair_scores_run_id_fkey"
      columns: ["run_id"]
isOneToOne: false
      referencedRelation: "match_runs"
      referencedColumns: ["id"]
    }
                  ]
                },"partner_codes": {
                  Row: {
                    "code": string,"created_at": string,"event_id": string | null,"is_active": boolean,"label": string | null,"max_uses": number | null,"partner_id": string,"switched_off_at": string | null,"uses": number
                  }
                  ComputedFields: never
                  Insert: {
                    "code": string,"created_at"?: string,"event_id"?: string | null,"is_active"?: boolean,"label"?: string | null,"max_uses"?: number | null,"partner_id": string,"switched_off_at"?: string | null,"uses"?: number
                  }
                  Update: {
                    "code"?: string,"created_at"?: string,"event_id"?: string | null,"is_active"?: boolean,"label"?: string | null,"max_uses"?: number | null,"partner_id"?: string,"switched_off_at"?: string | null,"uses"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "partner_codes_event_fk"
      columns: ["event_id"]
isOneToOne: false
      referencedRelation: "events"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "partner_codes_partner_id_fkey"
      columns: ["partner_id"]
isOneToOne: false
      referencedRelation: "partners"
      referencedColumns: ["id"]
    }
                  ]
                },"partner_ledger": {
                  Row: {
                    "amount_paise": number,"created_at": string,"id": string,"partner_id": string,"payment_id": string | null,"refund_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "amount_paise": number,"created_at"?: string,"id"?: string,"partner_id": string,"payment_id"?: string | null,"refund_id"?: string | null
                  }
                  Update: {
                    "amount_paise"?: number,"created_at"?: string,"id"?: string,"partner_id"?: string,"payment_id"?: string | null,"refund_id"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "partner_ledger_partner_id_fkey"
      columns: ["partner_id"]
isOneToOne: false
      referencedRelation: "partners"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "partner_ledger_payment_id_fkey"
      columns: ["payment_id"]
isOneToOne: false
      referencedRelation: "payments"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "partner_ledger_refund_id_fkey"
      columns: ["refund_id"]
isOneToOne: false
      referencedRelation: "refunds"
      referencedColumns: ["id"]
    }
                  ]
                },"partner_members": {
                  Row: {
                    "attributed_at": string,"code": string | null,"partner_id": string,"share_until": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "attributed_at"?: string,"code"?: string | null,"partner_id": string,"share_until": string,"user_id": string
                  }
                  Update: {
                    "attributed_at"?: string,"code"?: string | null,"partner_id"?: string,"share_until"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "partner_members_code_fkey"
      columns: ["code"]
isOneToOne: false
      referencedRelation: "partner_codes"
      referencedColumns: ["code"]
    },{
      foreignKeyName: "partner_members_partner_id_fkey"
      columns: ["partner_id"]
isOneToOne: false
      referencedRelation: "partners"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "partner_members_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "partner_members_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "partner_members_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"partner_users": {
                  Row: {
                    "created_at": string,"partner_id": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"partner_id": string,"user_id": string
                  }
                  Update: {
                    "created_at"?: string,"partner_id"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "partner_users_partner_id_fkey"
      columns: ["partner_id"]
isOneToOne: false
      referencedRelation: "partners"
      referencedColumns: ["id"]
    }
                  ]
                },"partners": {
                  Row: {
                    "city_code": string,"contact_email": string,"created_at": string,"id": string,"is_active": boolean,"kind": Database["public"]['Enums']["partner_kind"],"name": string,"share_bps": number,"share_months": number,"vetted_at": string | null,"vetting": Json | null
                  }
                  ComputedFields: never
                  Insert: {
                    "city_code": string,"contact_email": string,"created_at"?: string,"id"?: string,"is_active"?: boolean,"kind": Database["public"]['Enums']["partner_kind"],"name": string,"share_bps"?: number,"share_months"?: number,"vetted_at"?: string | null,"vetting"?: Json | null
                  }
                  Update: {
                    "city_code"?: string,"contact_email"?: string,"created_at"?: string,"id"?: string,"is_active"?: boolean,"kind"?: Database["public"]['Enums']["partner_kind"],"name"?: string,"share_bps"?: number,"share_months"?: number,"vetted_at"?: string | null,"vetting"?: Json | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "partners_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    }
                  ]
                },"payment_events": {
                  Row: {
                    "applied_at": string | null,"error": string | null,"payload": NonNullable<Json>,"provider_event_id": string,"received_at": string,"type": string
                  }
                  ComputedFields: never
                  Insert: {
                    "applied_at"?: string | null,"error"?: string | null,"payload": NonNullable<Json>,"provider_event_id": string,"received_at"?: string,"type": string
                  }
                  Update: {
                    "applied_at"?: string | null,"error"?: string | null,"payload"?: NonNullable<Json>,"provider_event_id"?: string,"received_at"?: string,"type"?: string
                  }
                  Relationships: [
                    
                  ]
                },"payments": {
                  Row: {
                    "amount_paise": number,"checked_at": string | null,"created_at": string,"date_id": string | null,"event_id": string | null,"id": string,"idempotency_key": string,"invoice_number": string | null,"order_created_at": string | null,"pay_by": string | null,"problem": string | null,"purpose": string,"raw": Json | null,"razorpay_order_id": string | null,"razorpay_payment_id": string | null,"receipt_seller": Json | null,"released_at": string | null,"slot_id": string | null,"status": Database["public"]['Enums']["payment_status"],"updated_at": string,"user_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "amount_paise": number,"checked_at"?: string | null,"created_at"?: string,"date_id"?: string | null,"event_id"?: string | null,"id"?: string,"idempotency_key": string,"invoice_number"?: string | null,"order_created_at"?: string | null,"pay_by"?: string | null,"problem"?: string | null,"purpose": string,"raw"?: Json | null,"razorpay_order_id"?: string | null,"razorpay_payment_id"?: string | null,"receipt_seller"?: Json | null,"released_at"?: string | null,"slot_id"?: string | null,"status"?: Database["public"]['Enums']["payment_status"],"updated_at"?: string,"user_id"?: string | null
                  }
                  Update: {
                    "amount_paise"?: number,"checked_at"?: string | null,"created_at"?: string,"date_id"?: string | null,"event_id"?: string | null,"id"?: string,"idempotency_key"?: string,"invoice_number"?: string | null,"order_created_at"?: string | null,"pay_by"?: string | null,"problem"?: string | null,"purpose"?: string,"raw"?: Json | null,"razorpay_order_id"?: string | null,"razorpay_payment_id"?: string | null,"receipt_seller"?: Json | null,"released_at"?: string | null,"slot_id"?: string | null,"status"?: Database["public"]['Enums']["payment_status"],"updated_at"?: string,"user_id"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "payments_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "dates"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "payments_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "kpi_intros"
      referencedColumns: ["date_id"]
    },{
      foreignKeyName: "payments_event_id_fkey"
      columns: ["event_id"]
isOneToOne: false
      referencedRelation: "events"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "payments_slot_id_fkey"
      columns: ["slot_id"]
isOneToOne: false
      referencedRelation: "venue_slots"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "payments_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "payments_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "payments_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"photos": {
                  Row: {
                    "created_at": string,"has_face": boolean | null,"height": number | null,"id": string,"matches_selfie": boolean | null,"moderation": Database["public"]['Enums']["moderation_status"],"moderation_labels": Json | null,"position": number,"rejection_reason": string | null,"storage_path": string,"user_id": string,"width": number | null
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"has_face"?: boolean | null,"height"?: number | null,"id"?: string,"matches_selfie"?: boolean | null,"moderation"?: Database["public"]['Enums']["moderation_status"],"moderation_labels"?: Json | null,"position": number,"rejection_reason"?: string | null,"storage_path": string,"user_id": string,"width"?: number | null
                  }
                  Update: {
                    "created_at"?: string,"has_face"?: boolean | null,"height"?: number | null,"id"?: string,"matches_selfie"?: boolean | null,"moderation"?: Database["public"]['Enums']["moderation_status"],"moderation_labels"?: Json | null,"position"?: number,"rejection_reason"?: string | null,"storage_path"?: string,"user_id"?: string,"width"?: number | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "photos_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "photos_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "photos_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"preferences": {
                  Row: {
                    "attribute": string,"importance": Database["public"]['Enums']["importance"],"updated_at": string,"user_id": string,"value": NonNullable<Json>
                  }
                  ComputedFields: never
                  Insert: {
                    "attribute": string,"importance"?: Database["public"]['Enums']["importance"],"updated_at"?: string,"user_id": string,"value": NonNullable<Json>
                  }
                  Update: {
                    "attribute"?: string,"importance"?: Database["public"]['Enums']["importance"],"updated_at"?: string,"user_id"?: string,"value"?: NonNullable<Json>
                  }
                  Relationships: [
                    {
      foreignKeyName: "preferences_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "preferences_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "preferences_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"private_details": {
                  Row: {
                    "doc_fingerprint": string | null,"doc_last4": string | null,"email": string | null,"legal_name": string | null,"marketing_opt_in": boolean,"phone_e164": string,"updated_at": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "doc_fingerprint"?: string | null,"doc_last4"?: string | null,"email"?: string | null,"legal_name"?: string | null,"marketing_opt_in"?: boolean,"phone_e164": string,"updated_at"?: string,"user_id": string
                  }
                  Update: {
                    "doc_fingerprint"?: string | null,"doc_last4"?: string | null,"email"?: string | null,"legal_name"?: string | null,"marketing_opt_in"?: boolean,"phone_e164"?: string,"updated_at"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "private_details_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "private_details_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "private_details_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"profile_prompts": {
                  Row: {
                    "answer": string,"created_at": string,"id": string,"moderation": Database["public"]['Enums']["moderation_status"],"position": number,"prompt_id": string,"rejection_reason": string | null,"shown_answer": string | null,"shown_prompt_id": string | null,"updated_at": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "answer": string,"created_at"?: string,"id"?: string,"moderation"?: Database["public"]['Enums']["moderation_status"],"position": number,"prompt_id": string,"rejection_reason"?: string | null,"shown_answer"?: string | null,"shown_prompt_id"?: string | null,"updated_at"?: string,"user_id": string
                  }
                  Update: {
                    "answer"?: string,"created_at"?: string,"id"?: string,"moderation"?: Database["public"]['Enums']["moderation_status"],"position"?: number,"prompt_id"?: string,"rejection_reason"?: string | null,"shown_answer"?: string | null,"shown_prompt_id"?: string | null,"updated_at"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "profile_prompts_prompt_id_fkey"
      columns: ["prompt_id"]
isOneToOne: false
      referencedRelation: "prompts"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "profile_prompts_shown_prompt_id_fkey"
      columns: ["shown_prompt_id"]
isOneToOne: false
      referencedRelation: "prompts"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "profile_prompts_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "profile_prompts_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "profile_prompts_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"profiles": {
                  Row: {
                    "area_id": string | null,"banned_from": Database["public"]['Enums']["onboarding_state"] | null,"birth_date": string | null,"city_code": string | null,"company": string | null,"cooldown_until": string | null,"created_at": string,"deleted_at": string | null,"deleted_from_state": Database["public"]['Enums']["onboarding_state"] | null,"diet": string | null,"drinking": string | null,"education": string | null,"erase_after": string | null,"erasing_at": string | null,"first_name": string,"gender": Database["public"]['Enums']["gender"] | null,"has_children": boolean | null,"height_cm": number | null,"id": string,"ignored_weeks": number,"inactive_notice": number,"inactive_notice_at": string | null,"intent": Database["public"]['Enums']["intent"] | null,"interested_in": (Database["public"]['Enums']["gender"])[],"invites_left": number,"is_reviewed": boolean,"is_test": boolean,"job_title": string | null,"languages": (string)[],"last_active_at": string,"last_intro_at": string | null,"onboarding_state": Database["public"]['Enums']["onboarding_state"],"paused_at": string | null,"private_photos": boolean,"profile_submitted_at": string | null,"rejected_final_at": string | null,"reliability": number,"religion": string | null,"review_note": string | null,"smoking": string | null,"suspend_reason": string | null,"suspended_at": string | null,"suspended_by": string | null,"updated_at": string,"wants_children": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "area_id"?: string | null,"banned_from"?: Database["public"]['Enums']["onboarding_state"] | null,"birth_date"?: string | null,"city_code"?: string | null,"company"?: string | null,"cooldown_until"?: string | null,"created_at"?: string,"deleted_at"?: string | null,"deleted_from_state"?: Database["public"]['Enums']["onboarding_state"] | null,"diet"?: string | null,"drinking"?: string | null,"education"?: string | null,"erase_after"?: string | null,"erasing_at"?: string | null,"first_name"?: string,"gender"?: Database["public"]['Enums']["gender"] | null,"has_children"?: boolean | null,"height_cm"?: number | null,"id": string,"ignored_weeks"?: number,"inactive_notice"?: number,"inactive_notice_at"?: string | null,"intent"?: Database["public"]['Enums']["intent"] | null,"interested_in"?: (Database["public"]['Enums']["gender"])[],"invites_left"?: number,"is_reviewed"?: boolean,"is_test"?: boolean,"job_title"?: string | null,"languages"?: (string)[],"last_active_at"?: string,"last_intro_at"?: string | null,"onboarding_state"?: Database["public"]['Enums']["onboarding_state"],"paused_at"?: string | null,"private_photos"?: boolean,"profile_submitted_at"?: string | null,"rejected_final_at"?: string | null,"reliability"?: number,"religion"?: string | null,"review_note"?: string | null,"smoking"?: string | null,"suspend_reason"?: string | null,"suspended_at"?: string | null,"suspended_by"?: string | null,"updated_at"?: string,"wants_children"?: string | null
                  }
                  Update: {
                    "area_id"?: string | null,"banned_from"?: Database["public"]['Enums']["onboarding_state"] | null,"birth_date"?: string | null,"city_code"?: string | null,"company"?: string | null,"cooldown_until"?: string | null,"created_at"?: string,"deleted_at"?: string | null,"deleted_from_state"?: Database["public"]['Enums']["onboarding_state"] | null,"diet"?: string | null,"drinking"?: string | null,"education"?: string | null,"erase_after"?: string | null,"erasing_at"?: string | null,"first_name"?: string,"gender"?: Database["public"]['Enums']["gender"] | null,"has_children"?: boolean | null,"height_cm"?: number | null,"id"?: string,"ignored_weeks"?: number,"inactive_notice"?: number,"inactive_notice_at"?: string | null,"intent"?: Database["public"]['Enums']["intent"] | null,"interested_in"?: (Database["public"]['Enums']["gender"])[],"invites_left"?: number,"is_reviewed"?: boolean,"is_test"?: boolean,"job_title"?: string | null,"languages"?: (string)[],"last_active_at"?: string,"last_intro_at"?: string | null,"onboarding_state"?: Database["public"]['Enums']["onboarding_state"],"paused_at"?: string | null,"private_photos"?: boolean,"profile_submitted_at"?: string | null,"rejected_final_at"?: string | null,"reliability"?: number,"religion"?: string | null,"review_note"?: string | null,"smoking"?: string | null,"suspend_reason"?: string | null,"suspended_at"?: string | null,"suspended_by"?: string | null,"updated_at"?: string,"wants_children"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "profiles_area_id_fkey"
      columns: ["area_id"]
isOneToOne: false
      referencedRelation: "areas"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "profiles_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    }
                  ]
                },"prompt_previous": {
                  Row: {
                    "answer": string,"profile_prompt_id": string,"prompt_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "answer": string,"profile_prompt_id": string,"prompt_id": string
                  }
                  Update: {
                    "answer"?: string,"profile_prompt_id"?: string,"prompt_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "prompt_previous_profile_prompt_id_fkey"
      columns: ["profile_prompt_id"]
isOneToOne: true
      referencedRelation: "profile_prompts"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "prompt_previous_prompt_id_fkey"
      columns: ["prompt_id"]
isOneToOne: false
      referencedRelation: "prompts"
      referencedColumns: ["id"]
    }
                  ]
                },"prompts": {
                  Row: {
                    "category": string,"id": string,"is_active": boolean,"question": string,"sort": number
                  }
                  ComputedFields: never
                  Insert: {
                    "category": string,"id": string,"is_active"?: boolean,"question": string,"sort"?: number
                  }
                  Update: {
                    "category"?: string,"id"?: string,"is_active"?: boolean,"question"?: string,"sort"?: number
                  }
                  Relationships: [
                    
                  ]
                },"rate_limits": {
                  Row: {
                    "bucket": string,"count": number,"user_id": string,"window_start": string
                  }
                  ComputedFields: never
                  Insert: {
                    "bucket": string,"count"?: number,"user_id": string,"window_start": string
                  }
                  Update: {
                    "bucket"?: string,"count"?: number,"user_id"?: string,"window_start"?: string
                  }
                  Relationships: [
                    
                  ]
                },"receipt_counters": {
                  Row: {
                    "fy": string,"last": number
                  }
                  ComputedFields: never
                  Insert: {
                    "fy": string,"last": number
                  }
                  Update: {
                    "fy"?: string,"last"?: number
                  }
                  Relationships: [
                    
                  ]
                },"refunds": {
                  Row: {
                    "amount_paise": number,"attempts": number,"checked_at": string | null,"claimed_at": string | null,"created_at": string,"created_by": string | null,"id": string,"last_error": string | null,"next_attempt_at": string | null,"note": string | null,"payment_id": string,"processed_at": string | null,"razorpay_refund_id": string | null,"reason": string,"status": string
                  }
                  ComputedFields: never
                  Insert: {
                    "amount_paise": number,"attempts"?: number,"checked_at"?: string | null,"claimed_at"?: string | null,"created_at"?: string,"created_by"?: string | null,"id"?: string,"last_error"?: string | null,"next_attempt_at"?: string | null,"note"?: string | null,"payment_id": string,"processed_at"?: string | null,"razorpay_refund_id"?: string | null,"reason": string,"status"?: string
                  }
                  Update: {
                    "amount_paise"?: number,"attempts"?: number,"checked_at"?: string | null,"claimed_at"?: string | null,"created_at"?: string,"created_by"?: string | null,"id"?: string,"last_error"?: string | null,"next_attempt_at"?: string | null,"note"?: string | null,"payment_id"?: string,"processed_at"?: string | null,"razorpay_refund_id"?: string | null,"reason"?: string,"status"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "refunds_payment_id_fkey"
      columns: ["payment_id"]
isOneToOne: false
      referencedRelation: "payments"
      referencedColumns: ["id"]
    }
                  ]
                },"report_evidence": {
                  Row: {
                    "captured_at": string,"messages": NonNullable<Json>,"profile": NonNullable<Json>,"report_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "captured_at"?: string,"messages"?: NonNullable<Json>,"profile"?: NonNullable<Json>,"report_id": string
                  }
                  Update: {
                    "captured_at"?: string,"messages"?: NonNullable<Json>,"profile"?: NonNullable<Json>,"report_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "report_evidence_report_id_fkey"
      columns: ["report_id"]
isOneToOne: true
      referencedRelation: "reports"
      referencedColumns: ["id"]
    }
                  ]
                },"report_notes": {
                  Row: {
                    "created_at": string,"id": string,"report_id": string,"staff_id": string | null,"text": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"id"?: string,"report_id": string,"staff_id"?: string | null,"text": string
                  }
                  Update: {
                    "created_at"?: string,"id"?: string,"report_id"?: string,"staff_id"?: string | null,"text"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "report_notes_report_id_fkey"
      columns: ["report_id"]
isOneToOne: false
      referencedRelation: "reports"
      referencedColumns: ["id"]
    }
                  ]
                },"reports": {
                  Row: {
                    "assigned_to": string | null,"by_member": boolean,"category": string,"context_id": string | null,"context_type": string,"created_at": string,"details": string | null,"holds": boolean,"id": string,"priority": Database["public"]['Enums']["report_priority"],"reported_id": string | null,"reporter_id": string | null,"resolution": string | null,"resolved_at": string | null,"resolved_by": string | null,"respond_by": string | null,"status": Database["public"]['Enums']["report_status"],"waiting_since": string | null,"no_show_claimant": string | null,"report_other_person": Json | null,"report_raised_by_staff": Json | null,"safety_report_item": Json | null
                  }
                  ComputedFields: "no_show_claimant" | "report_other_person" | "report_raised_by_staff" | "safety_report_item"
                  Insert: {
                    "assigned_to"?: string | null,"by_member"?: boolean,"category": string,"context_id"?: string | null,"context_type": string,"created_at"?: string,"details"?: string | null,"holds"?: boolean,"id"?: string,"priority"?: Database["public"]['Enums']["report_priority"],"reported_id"?: string | null,"reporter_id"?: string | null,"resolution"?: string | null,"resolved_at"?: string | null,"resolved_by"?: string | null,"respond_by"?: string | null,"status"?: Database["public"]['Enums']["report_status"],"waiting_since"?: string | null
                  }
                  Update: {
                    "assigned_to"?: string | null,"by_member"?: boolean,"category"?: string,"context_id"?: string | null,"context_type"?: string,"created_at"?: string,"details"?: string | null,"holds"?: boolean,"id"?: string,"priority"?: Database["public"]['Enums']["report_priority"],"reported_id"?: string | null,"reporter_id"?: string | null,"resolution"?: string | null,"resolved_at"?: string | null,"resolved_by"?: string | null,"respond_by"?: string | null,"status"?: Database["public"]['Enums']["report_status"],"waiting_since"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "reports_reported_id_fkey"
      columns: ["reported_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "reports_reported_id_fkey"
      columns: ["reported_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "reports_reported_id_fkey"
      columns: ["reported_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "reports_reporter_id_fkey"
      columns: ["reporter_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "reports_reporter_id_fkey"
      columns: ["reporter_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "reports_reporter_id_fkey"
      columns: ["reporter_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"review_times": {
                  Row: {
                    "decided_at": string,"id": number,"submitted_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "decided_at"?: string,"id"?: never,"submitted_at": string
                  }
                  Update: {
                    "decided_at"?: string,"id"?: never,"submitted_at"?: string
                  }
                  Relationships: [
                    
                  ]
                },"selfie_checks": {
                  Row: {
                    "asked_at": string,"asked_by": string | null,"decided_by": string | null,"done_at": string | null,"due_by": string,"id": string,"passed": boolean | null,"reason": string,"refusals": number,"refused_note": string | null,"selfie_at": string | null,"selfie_deleted_at": string | null,"staff_note": string | null,"uploaded_at": string | null,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "asked_at"?: string,"asked_by"?: string | null,"decided_by"?: string | null,"done_at"?: string | null,"due_by": string,"id"?: string,"passed"?: boolean | null,"reason": string,"refusals"?: number,"refused_note"?: string | null,"selfie_at"?: string | null,"selfie_deleted_at"?: string | null,"staff_note"?: string | null,"uploaded_at"?: string | null,"user_id": string
                  }
                  Update: {
                    "asked_at"?: string,"asked_by"?: string | null,"decided_by"?: string | null,"done_at"?: string | null,"due_by"?: string,"id"?: string,"passed"?: boolean | null,"reason"?: string,"refusals"?: number,"refused_note"?: string | null,"selfie_at"?: string | null,"selfie_deleted_at"?: string | null,"staff_note"?: string | null,"uploaded_at"?: string | null,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "selfie_checks_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "selfie_checks_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "selfie_checks_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"server_secrets": {
                  Row: {
                    "name": string,"value": string
                  }
                  ComputedFields: never
                  Insert: {
                    "name": string,"value": string
                  }
                  Update: {
                    "name"?: string,"value"?: string
                  }
                  Relationships: [
                    
                  ]
                },"service_samples": {
                  Row: {
                    "api_requests": number,"api_under_400": number,"at": string,"errors": number,"healthy_minutes": number,"minutes": number,"p95_ms": number | null,"requests": number,"slow_queries": number
                  }
                  ComputedFields: never
                  Insert: {
                    "api_requests": number,"api_under_400": number,"at": string,"errors": number,"healthy_minutes": number,"minutes": number,"p95_ms"?: number | null,"requests": number,"slow_queries"?: number
                  }
                  Update: {
                    "api_requests"?: number,"api_under_400"?: number,"at"?: string,"errors"?: number,"healthy_minutes"?: number,"minutes"?: number,"p95_ms"?: number | null,"requests"?: number,"slow_queries"?: number
                  }
                  Relationships: [
                    
                  ]
                },"share_links": {
                  Row: {
                    "created_at": string,"date_id": string,"expires_at": string,"revoked_at": string | null,"token": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"date_id": string,"expires_at": string,"revoked_at"?: string | null,"token"?: string,"user_id": string
                  }
                  Update: {
                    "created_at"?: string,"date_id"?: string,"expires_at"?: string,"revoked_at"?: string | null,"token"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "share_links_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "dates"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "share_links_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "kpi_intros"
      referencedColumns: ["date_id"]
    },{
      foreignKeyName: "share_links_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "share_links_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "share_links_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"slot_withdrawals": {
                  Row: {
                    "date_id": string,"slot_id": string,"was": Database["public"]['Enums']["date_status"],"withdrawn_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "date_id": string,"slot_id": string,"was": Database["public"]['Enums']["date_status"],"withdrawn_at"?: string
                  }
                  Update: {
                    "date_id"?: string,"slot_id"?: string,"was"?: Database["public"]['Enums']["date_status"],"withdrawn_at"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "slot_withdrawals_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "dates"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "slot_withdrawals_date_id_fkey"
      columns: ["date_id"]
isOneToOne: false
      referencedRelation: "kpi_intros"
      referencedColumns: ["date_id"]
    },{
      foreignKeyName: "slot_withdrawals_slot_id_fkey"
      columns: ["slot_id"]
isOneToOne: false
      referencedRelation: "venue_slots"
      referencedColumns: ["id"]
    }
                  ]
                },"sms_sends": {
                  Row: {
                    "created_at": string,"held": boolean,"id": string,"ip_hash": string | null,"member": boolean,"number_hash": string | null,"ok": boolean | null,"provider": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"held"?: boolean,"id"?: string,"ip_hash"?: string | null,"member"?: boolean,"number_hash"?: string | null,"ok"?: boolean | null,"provider": string
                  }
                  Update: {
                    "created_at"?: string,"held"?: boolean,"id"?: string,"ip_hash"?: string | null,"member"?: boolean,"number_hash"?: string | null,"ok"?: boolean | null,"provider"?: string
                  }
                  Relationships: [
                    
                  ]
                },"staff_claims": {
                  Row: {
                    "claimed_at": string,"item_id": string,"kind": string,"staff_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "claimed_at"?: string,"item_id": string,"kind": string,"staff_id": string
                  }
                  Update: {
                    "claimed_at"?: string,"item_id"?: string,"kind"?: string,"staff_id"?: string
                  }
                  Relationships: [
                    
                  ]
                },"staff_roles": {
                  Row: {
                    "granted_at": string,"granted_by": string | null,"revoked_at": string | null,"role": Database["public"]['Enums']["staff_role"],"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "granted_at"?: string,"granted_by"?: string | null,"revoked_at"?: string | null,"role": Database["public"]['Enums']["staff_role"],"user_id": string
                  }
                  Update: {
                    "granted_at"?: string,"granted_by"?: string | null,"revoked_at"?: string | null,"role"?: Database["public"]['Enums']["staff_role"],"user_id"?: string
                  }
                  Relationships: [
                    
                  ]
                },"support_followups": {
                  Row: {
                    "created_at": string,"id": string,"request_id": string,"text": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"id"?: string,"request_id": string,"text": string
                  }
                  Update: {
                    "created_at"?: string,"id"?: string,"request_id"?: string,"text"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "support_followups_request_id_fkey"
      columns: ["request_id"]
isOneToOne: false
      referencedRelation: "support_requests"
      referencedColumns: ["id"]
    }
                  ]
                },"support_replies": {
                  Row: {
                    "created_at": string,"id": string,"request_id": string,"staff_id": string | null,"text": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"id"?: string,"request_id": string,"staff_id"?: string | null,"text": string
                  }
                  Update: {
                    "created_at"?: string,"id"?: string,"request_id"?: string,"staff_id"?: string | null,"text"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "support_replies_request_id_fkey"
      columns: ["request_id"]
isOneToOne: false
      referencedRelation: "support_requests"
      referencedColumns: ["id"]
    }
                  ]
                },"support_requests": {
                  Row: {
                    "close_note": string | null,"closed_at": string | null,"closed_by": string | null,"created_at": string,"id": string,"message": string,"reference": string,"replied_at": string | null,"respond_by": string | null,"safety_matter": boolean,"status": string,"topic": string,"user_id": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "close_note"?: string | null,"closed_at"?: string | null,"closed_by"?: string | null,"created_at"?: string,"id"?: string,"message": string,"reference": string,"replied_at"?: string | null,"respond_by"?: string | null,"safety_matter"?: boolean,"status"?: string,"topic": string,"user_id"?: string | null
                  }
                  Update: {
                    "close_note"?: string | null,"closed_at"?: string | null,"closed_by"?: string | null,"created_at"?: string,"id"?: string,"message"?: string,"reference"?: string,"replied_at"?: string | null,"respond_by"?: string | null,"safety_matter"?: boolean,"status"?: string,"topic"?: string,"user_id"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "support_requests_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "support_requests_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "support_requests_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"travel_imports": {
                  Row: {
                    "at": string,"error": string | null,"id": number,"missed": number,"saved": number,"source": string
                  }
                  ComputedFields: never
                  Insert: {
                    "at"?: string,"error"?: string | null,"id"?: never,"missed": number,"saved": number,"source": string
                  }
                  Update: {
                    "at"?: string,"error"?: string | null,"id"?: never,"missed"?: number,"saved"?: number,"source"?: string
                  }
                  Relationships: [
                    
                  ]
                },"underage_refusals": {
                  Row: {
                    "at": string,"user_hash": string
                  }
                  ComputedFields: never
                  Insert: {
                    "at"?: string,"user_hash": string
                  }
                  Update: {
                    "at"?: string,"user_hash"?: string
                  }
                  Relationships: [
                    
                  ]
                },"venue_contacts": {
                  Row: {
                    "contact_email": string | null,"contact_name": string | null,"contact_phone": string | null,"venue_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "contact_email"?: string | null,"contact_name"?: string | null,"contact_phone"?: string | null,"venue_id": string
                  }
                  Update: {
                    "contact_email"?: string | null,"contact_name"?: string | null,"contact_phone"?: string | null,"venue_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "venue_contacts_venue_id_fkey"
      columns: ["venue_id"]
isOneToOne: true
      referencedRelation: "venues"
      referencedColumns: ["id"]
    }
                  ]
                },"venue_slots": {
                  Row: {
                    "booked": number,"cancelled_at": string | null,"capacity": number,"duration_min": number,"id": string,"starts_at": string,"venue_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "booked"?: number,"cancelled_at"?: string | null,"capacity"?: number,"duration_min"?: number,"id"?: string,"starts_at": string,"venue_id": string
                  }
                  Update: {
                    "booked"?: number,"cancelled_at"?: string | null,"capacity"?: number,"duration_min"?: number,"id"?: string,"starts_at"?: string,"venue_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "venue_slots_venue_id_fkey"
      columns: ["venue_id"]
isOneToOne: false
      referencedRelation: "venues"
      referencedColumns: ["id"]
    }
                  ]
                },"venues": {
                  Row: {
                    "address": string,"area_id": string,"city_code": string,"created_at": string,"first_date_menu": string | null,"id": string,"is_active": boolean,"is_test": boolean,"location": unknown,"name": string,"partner_id": string | null,"photo_path": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "address": string,"area_id": string,"city_code": string,"created_at"?: string,"first_date_menu"?: string | null,"id"?: string,"is_active"?: boolean,"is_test"?: boolean,"location"?: unknown,"name": string,"partner_id"?: string | null,"photo_path"?: string | null
                  }
                  Update: {
                    "address"?: string,"area_id"?: string,"city_code"?: string,"created_at"?: string,"first_date_menu"?: string | null,"id"?: string,"is_active"?: boolean,"is_test"?: boolean,"location"?: unknown,"name"?: string,"partner_id"?: string | null,"photo_path"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "venues_area_id_fkey"
      columns: ["area_id"]
isOneToOne: false
      referencedRelation: "areas"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "venues_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    },{
      foreignKeyName: "venues_partner_id_fkey"
      columns: ["partner_id"]
isOneToOne: false
      referencedRelation: "partners"
      referencedColumns: ["id"]
    }
                  ]
                },"verifications": {
                  Row: {
                    "attempts": number,"call_note": string | null,"call_note_by": string | null,"completed_at": string | null,"created_at": string,"dob": string | null,"doc_gender": string | null,"doc_kind": string | null,"face_match_score": number | null,"failure_reason": string | null,"id": string,"last_call_at": string | null,"liveness_passed": boolean | null,"missed_calls": number,"name_match": boolean | null,"next_check_at": string | null,"provider": string,"provider_ref": string,"provider_state": NonNullable<Json>,"review_note": string | null,"reviewed_by": string | null,"selfie_at": string | null,"selfie_deleted_at": string | null,"status": Database["public"]['Enums']["verification_status"],"step": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "attempts"?: number,"call_note"?: string | null,"call_note_by"?: string | null,"completed_at"?: string | null,"created_at"?: string,"dob"?: string | null,"doc_gender"?: string | null,"doc_kind"?: string | null,"face_match_score"?: number | null,"failure_reason"?: string | null,"id"?: string,"last_call_at"?: string | null,"liveness_passed"?: boolean | null,"missed_calls"?: number,"name_match"?: boolean | null,"next_check_at"?: string | null,"provider": string,"provider_ref": string,"provider_state"?: NonNullable<Json>,"review_note"?: string | null,"reviewed_by"?: string | null,"selfie_at"?: string | null,"selfie_deleted_at"?: string | null,"status"?: Database["public"]['Enums']["verification_status"],"step"?: string,"user_id": string
                  }
                  Update: {
                    "attempts"?: number,"call_note"?: string | null,"call_note_by"?: string | null,"completed_at"?: string | null,"created_at"?: string,"dob"?: string | null,"doc_gender"?: string | null,"doc_kind"?: string | null,"face_match_score"?: number | null,"failure_reason"?: string | null,"id"?: string,"last_call_at"?: string | null,"liveness_passed"?: boolean | null,"missed_calls"?: number,"name_match"?: boolean | null,"next_check_at"?: string | null,"provider"?: string,"provider_ref"?: string,"provider_state"?: NonNullable<Json>,"review_note"?: string | null,"reviewed_by"?: string | null,"selfie_at"?: string | null,"selfie_deleted_at"?: string | null,"status"?: Database["public"]['Enums']["verification_status"],"step"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "verifications_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "verifications_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "verifications_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"waitlist": {
                  Row: {
                    "admitted_at": string | null,"city_code": string,"created_at": string,"gender": Database["public"]['Enums']["gender"] | null,"id": string,"phone_e164": string,"sent_back_at": string | null,"source": string | null,"waitlist_band": string | null
                  }
                  ComputedFields: "waitlist_band"
                  Insert: {
                    "admitted_at"?: string | null,"city_code": string,"created_at"?: string,"gender"?: Database["public"]['Enums']["gender"] | null,"id"?: string,"phone_e164": string,"sent_back_at"?: string | null,"source"?: string | null
                  }
                  Update: {
                    "admitted_at"?: string | null,"city_code"?: string,"created_at"?: string,"gender"?: Database["public"]['Enums']["gender"] | null,"id"?: string,"phone_e164"?: string,"sent_back_at"?: string | null,"source"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "waitlist_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    }
                  ]
                }
          }
          Views: {
            "kpi_intros": {
                  Row: {
                    "a_id": string,"b_id": string,"booked": boolean | null,"both_showed": boolean | null,"city_code": string,"confirmed_at": string | null,"date_id": string | null,"date_status": Database["public"]['Enums']["date_status"] | null,"id": string,"meet_again": boolean | null,"mutual_at": string | null,"over": boolean | null,"sent_at": string | null,"starts_at": string | null
                  }
                  ComputedFields: never
                  Relationships: [
                    {
      foreignKeyName: "introductions_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_a_id_fkey"
      columns: ["a_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "kpi_members"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_b_id_fkey"
      columns: ["b_id"]
isOneToOne: false
      referencedRelation: "public_profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "introductions_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    }
                  ]
                },"kpi_members": {
                  Row: {
                    "approved_at": string | null,"city_code": string | null,"first_intro_at": string | null,"gender": Database["public"]['Enums']["gender"] | null,"id": string,"onboarding_state": Database["public"]['Enums']["onboarding_state"],"verified_at": string | null
                  }
                  ComputedFields: never
                  Insert: {
                           "approved_at"?: never,"city_code"?: string | null,"first_intro_at"?: never,"gender"?: Database["public"]['Enums']["gender"] | null,"id"?: string | null,"onboarding_state"?: Database["public"]['Enums']["onboarding_state"] | null,"verified_at"?: never
                         }
                        Update: {
                           "approved_at"?: never,"city_code"?: string | null,"first_intro_at"?: never,"gender"?: Database["public"]['Enums']["gender"] | null,"id"?: string | null,"onboarding_state"?: Database["public"]['Enums']["onboarding_state"] | null,"verified_at"?: never
                         }
                        Relationships: [
                    {
      foreignKeyName: "profiles_city_code_fkey"
      columns: ["city_code"]
isOneToOne: false
      referencedRelation: "cities"
      referencedColumns: ["code"]
    }
                  ]
                },"public_profiles": {
                  Row: {
                    "age": number | null,"area": string | null,"company": string | null,"diet": string | null,"drinking": string | null,"education": string | null,"first_name": string,"height_cm": number | null,"id": string,"intent": Database["public"]['Enums']["intent"] | null,"job_title": string | null,"languages": (string)[],"private_photos": boolean,"religion": string | null,"smoking": string | null,"verified": boolean | null,"wants_children": string | null
                  }
                  ComputedFields: never
                  Relationships: [
                    
                  ]
                }
          }
          Functions: {
            "accept_consents":
{ Args: { "notice_version": string,"purposes": (string)[] }; Returns: undefined
                           },
"access_review_state":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"access_review_watch":
{ Args: { "p_now"?: string }; Returns: undefined
                           },
"account_by_email":
{ Args: { "p_email": string }; Returns: Json
                           },
"add_share":
{ Args: { "p_payment_id": string }; Returns: undefined
                           },
"admin_access_review":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_access_reviewed":
{ Args: { "note"?: string }; Returns: Json
                           },
"admin_ack_alert":
{ Args: { "alert_id": string }; Returns: undefined
                           },
"admin_admit_one":
{ Args: { "waitlist_id": string }; Returns: Json
                           },
"admin_approve_all":
{ Args: { "min_score"?: number,"run_id": string }; Returns: Json
                           },
"admin_area_save":
{ Args: { "area_id"?: string,"city_code": string,"lat": number,"lng": number,"name": string }; Returns: Json
                           },
"admin_areas":
{ Args: { "city_code": string }; Returns: Json
                           },
"admin_ask_new_selfie":
{ Args: { "note": string,"user_id": string }; Returns: Json
                           },
"admin_ban":
{ Args: { "reason": string,"user_id": string }; Returns: Json
                           },
"admin_banned_face_path":
{ Args: { "face_id": string }; Returns: string
                           },
"admin_breach_notices":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_breach_preview":
{ Args: { "people"?: (string)[] }; Returns: Json
                           },
"admin_breach_retry":
{ Args: { "notice_id": string }; Returns: number
                           },
"admin_breach_send":
{ Args: { "message": string,"people"?: (string)[],"subject": string }; Returns: Json
                           },
"admin_cafe_attendance":
{ Args: { "date_ids": (string)[] }; Returns: Json
                           },
"admin_cafe_no_shows":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_cancel_date":
{ Args: { "date_id": string,"note": string }; Returns: Json
                           },
"admin_checkin_claim":
{ Args: { "checkin_id": string,"take_over"?: boolean }; Returns: Json
                           },
"admin_checkin_resolve":
{ Args: { "checkin_id": string,"note": string,"outcome": string }; Returns: undefined
                           },
"admin_city_json":
{ Args: { "p_city": Omit<Database["public"]['Tables']["cities"]['Row'], Database["public"]['Tables']["cities"]['ComputedFields']> }; Returns: Json
                           },
"admin_city_pool":
{ Args: { "city_code": string }; Returns: Json
                           },
"admin_city_set":
{ Args: { "city_code": string,"is_open"?: boolean,"max_male_share"?: number,"require_pair_review"?: boolean,"weekly_matching_open"?: boolean }; Returns: Json
                           },
"admin_claim":
{ Args: { "item_id": string,"kind": string,"take_over"?: boolean }; Returns: Json
                           },
"admin_close_underage":
{ Args: { "dob"?: string,"reason": string,"report_id"?: string,"user_id": string }; Returns: Json
                           },
"admin_closed_incidents":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_config":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_config_check":
{ Args: { "key": string,"value": Json }; Returns: string
                           },
"admin_config_set":
{ Args: { "key": string,"value": Json }; Returns: Json
                           },
"admin_create_intro":
{ Args: { "a_id": string,"b_id": string,"note_for_a": string,"note_for_b": string }; Returns: Json
                           },
"admin_data_requests":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_date_feedback":
{ Args: { "before"?: string,"city_code"?: string,"show"?: string }; Returns: Json
                           },
"admin_decide_selfie_check":
{ Args: { "check_id": string,"note"?: string,"passed": boolean }; Returns: Json
                           },
"admin_delete_member":
{ Args: { "reason": string,"user_id": string }; Returns: Json
                           },
"admin_erase_member":
{ Args: { "reason": string,"user_id": string }; Returns: Json
                           },
"admin_event_cancel":
{ Args: { "event_id": string,"reason": string }; Returns: undefined
                           },
"admin_event_decide":
{ Args: { "decision": string,"event_id": string,"note"?: string }; Returns: Json
                           },
"admin_event_edit":
{ Args: { "description"?: string,"event_id": string,"title": string }; Returns: undefined
                           },
"admin_event_guests":
{ Args: { "event_id": string }; Returns: Json
                           },
"admin_event_venue_open":
{ Args: { "event_id": string }; Returns: undefined
                           },
"admin_events":
{ Args: { "city_code"?: string }; Returns: Json
                           },
"admin_events_past":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_events_queue":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_export_file":
{ Args: { "request_id": string }; Returns: string
                           },
"admin_face_check":
{ Args: { "selfie_id": string }; Returns: Json
                           },
"admin_fairness":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_flag_set":
{ Args: { "city_code": string,"enabled": boolean,"key": string }; Returns: Json
                           },
"admin_hand_candidates":
{ Args: { "user_id": string }; Returns: Json
                           },
"admin_home":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_identity":
{ Args: { "user_id": string }; Returns: Json
                           },
"admin_identity_correct":
{ Args: { "dob": string,"doc_gender": string,"legal_name": string,"reason": string,"user_id": string }; Returns: undefined
                           },
"admin_incident":
{ Args: { "checkin_id": string }; Returns: Json
                           },
"admin_lift_penalty":
{ Args: { "date_id"?: string,"note": string,"user_id": string }; Returns: Json
                           },
"admin_match_member":
{ Args: { "user_id": string }; Returns: Json
                           },
"admin_match_run":
{ Args: { "run_id": string }; Returns: Json
                           },
"admin_match_search":
{ Args: { "city_code": string,"q": string }; Returns: Json
                           },
"admin_match_wants":
{ Args: { "user_ids": (string)[],"with_id"?: string }; Returns: Json
                           },
"admin_member":
{ Args: { "user_id": string }; Returns: Json
                           },
"admin_member_payments":
{ Args: { "user_id": string }; Returns: Json
                           },
"admin_member_search":
{ Args: { "q": string }; Returns: Json
                           },
"admin_member_standing":
{ Args: { "user_id": string }; Returns: Json
                           },
"admin_members_by_state":
{ Args: { "state"?: string }; Returns: Json
                           },
"admin_message_member":
{ Args: { "text": string,"user_id": string }; Returns: undefined
                           },
"admin_metrics":
{ Args: { "city_code"?: string,"from_date"?: string,"to_date"?: string }; Returns: Json
                           },
"admin_moderate":
{ Args: { "decision": string,"queue_id": string,"reason"?: string }; Returns: undefined
                           },
"admin_moderate_to_safety":
{ Args: { "category": string,"note": string,"queue_id": string }; Returns: Json
                           },
"admin_moderation_extras":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_moderation_queue":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_no_show_decide":
{ Args: { "decision": string,"note": string,"report_id": string }; Returns: Json
                           },
"admin_pair_action":
{ Args: { "action": string,"intro_id": string,"keep_id"?: string,"note_for_a"?: string,"note_for_b"?: string,"swap_with"?: string }; Returns: Json
                           },
"admin_pair_profiles":
{ Args: { "intro_id": string }; Returns: Json
                           },
"admin_partner_json":
{ Args: { "p_partner_id": string }; Returns: Json
                           },
"admin_partner_save":
{ Args: { "partner": Json }; Returns: Json
                           },
"admin_partner_user_remove":
{ Args: { "user_id": string }; Returns: undefined
                           },
"admin_partner_users":
{ Args: { "partner_id": string }; Returns: Json
                           },
"admin_partner_vet":
{ Args: { "checklist": Json,"partner_id": string }; Returns: Json
                           },
"admin_partners":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_payment_json":
{ Args: { "p_payment_id": string }; Returns: Json
                           },
"admin_payments":
{ Args: { "q"?: string,"status"?: string }; Returns: Json
                           },
"admin_refund":
{ Args: { "amount_paise": number,"note": string,"payment_id": string }; Returns: Json
                           },
"admin_reopen_profile":
{ Args: { "note": string,"user_id": string }; Returns: undefined
                           },
"admin_report":
{ Args: { "report_id": string }; Returns: Json
                           },
"admin_report_action":
{ Args: { "action": string,"note"?: string,"report_id": string }; Returns: Json
                           },
"admin_report_reopen":
{ Args: { "note": string,"report_id": string }; Returns: Json
                           },
"admin_report_update":
{ Args: { "note"?: string,"priority"?: Database["public"]['Enums']["report_priority"],"report_id": string,"waiting"?: boolean }; Returns: Json
                           },
"admin_request_export":
{ Args: { "reason": string,"user_id": string }; Returns: Json
                           },
"admin_restricted_members":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_review_decided":
{ Args: { "user_id": string }; Returns: Json
                           },
"admin_review_flag":
{ Args: { "category": string,"note": string,"user_id": string }; Returns: Json
                           },
"admin_review_profile":
{ Args: { "decision": string,"reason"?: string,"seen_edits"?: string,"user_id": string }; Returns: Json
                           },
"admin_review_queue":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_review_selfie":
{ Args: { "user_id": string }; Returns: string
                           },
"admin_review_stats":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_runs":
{ Args: { "city_code"?: string }; Returns: Json
                           },
"admin_safety_holders":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_safety_queue":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_selfie_check":
{ Args: { "check_id": string }; Returns: Json
                           },
"admin_selfie_check_path":
{ Args: { "check_id": string }; Returns: string
                           },
"admin_selfie_checks":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_send_drop":
{ Args: { "run_id": string }; Returns: Json
                           },
"admin_sent_to_safety":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_service_levels":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_slot_cancel":
{ Args: { "reason": string,"slot_id": string }; Returns: Json
                           },
"admin_slot_history":
{ Args: { "slot_id": string }; Returns: Json
                           },
"admin_staff":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_staff_mfa_reset":
{ Args: { "user_id": string }; Returns: Json
                           },
"admin_staff_revoke":
{ Args: { "role": Database["public"]['Enums']["staff_role"],"user_id": string }; Returns: undefined
                           },
"admin_support_close":
{ Args: { "reason": string,"request_id": string }; Returns: undefined
                           },
"admin_support_closed":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_support_queue":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_support_reply":
{ Args: { "close"?: boolean,"request_id": string,"seen_replies"?: number,"text": string }; Returns: undefined
                           },
"admin_suspend":
{ Args: { "reason": string,"user_id": string }; Returns: Json
                           },
"admin_swap_candidates":
{ Args: { "intro_id": string,"keep_id": string }; Returns: Json
                           },
"admin_travel_set":
{ Args: { "times": Json }; Returns: Json
                           },
"admin_travel_status":
{ Args: { "city_code": string }; Returns: Json
                           },
"admin_unban":
{ Args: { "note": string,"user_id": string }; Returns: Json
                           },
"admin_unmatched":
{ Args: { "city_code": string }; Returns: Json
                           },
"admin_unsuspend":
{ Args: { "note": string,"user_id": string }; Returns: Json
                           },
"admin_venue_json":
{ Args: { "p_venue_id": string }; Returns: Json
                           },
"admin_venue_save":
{ Args: { "venue": Json }; Returns: Json
                           },
"admin_venue_slots":
{ Args: { "from"?: string,"venue_id": string }; Returns: Json
                           },
"admin_venue_slots_bulk":
{ Args: { "capacity": number,"duration_min"?: number,"from_date": string,"times": (string)[],"venue_id": string,"weekdays": (number)[],"weeks": number }; Returns: Json
                           },
"admin_venues":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_verification_missed":
{ Args: { "note"?: string,"verification_id": string }; Returns: Json
                           },
"admin_verification_queue":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_verify_member":
{ Args: { "decision": string,"dob"?: string,"doc_gender"?: string,"doc_kind"?: string,"doc_last4"?: string,"face_matches"?: boolean,"legal_name"?: string,"reason"?: string,"verification_id": string }; Returns: Json
                           },
"admin_waitlist":
{ Args: { "city_code": string }; Returns: Json
                           },
"admin_week_run":
{ Args: { "city_code": string }; Returns: Json
                           },
"admit_all_waitlists":
{ Args: Record<PropertyKey, never>; Returns: undefined
                           },
"admit_waitlist":
{ Args: { "p_city": string }; Returns: number
                           },
"age_is_matched":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"alert_event_held":
{ Args: { "p_event_id": string,"p_why": string }; Returns: undefined
                           },
"alert_roles":
{ Args: { "p_kind": string,"p_severity": string }; Returns: (Database["public"]['Enums']["staff_role"])[]
                           },
"answer_no_show":
{ Args: { "date_id": string,"note"?: string,"was_there": boolean }; Returns: Json
                           },
"api_error":
{ Args: { "p_code": string,"p_detail": string,"p_status": number }; Returns: Json
                           },
"apply_capture":
{ Args: { "p_pay": Json }; Returns: string
                           },
"apply_no_show":
{ Args: { "p_claimant": string,"p_date_id": string }; Returns: undefined
                           },
"apply_payment_event":
{ Args: { "p_event": Json }; Returns: string
                           },
"apply_refund":
{ Args: { "p_refund": Json }; Returns: string
                           },
"apply_verification_result":
{ Args: { "p_dob"?: string,"p_doc_last4"?: string,"p_face_score"?: number,"p_failure_reason"?: string,"p_gender"?: string,"p_legal_name"?: string,"p_liveness": boolean,"p_name_match"?: boolean,"p_passed": boolean,"p_provider_ref": string }; Returns: Json
                           },
"ask_for_feedback":
{ Args: { "p_now"?: string }; Returns: number
                           },
"ask_new_selfie":
{ Args: { "p_by"?: string,"p_note"?: string,"p_reason": string,"p_user_id": string }; Returns: string
                           },
"ask_yearly_selfies":
{ Args: { "p_now"?: string }; Returns: number
                           },
"attempts_in_window":
{ Args: { "p_bucket": string,"p_key": string,"p_window_seconds": number }; Returns: number
                           },
"attendance_dates":
{ Args: Record<PropertyKey, never>; Returns: {
              "date_id": string,"intro_id": string,"partner_id": string,"starts_at": string,"venue": string
            }[]
                           },
"audit":
{ Args: { "p_action": string,"p_actor_kind": string,"p_meta"?: Json,"p_target_id"?: string,"p_target_type"?: string }; Returns: undefined
                           },
"auth_attempt":
{ Args: { "p_key": string,"p_limit": number,"p_window_seconds": number }; Returns: boolean
                           },
"auth_attempt_settle":
{ Args: { "p_key": string,"p_outcome": string }; Returns: undefined
                           },
"ban_member":
{ Args: { "p_reason": string,"p_staff": string,"p_user_id": string }; Returns: Json
                           },
"banned_face_failed":
{ Args: { "p_id": string }; Returns: undefined
                           },
"banned_face_forgotten":
{ Args: { "p_id": string }; Returns: undefined
                           },
"banned_face_json":
{ Args: { "p_face": Omit<Database["public"]['Tables']["banned_faces"]['Row'], Database["public"]['Tables']["banned_faces"]['ComputedFields']>,"p_similarity": number }; Returns: Json
                           },
"banned_face_kept":
{ Args: { "p_face_id"?: string,"p_id": string,"p_image_path": string }; Returns: undefined
                           },
"block_user":
{ Args: { "blocked_id": string }; Returns: undefined
                           },
"book_date":
{ Args: { "date_id": string,"slot_id": string }; Returns: Json
                           },
"book_paid_date":
{ Args: { "p_payment_id": string }; Returns: string
                           },
"breach_audience":
{ Args: { "p_people": (string)[] }; Returns: {
              "email": string,"given": (string)[],"has_device": boolean,"user_id": string
            }[]
                           },
"breach_contact":
{ Args: { "p_given": string }; Returns: string
                           },
"breach_contact_line":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"cafe_addresses":
{ Args: { "p_venue_id": string }; Returns: string[]
                           },
"cafe_when":
{ Args: { "p_at": string }; Returns: string
                           },
"caller_is_open":
{ Args: Record<PropertyKey, never>; Returns: boolean
                           },
"caller_is_test":
{ Args: Record<PropertyKey, never>; Returns: boolean
                           },
"can_handle_support":
{ Args: { "p_request_id": string }; Returns: boolean
                           },
"can_see_photos":
{ Args: { "target": string }; Returns: boolean
                           },
"can_see_profile":
{ Args: { "target": string }; Returns: boolean
                           },
"cancel_booking":
{ Args: { "p_canceller"?: string,"p_canceller_refund"?: string,"p_date_id": string,"p_discreet"?: boolean,"p_kind": string,"p_reason"?: string }; Returns: undefined
                           },
"cancel_date":
{ Args: { "date_id": string,"expected_refund"?: string,"reason"?: string }; Returns: Json
                           },
"cancel_event":
{ Args: { "p_event_id": string,"p_reason": string }; Returns: undefined
                           },
"cancel_is_late":
{ Args: { "p_slot_id": string }; Returns: boolean
                           },
"cancel_stale_intros":
{ Args: { "p_city": string,"p_test"?: boolean,"p_week_start": string }; Returns: number
                           },
"cancel_warning":
{ Args: { "date_id": string }; Returns: Json
                           },
"cfg":
{ Args: { "p_key": string }; Returns: Json
                           },
"chat_close":
{ Args: { "p_now"?: string }; Returns: Json
                           },
"chat_is_open":
{ Args: { "p_conversation_id": string }; Returns: boolean
                           },
"chat_message_json":
{ Args: { "p_message_id": string,"p_viewer": string }; Returns: Json
                           },
"chat_normalise":
{ Args: { "p_text": string,"p_words"?: boolean }; Returns: string
                           },
"check_code":
{ Args: { "code": string }; Returns: Json
                           },
"check_main_photo":
{ Args: { "p_user_id": string }; Returns: undefined
                           },
"check_photo_change":
{ Args: { "p_user_id": string }; Returns: undefined
                           },
"check_slot_supply":
{ Args: { "p_city": string,"p_now"?: string }; Returns: number
                           },
"checkin":
{ Args: { "answer": string,"date_id": string }; Returns: Json
                           },
"claim_access_changes":
{ Args: { "p_limit"?: number }; Returns: Json
                           },
"claim_alerts":
{ Args: { "p_limit"?: number }; Returns: {
              "acked_at": string | null,
"acked_by": string | null,
"context": NonNullable<Json>,
"created_at": string,
"dedupe_key": string,
"id": string,
"kind": string,
"next_send_at": string | null,
"resolved_at": string | null,
"sent_count": number,
"severity": string,
"text": string
            }[]
                          SetofOptions: {
        from: "*"
        to: "ops_alerts"
        isOneToOne: false
        isSetofReturn: true
      } },
"claim_banned_faces":
{ Args: { "p_index": boolean,"p_limit"?: number }; Returns: Json
                           },
"claim_chat_screen":
{ Args: { "p_limit"?: number }; Returns: Json
                           },
"claim_emails":
{ Args: { "p_limit"?: number }; Returns: Json
                           },
"claim_erasures":
{ Args: { "p_limit"?: number }; Returns: Json
                           },
"claim_exports":
{ Args: { "p_limit"?: number }; Returns: Json
                           },
"claim_json":
{ Args: { "p_item_id": string,"p_kind": string }; Returns: Json
                           },
"claim_payment_checks":
{ Args: { "p_limit"?: number,"p_now"?: string }; Returns: Json
                           },
"claim_push":
{ Args: { "p_limit"?: number }; Returns: Json
                           },
"claim_refund_checks":
{ Args: { "p_limit"?: number,"p_now"?: string }; Returns: Json
                           },
"claim_refunds":
{ Args: { "p_limit"?: number }; Returns: Json
                           },
"claim_verification_checks":
{ Args: { "p_limit"?: number }; Returns: Json
                           },
"claimed_by_another":
{ Args: { "p_item_id": string,"p_kind": string }; Returns: boolean
                           },
"client_ip":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"close_expired_intros":
{ Args: Record<PropertyKey, never>; Returns: undefined
                           },
"close_member":
{ Args: { "p_kind": string,"p_user_id": string }; Returns: number
                           },
"closed_day_events":
{ Args: { "p_from": string,"p_partner_id": string,"p_to": string }; Returns: {
              "age_max": number | null,
"age_min": number | null,
"approved_at": string | null,
"cancel_reason": string | null,
"cancelled_at": string | null,
"capacity": number,
"city_code": string,
"created_at": string,
"description": string | null,
"ends_at": string,
"id": string,
"image_path": string | null,
"is_test": boolean,
"partner_id": string,
"pending_change": Json | null,
"pending_submitted_at": string | null,
"picks_close_at": string,
"price_paise": number,
"review_note": string | null,
"shut_cleared": (string)[],
"starts_at": string,
"submitted_at": string | null,
"target_women_share": number | null,
"title": string,
"venue_id": string | null,
"venue_shut_at": string | null
            }[]
                          SetofOptions: {
        from: "*"
        to: "events"
        isOneToOne: false
        isSetofReturn: true
      } },
"code_info":
{ Args: { "p_code": string }; Returns: Json
                           },
"config_problem":
{ Args: { "p_key": string,"p_value": Json }; Returns: string
                           },
"confirm_booking":
{ Args: { "p_actor"?: string,"p_date_id": string }; Returns: undefined
                           },
"confirm_email":
{ Args: { "code": string }; Returns: Json
                           },
"consume_rate_limit":
{ Args: { "p_bucket": string,"p_limit": number,"p_user_id": string,"p_window_seconds": number }; Returns: boolean
                           },
"contact_detail_in":
{ Args: { "p_text": string }; Returns: string
                           },
"contact_ended_by":
{ Args: { "p_about": string,"p_by": string }; Returns: boolean
                           },
"contact_support":
{ Args: { "message": string,"topic": string }; Returns: Json
                           },
"count_chat_strikes":
{ Args: { "p_conversation_id": string,"p_user_id": string }; Returns: undefined
                           },
"create_date":
{ Args: { "p_intro_id": string }; Returns: string
                           },
"create_invite":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"create_share_link":
{ Args: { "date_id": string }; Returns: Json
                           },
"cron_max_gap":
{ Args: { "p_schedule": string }; Returns: string
                           },
"current_partner_id":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"data_handling":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"date_can_be_arranged":
{ Args: { "p_date_id": string }; Returns: boolean
                           },
"date_card":
{ Args: { "p_date_id": string,"p_viewer": string }; Returns: Json
                           },
"date_chat_state":
{ Args: { "p_date_id": string,"p_user_id": string }; Returns: Record<string, unknown>
                           },
"date_clock":
{ Args: { "p_now"?: string }; Returns: Json
                           },
"date_members":
{ Args: { "p_date_id": string }; Returns: string[]
                           },
"date_options":
{ Args: { "p_date_id": string,"p_viewer": string }; Returns: Json
                           },
"date_payer":
{ Args: { "p_other": string,"p_picker": string }; Returns: string
                           },
"date_showed":
{ Args: { "p_date_id": string,"p_said": boolean,"p_user_id": string }; Returns: boolean
                           },
"date_under_way":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"delete_account":
{ Args: { "p_even_with_date"?: boolean,"p_user_id": string }; Returns: Json
                           },
"delete_photo":
{ Args: { "photo_id": string }; Returns: string
                           },
"drop_at":
{ Args: { "p_date": string }; Returns: string
                           },
"drop_clock":
{ Args: { "p_now"?: string }; Returns: undefined
                           },
"drop_watch":
{ Args: { "p_now"?: string }; Returns: undefined
                           },
"drop_week_taken":
{ Args: { "p_city": string,"p_date": string }; Returns: boolean
                           },
"email_available":
{ Args: Record<PropertyKey, never>; Returns: boolean
                           },
"email_link_allowed":
{ Args: { "p_token_hash": string }; Returns: boolean
                           },
"end_contact":
{ Args: { "p_actor"?: string,"p_one": string,"p_two": string }; Returns: number
                           },
"enqueue_notification":
{ Args: { "p_channel"?: Database["public"]['Enums']["notif_channel"],"p_kind": string,"p_payload"?: Json,"p_scheduled_for"?: string,"p_urgent"?: boolean,"p_user_id": string }; Returns: string
                           },
"erase_member":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"erase_old_evidence":
{ Args: { "p_now"?: string }; Returns: number
                           },
"erasure_is_held":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"event_clock":
{ Args: { "p_now"?: string }; Returns: Json
                           },
"event_field":
{ Args: { "bad": (string)[],"p_form": Json,"p_key": string,"p_stored": string,"p_type": string }; Returns: Record<string, unknown>
                           },
"event_for_member":
{ Args: { "p_event": Omit<Database["public"]['Tables']["events"]['Row'], Database["public"]['Tables']["events"]['ComputedFields']>,"p_user_id": string }; Returns: boolean
                           },
"event_has_room":
{ Args: { "p_event": Omit<Database["public"]['Tables']["events"]['Row'], Database["public"]['Tables']["events"]['ComputedFields']>,"p_gender": Database["public"]['Enums']["gender"],"p_now"?: string }; Returns: boolean
                           },
"event_json":
{ Args: { "p_event_id": string,"p_viewer": string }; Returns: Json
                           },
"event_peers":
{ Args: { "p_event_id"?: string,"p_one": string,"p_two": string }; Returns: boolean
                           },
"event_pickable":
{ Args: { "p_city": string,"p_other": string,"p_viewer": string }; Returns: boolean
                           },
"excluded_shares":
{ Args: { "p_user_id": string }; Returns: Json
                           },
"export_checks":
{ Args: { "p_user_id": string }; Returns: Json
                           },
"export_data":
{ Args: { "p_user_id": string }; Returns: Json
                           },
"export_data_all":
{ Args: { "p_user_id": string }; Returns: Json
                           },
"export_data_before_cafes":
{ Args: { "p_user_id": string }; Returns: Json
                           },
"export_expires_at":
{ Args: { "p_completed_at": string }; Returns: string
                           },
"export_file":
{ Args: { "p_request_id": string,"p_user_id": string }; Returns: string
                           },
"exports_due_for_deletion":
{ Args: { "p_limit"?: number }; Returns: Json
                           },
"fairness_report":
{ Args: { "p_city": string,"p_now"?: string }; Returns: Json
                           },
"fairness_watch":
{ Args: { "p_now"?: string }; Returns: number
                           },
"file_report":
{ Args: { "p_category": string,"p_context_id": string,"p_context_type": string,"p_details": string,"p_holds"?: boolean,"p_priority": Database["public"]['Enums']["report_priority"],"p_reported": string,"p_reporter": string }; Returns: string
                           },
"finish_dates":
{ Args: { "p_now"?: string }; Returns: number
                           },
"finish_export":
{ Args: { "p_error": string,"p_file_path": string,"p_request_id": string }; Returns: undefined
                           },
"first_dates_during":
{ Args: { "p_from": string,"p_to": string,"p_venue_id": string }; Returns: Json
                           },
"flag":
{ Args: { "p_city"?: string,"p_key": string }; Returns: boolean
                           },
"flag_supported":
{ Args: { "p_key": string }; Returns: boolean
                           },
"format_day_when":
{ Args: { "p_at": string }; Returns: string
                           },
"format_rupees":
{ Args: { "p_paise": number }; Returns: string
                           },
"format_when":
{ Args: { "p_at": string }; Returns: string
                           },
"get_consents":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_conversation":
{ Args: { "conversation_id": string }; Returns: Json
                           },
"get_date":
{ Args: { "date_id": string }; Returns: Json
                           },
"get_date_options":
{ Args: { "date_id": string }; Returns: Json
                           },
"get_dates":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_event":
{ Args: { "event_id": string }; Returns: Json
                           },
"get_event_people":
{ Args: { "event_id": string }; Returns: Json
                           },
"get_export":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_messages":
{ Args: { "before"?: string,"conversation_id": string,"page_size"?: number }; Returns: Json
                           },
"get_notifications":
{ Args: { "before"?: string,"page_size"?: number }; Returns: Json
                           },
"get_onboarding":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_profile":
{ Args: { "user_id": string }; Returns: Json
                           },
"get_public_config":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_receipt":
{ Args: { "payment_id": string }; Returns: Json
                           },
"get_receipt_summaries":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_shared_date":
{ Args: { "token": string }; Returns: Json
                           },
"get_standing":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_support_threads":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_verification":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_waitlist":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_week_intros":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"grant_access":
{ Args: { "p_by": string,"p_kind": string,"p_partner_id": string,"p_role": Database["public"]['Enums']["staff_role"],"p_user_id": string }; Returns: string
                           },
"guest_initial":
{ Args: { "p_user_id": string }; Returns: string
                           },
"hand_pick_problem":
{ Args: { "p_one": string,"p_two": string }; Returns: string
                           },
"has_contact_details":
{ Args: { "p_text": string }; Returns: boolean
                           },
"has_core_consent":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"has_date_near":
{ Args: { "p_at": string,"p_except_intro": string,"p_user_id": string }; Returns: boolean
                           },
"has_live_date":
{ Args: { "p_now"?: string,"p_one": string,"p_two": string }; Returns: boolean
                           },
"has_upcoming_date":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"health_flag":
{ Args: { "p_bad": boolean,"p_context"?: Json,"p_key": string,"p_severity": string,"p_text": string }; Returns: string
                           },
"health_watch":
{ Args: { "p_now"?: string }; Returns: Json
                           },
"hold_events_at_partner":
{ Args: { "p_partner_id": string }; Returns: undefined
                           },
"hold_unreviewed_pairs":
{ Args: { "p_day"?: string,"p_ready_by"?: string }; Returns: number
                           },
"holds_id_number":
{ Args: { "p_text": string }; Returns: boolean
                           },
"hook_before_user_created":
{ Args: { "event": Json }; Returns: Json
                           },
"hook_mfa_verification_attempt":
{ Args: { "event": Json }; Returns: Json
                           },
"in_drop_week":
{ Args: { "p_sent_at": string,"p_week_start": string }; Returns: boolean
                           },
"in_matching_pool":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"inactivity_clock":
{ Args: { "p_now"?: string }; Returns: Json
                           },
"incident_record":
{ Args: { "p_checkin_id": string }; Returns: Json
                           },
"intro_card":
{ Args: { "p_intro": Omit<Database["public"]['Tables']["introductions"]['Row'], Database["public"]['Tables']["introductions"]['ComputedFields']>,"p_viewer": string }; Returns: Json
                           },
"intro_is_listed":
{ Args: { "p_intro": Omit<Database["public"]['Tables']["introductions"]['Row'], Database["public"]['Tables']["introductions"]['ComputedFields']>,"p_viewer": string }; Returns: boolean
                           },
"intro_is_stale":
{ Args: { "p_intro": Omit<Database["public"]['Tables']["introductions"]['Row'], Database["public"]['Tables']["introductions"]['ComputedFields']>,"p_week_start": string }; Returns: boolean
                           },
"invite_email":
{ Args: { "p_by": string,"p_email": string }; Returns: undefined
                           },
"invoke_edge_function":
{ Args: { "p_body"?: Json,"p_name": string }; Returns: number
                           },
"is_admitted":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"is_date_participant":
{ Args: { "p_date_id": string }; Returns: boolean
                           },
"is_name":
{ Args: { "p_text": string }; Returns: boolean
                           },
"is_production":
{ Args: Record<PropertyKey, never>; Returns: boolean
                           },
"is_sent_back":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"is_staff":
{ Args: { "roles"?: (Database["public"]['Enums']["staff_role"])[] }; Returns: boolean
                           },
"is_staff_account":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"is_test_phone":
{ Args: { "p_phone": string }; Returns: boolean
                           },
"ist_month":
{ Args: { "p_at": string }; Returns: string
                           },
"join_waitlist":
{ Args: { "city_code": string,"code"?: string,"gender": Database["public"]['Enums']["gender"],"source"?: string }; Returns: Json
                           },
"json_int":
{ Args: { "p": Json,"p_high": number,"p_low": number }; Returns: boolean
                           },
"json_keys":
{ Args: { "p": Json,"p_keys": (string)[] }; Returns: boolean
                           },
"json_num":
{ Args: { "p": Json,"p_high": number,"p_low": number }; Returns: boolean
                           },
"json_text":
{ Args: { "p": Json,"p_pattern": string }; Returns: boolean
                           },
"jsonb_choices":
{ Args: { "p": Json,"p_allowed"?: (string)[] }; Returns: boolean
                           },
"jsonb_int":
{ Args: { "p": Json }; Returns: number
                           },
"list_blocks":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"list_events":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"listed_word":
{ Args: { "p_text": string }; Returns: string
                           },
"lock_my_date":
{ Args: { "p_date_id": string,"p_user_id": string }; Returns: {
              "a_showed": boolean | null,
"account_closed_by": string | null,
"asked_round": number | null,
"b_showed": boolean | null,
"book_by": string | null,
"cancel_kind": string | null,
"cancel_reason": string | null,
"cancelled_at": string | null,
"cancelled_by": string | null,
"confirmed_at": string | null,
"created_at": string,
"declined_slot_ids": (string)[],
"held_by": string | null,
"held_until": string | null,
"id": string,
"intro_id": string,
"meet_again_both": boolean | null,
"mutual_at": string | null,
"no_slots_since": string | null,
"offered_slot_ids": (string)[],
"offers_round": number,
"pay_by": string | null,
"payer_id": string | null,
"picked_by": string | null,
"released_by": string | null,
"released_how": string | null,
"released_slot_id": string | null,
"seen_slot_ids": (string)[],
"slot_id": string | null,
"status": Database["public"]['Enums']["date_status"],
"times_requested": number,
"times_requested_by": (string)[],
"turned_down_slot_ids": (string)[],
"updated_at": string,
"withdrawn_slot_id": string | null
            }
                          SetofOptions: {
        from: "*"
        to: "dates"
        isOneToOne: true
        isSetofReturn: false
      } },
"lock_payment":
{ Args: { "p_payment_id": string }; Returns: {
              "amount_paise": number,
"checked_at": string | null,
"created_at": string,
"date_id": string | null,
"event_id": string | null,
"id": string,
"idempotency_key": string,
"invoice_number": string | null,
"order_created_at": string | null,
"pay_by": string | null,
"problem": string | null,
"purpose": string,
"raw": Json | null,
"razorpay_order_id": string | null,
"razorpay_payment_id": string | null,
"receipt_seller": Json | null,
"released_at": string | null,
"slot_id": string | null,
"status": Database["public"]['Enums']["payment_status"],
"updated_at": string,
"user_id": string | null
            }
                          SetofOptions: {
        from: "*"
        to: "payments"
        isOneToOne: true
        isSetofReturn: false
      } },
"mark_drop_seen":
{ Args: { "run_id": string }; Returns: undefined
                           },
"mark_exports_deleted":
{ Args: { "p_ids": (string)[] }; Returns: undefined
                           },
"mark_notifications_read":
{ Args: { "ids"?: (string)[] }; Returns: Json
                           },
"mark_photos_checked":
{ Args: { "p_user_id": string }; Returns: undefined
                           },
"mark_read":
{ Args: { "conversation_id": string }; Returns: undefined
                           },
"mark_selfies_deleted":
{ Args: { "p_ids": (string)[] }; Returns: undefined
                           },
"match_run_watch":
{ Args: { "p_now"?: string }; Returns: number
                           },
"matching_excluded_pairs":
{ Args: { "p_city": string,"p_week_start"?: string }; Returns: {
              "a_id": string,"b_id": string
            }[]
                           },
"meets_preference":
{ Args: { "p_attribute": string,"p_other": Omit<Database["public"]['Tables']["profiles"]['Row'], Database["public"]['Tables']["profiles"]['ComputedFields']>,"p_travel_minutes": number,"p_value": Json }; Returns: boolean
                           },
"member_can_attend":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"member_can_meet":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"member_card":
{ Args: { "p_user_id": string,"p_with_photo"?: boolean }; Returns: Json
                           },
"member_is_safe":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"member_is_suspended":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"member_weekly_cap":
{ Args: { "p_user_id": string }; Returns: number
                           },
"members_have_met":
{ Args: { "p_one": string,"p_two": string }; Returns: boolean
                           },
"my_conversation":
{ Args: { "p_conversation_id": string,"p_user_id": string }; Returns: {
              "a_id": string,
"b_id": string,
"closed_at": string | null,
"closes_at": string | null,
"date_id": string,
"extended": boolean,
"id": string,
"opened_at": string
            }
                          SetofOptions: {
        from: "*"
        to: "conversations"
        isOneToOne: true
        isSetofReturn: false
      } },
"my_email":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"my_refusal":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"new_ticket_code":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"next_drop_at":
{ Args: { "p_now"?: string }; Returns: string
                           },
"next_notice_version":
{ Args: { "p_version": string }; Returns: string
                           },
"next_receipt_number":
{ Args: { "p_now"?: string }; Returns: string
                           },
"no_show_claimant":
{ Args: { "p_report": Omit<Database["public"]['Tables']["reports"]['Row'], Database["public"]['Tables']["reports"]['ComputedFields']> }; Returns: string
                           },
"normalize_code":
{ Args: { "p_code": string }; Returns: string
                           },
"note_needs_review":
{ Args: { "p_note": string }; Returns: boolean
                           },
"note_sign_in_link":
{ Args: { "p_by": string,"p_user_id": string }; Returns: undefined
                           },
"notice_asks_again":
{ Args: { "p_now": Json,"p_told": Json }; Returns: boolean
                           },
"notice_awaits_answer":
{ Args: { "p_kind": string,"p_payload": Json }; Returns: boolean
                           },
"notice_changes":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"notice_is_moot":
{ Args: { "p_id": string }; Returns: boolean
                           },
"notice_outlives":
{ Args: { "p_kind": string,"p_payload": Json }; Returns: boolean
                           },
"notice_words_version":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"notify_admitted":
{ Args: { "p_joined_at": string,"p_phone": string }; Returns: undefined
                           },
"notify_host":
{ Args: { "p_event_id": string,"p_kind": string,"p_note"?: string }; Returns: number
                           },
"notify_new_message":
{ Args: { "p_conversation_id": string,"p_message_id": string }; Returns: undefined
                           },
"open_slots":
{ Args: { "p_intro_id": string }; Returns: {
              "part": string,"slot_id": string,"starts_at": string,"travel": number,"venue_id": string
            }[]
                           },
"orphan_event_assets":
{ Args: { "p_limit"?: number }; Returns: string[]
                           },
"orphan_photo_uploads":
{ Args: { "p_limit"?: number }; Returns: string[]
                           },
"other_of_date":
{ Args: { "p_date_id": string,"p_user_id": string }; Returns: string
                           },
"owes_date_pass":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"pair_is_blocked":
{ Args: { "p_one": string,"p_two": string }; Returns: boolean
                           },
"pair_is_excluded":
{ Args: { "p_one": string,"p_two": string }; Returns: boolean
                           },
"partner_attendance":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"partner_attendance_set":
{ Args: { "date_id": string,"first_came"?: boolean,"second_came"?: boolean }; Returns: undefined
                           },
"partner_check_in":
{ Args: { "event_id": string,"ticket_code": string }; Returns: Json
                           },
"partner_check_in_guest":
{ Args: { "event_id": string,"guest_ref": string }; Returns: Json
                           },
"partner_code_create":
{ Args: { "code"?: string,"event_id"?: string,"label"?: string,"max_uses"?: number }; Returns: Json
                           },
"partner_code_json":
{ Args: { "p_code": string }; Returns: Json
                           },
"partner_code_set_active":
{ Args: { "active": boolean,"code": string }; Returns: Json
                           },
"partner_codes_list":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"partner_dashboard":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"partner_dates":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"partner_days_close":
{ Args: { "first_day": string,"last_day": string,"reason": string }; Returns: Json
                           },
"partner_days_preview":
{ Args: { "first_day": string,"last_day": string }; Returns: Json
                           },
"partner_event_cancel":
{ Args: { "event_id": string,"reason": string }; Returns: undefined
                           },
"partner_event_json":
{ Args: { "p_event_id": string }; Returns: Json
                           },
"partner_event_save":
{ Args: { "event": Json,"submit"?: boolean }; Returns: Json
                           },
"partner_events_list":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"partner_figures":
{ Args: { "p_partner_id": string,"p_since": string }; Returns: Json
                           },
"partner_guest_list":
{ Args: { "event_id": string }; Returns: Json
                           },
"partner_is_held":
{ Args: { "p_partner_id": string }; Returns: boolean
                           },
"partner_is_hidden":
{ Args: { "p_partner_id": string }; Returns: boolean
                           },
"partner_is_live":
{ Args: { "p_partner_id": string }; Returns: boolean
                           },
"partner_ledger_list":
{ Args: { "month"?: string }; Returns: Json
                           },
"partner_place_events":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"partner_slot_cancel":
{ Args: { "reason": string,"slot_id": string }; Returns: Json
                           },
"payment_remaining":
{ Args: { "p_payment_id": string }; Returns: number
                           },
"payments_on":
{ Args: Record<PropertyKey, never>; Returns: boolean
                           },
"pending_embeddings":
{ Args: { "p_limit"?: number }; Returns: {
              "question_id": string,"updated_at": string,"user_id": string,"written": string
            }[]
                           },
"phone_key":
{ Args: { "p_phone": string }; Returns: string
                           },
"photo_json":
{ Args: { "p_photo": Omit<Database["public"]['Tables']["photos"]['Row'], Database["public"]['Tables']["photos"]['ComputedFields']>,"p_visible": boolean }; Returns: Json
                           },
"photo_upload_allowed":
{ Args: { "p_user_id": string }; Returns: undefined
                           },
"pick_slots":
{ Args: { "p_exclude"?: (string)[],"p_intro_id": string }; Returns: (string)[]
                           },
"picks_open":
{ Args: { "p_event": Omit<Database["public"]['Tables']["events"]['Row'], Database["public"]['Tables']["events"]['ComputedFields']>,"p_now"?: string }; Returns: boolean
                           },
"place_is_shut":
{ Args: { "p_cleared": (string)[],"p_from": string,"p_host_id": string,"p_to": string,"p_venue_id": string }; Returns: boolean
                           },
"preference_is_valid":
{ Args: { "p_attribute": string,"p_value": Json }; Returns: boolean
                           },
"profile_edit_mark":
{ Args: { "p_user_id": string }; Returns: string
                           },
"profile_is_with_safety":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"promote_waitlist":
{ Args: { "p_event_id": string,"p_now"?: string }; Returns: number
                           },
"public_file_url":
{ Args: { "p_bucket": string,"p_path": string }; Returns: string
                           },
"queue_access_change":
{ Args: { "p_action": string,"p_user_id": string }; Returns: undefined
                           },
"queue_for_review":
{ Args: { "p_item_id": string,"p_item_type": string,"p_labels"?: Json,"p_reason": string,"p_user_id": string }; Returns: undefined
                           },
"queue_summary":
{ Args: { "p_overdue": number,"p_queue": string,"p_times": (string)[] }; Returns: Json
                           },
"raise_alert":
{ Args: { "p_context"?: Json,"p_key": string,"p_kind": string,"p_severity": string,"p_text": string }; Returns: string
                           },
"random_code":
{ Args: { "p_length": number }; Returns: string
                           },
"random_token":
{ Args: { "p_bytes": number }; Returns: string
                           },
"receipt_seller_now":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"record_access_change":
{ Args: { "p_error"?: string,"p_id": string,"p_ok": boolean,"p_phone_hash"?: string }; Returns: undefined
                           },
"record_alert_send":
{ Args: { "p_delivered": boolean,"p_id": string }; Returns: undefined
                           },
"record_chat_screen":
{ Args: { "p_message_id": string,"p_verdict": string }; Returns: undefined
                           },
"record_face_matches":
{ Args: { "p_matches": Json,"p_selfie_id": string }; Returns: number
                           },
"record_payment_event":
{ Args: { "p_event": Json,"p_event_id": string }; Returns: string
                           },
"record_payment_order":
{ Args: { "p_order_id": string,"p_payment_id": string }; Returns: string
                           },
"record_refund_failure":
{ Args: { "p_error": string,"p_final"?: boolean,"p_refund_id": string }; Returns: undefined
                           },
"record_sends":
{ Args: { "p_results": Json }; Returns: undefined
                           },
"record_travel_import":
{ Args: { "p_error"?: string,"p_missed": number,"p_saved": number,"p_source": string }; Returns: undefined
                           },
"record_underage":
{ Args: { "p_phone_hash": string,"p_user_id": string }; Returns: boolean
                           },
"redeem_code":
{ Args: { "code": string,"move_city"?: boolean }; Returns: Json
                           },
"redeem_code_now":
{ Args: { "code": string,"move_city"?: boolean }; Returns: Json
                           },
"refund_due":
{ Args: { "p_canceller": string,"p_date_id": string }; Returns: string
                           },
"refund_json":
{ Args: { "p_payment_id": string }; Returns: Json
                           },
"register_device":
{ Args: { "app_version"?: string,"fcm_token": string,"platform": string }; Returns: undefined
                           },
"register_photo":
{ Args: { "p_has_face"?: boolean,"p_labels"?: Json,"p_matches_selfie"?: boolean,"p_moderation": Database["public"]['Enums']["moderation_status"],"p_path": string,"p_photo_id": string,"p_position": number,"p_user_id": string }; Returns: Json
                           },
"release_slot":
{ Args: { "date_id": string }; Returns: Json
                           },
"remove_email":
{ Args: Record<PropertyKey, never>; Returns: undefined
                           },
"render_text":
{ Args: { "p_data": Json,"p_text": string }; Returns: string
                           },
"reopen_booking":
{ Args: { "p_date_id": string,"p_keep"?: string,"p_now"?: string }; Returns: string
                           },
"reorder_photos":
{ Args: { "photo_ids": (string)[] }; Returns: undefined
                           },
"replay_erasures":
{ Args: { "p_erasures": Json }; Returns: number
                           },
"reply_delivery":
{ Args: { "p_reply_id": string,"p_user_id": string }; Returns: Json
                           },
"reply_support":
{ Args: { "body": string,"reference": string }; Returns: Json
                           },
"report_context_ok":
{ Args: { "p_id": string,"p_one": string,"p_two": string,"p_type": string }; Returns: boolean
                           },
"report_deadline":
{ Args: { "p_from": string,"p_priority": Database["public"]['Enums']["report_priority"] }; Returns: string
                           },
"report_host_health":
{ Args: { "disk_used_percent": number,"last_backup_at"?: string }; Returns: undefined
                           },
"report_other_person":
{ Args: { "p_report": Omit<Database["public"]['Tables']["reports"]['Row'], Database["public"]['Tables']["reports"]['ComputedFields']> }; Returns: Json
                           },
"report_payment_keys":
{ Args: { "p_present": boolean }; Returns: undefined
                           },
"report_raised_by_staff":
{ Args: { "p_report": Omit<Database["public"]['Tables']["reports"]['Row'], Database["public"]['Tables']["reports"]['ComputedFields']> }; Returns: Json
                           },
"report_service_sample":
{ Args: { "p_api_requests": number,"p_api_under_400": number,"p_at"?: string,"p_errors": number,"p_healthy_minutes": number,"p_minutes": number,"p_p95_ms": number,"p_requests": number,"p_slow_queries": number }; Returns: undefined
                           },
"report_user":
{ Args: { "also_block"?: boolean,"category": string,"context_id": string,"context_type": string,"details"?: string,"reported_id": string }; Returns: Json
                           },
"reported_about_date":
{ Args: { "p_date_id": string,"p_reported": string,"p_reporter": string }; Returns: boolean
                           },
"reporter_is_unreliable":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"request_export":
{ Args: { "p_base_url": string,"p_user_id": string }; Returns: Json
                           },
"request_new_times":
{ Args: { "date_id": string }; Returns: Json
                           },
"require_attendee":
{ Args: { "p_event_id": string,"p_user_id": string }; Returns: {
              "age_max": number | null,
"age_min": number | null,
"approved_at": string | null,
"cancel_reason": string | null,
"cancelled_at": string | null,
"capacity": number,
"city_code": string,
"created_at": string,
"description": string | null,
"ends_at": string,
"id": string,
"image_path": string | null,
"is_test": boolean,
"partner_id": string,
"pending_change": Json | null,
"pending_submitted_at": string | null,
"picks_close_at": string,
"price_paise": number,
"review_note": string | null,
"shut_cleared": (string)[],
"starts_at": string,
"submitted_at": string | null,
"target_women_share": number | null,
"title": string,
"venue_id": string | null,
"venue_shut_at": string | null
            }
                          SetofOptions: {
        from: "*"
        to: "events"
        isOneToOne: true
        isSetofReturn: false
      } },
"require_consented_member":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"require_match_reviewer":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"require_member":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"require_partner":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"require_staff":
{ Args: { "p_roles": (Database["public"]['Enums']["staff_role"])[] }; Returns: string
                           },
"require_state":
{ Args: { "p_allowed": (Database["public"]['Enums']["onboarding_state"])[] }; Returns: string
                           },
"resolve_alert":
{ Args: { "p_key": string }; Returns: undefined
                           },
"resolve_moot_date_alerts":
{ Args: Record<PropertyKey, never>; Returns: undefined
                           },
"respond_to_intro":
{ Args: { "intro_id": string,"kind": string,"note"?: string,"pass_reason"?: string,"target_id"?: string,"target_type"?: string }; Returns: Json
                           },
"restore_my_account":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"retention_sweep":
{ Args: { "p_now"?: string }; Returns: Json
                           },
"reverse_share":
{ Args: { "p_refund_id": string }; Returns: undefined
                           },
"review_full_profile":
{ Args: { "p_user_id": string }; Returns: Json
                           },
"review_mini_profile":
{ Args: { "p_user_id": string }; Returns: Json
                           },
"revoke_share_link":
{ Args: { "date_id": string }; Returns: undefined
                           },
"rsvp_event":
{ Args: { "event_id": string,"going": boolean }; Returns: Json
                           },
"run_checkins":
{ Args: { "p_now"?: string }; Returns: number
                           },
"run_load":
{ Args: { "p_run_id": string,"p_user_id": string }; Returns: number
                           },
"safety_case_open":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"safety_checkin_item":
{ Args: { "p_row": Omit<Database["public"]['Tables']["date_checkins"]['Row'], Database["public"]['Tables']["date_checkins"]['ComputedFields']> }; Returns: Json
                           },
"safety_people":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"safety_report_item":
{ Args: { "p_report": Omit<Database["public"]['Tables']["reports"]['Row'], Database["public"]['Tables']["reports"]['ComputedFields']> }; Returns: Json
                           },
"said_they_came":
{ Args: { "p_date_id": string,"p_user_id": string }; Returns: boolean
                           },
"save_embedding":
{ Args: { "p_embedding": string,"p_question_id": string,"p_updated_at": string,"p_user_id": string }; Returns: boolean
                           },
"save_interview_answer":
{ Args: { "choice_ids"?: (string)[],"question_id": string,"scale_value"?: number,"written"?: string }; Returns: undefined
                           },
"save_preferences":
{ Args: { "items": Json }; Returns: Json
                           },
"save_prompt":
{ Args: { "answer": string,"position": number,"prompt_id": string }; Returns: undefined
                           },
"save_travel_minutes":
{ Args: { "p_rows": Json,"p_source": string }; Returns: number
                           },
"scan_message":
{ Args: { "p_first_day"?: boolean,"p_text": string }; Returns: Json
                           },
"schedule_erasure":
{ Args: { "p_erase_after": string,"p_user_id": string }; Returns: undefined
                           },
"scrub_profile_text":
{ Args: { "p_text": string }; Returns: string
                           },
"selfie_check_holds":
{ Args: { "p_user_id": string }; Returns: boolean
                           },
"selfie_check_sent":
{ Args: { "p_check_id": string }; Returns: undefined
                           },
"selfie_under_review":
{ Args: { "p_name": string }; Returns: boolean
                           },
"selfie_watch":
{ Args: { "p_now"?: string }; Returns: undefined
                           },
"selfies_due_for_deletion":
{ Args: { "p_limit"?: number }; Returns: {
              "user_id": string,"verification_id": string
            }[]
                           },
"send_drop":
{ Args: { "p_final"?: boolean,"p_run_id": string }; Returns: Json
                           },
"send_due_drops":
{ Args: { "p_day"?: string,"p_ready_by"?: string }; Returns: undefined
                           },
"send_intro_reminders":
{ Args: Record<PropertyKey, never>; Returns: number
                           },
"send_live":
{ Args: { "p_event": string,"p_payload": Json,"p_user_id": string }; Returns: undefined
                           },
"send_message":
{ Args: { "body": string,"conversation_id": string,"id": string }; Returns: Json
                           },
"send_receipt":
{ Args: { "p_payment_id": string }; Returns: undefined
                           },
"service_watch":
{ Args: { "p_now"?: string }; Returns: undefined
                           },
"set_consent":
{ Args: { "granted": boolean,"purpose": string }; Returns: undefined
                           },
"set_pause":
{ Args: { "paused": boolean }; Returns: Json
                           },
"settle_run":
{ Args: { "p_run_id": string }; Returns: undefined
                           },
"shown_prompts":
{ Args: { "p_user_id": string }; Returns: {
              "answer": string,"id": string,"position": number,"prompt_id": string
            }[]
                           },
"shut_key":
{ Args: { "p_from": string,"p_to": string,"p_venue_id": string }; Returns: string
                           },
"sign_in_code_matches":
{ Args: { "p_code": string,"p_phone": string }; Returns: boolean
                           },
"sign_up_source":
{ Args: { "p_code": string,"p_link": string }; Returns: string
                           },
"slot_bookable":
{ Args: { "p_intro_id": string,"p_slot_id": string }; Returns: boolean
                           },
"slot_json":
{ Args: { "p_available": boolean,"p_other"?: string,"p_slot_id": string,"p_viewer": string }; Returns: Json
                           },
"slot_return":
{ Args: { "p_slot_id": string }; Returns: undefined
                           },
"slot_take":
{ Args: { "p_slot_id": string }; Returns: boolean
                           },
"sms_reserve":
{ Args: { "p_ip_hash"?: string,"p_number_hash"?: string,"p_provider": string,"p_silent"?: boolean,"p_user_id"?: string }; Returns: Json
                           },
"sms_result":
{ Args: { "p_id": string,"p_ok": boolean }; Returns: undefined
                           },
"staff_may_read_export":
{ Args: { "p_name": string }; Returns: boolean
                           },
"staff_session_current":
{ Args: Record<PropertyKey, never>; Returns: boolean
                           },
"start_date_payment":
{ Args: { "p_date_id": string,"p_user_id": string }; Returns: Json
                           },
"start_email":
{ Args: { "email": string }; Returns: Json
                           },
"start_event_runs":
{ Args: Record<PropertyKey, never>; Returns: undefined
                           },
"start_refunds":
{ Args: { "p_canceller": string,"p_canceller_refund"?: string,"p_date_id": string,"p_reason": string }; Returns: undefined
                           },
"start_verification":
{ Args: { "p_provider": string,"p_provider_ref": string,"p_user_id": string }; Returns: Json
                           },
"start_weekly_runs":
{ Args: { "p_now"?: string }; Returns: number
                           },
"submit_event_picks":
{ Args: { "event_id": string,"picked_ids": (string)[] }; Returns: Json
                           },
"submit_feedback":
{ Args: { "comment"?: string,"date_id": string,"felt_safe"?: boolean,"matched_profile"?: string,"meet_again"?: string,"other_showed_up": boolean }; Returns: Json
                           },
"submit_interview":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"submit_profile":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"support_is_safety_matter":
{ Args: { "p_request_id": string }; Returns: boolean
                           },
"support_item":
{ Args: { "p_request_id": string }; Returns: Json
                           },
"support_thread":
{ Args: { "p_request_id": string }; Returns: Json
                           },
"tell_cafe":
{ Args: { "p_kind": string,"p_slot_id": string,"p_who": string }; Returns: undefined
                           },
"tell_date":
{ Args: { "p_channel"?: Database["public"]['Enums']["notif_channel"],"p_date_id": string,"p_dedupe": string,"p_kind": string,"p_urgent"?: boolean,"p_user_id": string }; Returns: undefined
                           },
"tell_event_place":
{ Args: { "p_ends_at": string,"p_event_id": string,"p_kind": string,"p_starts_at": string,"p_venue_id": string }; Returns: undefined
                           },
"tell_notice_changed":
{ Args: Record<PropertyKey, never>; Returns: undefined
                           },
"tell_reporter":
{ Args: { "p_report": Omit<Database["public"]['Tables']["reports"]['Row'], Database["public"]['Tables']["reports"]['ComputedFields']>,"p_text": string }; Returns: undefined
                           },
"text_is_moot":
{ Args: { "p_kind": string,"p_payload": Json,"p_user_id": string }; Returns: boolean
                           },
"text_kind":
{ Args: { "p_kind": string }; Returns: string
                           },
"text_when":
{ Args: { "p_at": string,"p_sent"?: string }; Returns: string
                           },
"travel_areas":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"travel_minutes":
{ Args: { "p_from": string,"p_to": string }; Returns: number
                           },
"unblock_underage":
{ Args: { "p_by": string,"p_phone": string,"p_phone_hash": string,"p_reason": string }; Returns: undefined
                           },
"unblock_user":
{ Args: { "blocked_id": string }; Returns: undefined
                           },
"unregister_device":
{ Args: { "fcm_token": string }; Returns: undefined
                           },
"venue_brief":
{ Args: { "p_date_id": string,"p_other"?: string,"p_sharer": string }; Returns: Json
                           },
"venue_json":
{ Args: { "p_venue_id": string }; Returns: Json
                           },
"venue_slot_list":
{ Args: { "p_from": string,"p_venue_id": string }; Returns: Json
                           },
"verification_for_selfie":
{ Args: { "p_ref": string,"p_user_id": string }; Returns: Json
                           },
"verification_step":
{ Args: { "p_ref": string,"p_selfie"?: boolean,"p_state"?: Json,"p_step"?: string }; Returns: undefined
                           },
"verification_without_digilocker":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"vetting_complete":
{ Args: { "p_vetting": Json }; Returns: boolean
                           },
"waitlist_band":
{ Args: { "p_entry": Omit<Database["public"]['Tables']["waitlist"]['Row'], Database["public"]['Tables']["waitlist"]['ComputedFields']> }; Returns: string
                           },
"week_load":
{ Args: { "p_user_id": string,"p_week_start": string }; Returns: number
                           },
"weekly_drop_date":
{ Args: { "p_city": string,"p_now"?: string }; Returns: string
                           },
"withdraw_slot":
{ Args: { "p_slot_id": string }; Returns: number
                           },
"without_payer":
{ Args: { "p_value": Json }; Returns: Json
                           },
"working_deadline":
{ Args: { "p_from": string,"p_work": string }; Returns: string
                           }
          }
          Enums: {
            "data_request_kind": "export"|"delete","date_status": "pending_slot"|"pending_payment"|"booked"|"cancelled"|"completed"|"no_show","gender": "woman"|"man"|"nonbinary","importance": "must"|"nice"|"none","intent": "serious"|"marriage_1_2y"|"marriage_open"|"not_sure","intro_status": "proposed"|"approved"|"held"|"sent"|"mutual"|"closed"|"expired"|"cancelled","moderation_status": "pending"|"approved"|"rejected","notif_channel": "push"|"sms"|"email"|"in_app","onboarding_state": "new"|"phone_verified"|"id_verified"|"interview_done"|"profile_submitted"|"approved"|"rejected"|"active"|"paused"|"banned"|"deleted","partner_kind": "event_host"|"run_club"|"matchmaker"|"cafe"|"community","pass_reason": "values"|"distance"|"attraction"|"timing"|"other"|"prefer_not","payment_status": "created"|"authorized"|"captured"|"failed"|"refunded"|"partially_refunded","report_priority": "p0"|"p1"|"p2","report_status": "open"|"in_review"|"actioned"|"dismissed","response_kind": "yes"|"pass","staff_role": "owner"|"reviewer"|"safety"|"support"|"analyst","verification_status": "pending"|"passed"|"failed"|"expired","yes_target": "profile"|"photo"|"prompt"
          }
          CompositeTypes: {
            [_ in never]: never
          }
        }
}

type DatabaseWithoutInternals = Omit<Database, '__InternalSupabase'>

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
  ? (DefaultSchema["Tables"] & DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
      Row: infer R
    }
    ? R
    : never
  : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
  ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Insert: infer I
    }
    ? I
    : never
  : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
  ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Update: infer U
    }
    ? U
    : never
  : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never
> = DefaultSchemaEnumNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
  ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
  : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never
> = PublicCompositeTypeNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
  ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
  : never

export const Constants = {
  "public": {
          Enums: {
            "data_request_kind": ["export", "delete"],"date_status": ["pending_slot", "pending_payment", "booked", "cancelled", "completed", "no_show"],"gender": ["woman", "man", "nonbinary"],"importance": ["must", "nice", "none"],"intent": ["serious", "marriage_1_2y", "marriage_open", "not_sure"],"intro_status": ["proposed", "approved", "held", "sent", "mutual", "closed", "expired", "cancelled"],"moderation_status": ["pending", "approved", "rejected"],"notif_channel": ["push", "sms", "email", "in_app"],"onboarding_state": ["new", "phone_verified", "id_verified", "interview_done", "profile_submitted", "approved", "rejected", "active", "paused", "banned", "deleted"],"partner_kind": ["event_host", "run_club", "matchmaker", "cafe", "community"],"pass_reason": ["values", "distance", "attraction", "timing", "other", "prefer_not"],"payment_status": ["created", "authorized", "captured", "failed", "refunded", "partially_refunded"],"report_priority": ["p0", "p1", "p2"],"report_status": ["open", "in_review", "actioned", "dismissed"],"response_kind": ["yes", "pass"],"staff_role": ["owner", "reviewer", "safety", "support", "analyst"],"verification_status": ["pending", "passed", "failed", "expired"],"yes_target": ["profile", "photo", "prompt"]
          }
        }
} as const
