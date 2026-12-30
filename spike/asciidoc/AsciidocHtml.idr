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

export
blk : Block -> Html
blk (Heading k is) = Elem ("h" ++ show k) [] (inls is)
blk (Para is) = Elem "p" [] (inls is)
blk (Source g c) =
  Elem "pre" [] [Elem "code" (if g == "" then [] else [("class", "language-" ++ g)]) [Text c]]
blk (Literal c) = Elem "pre" [] [Text c]
blk (Bullets xs) = Elem "ul" [] (map li xs)
blk (Numbered xs) = Elem "ol" [] (map li xs)

export
toHtml : Document -> List Html
toHtml d = Elem "h1" [] (inls d.title) :: map blk d.body
