// T-25 — orphan-heading and sticky-block rollback across pages and columns.
//
// Verifies that:
// 1. A heading at the bottom of a partial first page rolls `consumed` back to 0
//    and moves together with its body to the next page (both `set-page-margin: true`
//    and `false`).
// 2. A heading at the bottom of column 1 in a two-column split rolls back out of
//    column 1 so it starts at the top of column 2 with its body.
// 3. Consecutive headings (`==` followed by `===`) roll back together.
// 4. Custom `block(sticky: true)` elements roll back together with their body.
// 5. Footnotes inside rolled-back headings move cleanly with their heading and
//    never leave an orphan footnote entry on the previous page.

#import "assets/harness.typ": *

#show: test-setup

#let htag(id) = [#metadata((role: "heading", id: id))<_t25>]
#let btag(id) = [#metadata((role: "body", id: id))<_t25>]

// --- Case 1: heading + footnote at very bottom of partial page (set-page-margin: true) ---
// A5 height = 210mm, top/bottom auto margin ≈ 17.62mm each -> text height ≈ 174.76mm.
// Leave ~10mm remaining: fits the heading alone, but not heading + first line.
#block(height: 162mm, width: 100%, fill: luma(245))[Spacer leaving ~10mm at page 1 bottom.]
#margin-reflow(
  margin: (x: 1cm),
  columns: (count: 2, gutter: 10pt),
  footnote-style: (size: 7pt),
  set-page-margin: true,
)[
  #heading(level: 2)[#htag("c1")Case 1 Heading#footnote[Footnote on Case 1 heading.]]

  #btag("c1")#lorem(120)
]

// --- Case 2: heading at very bottom of partial page (set-page-margin: false) ---
#pagebreak(weak: true)
#block(height: 162mm, width: 100%, fill: luma(245))[Spacer leaving ~10mm at page bottom.]
#margin-reflow(
  margin: "symmetric",
  columns: (count: 1),
  footnote-style: (size: 7pt),
  set-page-margin: false,
)[
  #heading(level: 2)[#htag("c2")Case 2 Heading#footnote[Footnote on Case 2 heading.]]

  #btag("c2")#lorem(120)
]

// --- Case 3: consecutive headings + custom sticky block inside 2-column split ---
#pagebreak(weak: true)
#block(height: 45mm, width: 100%, fill: luma(245))[Preamble spacer for Case 3.]
#margin-reflow(
  margin: (x: 1cm),
  columns: (count: 2, gutter: 10pt),
  set-page-margin: true,
)[
  // Fill most of column 1 so that only the headings would fit at column 1 bottom.
  #block(height: 105mm, width: 100%, fill: luma(240))[Column 1 filler.]

  #heading(level: 2)[#htag("c3a")Consecutive Outer Heading]

  #heading(level: 3)[#htag("c3b")Consecutive Inner Heading]

  #btag("c3")#lorem(60)

  // Fill most of column 2 so that only the sticky block would fit at column 2 bottom.
  #block(height: 68mm, width: 100%, fill: luma(240))[Column 2 filler.]

  #block(sticky: true, above: 0.6em, below: 0.4em)[#htag("c4")*Problem 1.*]

  #btag("c4")#lorem(80)
]
