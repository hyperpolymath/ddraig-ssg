-- SPDX-License-Identifier: MPL-2.0
||| Fuzzing driver: for each file named in the list, write FILE.html if the
||| parser accepts it, and print the name.
module Main

import Asciidoc
import AsciidocHtml
import Html
import Data.String
import System
import System.File

covering
one : String -> IO ()
one path = do
  Right src <- readFile path
    | Left _ => pure ()
  case parse src of
    Left _ => pure ()
    Right d => do
      Right () <- writeFile (path ++ ".html") (renderDoc (fst (toHtml id d)))
        | Left e => die (show e)
      putStrLn path

covering
main : IO ()
main = do
  [_, list] <- getArgs
    | _ => die "usage: batch LISTFILE"
  Right src <- readFile list
    | Left e => die (show e)
  traverse_ one (filter (/= "") (lines src))
