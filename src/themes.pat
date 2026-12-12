"""patedit.themes: the color themes, as data: one row per theme, with the
palettes' published hex values.

The values come from each theme's own sources: the official terminal
ports (Dracula, Nord, Tokyo Night's extras, Catppuccin, Rosé Pine,
Kanagawa's extras), the palette files (Solarized's README, gruvbox.vim,
everforest.vim with its terminal colors, Kanagawa's colors.lua, Rosé
Pine's palette.lua, Catppuccin's palette.json, Tokyo Night's computed
palettes, material.vim with its terminal colors, Primer's primitives for
GitHub, base16 and VS Code's Monokai), vscode-ayu's generated themes,
and Atom's One syntax colors (HSL, converted). A color a source gives
with transparency is blended over the background (Ayu's text and
selection, GitHub's and GitHub Dark Dimmed's selection and cursor line,
Night Owl's cursor line, Horizon's cursor line, selection, comments and
syntax colors, Poimandres' cursor line, selection, comment and type,
Moonlight's selection). A role a source leaves
out is a shade of the theme's own: Solarized's selection, One's panel,
cursor line and selection, Material's panel; One Dark and One Light have
no terminal palette of their own (Atom's syntax colors stand in).

The later themes come from:

- nightfox.nvim's palette files and its `extra/<name>/alacritty.toml`
  ports (Nightfox, Carbonfox, Duskfox, Nordfox, Terafox, Dayfox,
  Dawnfox; Carbonfox's panel and comment from its kitty and base16
  ports); the attribute color of Nightfox and Carbonfox is the palette's
  orange shaded 15% toward white, Dayfox's 15% toward black, with
  nightfox's own shade function;
- the VS Code themes: Night Owl and Light Owl, Horizon, Poimandres,
  Moonlight (Moonlight II); GitHub Dark Dimmed from `@primer/primitives`
  11.10.1 mapped as github-vscode-theme does. Horizon has no terminal
  port: black is its highlight base `2e303e`, white its text, bright
  black its text at 50% over the background, bright white its text 40%
  toward white;
- the vim and Neovim palette files: oxocarbon.nvim (with its base16
  file and its Alacritty port), sonokai.vim, gruvbox-material.vim and
  everforest.vim (their autoload palettes and terminal colors;
  `Gruvbox Material Light Soft` and `Everforest Light Soft` at the soft
  background), iceberg.vim with its terminal colors, zenburn.vim (the
  `3f3f3f` background), Tomorrow's vim files with its iTerm2 port,
  PaperColor.vim (its `color00` to `color15` for the terminal),
  melange-nvim's `palettes/light.lua`, seoul256.vim at the light
  backgrounds 252 and 253 (the xterm hex values of its sRGB map, the
  terminal colors of its urxvt port);
- Flexoki's helix, VS Code and kitty files; Alabaster's Sublime color
  scheme, with the terminal colors of its author's VS Code theme.

Sonokai, Gruvbox Material and Everforest name no accent: theirs is the
palette's blue (Sonokai) or green. Alabaster leaves keywords, builtins,
attributes and properties uncolored by design, so they are its text
color; seoul256 and Melange have no property color (the text color).
Zenburn's published terminal list lacks a bright green and ends with an
extra `ffcfaf`: its bright green is the normal green, the extra entry is
dropped. PaperColor's visual background `0087af` is made for its light
visual text; with the editor's text kept on a selection it would not
read (2.4:1), so its selection is the palette's own light blue
`afd7ff` (its folded background, xterm 153; 6.5:1 with its text).
Tomorrow's iTerm2 port repeats the normal colors as the bright
ones, with black and white `000000` and `ffffff`, as published.

A row is five fields separated by `|`:

- the name;
- `dark`, `light` or `dim` (a light theme on a darker background, about
  `#c8` to `#e0`, for a dim room);
- the interface: background, text, panel (status bar, palette), cursor
  line, selection, muted (line numbers, hints), accent;
- the syntax classes: keyword, string, comment, constant, function,
  type, operator, builtin, attribute, property;
- the terminal's 16 colors: black, red, green, yellow, blue, magenta,
  cyan, white, then their bright forms.
"""

def theme_rows() -> list[str]:
    """The themes, in the order the palette lists them.

    returns: one row per theme.
    """
    return [
        "Dracula|dark|282a36 f8f8f2 21222c 44475a 44475a 6272a4 bd93f9|ff79c6 f1fa8c 6272a4 bd93f9 50fa7b 8be9fd ff79c6 ffb86c 50fa7b 8be9fd|21222c ff5555 50fa7b f1fa8c bd93f9 ff79c6 8be9fd f8f8f2 6272a4 ff6e6e 69ff94 ffffa5 d6acff ff92df a4ffff ffffff",
        "Solarized Dark|dark|002b36 839496 073642 073642 274642 586e75 268bd2|859900 2aa198 586e75 d33682 268bd2 b58900 859900 cb4b16 6c71c4 268bd2|073642 dc322f 859900 b58900 268bd2 d33682 2aa198 eee8d5 002b36 cb4b16 586e75 657b83 839496 6c71c4 93a1a1 fdf6e3",
        "Solarized Light|light|fdf6e3 657b83 eee8d5 eee8d5 e4ddc8 93a1a1 268bd2|859900 2aa198 93a1a1 d33682 268bd2 b58900 859900 cb4b16 6c71c4 268bd2|073642 dc322f 859900 b58900 268bd2 d33682 2aa198 eee8d5 002b36 cb4b16 586e75 657b83 839496 6c71c4 93a1a1 fdf6e3",
        "Gruvbox Dark|dark|282828 ebdbb2 1d2021 3c3836 504945 928374 fabd2f|fb4934 b8bb26 928374 d3869b 8ec07c fabd2f fe8019 fe8019 8ec07c 83a598|282828 cc241d 98971a d79921 458588 b16286 689d6a a89984 928374 fb4934 b8bb26 fabd2f 83a598 d3869b 8ec07c ebdbb2",
        "Gruvbox Light|light|fbf1c7 3c3836 f2e5bc ebdbb2 d5c4a1 928374 b57614|9d0006 79740e 928374 8f3f71 427b58 b57614 af3a03 af3a03 427b58 076678|fbf1c7 cc241d 98971a d79921 458588 b16286 689d6a 7c6f64 928374 9d0006 79740e b57614 076678 8f3f71 427b58 3c3836",
        "Nord|dark|2e3440 d8dee9 3b4252 3b4252 434c5e 616e88 88c0d0|81a1c1 a3be8c 616e88 b48ead 88c0d0 8fbcbb 81a1c1 d08770 d08770 d8dee9|3b4252 bf616a a3be8c ebcb8b 81a1c1 b48ead 88c0d0 e5e9f0 4c566a bf616a a3be8c ebcb8b 81a1c1 b48ead 8fbcbb eceff4",
        "Tokyo Night|dark|1a1b26 c0caf5 16161e 292e42 283457 565f89 7aa2f7|bb9af7 9ece6a 565f89 ff9e64 7aa2f7 2ac3de 89ddff f7768e 7dcfff 73daca|15161e f7768e 9ece6a e0af68 7aa2f7 bb9af7 7dcfff a9b1d6 414868 ff899d 9fe044 faba4a 8db0ff c7a9ff a4daff c0caf5",
        "Tokyo Night Storm|dark|24283b c0caf5 1f2335 292e42 2e3c64 565f89 7aa2f7|bb9af7 9ece6a 565f89 ff9e64 7aa2f7 2ac3de 89ddff f7768e 7dcfff 73daca|1d202f f7768e 9ece6a e0af68 7aa2f7 bb9af7 7dcfff a9b1d6 414868 ff899d 9fe044 faba4a 8db0ff c7a9ff a4daff c0caf5",
        "Tokyo Night Moon|dark|222436 c8d3f5 1e2030 2f334d 2d3f76 636da6 82aaff|c099ff c3e88d 636da6 ff966c 82aaff 65bcff 89ddff ff757f 86e1fc 4fd6be|1b1d2b ff757f c3e88d ffc777 82aaff c099ff 86e1fc 828bb8 444a73 ff8d94 c7fb6d ffd8ab 9ab8ff caabff b2ebff c8d3f5",
        "Tokyo Night Day|dim|e1e2e7 3760bf d0d5e3 c4c8da b7c1e3 848cb5 2e7de9|9854f1 587539 848cb5 b15c00 2e7de9 188092 006a83 f52a65 007197 118c74|b4b5b9 f52a65 587539 8c6c3e 2e7de9 9854f1 007197 6172b0 a1a6c5 ff4774 5c8524 a27629 358aff a463ff 007ea8 3760bf",
        "Catppuccin Latte|light|eff1f5 4c4f69 e6e9ef ccd0da bcc0cc 8c8fa1 8839ef|8839ef 40a02b 7c7f93 fe640b 1e66f5 df8e1d 04a5e5 d20f39 df8e1d 7287fd|5c5f77 d20f39 40a02b df8e1d 1e66f5 ea76cb 179299 acb0be 6c6f85 de293e 49af3d eea02d 456eff fe85d8 2d9fa8 bcc0cc",
        "Catppuccin Frappe|dark|303446 c6d0f5 292c3c 414559 51576d 737994 ca9ee6|ca9ee6 a6d189 949cbb ef9f76 8caaee e5c890 99d1db e78284 e5c890 babbf1|51576d e78284 a6d189 e5c890 8caaee f4b8e4 81c8be a5adce 626880 e67172 8ec772 d9ba73 7b9ef0 f2a4db 5abfb5 b5bfe2",
        "Catppuccin Macchiato|dark|24273a cad3f5 1e2030 363a4f 494d64 6e738d c6a0f6|c6a0f6 a6da95 939ab7 f5a97f 8aadf4 eed49f 91d7e3 ed8796 eed49f b7bdf8|494d64 ed8796 a6da95 eed49f 8aadf4 f5bde6 8bd5ca a5adcb 5b6078 ec7486 8ccf7f e1c682 78a1f6 f2a9dd 63cbc0 b8c0e0",
        "Catppuccin Mocha|dark|1e1e2e cdd6f4 181825 313244 45475a 6c7086 cba6f7|cba6f7 a6e3a1 9399b2 fab387 89b4fa f9e2af 89dceb f38ba8 f9e2af b4befe|45475a f38ba8 a6e3a1 f9e2af 89b4fa f5c2e7 94e2d5 a6adc8 585b70 f37799 89d88b ebd391 74a8fc f2aede 6bd7ca bac2de",
        "One Dark|dark|282c34 abb2bf 21252b 2c313c 3e4451 5c6370 61afef|c678dd 98c379 5c6370 d19a66 61afef e5c07b 56b6c2 e06c75 d19a66 e06c75|282c34 e06c75 98c379 e5c07b 61afef c678dd 56b6c2 abb2bf 5c6370 e06c75 98c379 e5c07b 61afef c678dd 56b6c2 ffffff",
        "One Light|light|fafafa 383a42 f0f0f0 f2f2f2 e5e5e6 a0a1a7 4078f2|a626a4 50a14f a0a1a7 b76b01 4078f2 cb7701 0184bc e45649 b76b01 e45649|383a42 e45649 50a14f cb7701 4078f2 a626a4 0184bc a0a1a7 696c77 e45649 50a14f cb7701 4078f2 a626a4 0184bc fafafa",
        "Monokai|dark|272822 f8f8f2 1e1f1c 3e3d32 49483e 75715e a6e22e|f92672 e6db74 75715e ae81ff a6e22e 66d9ef f92672 fd971f a6e22e f8f8f2|272822 f92672 a6e22e f4bf75 66d9ef ae81ff a1efe4 f8f8f2 75715e f92672 a6e22e f4bf75 66d9ef ae81ff a1efe4 f9f8f5",
        "Everforest Dark|dark|2d353b d3c6aa 232a2e 343f44 543a48 859289 a7c080|e67e80 a7c080 859289 d699b6 83c092 dbbc7f e69875 7fbbb3 e69875 7fbbb3|475258 e67e80 a7c080 dbbc7f 7fbbb3 d699b6 83c092 d3c6aa 475258 e67e80 a7c080 dbbc7f 7fbbb3 d699b6 83c092 d3c6aa",
        "Everforest Light|light|fdf6e3 5c6a72 efebd4 f4f0d9 f0f2d4 939f91 8da101|f85552 8da101 939f91 df69ba 35a77c dfa000 f57d26 3a94c5 f57d26 3a94c5|5c6a72 f85552 8da101 dfa000 3a94c5 df69ba 35a77c e6e2cc 5c6a72 f85552 8da101 dfa000 3a94c5 df69ba 35a77c e6e2cc",
        "Rose Pine|dark|191724 e0def4 1f1d2e 21202e 403d52 6e6a86 ebbcba|31748f f6c177 6e6a86 c4a7e7 ebbcba 9ccfd8 908caa eb6f92 c4a7e7 9ccfd8|26233a eb6f92 31748f f6c177 9ccfd8 c4a7e7 ebbcba e0def4 6e6a86 eb6f92 31748f f6c177 9ccfd8 c4a7e7 ebbcba e0def4",
        "Rose Pine Moon|dark|232136 e0def4 2a273f 2a283e 44415a 6e6a86 ea9a97|3e8fb0 f6c177 6e6a86 c4a7e7 ea9a97 9ccfd8 908caa eb6f92 c4a7e7 9ccfd8|393552 eb6f92 3e8fb0 f6c177 9ccfd8 c4a7e7 ea9a97 e0def4 6e6a86 eb6f92 3e8fb0 f6c177 9ccfd8 c4a7e7 ea9a97 e0def4",
        "Rose Pine Dawn|light|faf4ed 575279 fffaf3 f4ede8 dfdad9 9893a5 d7827e|286983 ea9d34 9893a5 907aa9 d7827e 56949f 797593 b4637a 907aa9 56949f|f2e9e1 b4637a 286983 ea9d34 56949f 907aa9 d7827e 575279 9893a5 b4637a 286983 ea9d34 56949f 907aa9 d7827e 575279",
        "Kanagawa Wave|dark|1f1f28 dcd7ba 16161d 2a2a37 223249 727169 7e9cd8|957fb8 98bb6c 727169 ffa066 7e9cd8 7aa89f c0a36e e46876 e6c384 e6c384|090618 c34043 76946a c0a36e 7e9cd8 957fb8 6a9589 c8c093 727169 e82424 98bb6c e6c384 7fb4ca 938aa9 7aa89f dcd7ba",
        "Kanagawa Dragon|dark|181616 c5c9c5 0d0c0c 282727 2d4f67 737c73 8ba4b0|8992a7 8a9a7b 737c73 b6927b 8ba4b0 8ea4a2 9e9b93 c4746e c4b28a c4b28a|0d0c0c c4746e 8a9a7b c4b28a 8ba4b0 a292a3 8ea4a2 c8c093 a6a69c e46876 87a987 e6c384 7fb4ca 938aa9 7aa89f c5c9c5",
        "Kanagawa Lotus|light|f2ecbc 545464 e5ddb0 e4d794 c9cbd1 8a8980 4d699b|624c83 6f894e 8a8980 cc6d00 4d699b 597b75 836f4a c84053 77713f 77713f|1f1f28 c84053 6f894e 77713f 4d699b b35b79 597b75 545464 8a8980 d7474b 6e915f 836f4a 6693bf 624c83 5e857a 43436c",
        "Ayu Dark|dark|10141c bfbdb6 0d1017 161a24 193155 5a6673 e6b450|ff8f40 aad94c 5a6673 d2a6ff ffb454 59c2ff f29668 39bae6 39bae6 f07178|1b1f29 f06b73 70bf56 fdb04c 4fbfff d0a1ff 93e2c8 c7c7c7 686868 f07178 aad94c ffb454 59c2ff d2a6ff 95e6cb ffffff",
        "Ayu Mirage|dark|242936 cccac2 1f2430 1a1f29 2b4768 6e7c8f ffcc66|ffa659 d5ff80 6e7c8f dfbfff ffcd66 73d0ff f29e74 5ccfe6 5ccfe6 f28779|171b24 f28273 87d96c fcca60 6acdff ddbbff 93e2c8 c7c7c7 686868 f28779 d5ff80 ffcd66 73d0ff dfbfff 95e6cb ffffff",
        "Ayu Light|light|fcfcfc 5c6166 f8f9fa f0f1f3 d7e4f6 adaeb1 f29718|fa8532 86b300 adaeb1 a37acc eba400 22a4e6 f2a191 55b4d4 55b4d4 f07171|000000 f06b6c 6cbf43 e7a100 21a1e2 a176cb 4abc96 c7c7c7 686868 f07171 86b300 eba400 22a4e6 a37acc 4cbf99 d1d1d1",
        "GitHub Dark|dark|0d1117 e6edf3 010409 171b22 1e4273 8b949e 58a6ff|ff7b72 a5d6ff 8b949e 79c0ff d2a8ff ffa657 ff7b72 ffa657 7ee787 79c0ff|484f58 ff7b72 3fb950 d29922 58a6ff bc8cff 39c5cf b1bac4 6e7681 ffa198 56d364 e3b341 79c0ff d2a8ff 56d4dd ffffff",
        "GitHub Light|light|ffffff 1f2328 f6f8fa f4f6f8 bbdfff 57606a 0969da|cf222e 0a3069 57606a 0550ae 6639ba 953800 cf222e 953800 116329 0550ae|24292f cf222e 116329 4d2d00 0969da 8250df 1b7c83 6e7781 57606a a40e26 1a7f37 633c01 218bff a475f9 3192aa 8c959f",
        "Material|dark|263238 eeffff 1e272c 1a2327 2c3b41 546e7a 89ddff|c792ea c3e88d 546e7a f78c6c 82aaff ffcb6b 89ddff f07178 c792ea f07178|546e7a ff5370 c3e88d ffcb6b 82aaff c792ea 89ddff ffffff 546e7a ff5370 c3e88d ffcb6b 82aaff c792ea 89ddff ffffff",
        "Material Palenight|dark|292d3e a6accd 202331 1c1f2b 343b51 676e95 89ddff|c792ea c3e88d 676e95 f78c6c 82aaff ffcb6b 89ddff f07178 c792ea f07178|676e95 ff5370 c3e88d ffcb6b 82aaff c792ea 89ddff ffffff 676e95 ff5370 c3e88d ffcb6b 82aaff c792ea 89ddff ffffff",
        "Nightfox|dark|192330 cdcecf 131a24 29394f 2b3b51 71839b 719cd6|9d79d6 81b29a 738091 f4a261 86abdc dbc074 aeafb0 c94f6d f6b079 719cd6|393b44 c94f6d 81b29a dbc074 719cd6 9d79d6 63cdcf dfdfe0 575860 d16983 8ebaa4 e0c989 86abdc baa1e2 7ad5d6 e4e4e5",
        "Carbonfox|dark|161616 f2f4f8 0c0c0c 353535 2a2a2a 7b7c7e 78a9ff|be95ff 25be6a 6e6f70 3ddbd9 8cb6ff 08bdba b6b8bb ee5396 5ae0df 78a9ff|282828 ee5396 25be6a 08bdba 78a9ff be95ff 33b1ff dfdfe0 484848 f16da6 46c880 2dc7c4 8cb6ff c8a5ff 52bdff e4e4e5",
        "Duskfox|dark|232136 e0def4 191726 373354 433c59 6e6a86 569fba|c4a7e7 a3be8c 817c9c ea9a97 65b1cd f6c177 cdcbe0 eb6f92 f0a4a2 569fba|393552 eb6f92 a3be8c f6c177 569fba c4a7e7 9ccfd8 e0def4 47407d f083a2 b1d196 f9cb8c 65b1cd ccb1ed a6dae3 e2e0f7",
        "Nordfox|dark|2e3440 cdcecf 232831 444c5e 3e4a5b 7e8188 81a1c1|b48ead a3be8c 60728a c9826b 8cafd2 ebcb8b abb1bb bf616a d89079 81a1c1|3b4252 bf616a a3be8c ebcb8b 81a1c1 b48ead 88c0d0 e5e9f0 465780 d06f79 b1d196 f0d399 8cafd2 c895bf 93ccdc e7ecf4",
        "Terafox|dark|152528 e6eaea 0f1c1e 254147 293e40 587b7b 5a93aa|ad5c7c 7aa4a1 6d7f8b ff8349 73a3b7 fda47f cbd9d8 e85c51 ff9664 5a93aa|2f3239 e85c51 7aa4a1 fda47f 5a93aa ad5c7c a1cdd8 ebebeb 4e5157 eb746b 8eb2af fdb292 73a3b7 b97490 afd4de eeeeee",
        "Night Owl|dark|011627 d6deeb 021320 072435 1d3b53 4b6479 c792ea|c792ea ecc48d 637777 f78c6c 82aaff ffcb8b 7fdbca c5e478 c5e478 baebe2|011627 ef5350 22da6e c5e478 82aaff c792ea 21c7a8 ffffff 575656 ef5350 22da6e ffeb95 82aaff c792ea 7fdbca ffffff",
        "Oxocarbon|dark|161616 dde1e6 131313 262626 393939 525252 78a9ff|78a9ff be95ff 525252 82cfff ff7eb6 78a9ff 78a9ff 08bdba 82cfff ee5396|262626 ee5396 42be65 ffe97b 33b1ff ff7eb6 3ddbd9 dde1e6 393939 ee5396 42be65 ffe97b 33b1ff ff7eb6 3ddbd9 ffffff",
        "Sonokai|dark|2c2e34 e2e2e3 222327 33353f 414550 595f6f 76cce0|fc5d7c e7c664 7f8490 b39df3 9ed072 76cce0 fc5d7c b39df3 76cce0 f39660|181819 fc5d7c 9ed072 e7c664 76cce0 b39df3 f39660 e2e2e3 7f8490 fc5d7c 9ed072 e7c664 76cce0 b39df3 f39660 e2e2e3",
        "Gruvbox Material Dark|dark|282828 d4be98 32302f 32302f 45403d 5a524c a9b665|ea6962 89b482 928374 d3869b a9b665 d8a657 e78a4e d3869b d3869b 7daea3|5a524c ea6962 a9b665 d8a657 7daea3 d3869b 89b482 d4be98 5a524c ea6962 a9b665 d8a657 7daea3 d3869b 89b482 d4be98",
        "GitHub Dark Dimmed|dark|212830 d1d7e0 151b23 2f363e 2b3f57 9198a1 539bf5|f47067 96d0ff 9198a1 6cb6ff dcbdfb f69d50 f47067 6cb6ff 6cb6ff 6cb6ff|656c76 f47067 57ab5a c69026 539bf5 b083f0 39c5cf b7bdc8 9198a1 ff938a 6bc46d daaa3f 6cb6ff dcbdfb 56d4dd d1d7e0",
        "Iceberg|dark|161821 c6c8d1 0f1117 1e2132 272c42 6b7089 84a0c6|84a0c6 89b8c2 6b7089 a093c7 84a0c6 84a0c6 84a0c6 b4be82 b4be82 89b8c2|1e2132 e27878 b4be82 e2a478 84a0c6 a093c7 89b8c2 c6c8d1 6b7089 e98989 c0ca8e e9b189 91acd1 ada0d3 95c4ce d2d4de",
        "Horizon|dark|1c1e26 d5d8da 232530 21232d 292b37 4c4d53 e95678|a96ec9 e4a88a 4c4d53 db887a 24a2ad e4b28f bbbbbb e4b28f db887a d55170|2e303e e95678 29d398 fab795 26bbd9 ee64ac 59e1e3 d5d8da 797b80 ec6a88 3fdaa4 fbc3a7 3fc4de f075b5 6be4e6 e6e8e9",
        "Poimandres|dark|1b1e28 a6accd 303340 272c3c 272c3c 767c9d 5de4c7|5de4c7 5de4c7 5a5f79 5de4c7 add7ff 8489a4 91b4d5 add7ff 91b4d5 e4f0fb|1b1e28 d0679d 5de4c7 fffac2 89ddff f087bd 89ddff ffffff a6accd d0679d 5de4c7 fffac2 add7ff f087bd add7ff ffffff",
        "Moonlight|dark|222436 c8d3f5 1e2030 2f334d 40445f 444a73 7cafff|c4a2ff c3e88d 7a88cf ff966c 7cafff ffc777 78dbff 60bdff c4a2ff a9b8e8|000000 ff757f c3e88d ffc777 7cafff fca7ea 78dbff c8d3f5 828bb8 ff757f c3e88d ffc777 7cafff fca7ea 78dbff c8d3f5",
        "Zenburn|dark|3f3f3f dcdccc 262626 434443 2f2f2f 9fafaf ccdc90|f0dfaf cc9393 7f9f7f 8cd0d3 efef8f dfdfbf f0efd0 cfbfaf ffcfaf efdcbc|1f1f1f cc9393 5f7f5f ffd7a7 8cb0d3 8f8f8f 71d3b4 dfe4cf 6f6f6f ecb3b3 5f7f5f ffd7a7 8cb0d3 8f8f8f 71d3b4 dfe4cf",
        "Tomorrow Night|dark|1d1f21 c5c8c6 4d5057 282a2e 373b41 969896 81a2be|b294bb b5bd68 969896 de935f 81a2be f0c674 8abeb7 de935f 81a2be cc6666|000000 cc6666 b5bd68 f0c674 81a2be b294bb 8abeb7 ffffff 000000 cc6666 b5bd68 f0c674 81a2be b294bb 8abeb7 ffffff",
        "Dayfox|light|f6f2ee 3d2b5a e4dcd4 d3c7bb e7d2be 824d5b 2848a9|6e33ce 396847 837a72 955f61 223d90 ac5402 643f61 a5222f 7f5152 2848a9|352c24 a5222f 396847 ac5402 2848a9 6e33ce 287980 f2e9e1 534c45 b3434e 577f63 b86e28 4863b6 8452d5 488d93 f4ece6",
        "Dawnfox|light|faf4ed 575279 ebe5df ebdfe4 d0d8d8 a8a3b3 286983|907aa9 618774 9893a5 d7827e 295e73 ea9d34 625c87 b4637a ca6e69 286983|575279 b4637a 618774 ea9d34 286983 907aa9 56949f e5e9f0 5f5695 c26d85 629f81 eea846 2d81a3 9a80b9 5ca7b4 e6ebf3",
        "Light Owl|light|fbfbfb 403f53 f0f0f0 f0f0f0 e0e0e0 90a7b2 2aa298|994cc3 4876d6 989fb1 aa0982 4876d6 111111 0c969b 4876d6 4876d6 0c969b|403f53 de3d3b 08916a e0af02 288ed7 d6438a 2aa298 93a1a1 403f53 de3d3b 08916a daaa01 288ed7 d6438a 2aa298 93a1a1",
        "Iceberg Light|light|e8e9ec 33374c cad0de dcdfe7 c9cdd7 8389a3 2d539e|2d539e 3f83a6 8389a3 7759b4 2d539e 2d539e 2d539e 668e3d 668e3d 3f83a6|dcdfe7 cc517a 668e3d c57339 2d539e 7759b4 3f83a6 33374c 8389a3 cc3768 598030 b6662d 22478e 6845ad 327698 262a3f",
        "Tomorrow|light|ffffff 4d4d4c efefef efefef d6d6d6 8e908c 4271ae|8959a8 718c00 8e908c f5871f 4271ae eab700 3e999f f5871f 4271ae c82829|000000 c82829 718c00 eab700 4271ae 8959a8 3e999f ffffff 000000 c82829 718c00 eab700 4271ae 8959a8 3e999f ffffff",
        "PaperColor Light|light|eeeeee 444444 d0d0d0 e4e4e4 afd7ff b2b2b2 005f87|005faf 5f8700 878787 d75f00 444444 d70087 0087af 008700 005faf 005f87|eeeeee af0000 008700 5f8700 0087af 878787 005f87 444444 bcbcbc d70000 d70087 8700af d75f00 d75f00 005faf 005f87",
        "Gruvbox Material Light|light|fbf1c7 654735 f2e5bc f4e8be eee0b7 a89984 6c782e|c14a4a 4c7a5d 928374 945e80 6c782e b47109 c35e0a 945e80 945e80 45707a|ddccab c14a4a 6c782e b47109 45707a 945e80 4c7a5d 654735 ddccab c14a4a 6c782e b47109 45707a 945e80 4c7a5d 654735",
        "Flexoki Light|light|fffcf0 100f0f f2f0e5 f2f0e5 dad8ce b7b5ac 24837b|66800b 24837b 6f6e69 bc5215 bc5215 ad8301 6f6e69 af3029 205ea6 205ea6|100f0f d14d41 879a39 d0a215 4385be ce5d97 3aa99f fffcf0 6f6e69 af3029 66800b ad8301 205ea6 a02f6f 24837b f2f0e5",
        "Alabaster|light|f7f7f7 000000 f0f0f0 f0f0f0 bfdbfe 777777 007acc|000000 448c27 aa3731 7a3e9d 325cc0 325cc0 777777 000000 000000 000000|000000 aa3731 448c27 cb9000 325cc0 7a3e9d 0083b2 bbbbbb 777777 f05050 60cb00 ffbc5d 007acc e64ce6 00aacb ffffff",
        "Melange Light|light|f1f1f1 54433a e9e1db e9e1db d9d3ce a98a78 bc5c00|bc5c00 465aa4 7d6658 904180 a06d00 739797 bf0021 be79bb 3a684a 54433a|e9e1db c77b8b 6e9b72 bc5c00 7892bd be79bb 739797 7d6658 a98a78 bf0021 3a684a a06d00 465aa4 904180 3d6568 54433a",
        "Seoul256 Light 252|dim|d0d0d0 4e4e4e bcbcbc c6c6c6 afd7d7 87875f 0087af|5f8787 008787 5f875f 875f5f 5f5f00 875f00 af5f5f 005f5f 875f87 4e4e4e|4e4e4e af5f5f 5f885f af8760 5f87ae 875f87 5f8787 e4e4e4 3a3a3a 870100 005f00 d8865f 0087af 87025f 008787 eeeeee",
        "Seoul256 Light 253|dim|dadada 4e4e4e c6c6c6 d0d0d0 afd7d7 87875f 0087af|5f8787 008787 5f875f 875f5f 5f5f00 875f00 af5f5f 005f5f 875f87 4e4e4e|4e4e4e af5f5f 5f885f af8760 5f87ae 875f87 5f8787 e4e4e4 3a3a3a 870100 005f00 d8865f 0087af 87025f 008787 eeeeee",
        "Gruvbox Material Light Soft|dim|f2e5bc 654735 ebdbb2 eddeb5 e6d5ae 928374 6c782e|c14a4a 6c782e 928374 945e80 6c782e b47109 c35e0a 4c7a5d 945e80 45707a|654735 c14a4a 6c782e b47109 45707a 945e80 4c7a5d d5c4a1 654735 c14a4a 6c782e b47109 45707a 945e80 4c7a5d d5c4a1",
        "Everforest Light Soft|dim|f3ead3 5c6a72 e5dfc5 eae4ca e1e4bd 939f91 8da101|f85552 8da101 939f91 df69ba 8da101 dfa000 f57d26 35a77c df69ba 3a94c5|5c6a72 f85552 8da101 dfa000 3a94c5 df69ba 35a77c ddd8be 5c6a72 f85552 8da101 dfa000 3a94c5 df69ba 35a77c ddd8be",
    ]
