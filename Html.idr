-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
-- Html.idr - Ddraig's typed, correct-by-construction HTML core.
--
-- This is the first load-bearing theorem of the "proof end" of the stack
-- (see ARCHITECTURE.adoc, obligation O2 plus a fragment of O3):
--
--   * `render` is TOTAL: every value of `Html` maps to a String. There is no
--     partial path and no "should-not-happen" guard. (O2: well-formedness.)
--
--   * An `Img` node CANNOT be constructed without a non-blank `Alt`. The AST
--     can still express an image without alt in three ways, each explicit and
--     each handled by Attest.idr: `UnlabelledImg` (the author omitted it),
--     `Elem`/`Void` with tag "img", and `Raw` markup. The first two make a page
--     fail certification; `Raw` is outside the checked content and is reported
--     as unchecked. So "every image on a certified page carries alt text"
--     holds for the typed content, enforced by the type-checker plus a total
--     decision. (O3 fragment: alt *presence* is decidable; alt *meaningfulness*
--     stays author-owned -- see ARCHITECTURE.adoc "What provably accessible means".)
--
-- Text content is escaped on render; raw passthrough is an explicit, named
-- constructor so the one trust boundary in the output is visible in source.

module Html

-- public: a caller of `Void` must be able to discharge its `So` proof.
import public Data.So
import Data.String

%default total

-- ============================================================================
-- Alt text: non-empty by construction
-- ============================================================================

||| Has this string a character that shows something? Those that do not are
||| Unicode's `White_Space` characters (`trim` and the Prelude's `isSpace` know
||| only some of them) and its `Default_Ignorable_Code_Point` characters, such
||| as the zero-width space. A string that mixes these with other characters is
||| not blank.
|||
||| It uses the Prelude only: a function from `Data.String` does not reduce in a
||| module that has not imported it, so a caller of `MkAlt` that imports only
||| `Html` could not solve the proof.
public export
isNonBlank : String -> Bool
isNonBlank s = any (not . isBlankChar) (unpack s)
  where
    within : Char -> (Char, Char) -> Bool
    within c (lo, hi) = c >= lo && c <= hi

    isBlankChar : Char -> Bool
    isBlankChar c =
      isSpace c || any (within c)
        -- White_Space beyond what `isSpace` knows
        [ ('\x85', '\x85'), ('\x1680', '\x1680'), ('\x2000', '\x200A')
        , ('\x2028', '\x2029'), ('\x202F', '\x202F'), ('\x205F', '\x205F')
        , ('\x3000', '\x3000')
        -- Default_Ignorable_Code_Point
        , ('\xAD', '\xAD'), ('\x34F', '\x34F'), ('\x61C', '\x61C')
        , ('\x115F', '\x1160'), ('\x17B4', '\x17B5'), ('\x180B', '\x180F')
        , ('\x200B', '\x200F'), ('\x202A', '\x202E'), ('\x2060', '\x206F')
        , ('\x3164', '\x3164'), ('\xFE00', '\xFE0F'), ('\xFEFF', '\xFEFF')
        , ('\xFFA0', '\xFFA0'), ('\xFFF0', '\xFFF8'), ('\x1BCA0', '\x1BCA3')
        , ('\x1D173', '\x1D17A'), ('\xE0000', '\xE0FFF')
        ]

||| Alternative text for an image. `MkAlt` is inhabited only when its argument
||| is statically non-blank: the erased `So (isNonBlank text)` witness carries
||| the proof and costs nothing at runtime. `MkAlt ""` and `MkAlt "   "` do not
||| type-check, because `So (isNonBlank "   ")` = `So False` is uninhabited.
||| (Requiring only `text /= ""` would let whitespace-only alt through, which a
||| screen reader announces as nothing.)
public export
data Alt : Type where
  MkAlt : (text : String) -> {auto 0 prf : So (isNonBlank text)} -> Alt

||| Recover the underlying text (total).
public export
altText : Alt -> String
altText (MkAlt t) = t

||| Boundary validator for alt text arriving from untrusted input (a2ml /
||| front-matter): a TOTAL decision that trims, rejects empty/whitespace-only,
||| and otherwise yields a proof-carrying `Alt`. This is "parse untrusted,
||| then validate totally" in miniature (ARCHITECTURE.adoc, trust boundaries).
public export
mkAlt : String -> Maybe Alt
mkAlt raw =
  let t = trim raw in
  case choose (isNonBlank t) of
    Left  prf => Just (MkAlt t {prf})
    Right _   => Nothing

-- ============================================================================
-- HTML AST
-- ============================================================================

||| An attribute is a (name, value) pair; both are escaped on render.
public export
Attr : Type
Attr = (String, String)

||| Is this the name of an HTML void element, one that takes no end tag? Ask
||| with the name in lower case.
public export
isVoidName : String -> Bool
isVoidName "area"   = True
isVoidName "base"   = True
isVoidName "br"     = True
isVoidName "col"    = True
isVoidName "embed"  = True
isVoidName "hr"     = True
isVoidName "img"    = True
isVoidName "input"  = True
isVoidName "link"   = True
isVoidName "meta"   = True
isVoidName "source" = True
isVoidName "track"  = True
isVoidName "wbr"    = True
isVoidName _        = False

||| `isVoidName` in any case. It lowers with the Prelude only: `Data.String`'s
||| `toLower` does not reduce in a module that has not imported it, so a caller
||| of `Void` that imports only `Html` could not solve the proof.
public export
isVoidTag : String -> Bool
isVoidTag tag = isVoidName (pack (map toLower (unpack tag)))

||| A correct-by-construction HTML fragment. The set of constructors is the set
||| of shapes the renderer can emit; there is no constructor for malformed
||| markup, and (crucially) no way to build an image without alt text.
public export
data Html : Type where
  ||| Plain text -- HTML-escaped on render.
  Text : String -> Html
  ||| Trusted raw passthrough -- the ONE place output is not escaped.
  Raw  : String -> Html
  ||| A generic element: tag, attributes, children.
  Elem : (tag : String) -> List Attr -> List Html -> Html
  ||| An image: src plus a MANDATORY non-empty alt. Cannot be built otherwise.
  Img  : (src : String) -> Alt -> Html
  ||| A decorative image: explicitly empty alt (WCAG: decorative images take
  ||| alt=""). Kept distinct from `Img` so the "informative images carry
  ||| non-empty alt" invariant stays exact -- decorative is a deliberate,
  ||| visible choice, never an accidental empty `Img`.
  DecorativeImg : (src : String) -> Html
  ||| An image whose author gave no alt text and did not mark it decorative.
  ||| It exists so that the omission is represented, not guessed at: it renders
  ||| with no alt attribute, and Attest's `ImagesLabelled` predicate rejects any
  ||| page that contains one, so it can never appear on a certified page.
  UnlabelledImg : (src : String) -> Html
  ||| A void (self-closing) element: tag + attributes, no children. Renders
  ||| `<tag ... />` (e.g. <hr/>). Distinct from `Elem` so void elements never
  ||| get an invalid end tag.
  |||
  ||| Only a void tag name can be used. A browser reads `<pre />` or `<h1 />`
  ||| as an opening tag, and Attest's predicates for those elements look at
  ||| `Elem` only, so either would reach a certified page unchecked.
  Void : (tag : String) -> {auto 0 prf : So (isVoidTag tag)} ->
         List Attr -> Html

-- ============================================================================
-- Rendering (total)
-- ============================================================================

-- Rendering works on characters, in accumulator style: `renderOnto h k` is the
-- characters of `h` followed by `k`. Nothing is ever appended to the end of
-- something already built, so the cost is linear in the output, and `pack` runs
-- once. `pack` is used on purpose: it still reduces in types (so the bytes can
-- be stated in proofs, see `exampleBytes`) and it compiles to a linear
-- primitive. Do not use `concat`/`concatMap` to join strings: in compiled code
-- they are a left fold of `++`, which is quadratic.

public export
escapeOnto : List Char -> List Char -> List Char
escapeOnto []          k = k
escapeOnto ('<' :: cs) k = '&' :: 'l' :: 't' :: ';' :: escapeOnto cs k
escapeOnto ('>' :: cs) k = '&' :: 'g' :: 't' :: ';' :: escapeOnto cs k
escapeOnto ('&' :: cs) k = '&' :: 'a' :: 'm' :: 'p' :: ';' :: escapeOnto cs k
escapeOnto ('"' :: cs) k = '&' :: 'q' :: 'u' :: 'o' :: 't' :: ';' :: escapeOnto cs k
escapeOnto (c   :: cs) k = c :: escapeOnto cs k

-- `s`, escaped, followed by `k`.
public export
escOnto : String -> List Char -> List Char
escOnto s k = escapeOnto (unpack s) k

-- `s`, as it is, followed by `k`.
public export
strOnto : String -> List Char -> List Char
strOnto s k = unpack s ++ k

public export
attrsOnto : List Attr -> List Char -> List Char
attrsOnto []               k = k
attrsOnto ((n, v) :: rest) k =
  ' ' :: escOnto n (strOnto "=\"" (escOnto v ('"' :: attrsOnto rest k)))

-- `renderOnto` and `renderForestOnto` are mutually recursive over the rose
-- tree. The recursion is structural (children are subterms), so the totality
-- checker accepts it without `assert_total` -- which matters: an `assert_total`
-- here would forfeit the very property this module exists to demonstrate.
mutual
  public export
  renderOnto : Html -> List Char -> List Char
  renderOnto (Text s) k = escOnto s k
  renderOnto (Raw s)  k = strOnto s k
  renderOnto (Img src alt) k =
    strOnto "<img src=\"" (escOnto src
      (strOnto "\" alt=\"" (escOnto (altText alt) (strOnto "\" />" k))))
  renderOnto (DecorativeImg src) k =
    strOnto "<img src=\"" (escOnto src (strOnto "\" alt=\"\" />" k))
  renderOnto (UnlabelledImg src) k =
    strOnto "<img src=\"" (escOnto src (strOnto "\" />" k))
  renderOnto (Void tag attrs) k =
    '<' :: escOnto tag (attrsOnto attrs (strOnto " />" k))
  renderOnto (Elem tag attrs kids) k =
    '<' :: escOnto tag (attrsOnto attrs ('>' ::
      renderForestOnto kids (strOnto "</" (escOnto tag ('>' :: k)))))

  public export
  renderForestOnto : List Html -> List Char -> List Char
  renderForestOnto []        k = k
  renderForestOnto (h :: hs) k = renderOnto h (renderForestOnto hs k)

public export
renderDocOnto : List Html -> List Char
renderDocOnto []        = []
renderDocOnto (b :: bs) = renderOnto b ('\n' :: renderDocOnto bs)

||| Render an HTML fragment to a String. TOTAL.
public export
render : Html -> String
render h = pack (renderOnto h [])

||| Render a list of fragments in order. TOTAL.
public export
renderForest : List Html -> String
renderForest hs = pack (renderForestOnto hs [])

||| Render a list of block nodes as a document body: each block rendered and
||| followed by a newline. The canonical body string for a `List Html`; shared
||| by the build pipeline and by the O3 attestation (Attest.idr) so the echo
||| witness is over exactly the bytes that are written.
public export
renderDoc : List Html -> String
renderDoc bs = pack (renderDocOnto bs)

||| A code block. A `pre` scrolls sideways when a line is long, so it takes
||| keyboard focus (WCAG 2.1.1).
public export
preBlock : List Html -> Html
preBlock kids = Elem "pre" [("tabindex", "0")] kids

-- ============================================================================
-- Worked example (this type-checks)
-- ============================================================================

||| A figure with a captioned, alt-texted image. Compiles, because the alt is
||| non-empty.
public export
exampleOk : Html
exampleOk =
  Elem "figure" []
    [ Img "/dragon.png" (MkAlt "A red dragon breathing fire")
    , Elem "figcaption" [] [ Text "Ddraig -- types that breathe fire" ]
    ]

-- The rendered bytes, checked at compile time: nesting, attributes, escaping
-- and the newline after each block. (This fails to compile if rendering stops
-- reducing in types.)
exampleBytes : renderDoc [Elem "p" [("title", "a\"b")] [Text "a<b & c>d"], Void "hr" []]
             = "<p title=\"a&quot;b\">a&lt;b &amp; c&gt;d</p>\n<hr />\n"
exampleBytes = Refl

-- A void element's name may be in any case.
voidAnyCase : render (Void "HR" []) = "<HR />"
voidAnyCase = Refl

-- An element with an end tag cannot be written in the void form. The compiler
-- checks that each of these is refused, and that the reason is the proof.
failing "Can't find an implementation for So"
  voidPre : Html
  voidPre = Void "pre" []

failing "Can't find an implementation for So"
  voidHeading : Html
  voidHeading = Void "H1" []

-- Blank alt text cannot be written. (`mkAlt`'s refusal is checked at run time
-- by `ddraig test-attest`.)
failing "Can't find an implementation for So"
  altEmpty : Alt
  altEmpty = MkAlt ""

failing "Can't find an implementation for So"
  altWhitespace : Alt
  altWhitespace = MkAlt " \t\r\n "

failing "Can't find an implementation for So"
  altUnicodeSpace : Alt
  altUnicodeSpace = MkAlt "\x2003\x3000"

failing "Can't find an implementation for So"
  altZeroWidth : Alt
  altZeroWidth = MkAlt "\x200B\x200C\x200D\x2060\xFEFF"

-- Invisible characters beside visible ones are allowed.
altMixed : Alt
altMixed = MkAlt "\x200B dragon"

-- The counterexample below is left in a comment ON PURPOSE: it does NOT
-- type-check, which is the whole point of this module.
--
--   bad : Html
--   bad = Img "/dragon.png" (MkAlt "")
--
-- `So ("" /= "")` reduces to `So False`, which has no inhabitant, so there is
-- no proof for `auto` to find and the program is rejected at compile time.
