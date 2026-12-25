# Mila: design direction "Matchbox"

Open `index.html` in a browser. Fonts load from Google Fonts, so it needs a connection.

## The idea
Indian matchbox labels: flat saturated inks, a printed double frame, poster lettering, one
emblem. It fits a matchmaking product (a match), it is specific to India, and it does not look
like another dating app.

The one memorable thing is the match itself: you **strike** to say yes, and a mutual yes is two
matches sharing one flame. Everything else stays quiet: white paper, blue ink, large type.

## Colour
| Token | Light | Dark | Used for |
|---|---|---|---|
| paper | #FCFBF6 | #0E1348 | screen ground |
| ink | #17227C | #F5F3FF | text, frames, primary buttons |
| flame | #D9331C | #FF6A4D | saying yes, and nothing else soft |
| sulphur | #FFC421 | #FFC421 | "why you two", selected choices |
| leaf | #0C7248 | #55D69C | verified and safety |
| rani | #F59AB5 | #F59AB5 | artwork only |

## Type
One family, **Anek Latin** (Ek Type, an Indian foundry; OFL). Headlines are condensed
(width 78%, weight 800). Body is normal width, 400 to 700. Anek also covers Devanagari and
Kannada, so a Hindi or Kannada interface keeps the same voice. The wordmark carries मिला.

## Shape
- Printed labels (photos, introductions, events): 2px ink frame with an inner keyline, 10px radius.
- Controls: 8px radius rectangles. No pills, no glass, no soft grey card shadows.
- The striker strip (speckled brown) is reserved for the yes action.

## Rules
- Sentence case. No countdowns, fake scarcity or guilt wording (plan, section 18).
- Yes is never shown by colour alone: it always has the word and the match.
- Motion only answers an action: striking, the mutual reveal, sheets. Off with reduced motion.
- Artwork in the prototype is placeholder. Real member photos show in true colour inside the frame.

## For the Flutter theme
This replaces the tokens in section 6 of the implementation plan (jade, rose, marigold,
Plus Jakarta Sans, floating pill tab bar).
