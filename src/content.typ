// Content splitting.
//
// Content is cut into "units" (roughly CJK clusters, punctuation, words and
// spaces) so that the flow functions can measure and redistribute it. These
// helpers are shared by all flow functions and are not part of the public API.

#let _re-han = regex("^\p{script=Han}$")


#let _lead-punct = "（【《〈「『〔［｛“‘"
#let _trail-punct = "），、。；：？！》】〉」』〕］｝”’…—"

#let _is-han(c) = c != "" and c.matches(_re-han).len() > 0

#let _is-lead(c) = c != "" and _lead-punct.contains(c)

#let _is-trail(c) = c != "" and _trail-punct.contains(c)

#let _is-space(c) = c in (" ", "　", "\t", "\u{00A0}")

#let _space = [ ]

#let _all-ascii-space(s) = s != "" and s.clusters().all(c => c == " ")

// Elements that are transparently unwrapped when splitting styled text.
#let _transparent = (emph, strong, underline, overline, strike, highlight, smallcaps, sub, super, link, align)

#let _is-styled-text(cont) = type(cont) == content and cont.has("child") and cont.has("styles")

// Internal frame markers used to split breakable `block` and multi-block
// `styled` containers across columns and pages while preserving their styling.
#let _is-block-open(u) = type(u) == dictionary and u.at("_riffle", default: none) == "block-open"
#let _is-block-close(u) = type(u) == dictionary and u.at("_riffle", default: none) == "block-close"
#let _is-styled-open(u) = type(u) == dictionary and u.at("_riffle", default: none) == "styled-open"
#let _is-styled-close(u) = type(u) == dictionary and u.at("_riffle", default: none) == "styled-close"
#let _is-open-marker(u) = _is-block-open(u) or _is-styled-open(u)
#let _is-close-marker(u) = _is-block-close(u) or _is-styled-close(u)
#let _is-marker(u) = type(u) == dictionary and "_riffle" in u

#let _is-space-unit(u) = {
  if type(u) != content { return false }
  if repr(u.func()) == "space" { return true }
  if u.func() == text and u.has("text") and type(u.text) == str and _all-ascii-space(u.text) {
    return true
  }
  false
}

#let _is-splittable-block(cont) = {
  if type(cont) != content or cont.func() != block { return false }
  if not cont.has("body") or cont.at("body", default: none) == none { return false }
  if cont.at("breakable", default: true) == false { return false }
  if cont.at("sticky", default: false) == true { return false }
  if cont.at("height", default: auto) != auto { return false }
  if cont.at("clip", default: false) == true { return false }
  true
}

#let _has-block-unit(units) = units.any(u => {
  if _is-open-marker(u) { return true }
  if type(u) != content { return false }
  let f = u.func()
  if f in (parbreak, figure, heading, block, list, enum, terms, table, quote, grid, stack, columns) {
    return true
  }
  if repr(f) == "equation" and u.at("block", default: false) { return true }
  false
})

#let _wrap-frame(frame, inner) = {
  let out = if frame._riffle == "block-open" {
    block(..frame.fields, inner)
  } else {
    (frame.func)(inner, frame.styles, ..frame.fields)
  }
  let lbl = frame.at("label", default: none)
  if lbl == none { out } else { [#out#label(str(lbl))] }
}

// Compute the stack of frames that remain open after consuming `units`, with
// labels cleared so continuation halves never duplicate labels.
#let _open-frames(units) = {
  let open = ()
  for u in units {
    if _is-open-marker(u) {
      let cont = u
      cont.insert("label", none)
      open.push(cont)
    } else if _is-close-marker(u) {
      if open.len() > 0 { let _ = open.pop() }
    }
  }
  open
}

// Extract the plain text of a unit, or `none` when the unit is not simple
// styled text. Used to detect all-lead/all-trail units for punctuation gluing.
#let _unit-text(u) = {
  if type(u) == str { return u }
  if type(u) != content { return none }
  if u.has("text") {
    let t = u.text
    if type(t) == str { return t }
    return _unit-text(t)
  }
  if _is-styled-text(u) { return _unit-text(u.child) }
  if u.func() in _transparent and u.has("body") { return _unit-text(u.body) }
  if repr(u.func()) == "sequence" {
    let s = ""
    for child in u.children {
      let cs = _unit-text(child)
      if cs == none { return none }
      s += cs
    }
    return s
  }
  none
}

#let _all-lead(u) = {
  let s = _unit-text(u)
  s != none and s != "" and s.clusters().all(_is-lead)
}

#let _all-trail(u) = {
  let s = _unit-text(u)
  s != none and s != "" and s.clusters().all(_is-trail)
}

// Merge leading/trailing punctuation into neighbouring units so that a unit is
// never split between a punctuation mark and the character it belongs to.
#let _glue(units) = {
  let out = ()
  let pending = none
  for u in units {
    if _is-marker(u) {
      if pending != none {
        out.push(pending)
        pending = none
      }
      out.push(u)
      continue
    }
    if pending != none {
      u = pending + u
      pending = none
    }
    if _all-lead(u) {
      pending = u
    } else if _all-trail(u) and out.len() > 0 and not _is-marker(out.last()) {
      let i = out.len() - 1
      let merged = out.at(i) + u
      out = out.slice(0, i)
      out.push(merged)
    } else {
      out.push(u)
    }
  }
  if pending != none {
    out.push(pending)
  }
  out
}

#let _split-string(s) = {
  let tokens = ()
  let current = ""
  for c in s.clusters() {
    if _is-han(c) or _is-lead(c) or _is-trail(c) {
      if current != "" {
        tokens.push(current)
        current = ""
      }
      tokens.push(c)
    } else if _is-space(c) {
      if current != "" {
        tokens.push(current)
        current = ""
      }
      if tokens.len() == 0 or not _all-ascii-space(tokens.last()) {
        tokens.push(c)
      }
    } else {
      current += c
    }
  }
  if current != "" {
    tokens.push(current)
  }
  _glue(tokens).map(t => {
    if type(t) != str {
      t
    } else if _all-ascii-space(t) {
      _space
    } else {
      text(t)
    }
  })
}

// Rebuild a styled element from its split body. Labels are not constructor
// arguments and are moved to the rebuilt element.
#let _rebuild-body(func, fields, inner) = {
  let lbl = if "label" in fields { fields.remove("label") } else { none }
  let out = if func == link {
    let dest = fields.remove("dest")
    func(dest, inner, ..fields)
  } else if func == align {
    let alignment = fields.remove("alignment")
    func(alignment, inner, ..fields)
  } else {
    func(inner, ..fields)
  }
  if lbl == none { out } else { [#out#label(str(lbl))] }
}

#let _split-text-element(cont, split) = {
  let func = cont.func()
  let fields = cont.fields()
  let lbl = if "label" in fields { fields.remove("label") } else { none }
  let pieces = if cont.has("text") {
    let inner = fields.remove("text")
    let pieces = if type(inner) == str { _split-string(inner) } else { split(inner) }
    if fields.len() == 0 { pieces } else { pieces.map(p => func(..fields, p)) }
  } else {
    let inner = fields.remove("child")
    let styles = fields.remove("styles")
    let pieces = if type(inner) == str { _split-string(inner) } else { split(inner) }
    pieces.map(p => func(p, styles, ..fields))
  }
  // Keep the label on the last piece so its position is preserved.
  if lbl == none or pieces.len() == 0 { pieces } else {
    pieces.slice(0, pieces.len() - 1) + ([#pieces.last()#label(str(lbl))],)
  }
}

#let _split-wrapper(cont, split) = {
  let func = cont.func()
  let fields = cont.fields()
  let inner = fields.remove("body")
  let lbl = if "label" in fields { fields.remove("label") } else { none }
  let raw = split(inner)
  if raw.any(_is-marker) { return (cont,) }
  let pieces = raw.map(p => _rebuild-body(func, fields, p))
  if lbl == none or pieces.len() == 0 { pieces } else {
    pieces.slice(0, pieces.len() - 1) + ([#pieces.last()#label(str(lbl))],)
  }
}

/// Split content into reflowable units. The unit boundaries are the CJK
/// characters, punctuation and whitespace runs that the flow functions need in
/// order to break content at the right places.
///
/// -> array
#let _split-units(cont) = {
  if type(cont) == str {
    return _split-string(cont)
  }
  if type(cont) != content {
    return (cont,)
  }
  let func = cont.func()
  if repr(func) == "sequence" {
    return _glue(cont.children.map(_split-units).flatten())
  }
  if func == text {
    return _split-text-element(cont, _split-units)
  }
  if _is-styled-text(cont) {
    if _unit-text(cont) != none {
      return _split-text-element(cont, _split-units)
    }
    let fields = cont.fields()
    let inner-child = fields.remove("child")
    let styles = fields.remove("styles")
    let lbl = if "label" in fields { fields.remove("label") } else { none }
    let pieces = if type(inner-child) == str { _split-string(inner-child) } else { _split-units(inner-child) }
    if pieces.len() == 0 { return (cont,) }
    if _has-block-unit(pieces) {
      return ((_riffle: "styled-open", func: func, styles: styles, fields: fields, label: lbl),) + pieces + ((_riffle: "styled-close"),)
    }
    let out = pieces.map(p => func(p, styles, ..fields))
    return if lbl == none { out } else {
      out.slice(0, out.len() - 1) + ([#out.last()#label(str(lbl))],)
    }
  }
  if _is-splittable-block(cont) {
    let fields = cont.fields()
    let body = fields.remove("body")
    let lbl = if "label" in fields { fields.remove("label") } else { none }
    let pieces = _split-units(body)
    if pieces.len() == 0 { return (cont,) }
    return ((_riffle: "block-open", fields: fields, label: lbl),) + pieces + ((_riffle: "block-close"),)
  }
  if func in _transparent and cont.has("body") {
    return _split-wrapper(cont, _split-units)
  }
  (cont,)
}

#let _join(units) = {
  if units.len() == 0 { return [] }
  if not units.any(_is-marker) { return units.join() }
  let stack = ((items: ()),)
  for u in units {
    if _is-open-marker(u) {
      stack.push((frame: u, items: ()))
    } else if _is-close-marker(u) {
      if stack.len() > 1 {
        let top = stack.pop()
        let built = _wrap-frame(top.frame, if top.items.len() == 0 { [] } else { top.items.join() })
        stack.last().items.push(built)
      }
    } else {
      stack.last().items.push(u)
    }
  }
  while stack.len() > 1 {
    let top = stack.pop()
    let built = _wrap-frame(top.frame, if top.items.len() == 0 { [] } else { top.items.join() })
    stack.last().items.push(built)
  }
  let root = stack.at(0).items
  if root.len() == 0 { [] } else { root.join() }
}
