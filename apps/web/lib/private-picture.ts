/** For a picture only staff may see: nothing keeps it and nothing guesses its type. */
export const privatePictureHeaders = {
  "Cache-Control": "private, no-store",
  "Content-Disposition": "inline",
  "X-Content-Type-Options": "nosniff",
};
