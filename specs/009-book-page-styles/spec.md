# Spec 009: Book page in two styles

Status: **approved in chat on 2026-12-01** (design draft, variants A and B, both selectable).

## Requirements
- **FR-09-01** The book page groups its content in cards below a header with cover, title, subtitle, authors and verification badge.
- **FR-09-02** Settings › Appearance offers two book page styles, stored locally:
  - **Glass** (default): background tinted with the cover colour, translucent cards, cover with parallax.
  - **Clear**: high contrast for maximum readability (BITV/WCAG AAA aim). Colour scheme at full contrast, cards with a strong 2 px outline, no tinted background, no motion.
- **FR-09-03** No parallax when the system asks for reduced motion.

## Non-goals
New data on the page, a third style, following the system's high-contrast switch.

## Constitution check
I: no network. II: no schema change (key-value setting). V.1: both styles in light and dark. V.3: tap targets unchanged; Clear raises contrast.
