// T-23 — multi-chapter convergence with `set-page-margin: true` and static margins.
//
// Sequential calls to `margin-reflow` across 12 chapters alongside `#outline()`,
// a margin-aware running header, query-based margin notes (marginalia pattern),
// headings and footnotes must converge within Typst's 5-attempt limit with zero
// warnings. Also exercises plain-length margin, horizontal dict margin,
// asymmetric target margin, `margin: auto`, at-top start, and single-page fit
// followed by a postamble (no blank trailing page).

#import "assets/harness.typ": *

#show: test-setup.with(
  page-setup: (
    header: context {
      let m = page.margin
      let hs = query(selector(heading.where(level: 1)).before(here()))
      let pad-fn = if type(m) == dictionary and "inside" in m {
        if calc.even(here().page()) {
          pad.with(left: m.inside - m.outside, rest: 0pt)
        } else {
          pad.with(right: m.inside - m.outside, rest: 0pt)
        }
      } else {
        it => it
      }
      if hs.len() > 0 {
        pad-fn(align(end + horizon, text(size: 7pt, hs.last().body)))
      }
    },
  ),
)

#let sidenote(body) = {
  [#metadata("sn")<_t23_sn>]
  context {
    let loc = here()
    let same = query(selector(<_t23_sn>).before(loc)).filter(m => m.location().page() == loc.page())
    place(right, dx: 2.2cm, dy: (same.len() - 1) * 14pt, box(width: 2cm, text(size: 6.5pt, body)))
  }
}

#outline()

#for ch in range(1, 13) {
  heading(level: 1)[Chapter #ch]
  [#lorem(30)#sidenote[Note #ch.1] #lorem(20)#sidenote[Note #ch.2]]
  let target-margin = if calc.rem(ch, 4) == 1 {
    1cm
  } else if calc.rem(ch, 4) == 2 {
    (x: 1cm)
  } else if calc.rem(ch, 4) == 3 {
    (inside: 1.2cm, outside: 2cm)
  } else {
    auto
  }
  margin-reflow(
    margin: target-margin,
    columns: (count: 2, gutter: 10pt),
    footnote-style: (size: 7pt),
    set-page-margin: true,
  )[
    #heading(level: 2)[Exercises #ch]
    #metadata((kind: "start", ch: ch))<_t23_check>
    #lorem(120)#footnote[Chapter #(ch) footnote A.]

    #lorem(220)#footnote[Chapter #(ch) footnote B.]
    #metadata((kind: "end", ch: ch))<_t23_check>
  ]
  [Postamble after chapter #ch. #sidenote[After #ch]]
}

// Single-page fit with postamble (must not insert a blank page).
#pagebreak()
#heading(level: 1)[Short Chapter]
#lorem(25)
#margin-reflow(margin: 1cm, columns: (count: 2, gutter: 10pt), set-page-margin: true)[
  #metadata((kind: "short-fit", ch: 13))<_t23_check>
  #lorem(40)
]
#metadata((kind: "short-post", ch: 13))<_t23_check>
Postamble after short reflow.

// At-top start with static margin (must not insert a blank leading page).
#pagebreak()
#metadata((kind: "top-before", ch: 14))<_t23_check>
#margin-reflow(margin: (x: 1cm), columns: (count: 2, gutter: 10pt), set-page-margin: true)[
  #metadata((kind: "top-inside", ch: 14))<_t23_check>
  #lorem(250)
]
