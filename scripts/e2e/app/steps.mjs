// Stretches of the app's own screens that more than one journey walks through.
import { check, smsCode } from "../lib.mjs";
import { psql } from "./support.mjs";

/** The notice, between the welcome screen and the phone number. */
export async function consent(app) {
  await app.arrive("/consent");
  await app.see("Your data, in plain words");
  // Where the data is comes from the settings; the build names no host.
  const hosting = psql(`select value #>> '{}' from public.app_config where key = 'legal_hosting'`);
  await app.see(hosting ? `Hosting: ${hosting}.` : "Hosting: where your data is kept has not been named yet.");
  check("the notice names no host of its own", (await app.find(/Mumbai|Supabase/).count()) === 0);
  await app.shot("03-consent");
  await app.tap("Run my account", "switch");
  await app.tap("Agree and continue");
}

/** A new or returning number and the code the stand-in received for it. */
export async function signIn(app, digits) {
  await app.arrive("/auth/phone");
  await app.type("Mobile number", digits);
  await app.shot("04-phone");
  await app.tap("Send code");
  await app.arrive("/auth/otp");
  const code = await smsCode(`+91${digits}`);
  await app.shot("05-code");
  const type = await app.page.getByRole("textbox", { name: /Code from the SMS/ }).first().getAttribute("type");
  check("the code field asks for the number pad", type === "tel", type);
  await app.type("Code from the SMS", code);
}

/** From the verification screen: a picture from the camera, sent. */
export async function takeSelfie(app) {
  await app.tap("Take a selfie");
  await app.arrive("/onboarding/verify/selfie");
  await app.tap("Open camera");
  await app.see("Take photo", "button");
  await app.page.waitForFunction(() => {
    const videos = [];
    const walk = (node) => {
      for (const child of node.querySelectorAll("*")) {
        if (child.tagName === "VIDEO") videos.push(child);
        if (child.shadowRoot) walk(child.shadowRoot);
      }
    };
    walk(document);
    return videos.some((video) => video.videoWidth > 0);
  });
  await app.shot("07-camera");
  await app.tap("Take photo");
  await app.see("Use this photo", "button");
  await app.shot("08-selfie");
  await app.tap("Use this photo");
  await app.arrive("/onboarding/verify");
}

/**
 * Answers every question the database has and returns how many there were.
 * `midway` runs once, with three answers in.
 */
export async function answerInterview(app, { midway } = {}) {
  const questions = JSON.parse(psql(
    `select json_agg(json_build_object('id', id, 'kind', kind, 'question', question,
       'options', options) order by sort, id)
     from public.interview_questions where is_active`,
  ));
  const quick = questions.filter((q) => q.kind !== "written");
  const written = questions.filter((q) => q.kind === "written");
  for (const [index, question] of quick.entries()) {
    await app.arrive(`/onboarding/interview/${index + 1}`);
    await app.see(question.question);
    if (question.kind === "single") {
      await app.shot("12-question");
      await app.choose(question.options[0].label);
    } else if (question.kind === "multi") {
      await app.choose(question.options[0].label);
      await app.choose(question.options[1].label);
      await app.shot("13-question-several");
      await app.tap("Next");
    } else {
      await app.choose(/^Agree$/);
    }
    if (index === 2 && midway) await midway();
  }
  for (const [index, question] of written.entries()) {
    await app.arrive(`/onboarding/written/${index + 1}`);
    await app.see(question.question);
    await app.type("Your answer", "Up early, a long walk, then something slow cooked for friends.");
    if (index === 0) await app.shot("14-written");
    await app.tap("Next");
  }
  return questions.length;
}
