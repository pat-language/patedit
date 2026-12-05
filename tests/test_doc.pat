"""The text rope and the document's edits: insert, delete, selection,
undo and redo, unicode."""

from patedit.textbuf import text_buf, CHUNK
from patedit.doc import Doc, Pos, new_doc, col_to_x, x_to_col

def test_rope_lines():
    """Lines read back; replacing ranges across chunks keeps them in
    order."""
    var parts: list[str] = []
    for i in range(1000):
        parts.append(f"line {i}")
    var b = text_buf("\n".join(parts))
    assert b.line_count() == 1000
    assert b.line(0) == "line 0"
    assert b.line(999) == "line 999"
    assert b.line(CHUNK) == f"line {CHUNK}"
    b.replace_lines(10, 600, ["x", "y"])
    assert b.line_count() == 412
    assert b.line(9) == "line 9"
    assert b.line(10) == "x"
    assert b.line(11) == "y"
    assert b.line(12) == "line 600"
    var many: list[str] = []
    for i in range(700):
        many.append(f"n{i}")
    b.replace_lines(5, 5, many)
    assert b.line_count() == 1112
    assert b.line(5) == "n0"
    assert b.line(704) == "n699"
    assert b.line(705) == "line 5"
    b.replace_lines(b.line_count(), b.line_count(), ["end"])
    assert b.line(b.line_count() - 1) == "end"
    assert b.lines(3, 7) == ["line 3", "line 4", "n0", "n1"]

def test_insert_delete_undo():
    """Typing groups into one undo step; undo and redo restore text and
    cursor."""
    var d = new_doc(1, "", "t", "hello\nworld")
    d.move_to(Pos(0, 5))
    d.insert(" ")
    d.insert("t")
    d.insert("h")
    assert d.line(0) == "hello th"
    d.newline()
    d.insert("x")
    assert d.text() == "hello th\nx\nworld"
    assert d.dirty()
    assert d.undo()
    assert d.text() == "hello th\n\nworld"
    assert d.undo()
    assert d.text() == "hello th\nworld"
    assert d.undo()
    assert d.text() == "hello\nworld"
    assert d.cur.same(Pos(0, 5))
    assert not d.undo()
    assert d.redo()
    assert d.text() == "hello th\nworld"
    d.backspace()
    d.backspace()
    assert d.text() == "hello \nworld"
    d.move_to(Pos(0, 6))
    d.delete_forward()
    assert d.text() == "hello world"

def test_selection():
    """Shift moves select; typing replaces the selection; word moves."""
    var d = new_doc(1, "", "t", "alpha beta_gamma (x)")
    d.move_to(Pos(0, 0))
    d.word_right(true)
    assert d.selected_text() == "alpha"
    d.insert("A")
    assert d.text() == "A beta_gamma (x)"
    d.word_right()
    assert d.cur.col == 12
    d.word_left(true)
    assert d.selected_text() == "beta_gamma"
    d.end(true)
    assert d.selected_text() == " (x)"
    d.select_all()
    d.backspace()
    assert d.text() == ""
    d.undo()
    assert d.text() == "A beta_gamma (x)"

def test_unicode_moves():
    """The cursor steps over whole clusters; columns count wide cells."""
    var d = new_doc(1, "", "t", "ét日本🎉x\nab")
    d.move_to(Pos(0, 0))
    d.right()
    assert d.cur.col == 3
    d.right()
    d.right()
    assert d.cur.col == 7
    assert d.cursor_x() == 4
    d.right()
    d.right()
    assert d.cursor_x() == 8
    d.vertical(1)
    assert d.cur.line == 1 and d.cur.col == 2
    d.vertical(-1)
    assert d.cursor_x() == 8
    d.backspace()
    assert d.line(0) == "ét日本x"
    assert col_to_x("\tab", 1) == 4
    assert x_to_col("日本", 2) == 3

def test_indent_and_comment():
    """Enter keeps the indentation (one more after a colon); tab indents
    the selected lines; comments toggle."""
    var d = new_doc(1, "", "t", "def f():")
    d.end()
    d.newline()
    d.insert("return 1")
    assert d.text() == "def f():\n    return 1"
    d.select_all()
    d.tab()
    assert d.text() == "    def f():\n        return 1"
    d.untab()
    assert d.text() == "def f():\n    return 1"
    d.toggle_comment("#")
    assert d.text() == "# def f():\n#     return 1"
    d.toggle_comment("#")
    assert d.text() == "def f():\n    return 1"

def test_find():
    """Find wraps around; smart case."""
    var d = new_doc(1, "", "t", "one Two\ntwo one\nthree")
    var p = d.find("two", Pos(0, 0)).unwrap()
    assert p.same(Pos(0, 4))
    p = d.find("two", Pos(0, 5)).unwrap()
    assert p.same(Pos(1, 0))
    p = d.find("Two", Pos(0, 5)).unwrap()
    assert p.same(Pos(0, 4))
    assert d.find("zzz", Pos(0, 0)).is_none()
    p = d.find("one", Pos(1, 4), true).unwrap()
    assert p.same(Pos(0, 0))
    assert d.count_matches("o") == 4

def __md_enter(text: str) -> Doc:
    """A Markdown document with the cursor at its end, after Enter.

    text: its text.
    returns: the document.
    """
    var d = new_doc(1, "", "notes.md", text)
    var last = d.line_count() - 1
    d.cur = Pos(last, d.line(last).byte_len())
    d.anchor = d.cur
    d.newline()
    return d

def test_markdown_enter_continues_lists_quotes_tables():
    """In Markdown, Enter keeps the indentation (no extra level after a
    `:`), continues a list item, a numbered item, a task, a quote and a
    table row, and ends them on an empty one; inside a code fence it
    indents as code."""
    assert __md_enter("Here is the plan:").text() == "Here is the plan:\n"
    assert __md_enter("  - first").text() == "  - first\n  - "
    assert __md_enter("* a").text() == "* a\n* "
    assert __md_enter("9. nine").text() == "9. nine\n10. "
    assert __md_enter("1) one").text() == "1) one\n2) "
    assert __md_enter("- [x] done").text() == "- [x] done\n- [ ] "
    assert __md_enter("> quoted").text() == "> quoted\n> "
    # an empty item, task or quote ends it
    assert __md_enter("- a\n- ").text() == "- a\n"
    assert __md_enter("- [ ] ").text() == ""
    assert __md_enter("> ").text() == ""
    # a table row: a row of empty cells, the cursor in the first
    var d = __md_enter("| a | b |\n|---|---|")
    assert d.text() == "| a | b |\n|---|---|\n|  |  |"
    assert d.cur == Pos(2, 2)
    d.insert("x", "type")
    assert d.line(2) == "| x |  |"
    assert __md_enter("| a | b |\n|  |  |").text() == "| a | b |\n"
    # inside a fence: code
    assert __md_enter("```python\ndef f():").text() == "```python\ndef f():\n    "
    # a split in the middle of the item's marker: a plain new line
    var e = new_doc(1, "", "notes.md", "- item")
    e.cur = Pos(0, 1)
    e.anchor = e.cur
    e.newline()
    assert e.text() == "-\n item"
    # code files keep their rule
    var p = new_doc(1, "", "a.py", "def f():")
    p.cur = Pos(0, 8)
    p.anchor = p.cur
    p.newline()
    assert p.text() == "def f():\n    "
