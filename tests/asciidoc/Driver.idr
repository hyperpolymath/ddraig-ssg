-- SPDX-License-Identifier: MPL-2.0
||| SPIKE driver: adapt the neutral tree to Ddraig's typed HTML, then run the
||| same accessibility decision the generator runs.
module Main

import Asciidoc
import AsciidocHtml
import Html
import Attest
import System
import System.File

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
      let html = fst (toHtml id d)
      case certify html of
        Right _ => putStr (renderDoc html)
        Left vs => do traverse_ (\v => putStrLn ("a11y: " ++ v)) vs; exitFailure
