// next.config.ts fixes these into the build, which only works for names read
// one by one like this.
export const legalValues = {
  LEGAL_ENTITY_NAME: process.env.LEGAL_ENTITY_NAME,
  LEGAL_ENTITY_ADDRESS: process.env.LEGAL_ENTITY_ADDRESS,
  LEGAL_COURT_CITY: process.env.LEGAL_COURT_CITY,
  LEGAL_HOSTING: process.env.LEGAL_HOSTING,
  LEGAL_IDENTITY_PROVIDER: process.env.LEGAL_IDENTITY_PROVIDER,
  LEGAL_PHOTO_PROVIDER: process.env.LEGAL_PHOTO_PROVIDER,
  GRIEVANCE_OFFICER_NAME: process.env.GRIEVANCE_OFFICER_NAME,
  GRIEVANCE_OFFICER_EMAIL: process.env.GRIEVANCE_OFFICER_EMAIL,
  PRIVACY_CONTACT_EMAIL: process.env.PRIVACY_CONTACT_EMAIL,
  SUPPORT_EMAIL: process.env.SUPPORT_EMAIL,
  LEGAL_APPROVED: process.env.LEGAL_APPROVED,
};
