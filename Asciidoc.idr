-- SPDX-License-Identifier: MPL-2.0
||| A total parser for a strict core of AsciiDoc.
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
  Section  : (level : Nat) -> List Inline -> Block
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

isLinkFrame : Frame -> Bool
isLinkFrame (InLink _) = True
isLinkFrame _ = False

||| Close a bare URL, giving back trailing sentence punctuation.
bare : List Char -> Scan -> Scan
bare acc s =
  let (punct, url) = span (\c => c == '.' || c == ',' || c == ';' || c == ':' || c == '?') acc
      u = pack (reverse url)
      s' = emit (Link u [Plain u]) ({ mode := Text } s)
  in foldl (flip lit) s' (reverse punct)

has : String -> List Char -> Bool
has p cs = isPrefixOf (unpack p) cs

||| A letter to Asciidoctor. Non-ASCII is included: it cannot be classified
||| here, so a delimiter beside it is refused rather than guessed.
wordish : Char -> Bool
wordish c = isAlphaNum c || c == '_' || ord c > 127

||| After these a constrained delimiter does not open: `<`, `>` and `&` become
||| entities ending in `;` before formatting is applied.
blocksOpen : Char -> Char -> Bool
blocksOpen delim prev =
  ord prev > 127 || elem prev (unpack ":;}<>&_")
  || (delim == '`' && elem prev (unpack "\"'`"))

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
      macro rest what = if has rest cs && elem '[' cs then Just what else Nothing
      when_ : Bool -> String -> Maybe String
      when_ b w = if b then Just w else Nothing
  in case c of
    '\\' => Just "backslash escape"
    '-' => if next == '>' then Just "arrow replacement"
           else when_ (next == '-' && ((isSpace prev && isSpace after) || (wordish prev && wordish after)))
                      "dash replacement `--`"
    '=' => when_ (next == '>') "arrow replacement"
    '<' => if next == '<' then Just "cross-reference `<<id>>`"
           else if next == '-' || next == '=' then Just "arrow replacement"
           else when_ (has "http" cs || has "mailto" cs) "angle-bracket URL"
    '.' => when_ (has ".." cs) "ellipsis replacement"
    '(' => when_ (next == '(') "index term `((term))`"
           <|> when_ (has "C)" cs || has "R)" cs || has "TM)" cs) "symbol replacement"
    '&' => when_ ((next == '#' || isAlpha next) && elem ';' token) "character reference"
    '{' => when_ (isAlpha next) "attribute reference `{name}`"
    '[' => when_ (next == '[') "inline anchor `[[id]]`"
           <|> when_ (case break (== ']') cs of
                        (_, _ :: d :: _) => elem d (unpack "*`_#+^~")
                        _ => False) "formatting attributes `[role]` before markup"
    '_' => when_ (opens && elem '_' cs) "emphasis `_text_`"
    '+' => when_ (next == '+' && after == '+') "passthrough `+++`"
           <|> when_ (next == '+' && elem '+' (drop 1 cs)) "`++` with another `+` later in the line"
           <|> when_ ((opens && next /= '+' && elem '+' cs) || (next == '+' && isInfixOf (unpack "++") (drop 1 cs)))
                 "passthrough `+text+`"
    '#' => when_ (opens && elem '#' cs) "highlight `#text#`"
    '^' => when_ (elem '^' token) "superscript"
    '~' => when_ (elem '~' token) "subscript"
    '"' => when_ (next == '`') "curly quotes"
    '\'' => when_ (next == '`') "curly quotes"
    ':' => when_ (has "//" cs) "URL scheme other than https"
    '@' => when_ (not (isSpace prev) && elem '.' token) "bare e-mail address"
    'i' => macro "mage:" "image macro"
    'x' => macro "ref:" "xref macro"
    'p' => macro "ass:" "pass macro"
    'f' => macro "ootnote:" "footnote"
    'm' => macro "ailto:" "mailto macro"
    _ => Nothing

refuse : Nat -> String -> Either Problem a
refuse n w = Left (MkProblem n ("unsupported: " ++ w))

||| Whether link text would be read as an attribute list. Takes the nodes newest
||| first, so the head is the end of the text.
hasAttributes : List Inline -> Bool
hasAttributes ns = any equals ns || closesCaret ns
  where
    equals : Inline -> Bool
    equals (Plain p) = elem '=' (unpack p)
    equals (Mono m) = elem '=' (unpack m)
    equals _ = False
    closesCaret : List Inline -> Bool
    closesCaret (Plain p :: _) = isSuffixOf "^" p
    closesCaret _ = False

||| One character in running text, given the rest of the line.
text : Nat -> Char -> List Char -> Scan -> Either Problem Scan
text n c cs s =
  let next = head_ cs
      opens : Bool
      opens = not (isAlphaNum s.prev) && not (isSpace next)
  in case c of
    '`' => if isAlphaNum s.prev || isSpace next || next == '`' || blocksOpen '`' s.prev
              then refuse n "backtick inside a word, before a space, or doubled"
              else Right ({ mode := Code False [], prev := c } (flush s))
    '*' => if next == '*' then refuse n "unconstrained bold `**`"
           else if not (isSpace next) && blocksOpen '*' s.prev then refuse n "`*` directly after punctuation Asciidoctor treats as part of a word"
           else case s.stack of
             ((InStrong, before) :: rest) =>
                if ord next > 127 then refuse n "non-ASCII character straight after a closing `*`"
                else if not (isSpace s.prev) && not (wordish next)
                   then Right ({ prev := c } (close_ Strong before rest (flush s)))
                   else Right (lit c s)
             _ => Right (if opens then { prev := c } (open_ InStrong s) else lit c s)
    ']' => case s.stack of
             ((InLink u, before) :: rest) =>
                let s' = flush s
                in if hasAttributes s'.out
                      then refuse n "link attributes (`=` or a closing `^` in the link text)"
                      -- empty brackets: Asciidoctor shows the address itself
                      else Right ({ prev := c } (close_ (Link u) before rest
                                     (if isNil s'.out then { out := [Plain u] } s' else s')))
             _ => if any (isLinkFrame . fst) s.stack
                     then refuse n "`]` inside markup inside link text"
                     else Right (lit c s)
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

||| What Asciidoctor will not accept straight after a closing backtick.
joinsAfter : Char -> Bool
joinsAfter c = wordish c || c == '"' || c == '\'' || c == '`'

||| Whether `c` can stand in a link address without Asciidoctor rewriting it.
urlOk : (before : List Char) -> Char -> List Char -> Bool
urlOk acc c cs =
  let prev = fromMaybe ' ' (head' acc)
  in if isAlphaNum c then True
     else if elem c (unpack "/=%") then True
     -- Asciidoctor gives back only one mark at the end of an address
     else if c == '?' then not (elem (head_ cs) (unpack ".,;:?"))
     -- a colon only before a port or `//`, so no macro hides in an address
     else if c == ':' then isDigit (head_ cs) || head_ cs == '/'
     else if c == '.' then not (elem (head_ cs) (unpack ".,;:?"))
     else if c == '-' then head_ cs /= '-'
     else if c == '_' || c == '#' then isAlphaNum prev
     else False

linkTargetOk : List Char -> Bool
linkTargetOk cs =
  let target = takeWhile (/= '[') cs
  in if isPrefixOf (unpack "https://") target
        then isAlphaNum (head_ (drop 8 target))
        else not (elem ':' target) && (isAlphaNum (head_ target) || elem (head_ target) (unpack "/.#"))

||| One step: the new state, and how many further characters were consumed.
||| Not recursive, so the termination argument lives entirely in `scan`.
step_ : Nat -> Char -> List Char -> Scan -> Either Problem (Nat, Scan)
step_ n c cs s =
  case s.mode of
    Code True acc =>
      if c == '+' && head_ cs == '`' && isSpace (fromMaybe ' ' (head' acc))
         then refuse n "literal code span ending in a space"
      else if c == ' ' && isNil acc then refuse n "literal code span starting with a space"
      else if c == '+' && head_ cs == '`' && isNil acc
         then refuse n "empty literal code span"
      else if c == '+' && head_ cs == '`' && joinsAfter (head_ (drop 1 cs))
         then refuse n "closing backtick joined to what follows"
      else if c == '+' && head_ cs == '`'
         then Right (1, { mode := Text, prev := '`' } (emit (Mono (pack (reverse acc))) s))
         else if c == '+' then refuse n "`+` inside a literal code span"
         else Right (0, { mode := Code True (c :: acc) } s)
    Code False acc =>
      if (c == 'l' && isPrefixOf (unpack "ink:") cs) || (c == 'h' && isPrefixOf (unpack "ttps://") cs)
         then refuse n "a link inside code; write it as `+literal+` in backticks"
      else if c /= '`' && c /= '"' && c /= '\'' && not (c == '+' && isNil acc)
         && (isJust (hazard (fromMaybe '`' (head' acc)) c cs)
             || (c == '*' && not (isAlphaNum (fromMaybe '`' (head' acc))) && not (isSpace (head_ cs)) && elem '*' cs))
         then refuse n ("markup inside code; write it as `+literal+` in backticks (at '" ++ pack [c] ++ "')")
      else if c == '`' && (joinsAfter (head_ cs) || isSpace (fromMaybe ' ' (head' acc)))
         then refuse n "closing backtick after a space or joined to what follows"
      else if c == '`'
         then Right (0, { mode := Text, prev := c } (emit (Mono (pack (reverse acc))) s))
         else if c == '+' && isNil acc
                 then Right (0, { mode := Code True [] } s)
                 else Right (0, { mode := Code False (c :: acc) } s)
    Url False acc =>
      if c == '[' then Right (0, { mode := Text, prev := c }
                                   (open_ (InLink (pack (reverse acc))) s))
      else if isSpace c then Left (MkProblem n "link without `[text]`")
      else if not (urlOk acc c cs) then refuse n "character in a link address"
      else Right (0, { mode := Url False (c :: acc) } s)
    Url True acc =>
      if c == '[' then Right (0, { mode := Text, prev := c }
                                   (open_ (InLink (pack (reverse acc))) s))
      else if c == '<' || (c == ')' && not (isSpace (head_ cs))) then refuse n "character in a link address"
      else if endsBare c then map (0,) (text n c cs (bare acc s))
      -- sentence punctuation after an address; `bare` gives it back to the text
      else if not (urlOk acc c cs) && not (elem c (unpack ",;:?") && isSpace (head_ cs))
         then refuse n "character in a link address"
      else Right (0, { mode := Url True (c :: acc) } s)
    Text =>
      if c == 'l' && isPrefixOf (unpack "ink:") cs && any (isLinkFrame . fst) s.stack
         then refuse n "a link inside link text"
      else if c == 'l' && isPrefixOf (unpack "ink:") cs && not (linkTargetOk (drop 4 cs))
         then refuse n "link target other than a path or an https address"
      else if c == 'l' && isPrefixOf (unpack "ink:") cs
         then Right (4, { mode := Url False [] } (flush s))
      -- a bare URL is only linked after a space, a bracket or at the start
      else if c == 'h' && isPrefixOf (unpack "ttps://") cs && not (isSpace s.prev || s.prev == '(')
         then refuse n "URL joined to what comes before it"
      else if c == 'h' && isPrefixOf (unpack "ttps://") cs && any (isLinkFrame . fst) s.stack
         then refuse n "URL inside link text"
      else if c == 'h' && isPrefixOf (unpack "ttps://") cs && not (isAlphaNum (head_ (drop 7 cs)))
         then refuse n "`https://` without a host"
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
  gap      : Bool                     -- the last significant line was blank
  titled   : Bool                     -- the last significant line was the title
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
              (']' :: l) =>
                let g = trim (pack (reverse l))
                in if g /= "" && all langChar (unpack g) then Just g else Nothing
              _ => Nothing
  Nothing => Nothing
  where
    -- a language name only: further attributes (`subs=`, roles) change rendering
    langChar : Char -> Bool
    langChar c = isAlphaNum c || c == '-' || c == '_' || c == '+' || c == '#'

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
  else if isLetterList (unpack l) then Just "lettered or roman list"
  else if isInfixOf ":: " l || isSuffixOf "::" l || isInfixOf ";; " l || isSuffixOf ";;" l
          then Just "description list"
  else Nothing
  where
    isLetterList : List Char -> Bool
    isLetterList (c :: '.' :: d :: _) = isAlpha c && isSpace d
    isLetterList cs = case span (\c => elem c (unpack "ivxIVX")) cs of
      (_ :: _, ')' :: _) => True
      _ => False
    isDigitList : List Char -> Bool
    isDigitList cs = case span isDigit cs of
      (_ :: _, '.' :: ' ' :: _) => True
      _ => False

||| A paragraph, or a list with no blank line yet, is still being read, so
||| Asciidoctor would treat many block starts here as more of the same text.
busy : State -> Bool
busy s = case s.now of
  InPara _ _ => True
  InList _ _ _ => not s.gap
  _ => False

needBlank : Nat -> String -> State -> State
needBlank n what s =
  if busy s then problem n ("add a blank line before this " ++ what) s else s

item : Bool -> Nat -> String -> State -> State
item ord n t s =
  if isPrefixOf "[ ] " t || isPrefixOf "[x] " t || isPrefixOf "[*] " t
     then problem n "unsupported: checklist" (close s)
  else case s.now of
    InList o start its =>
      if o == ord then { now := InList o start ((n, [t]) :: its), gap := False, attr := Nothing } s
      else problem n "unsupported: nested list (a different marker inside a list)" (close s)
    InPara _ _ =>
      let s' = close (needBlank n "list" s)
      in { now := InList ord n [(n, [t])], gap := False, attr := Nothing } s'
    _ => { now := InList ord n [(n, [t])], gap := False, attr := Nothing } s

plain : Nat -> String -> State -> State
plain n l s0 =
  -- after a blank line, plain text ends a list
  let s = case s0.now of
            InList _ _ _ => if s0.gap then close s0 else s0
            _ => s0
  in case s.now of
  InPara start ls => { now := InPara start (trim l :: ls) } s
  InList o start ((m, ls) :: its) => { now := InList o start ((m, trim l :: ls) :: its) } s
  _ => { now := InPara n [trim l], gap := False } s

isIdle : Open -> Bool
isIdle None = True
isIdle _ = False

||| `----` and `....` blocks lose surrounding blank lines, as in Asciidoctor.
blockText : List String -> String
blockText rev =
  let ordered = reverse (dropWhile (== "") rev)
  in fastConcat (map (++ "\n") (dropWhile (== "") ordered))

||| A line made of one repeated punctuation mark: a delimiter, a break, or the
||| underline of a two-line heading.
underline : String -> Bool
underline l = case unpack l of
  (c :: d :: cs) => elem c (unpack "=-~^+*_.") && all (== c) (d :: cs)
  [c] => elem c (unpack "=-~^+")   -- a short title can have a one-mark underline
  _ => False

||| Any way Asciidoctor starts a list item.
isMarker : String -> Bool
isMarker l =
  isPrefixOf "* " l || isPrefixOf ". " l
    || maybe False (\w => isSuffixOf "list" w) (rejected l)

||| A non-blank line outside a delimited block.
line_ : Nat -> String -> String -> State -> State
line_ n raw l s =
  if l == "|===" then
    -- report a table once and pass over its content
    { now := InDelim l n Nothing [], attr := Nothing } (problem n "unsupported: table" (close s))
  else if l == "----" || l == "...." then
    let s' = close (needBlank n "block" s)
        lang = maybe Nothing (sourceLang . snd) s'.attr
    in { now := InDelim l n lang [], attr := Nothing, gap := False } s'
  else if underline l && not (isPrefixOf ".. " l) then
    problem n ("unsupported: delimited block, break or heading underline `" ++ l ++ "`") (close s)
  else if isJust (sourceLang l) || l == "[arabic]" then
    { attr := Just (n, l), gap := False } (close (needBlank n "attribute line" s))
  else if isJust (headingOf l) && (isSuffixOf "=" l || isSuffixOf " +" l) then
    problem n "unsupported: heading ending in `=` or ` +`" (close s)
  else if isJust (headingOf l) && maybe False (== "description list") (rejected l) then
    problem n "unsupported: `::` in a heading line (a description list)" (close s)
  else case headingOf l of
    Just (S Z, t) =>
      if isNothing s.heading && isNil s.blocks && isNothing s.attr && isIdle s.now
         then withInline n t (\is => { heading := Just is, titled := True }) (close s)
         else problem n "a second or late `= Title`" (close s)
    Just (k, t) =>
      if k <= 6 then
        let s' = close (needBlank n "heading" s)
        in { gap := False } (withInline n t (\is => add (Section k is)) s')
      else problem n "heading deeper than six" (close s)
    Nothing => if isSuffixOf " +" l then problem n "unsupported: hard line break" (close s)
      else case (stripPrefix "* " l, stripPrefix ". " l) of
      (Just t, _) => item False n t s
      (_, Just t) => item True n t s
      _ => if isPrefixOf " " raw && isMarker (trim l)
             then problem n "unsupported: indented list marker" (close s)
           else if not (busy s) && (isPrefixOf " " raw || isPrefixOf "\t" raw)
             then problem n "unsupported: indented literal paragraph" (close s)
           else case rejected l of
             Just w => problem n ("unsupported: " ++ w) (close s)
             Nothing => plain n l s

||| A `[source,..]` or `[arabic]` line must be directly followed by its block.
owed : Nat -> String -> State -> State
owed n l s = case s.attr of
  Nothing => s
  Just (m, a) =>
    let met : Bool
        met = if a == "[arabic]" then isPrefixOf ". " l else l == "----"
    in if met then s
       else { attr := Nothing } (problem m ("`" ++ a ++ "` is not directly followed by its block") s)

step : State -> (Nat, String) -> State
step s (n, raw) =
  -- not `isSpace`: Asciidoctor keeps a non-breaking space as text
  let l = pack (reverse (dropWhile (\c => c == ' ' || c == '\t' || c == '\r') (reverse (unpack raw)))) in
  case s.now of
    InDelim d start lang acc =>
      if l == d
         then let code = blockText acc
                  blk = maybe (if d == "...." then Literal code else Source "" code)
                              (\g => Source g code) lang
              in add blk ({ now := None, gap := False } s)
         else { now := InDelim d start lang (l :: acc) } s
    _ =>
      if any (\c => (isSpace c || c == '\160') && c /= ' ' && c /= '\r') (unpack raw)
         then problem n "unsupported: a tab or non-breaking space" (close s)
      else
      -- A line comment is dropped, as Asciidoctor does. `////` blocks are not supported.
      -- After a blank line it also ends a list: that is how two lists are kept apart.
      if isPrefixOf "//" raw && not (isPrefixOf "///" raw)
         then (case s.now of
                 InList _ _ _ => if s.gap then close s else s
                 _ => s)
      else if l == "" then
        let s' = owed n l ({ titled := False } s)
        in case s'.now of
             InList _ _ _ => { gap := True } s'
             _ => { gap := True } (close s')
      else
        let s' = owed n l s
            s'' = if s'.titled
                     then { titled := False } (problem n "add a blank line after the `= Title` line" s')
                     else s'
        in line_ n raw l s''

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
  let s0 = MkState None True False Nothing Nothing [] []
      s1 = close (foldl step s0 (number 1 (splitLines [] (unpack src))))
      s1' = owed 0 "" s1
      s2 = case s1'.now of
             InDelim d start _ _ => problem start ("unterminated `" ++ d ++ "` block") s1'
             _ => s1'
      s3 = case s2.heading of
             Nothing => problem 1 "no `= Title` line" s2
             Just _ => s2
  in case (s3.problems, s3.heading) of
       ([], Just t) => Right (MkDocument t (reverse s3.blocks))
       (ps, _) => Left (reverse ps)
