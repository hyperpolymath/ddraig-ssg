# SPDX-License-Identifier: MPL-2.0
# Check the emitted CSS tokens and skip-link rules, not the browser cascade.
# https://www.w3.org/TR/WCAG22/#dfn-relative-luminance
function channel(hex,    i, n) {
    for (i = 1; i <= 2; i++)
        n = n * 16 + index("0123456789abcdef", substr(hex, i, 1)) - 1
    n /= 255
    return n <= 0.04045 ? n / 12.92 : ((n + 0.055) / 1.055) ^ 2.4
}
function luminance(c) {
    return 0.2126 * channel(substr(c, 2, 2)) + 0.7152 * channel(substr(c, 4, 2)) + 0.0722 * channel(substr(c, 6, 2))
}
function contrast(a, b,    x, y) {
    x = luminance(a) + 0.05
    y = luminance(b) + 0.05
    return x > y ? x / y : y / x
}
$1 == ":root" { theme++ }
$1 == "--bg:" || $1 == "--link:" {
    hex = tolower($2)
    if (length(hex) != 8 || hex !~ /^#[0-9a-f]+;$/) invalid = 1
    colors[theme, $1] = hex
}
$1 == ".skip-link" { skip = 1 }
skip && /background: var\(--link\); color: var\(--bg\);/ { defined++ }
/^}/ { skip = 0 }
/^a:not\(\.skip-link\):hover / { excluded++ }
/^a:hover / { invalid = 1 }
END {
    if (invalid || theme != 2 || defined != 1 || excluded != 1) {
        print "Unexpected skip-link CSS, check colours and hover rules"
        exit 1
    }
    for (i = 1; i <= 2; i++) {
        fg = colors[i, "--bg:"]
        bg = colors[i, "--link:"]
        if (!length(fg) || !length(bg)) exit 1
        ratio = contrast(fg, bg)
        printf "Skip link (%s) %.3f:1\n", i == 1 ? "light" : "dark", ratio
        if (ratio < 7) exit 1
    }
}
