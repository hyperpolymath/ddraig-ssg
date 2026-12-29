-- SPDX-License-Identifier: MPL-2.0
||| SPIKE: a total parser for a strict core of AsciiDoc.
|||
||| The output is a neutral document tree with no HTML in it, so that a
||| generator (Ddraig) adapts it to its own typed HTML. Anything outside the
||| core is a located problem, never silently printed as text.
|||
||| Totality comes from shape: the block parser is a left fold over the lines,
||| and every step of the inline scanner consumes at least one character.
module Asciidoc

import Data.List
import Data.Maybe
import Data.String

%default total

public export
data Inline : Type where
  Plain  : String -> Inline
  Strong : List Inline -> Inline
  Mono   : String -> Inline
  Link   : (url : String) -> List Inline -> Inline

public export
data Block : Type where
  Heading  : (level : Nat) -> List Inline -> Block
  Para     : List Inline -> Block
  Source   : (lang : String) -> (code : String) -> Block
  Literal  : String -> Block
  Bullets  : List (List Inline) -> Block
  Numbered : List (List Inline) -> Block

public export
record Document where
  constructor MkDocument
  title : List Inline
  body  : List Block

public export
record Problem where
  constructor MkProblem
  line : Nat
  what : String

-- Inline ----------------------------------------------------------------------

data Frame = InStrong | InLink String

data Mode
  = Text
  | Code Bool (List Char)   -- True: `+literal+`
  | Url Bool (List Char)    -- True: a bare autolink

record Scan where
  constructor MkScan
  mode  : Mode
  buf   : List Char                  -- pending plain text, reversed
  out   : List Inline                -- finished nodes, reversed
  stack : List (Frame, List Inline)  -- open spans with the nodes before them
  prev  : Char

flush : Scan -> Scan
flush s = case s.buf of
  [] => s
  b  => { buf := [], out $= (Plain (pack (reverse b)) ::) } s

emit : Inline -> Scan -> Scan
emit n s = { out $= (n ::) } (flush s)

open_ : Frame -> Scan -> Scan
open_ f s = let s' = flush s in { stack $= ((f, s'.out) ::), out := [] } s'

close_ : (List Inline -> Inline) -> List Inline -> List (Frame, List Inline) -> Scan -> Scan
close_ node before rest s =
  { out := node (reverse s.out) :: before, stack := rest } s

lit : Char -> Scan -> Scan
lit c s = { buf $= (c ::), prev := c } s

head_ : List Char -> Char
head_ [] = ' '
head_ (c :: _) = c

endsBare : Char -> Bool
endsBare c = isSpace c || c == '<' || c == ']' || c == ')'

||| Close a bare URL, giving back trailing sentence punctuation.
bare : List Char -> Scan -> Scan
bare acc s =
  let (punct, url) = span (\c => c == '.' || c == ',' || c == ';' || c == ':') acc
      u = pack (reverse url)
      s' = emit (Link u [Plain u]) ({ mode := Text } s)
  in foldl (flip lit) s' (reverse punct)

has : String -> List Char -> Bool
has p cs = isPrefixOf (unpack p) cs

||| Text that Asciidoctor would rewrite or treat as markup, which this core does
||| not do. Used for running text and for backtick code, where Asciidoctor still
||| applies substitutions. Printing such text unchanged would be a silent
||| difference, so it is a problem instead.
hazard : (prev : Char) -> Char -> List Char -> Maybe String
hazard prev c cs =
  let next = head_ cs
      after = head_ (drop 1 cs)
      inWord : Bool
      inWord = isAlphaNum prev
      opens : Bool
      opens = not inWord && not (isSpace next)
      token : List Char
      token = takeWhile (not . isSpace) cs
      macro : String -> String -> Maybe String
      macro rest what = if not inWord && has rest cs then Just what else Nothing
      when_ : Bool -> String -> Maybe String
      when_ b w = if b then Just w else Nothing
  in case c of
    '\\' => Just "backslash escape"
    '-' => if next == '>' then Just "arrow replacement"
           else when_ (next == '-' && ((isSpace prev && isSpace after) || (inWord && isAlphaNum after)))
                      "dash replacement `--`"
    '=' => when_ (next == '>') "arrow replacement"
    '<' => if next == '<' then Just "cross-reference `<<id>>`"
           else if next == '-' || next == '=' then Just "arrow replacement"
           else when_ (has "http" cs || has "mailto" cs) "angle-bracket URL"
    '.' => when_ (has ".." cs) "ellipsis replacement"
    '(' => when_ (has "C)" cs || has "R)" cs || has "TM)" cs) "symbol replacement"
    '&' => when_ ((next == '#' || isAlpha next) && elem ';' token) "character reference"
    '{' => when_ (isAlpha next) "attribute reference `{name}`"
    '[' => when_ (next == '[') "inline anchor `[[id]]`"
    '_' => when_ (opens && elem '_' cs) "emphasis `_text_`"
    '+' => when_ ((opens && next /= '+' && elem '+' cs) || (next == '+' && isInfixOf (unpack "++") (drop 1 cs)))
                 "passthrough `+text+`"
    '#' => when_ (opens && elem '#' cs) "highlight `#text#`"
    '^' => when_ (elem '^' token) "superscript"
    '~' => when_ (elem '~' token) "subscript"
    '"' => when_ (next == '`') "curly quotes"
    '\'' => when_ (next == '`') "curly quotes"
    ':' => when_ (has "//" cs) "URL scheme other than https"
    '@' => when_ (inWord && elem '.' token) "bare e-mail address"
    'i' => macro "mage:" "image macro"
    'x' => macro "ref:" "xref macro"
    'p' => macro "ass:" "pass macro"
    'f' => macro "ootnote:" "footnote"
    'm' => macro "ailto:" "mailto macro"
    _ => Nothing

refuse : Nat -> String -> Either Problem a
refuse n w = Left (MkProblem n ("unsupported: " ++ w))

||| One character in running text, given the rest of the line.
text : Nat -> Char -> List Char -> Scan -> Either Problem Scan
text n c cs s =
  let next = head_ cs
      opens : Bool
      opens = not (isAlphaNum s.prev) && not (isSpace next)
  in case c of
    '`' => Right ({ mode := Code False [], prev := c } (flush s))
    '*' => if next == '*' then refuse n "unconstrained bold `**`"
           else case s.stack of
             ((InStrong, before) :: rest) =>
                if not (isSpace s.prev) && not (isAlphaNum next)
                   then Right ({ prev := c } (close_ Strong before rest (flush s)))
                   else Right (lit c s)
             _ => Right (if opens then { prev := c } (open_ InStrong s) else lit c s)
    ']' => case s.stack of
             ((InLink u, before) :: rest) =>
                Right ({ prev := c } (close_ (Link u) before rest (flush s)))
             _ => Right (lit c s)
    _ => case hazard s.prev c cs of
           Just w => refuse n w
           Nothing => Right (lit c s)

finish : Nat -> Scan -> Either Problem (List Inline)
finish n s =
  let s' = case s.mode of
             Url True acc => bare acc s
             _ => s
  in case s'.mode of
       Code _ _ => Left (MkProblem n "unterminated `monospace`")
       Url _ _  => Left (MkProblem n "link without `[text]`")
       Text => case s'.stack of
                 [] => Right (reverse (flush s').out)
                 ((InStrong, _) :: _) => Left (MkProblem n "unmatched `*`")
                 ((InLink _, _) :: _) => Left (MkProblem n "unterminated link text")

||| One step: the new state, and how many further characters were consumed.
||| Not recursive, so the termination argument lives entirely in `scan`.
step_ : Nat -> Char -> List Char -> Scan -> Either Problem (Nat, Scan)
step_ n c cs s =
  case s.mode of
    Code True acc =>
      if c == '+' && head_ cs == '`'
         then Right (1, { mode := Text, prev := '`' } (emit (Mono (pack (reverse acc))) s))
         else Right (0, { mode := Code True (c :: acc) } s)
    Code False acc =>
      if c /= '`' && c /= '"' && c /= '\'' && not (c == '+' && isNil acc)
         && (isJust (hazard (fromMaybe '`' (head' acc)) c cs)
             || (c == '*' && not (isAlphaNum (fromMaybe '`' (head' acc))) && not (isSpace (head_ cs)) && elem '*' cs))
         then refuse n ("markup inside code; write it as `+literal+` in backticks (at '" ++ pack [c] ++ "')")
      else if c == '`'
         then Right (0, { mode := Text, prev := c } (emit (Mono (pack (reverse acc))) s))
         else if c == '+' && isNil acc
                 then Right (0, { mode := Code True [] } s)
                 else Right (0, { mode := Code False (c :: acc) } s)
    Url False acc =>
      if c == '[' then Right (0, { mode := Text, prev := c }
                                   (open_ (InLink (pack (reverse acc))) s))
      else if isSpace c then Left (MkProblem n "link without `[text]`")
      else Right (0, { mode := Url False (c :: acc) } s)
    Url True acc =>
      if c == '[' then Right (0, { mode := Text, prev := c }
                                   (open_ (InLink (pack (reverse acc))) s))
      else if endsBare c then map (0,) (text n c cs (bare acc s))
      else Right (0, { mode := Url True (c :: acc) } s)
    Text =>
      if c == 'l' && isPrefixOf (unpack "ink:") cs
         then Right (4, { mode := Url False [] } (flush s))
      else if c == 'h' && isPrefixOf (unpack "ttps://") cs
         then Right (7, { mode := Url True (reverse (unpack "https://")) } (flush s))
      else map (0,) (text n c cs s)

||| Total by structure: every call is on the tail of the list.
scan : Nat -> Nat -> List Char -> Scan -> Either Problem (List Inline)
scan n _ [] s = finish n s
scan n (S k) (_ :: cs) s = scan n k cs s
scan n Z (c :: cs) s = case step_ n c cs s of
  Left p => Left p
  Right (k, s') => scan n k cs s'

export
inlines : Nat -> String -> Either Problem (List Inline)
inlines n t = scan n 0 (unpack t) (MkScan Text [] [] [] ' ')

-- Blocks ----------------------------------------------------------------------

data Open
  = None
  | InPara Nat (List String)
  | InList Bool Nat (List (Nat, List String))  -- items and lines, reversed
  | InDelim String Nat (Maybe String) (List String)

record State where
  constructor MkState
  now      : Open
  attr     : Maybe (Nat, String)      -- a pending [source,..] or [arabic]
  heading  : Maybe (List Inline)
  blocks   : List Block               -- reversed
  problems : List Problem             -- reversed

problem : Nat -> String -> State -> State
problem n w s = { problems $= (MkProblem n w ::) } s

add : Block -> State -> State
add b s = { blocks $= (b ::) } s

withInline : Nat -> String -> (List Inline -> State -> State) -> State -> State
withInline n t k s = case inlines n t of
  Left p => { problems $= (p ::) } s
  Right is => k is s

joined : List String -> String
joined = fastConcat . intersperse " " . reverse

items : List (Nat, List String) -> State -> (SnocList (List Inline), State)
items [] s = ([<], s)   -- items arrive newest first; the result is in order
items ((n, ls) :: rest) s =
  let (done, s') = items rest s
  in case inlines n (joined ls) of
       Left p => (done, { problems $= (p ::) } s')
       Right is => (done :< is, s')

||| Close whatever paragraph or list is open.
close : State -> State
close s = case s.now of
  None => s
  InPara n ls => withInline n (joined ls) (\is => add (Para is)) ({ now := None } s)
  InList ord _ its =>
    let (done, s') = items its ({ now := None } s)
    in add (if ord then Numbered (done <>> []) else Bullets (done <>> [])) s'
  InDelim _ _ _ _ => s

stripPrefix : String -> String -> Maybe String
stripPrefix p l =
  if isPrefixOf p l then Just (pack (drop (length p) (unpack l))) else Nothing

headingOf : String -> Maybe (Nat, String)
headingOf l = go 0 (unpack l)
  where
    go : Nat -> List Char -> Maybe (Nat, String)
    go k ('=' :: cs) = go (S k) cs
    go (S k) (' ' :: cs) = Just (S k, trim (pack cs))
    go _ _ = Nothing

sourceLang : String -> Maybe String
sourceLang a = case stripPrefix "[source," a of
  Just r => case reverse (unpack r) of
              (']' :: l) => Just (pack (reverse l))
              _ => Nothing
  Nothing => Nothing

||| Block syntax that the core rejects, by how its line starts.
rejected : String -> Maybe String
rejected l =
  if isPrefixOf "|===" l then Just "table"
  else if isPrefixOf "//" l then Just "comment block"
  else if isPrefixOf ":" l then Just "document attribute"
  else if isPrefixOf "[" l && not (isPrefixOf "[[" l) then Just "block attribute line"
  else if isPrefixOf "[[" l then Just "block anchor"
  else if l == "====" || l == "****" || l == "____" || l == "++++" || l == "--"
          then Just "delimited block"
  else if l == "+" then Just "list continuation"
  else if any (\p => isPrefixOf p l) ["NOTE:", "TIP:", "WARNING:", "IMPORTANT:", "CAUTION:"]
          then Just "admonition"
  else if any (\p => isPrefixOf p l) ["include::", "ifdef::", "ifndef::", "ifeval::", "image::", "toc::"]
          then Just "block macro"
  else if isPrefixOf "**" l || isPrefixOf ".." l then Just "nested list"
  else if isPrefixOf "." l && not (isPrefixOf ". " l) then Just "block title"
  else if isPrefixOf "'''" l || isPrefixOf "<<<" l then Just "break"
  else if isPrefixOf "```" l then Just "Markdown code fence"
  else if isPrefixOf "#" l then Just "Markdown heading"
  else if isPrefixOf "> " l then Just "Markdown quote"
  else if isPrefixOf "- " l then Just "dash list"
  else if isDigitList (unpack l) then Just "explicitly numbered list"
  else if isInfixOf ":: " l || isSuffixOf "::" l then Just "description list"
  else Nothing
  where
    isDigitList : List Char -> Bool
    isDigitList cs = case span isDigit cs of
      (_ :: _, '.' :: ' ' :: _) => True
      _ => False

item : Bool -> Nat -> String -> State -> State
item ord n t s =
  if isPrefixOf "[ ] " t || isPrefixOf "[x] " t || isPrefixOf "[*] " t
     then problem n "unsupported: checklist" (close s)
  else case s.now of
  InList o start its =>
    if o == ord then { now := InList o start ((n, [t]) :: its), attr := Nothing } s
    else let s' = close s in { now := InList ord n [(n, [t])], attr := Nothing } s'
  _ => let s' = close s in { now := InList ord n [(n, [t])], attr := Nothing } s'

plain : Nat -> String -> State -> State
plain n l s = case s.now of
  InPara start ls => { now := InPara start (trim l :: ls) } s
  InList o start ((m, ls) :: its) => { now := InList o start ((m, trim l :: ls) :: its) } s
  _ => { now := InPara n [trim l] } s

isIdle : Open -> Bool
isIdle None = True
isIdle _ = False

step : State -> (Nat, String) -> State
step s (n, raw) =
  let l = pack (reverse (dropWhile isSpace (reverse (unpack raw)))) in
  case s.now of
    InDelim d start lang acc =>
      if l == d
         then let code = fastConcat (map (++ "\n") (reverse acc))
                  blk = maybe (if d == "...." then Literal code else Source "" code)
                              (\g => Source g code) lang
              in add blk ({ now := None } s)
         else { now := InDelim d start lang (raw :: acc) } s
    _ =>
      -- A line comment is dropped, as Asciidoctor does. `////` blocks are not supported.
      if isPrefixOf "//" raw && not (isPrefixOf "///" raw) then s
      else if l == "" then close s
      else if l == "----" || l == "...." then
        let s' = close s
            lang = maybe Nothing (sourceLang . snd) s'.attr
        in { now := InDelim l n lang [], attr := Nothing } s'
      else if isJust (sourceLang l) || l == "[arabic]" then { attr := Just (n, l) } (close s)
      else case headingOf l of
        Just (S Z, t) =>
          if isNothing s.heading && isNil s.blocks && not (isJust s.attr)
             then withInline n t (\is => { heading := Just is }) (close s)
             else problem n "a second `= Title`" (close s)
        Just (k, t) =>
          if k <= 6 then withInline n t (\is => add (Heading k is)) (close s)
          else problem n "heading deeper than six" (close s)
        Nothing => case (stripPrefix "* " l, stripPrefix ". " l) of
          (Just t, _) => item False n t s
          (_, Just t) => item True n t s
          _ => if isSuffixOf " +" l then problem n "unsupported: hard line break" (close s)
               else if isIdle s.now && (isPrefixOf " " raw || isPrefixOf "\t" raw)
                 then problem n "unsupported: indented literal paragraph" (close s)
               else case rejected l of
                 Just w => problem n ("unsupported: " ++ w) (close s)
                 Nothing => plain n l s

number : Nat -> List String -> List (Nat, String)
number _ [] = []
number n (l :: ls) = (n, l) :: number (S n) ls

splitLines : List Char -> List Char -> List String
splitLines acc [] = case acc of
  [] => []
  _  => [pack (reverse acc)]
splitLines acc ('\n' :: cs) = pack (reverse acc) :: splitLines [] cs
splitLines acc ('\r' :: cs) = splitLines acc cs
splitLines acc (c :: cs) = splitLines (c :: acc) cs

export
parse : String -> Either (List Problem) Document
parse src =
  let s0 = MkState None Nothing Nothing [] []
      s1 = close (foldl step s0 (number 1 (splitLines [] (unpack src))))
      s2 = case s1.now of
             InDelim d start _ _ => problem start ("unterminated `" ++ d ++ "` block") s1
             _ => s1
      s3 = case s2.heading of
             Nothing => problem 1 "no `= Title` line" s2
             Just _ => s2
  in case (s3.problems, s3.heading) of
       ([], Just t) => Right (MkDocument t (reverse s3.blocks))
       (ps, _) => Left (reverse ps)
