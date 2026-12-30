-- SPDX-License-Identifier: MPL-2.0
-- Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
-- A compile-time test: a module that imports only Html can build void
-- elements and images with alt text. Do not add imports here.

module HtmlCaller

import Html

%default total

thematicBreak : Html
thematicBreak = Void "hr" []

upperCase : Html
upperCase = Void "IMG" [("src", "x.png"), ("alt", "x")]

image : Html
image = Img "d.png" (MkAlt "a dragon")
