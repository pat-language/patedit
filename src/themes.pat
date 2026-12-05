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
selection, GitHub's selection and cursor line). A role a source leaves
out is a shade of the theme's own: Solarized's selection, One's panel,
cursor line and selection, Material's panel; One Dark and One Light have
no terminal palette of their own (Atom's syntax colors stand in).

A row is five fields separated by `|`:

- the name;
- `dark` or `light`;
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
        "Tokyo Night Day|light|e1e2e7 3760bf d0d5e3 c4c8da b7c1e3 848cb5 2e7de9|9854f1 587539 848cb5 b15c00 2e7de9 188092 006a83 f52a65 007197 118c74|b4b5b9 f52a65 587539 8c6c3e 2e7de9 9854f1 007197 6172b0 a1a6c5 ff4774 5c8524 a27629 358aff a463ff 007ea8 3760bf",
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
    ]
