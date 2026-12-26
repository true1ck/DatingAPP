// Complete test members on a real install, so every screen can be tried with
// real rows. Their numbers start +9100, which no person can hold. Run by
// `mila seed-test`, which feeds this file to Node inside the web container
// (for supabase-js and sharp). `mila purge-test` removes them again.
import { randomUUID } from "node:crypto";
import { createClient } from "@supabase/supabase-js";
import sharp from "sharp";

const { SEED_API_URL, SEED_SERVICE_KEY, SEED_CITY, SEED_COUNT, SEED_FIRST, SEED_PREFIX = "+9100" } =
  process.env;
const db = createClient(SEED_API_URL, SEED_SERVICE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

function must({ data, error }, what) {
  if (error) throw new Error(`${what}: ${error.message}`);
  return data;
}

const NAMES = {
  woman: ["Asha", "Divya", "Meera", "Nisha", "Priya", "Riya", "Sana", "Tara"],
  man: ["Arjun", "Bala", "Chetan", "Eshan", "Imran", "Karan", "Nikhil", "Rahul"],
};
const JOBS = ["Designer", "Engineer", "Teacher", "Doctor", "Consultant", "Analyst"];
const ANSWERS = [
  "Filter coffee, then a long walk before the city wakes up.",
  "Cooking for friends and arguing about whose recipe is right.",
  "A second-hand book, the balcony and nothing on the calendar.",
];
const WRITTEN = "This is a test member, so this answer is here only to fill the screen.";
const COLOURS = ["#b4552d", "#2d6a8f", "#4f7d4a", "#7a4f8c", "#8c6d2f", "#2f8c85"];

// A plainly drawn face: nobody could mistake it for a photo of a person.
function portrait(member, photo) {
  const ground = COLOURS[(member + photo) % COLOURS.length];
  const eyes = photo === 1 ? 180 : 190;
  return Buffer.from(
    `<svg xmlns="http://www.w3.org/2000/svg" width="720" height="960">
      <rect width="720" height="960" fill="${ground}"/>
      <path d="M90 960c0-210 120-320 270-320s270 110 270 320z" fill="#f2e8d8"/>
      <circle cx="360" cy="400" r="${170 + photo * 14}" fill="#e8c39e"/>
      <circle cx="${360 - eyes / 3}" cy="380" r="18" fill="#2b2118"/>
      <circle cx="${360 + eyes / 3}" cy="380" r="18" fill="#2b2118"/>
      <path d="M290 470q70 ${40 + photo * 20} 140 0" stroke="#2b2118" stroke-width="14" fill="none"/>
      <rect x="40" y="40" width="${40 + (member % 8) * 30}" height="28" fill="#f2e8d8"/>
    </svg>`,
  );
}

const areas = must(await db.from("areas").select("id").eq("city_code", SEED_CITY), "areas");
if (!areas.length) throw new Error(`no areas for city "${SEED_CITY}"`);
const prompts = must(
  await db.from("prompts").select("id").eq("is_active", true).order("sort").limit(3),
  "prompts",
);
const questions = must(
  await db.from("interview_questions").select("id,kind,options"),
  "questions",
);
const notice = must(
  await db.from("app_config").select("value").eq("key", "consent_notice_version").single(),
  "consent notice",
).value;

const made = [];
for (let i = 0; i < Number(SEED_COUNT); i++) {
  const number = Number(SEED_FIRST) + i;
  const gender = number % 2 ? "man" : "woman";
  const phone = `${SEED_PREFIX}${String(number).padStart(8, "0")}`;
  const { user } = must(
    await db.auth.admin.createUser({ phone, phone_confirm: true }),
    `user ${phone}`,
  );
  const name = NAMES[gender][Math.floor(number / 2) % NAMES[gender].length];
  const born = new Date();
  born.setUTCFullYear(born.getUTCFullYear() - 24 - (number % 10), born.getUTCMonth() - 1, 1);

  must(
    await db.from("profiles").update({
      first_name: name,
      gender,
      interested_in: [gender === "woman" ? "man" : "woman"],
      city_code: SEED_CITY,
      area_id: areas[number % areas.length].id,
      intent: "serious",
      birth_date: born.toISOString().slice(0, 10),
      job_title: JOBS[number % JOBS.length],
      height_cm: 155 + (number % 30),
      languages: ["English", "Hindi"],
      diet: "veg",
      smoking: "never",
      drinking: "sometimes",
      has_children: false,
      wants_children: "open",
      onboarding_state: "active",
      is_reviewed: true,
      profile_submitted_at: new Date().toISOString(),
    }).eq("id", user.id),
    "profile",
  );
  must(
    await db.from("consents").insert({
      user_id: user.id,
      purpose: "core_service",
      notice_version: notice,
      granted: true,
    }),
    "consent",
  );
  must(
    await db.from("interview_answers").insert(questions.map((q) => ({
      user_id: user.id,
      question_id: q.id,
      choice_ids: ["single", "multi"].includes(q.kind) ? [q.options[0].id] : null,
      scale_value: q.kind === "scale" ? 1 + (number % 5) : null,
      written: q.kind === "written" ? WRITTEN : null,
    }))),
    "answers",
  );
  must(
    await db.from("preferences").insert({
      user_id: user.id,
      attribute: "age",
      importance: "must",
      value: { min: 21, max: 45 },
    }),
    "preferences",
  );
  must(
    await db.from("profile_prompts").insert(prompts.map((prompt, position) => ({
      user_id: user.id,
      prompt_id: prompt.id,
      answer: ANSWERS[position],
      position,
      moderation: "approved",
    }))),
    "prompts",
  );
  for (let position = 0; position < 3; position++) {
    const path = `${user.id}/checked/${randomUUID()}.jpg`;
    const jpeg = await sharp(portrait(number, position)).jpeg({ quality: 80 }).toBuffer();
    must(
      await db.storage.from("photos").upload(path, jpeg, { contentType: "image/jpeg" }),
      "photo upload",
    );
    must(
      await db.from("photos").insert({
        user_id: user.id,
        storage_path: path,
        position,
        width: 720,
        height: 960,
        has_face: true,
        matches_selfie: true,
        moderation: "approved",
      }),
      "photo",
    );
  }
  made.push({ phone, name, gender });
}
console.log(JSON.stringify(made));
