-- SPDX-License-Identifier: MPL-2.0
||| Adapt the neutral AsciiDoc tree to Ddraig's typed HTML core.
module AsciidocHtml

import Asciidoc
import Html

%default total

mutual
  inl : Inline -> Html
  inl (Plain s) = Text s
  inl (Strong is) = Elem "strong" [] (inls is)
  inl (Mono s) = Elem "code" [] [Text s]
  inl (Link u is) = Elem "a" [("href", u)] (inls is)

  export
  inls : List Inline -> List Html
  inls [] = []
  inls (i :: is) = inl i :: inls is

li : List Inline -> Html
li = Elem "li" [] . inls

mutual
  ||| The text of inline nodes with the markup removed.
  export
  plain : List Inline -> String
  plain [] = ""
  plain (i :: is) = plain1 i ++ plain is

  plain1 : Inline -> String
  plain1 (Plain s) = s
  plain1 (Strong is) = plain is
  plain1 (Mono s) = s
  plain1 (Link _ is) = plain is

||| A heading as a table of contents needs it.
public export
record Entry where
  constructor MkEntry
  level : Nat
  inner : List Html
  anchor : String

entry : (slug : String -> String) -> Nat -> List Inline -> Entry
entry slug k is = MkEntry k (inls is) (slug (plain is))

head_ : Entry -> Html
head_ e = Elem ("h" ++ show e.level) [("id", e.anchor)] e.inner

blk : Block -> Html
blk (Section _ _) = Text ""   -- headings are built by `toHtml`
blk (Para is) = Elem "p" [] (inls is)
blk (Source g c) =
  Elem "pre" [] [Elem "code" (if g == "" then [] else [("class", "language-" ++ g)]) [Text c]]
blk (Literal c) = Elem "pre" [] [Text c]
blk (Bullets xs) = Elem "ul" [] (map li xs)
blk (Numbered xs) = Elem "ol" [] (map li xs)

body_ : (slug : String -> String) -> List Block -> (List Html, List Entry)
body_ _ [] = ([], [])
body_ slug (b :: bs) =
  let (hs, es) = body_ slug bs
  in case b of
       Section k is => let e = entry slug k is in (head_ e :: hs, e :: es)
       _ => (blk b :: hs, es)

||| The page body, starting with the title as its only `h1`, and its headings.
||| `slug` makes heading anchors, as the generator does for Markdown.
export
toHtml : (slug : String -> String) -> Document -> (List Html, List Entry)
toHtml slug d =
  let t = entry slug 1 d.title
      (hs, es) = body_ slug d.body
  in (head_ t :: hs, t :: es)
