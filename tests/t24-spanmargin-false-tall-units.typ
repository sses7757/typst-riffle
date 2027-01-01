// T-24 — `set-page-margin: false` preserves all content past tall units and
// splits long `block(breakable: true, ...)` containers without overflow.
//
// Previously, the middle-page loop condition
// `page-y >= page-avail - (1em + par.leading)` exited early whenever the next
// unconsumed unit was taller than one line (equation, figure, sticky heading,
// vertical spacing), silently dropping the rest of the document; and breakable
// `block(...)` elements were treated as atomic units that overflowed the fixed-
// height `_page-block`.

#import "assets/harness.typ": *

#show: test-setup

#let mark(id) = [#metadata(id)<_t24_mark>]

#reflow(
  set-page-margin: false,
  margin: "symmetric",
  columns: (count: 1),
  footnote-style: (size: 7pt),
  preamble: [ #lorem(60) ],
)[
  #mark("s1-start")
  #lorem(220)

  // Tall display equation at a page boundary
  #mark("s2-eq")
  $
    Z(beta, V, N) &= 1 / (N! h^(3 N)) integral dif^(3 N) p dif^(3 N) q exp(-beta H(p, q)) \
                  &= 1 / N! (V / lambda_T^3)^N \
                  &= sum_(n=0)^infinity g_n exp(-beta E_n)
  $

  #mark("s3-after-eq")
  #lorem(180)#footnote[Footnote after equation.]

  // Tall figure at a page boundary
  #mark("s4-fig")
  #test-figure(width: 75%, caption: [Tall figure that must not truncate following units.])

  #mark("s5-after-fig")
  #lorem(150)

  // Explicit vertical spacing taller than one line
  #v(2.5cm)
  #mark("s6-after-vspace")
  #lorem(120)

  // Long multi-page breakable block with styling, internal set rules and footnote
  #block(
    breakable: true,
    fill: luma(245),
    stroke: (left: 2pt + luma(120)),
    inset: 8pt,
    width: 100%,
  )[
    #set text(size: 7.5pt)
    #mark("s7-block-start")
    *Long Breakable Derivation.* #lorem(220)#footnote[Footnote inside breakable block.]

    #mark("s8-block-mid")
    #lorem(260)

    #mark("s9-block-end")
    #lorem(200)
  ]

  #mark("s10-final")
  #lorem(80)#footnote[Final footnote on last page.]
]
