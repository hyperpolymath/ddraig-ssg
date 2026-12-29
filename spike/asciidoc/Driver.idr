-- SPDX-License-Identifier: MPL-2.0
||| SPIKE driver: adapt the neutral tree to Ddraig's typed HTML, then run the
||| same accessibility decision the generator runs.
module Main

import Asciidoc
import Html
import Attest
import System
import System.File

mutual
  inl : Inline -> Html
  inl (Plain s) = Text s
  inl (Strong is) = Elem "strong" [] (inls is)
  inl (Mono s) = Elem "code" [] [Text s]
  inl (Link u is) = Elem "a" [("href", u)] (inls is)

  inls : List Inline -> List Html
  inls [] = []
  inls (i :: is) = inl i :: inls is

li : List Inline -> Html
li = Elem "li" [] . inls

blk : Block -> Html
blk (Heading k is) = Elem ("h" ++ show k) [] (inls is)
blk (Para is) = Elem "p" [] (inls is)
blk (Source g c) =
  Elem "pre" [] [Elem "code" (if g == "" then [] else [("class", "language-" ++ g)]) [Text c]]
blk (Literal c) = Elem "pre" [] [Text c]
blk (Bullets xs) = Elem "ul" [] (map li xs)
blk (Numbered xs) = Elem "ol" [] (map li xs)

toHtml : Document -> List Html
toHtml d = Elem "h1" [] (inls d.title) :: map blk d.body

covering
main : IO ()
main = do
  [_, path] <- getArgs
    | _ => die "usage: adoc-spike FILE"
  Right src <- readFile path
    | Left e => die (show e)
  case parse src of
    Left ps => do
      traverse_ (\p => putStrLn (path ++ ":" ++ show p.line ++ ": " ++ p.what)) ps
      exitFailure
    Right d => do
      let html = toHtml d
      case certify html of
        Right _ => putStr (renderDoc html)
        Left vs => do traverse_ (\v => putStrLn ("a11y: " ++ v)) vs; exitFailure
