/* patedit's highlighting: tree-sitter parses of Rust, Python, Markdown
 * (block, inline, fenced code), TOML and YAML, read back as per-line
 * spans of highlight classes (src/highlight.pat's numbering), behind the
 * C functions src/native.pat declares.
 *
 * tree-sitter's C library leaves a query's text predicates to its caller:
 * `#match?`, `#eq?`, `#any-of?` and their negations are evaluated here
 * (a match that fails them is removed, as the Rust binding does); the
 * regular expressions are Rust's syntax, given to POSIX ERE with `\d`,
 * `\w` and `\s` spelled out. */

#include <ctype.h>
#include <pthread.h>
#include <regex.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <tree_sitter/api.h>

const TSLanguage *tree_sitter_rust(void);
const TSLanguage *tree_sitter_python(void);
const TSLanguage *tree_sitter_markdown(void);
const TSLanguage *tree_sitter_markdown_inline(void);
const TSLanguage *tree_sitter_toml(void);
const TSLanguage *tree_sitter_yaml(void);

/* the highlight queries (queries.c, made by tools/vendor.sh) */
extern const char PE_QUERY_RUST[], PE_QUERY_PYTHON[], PE_QUERY_MD[], PE_QUERY_MD_INLINE[], PE_QUERY_TOML[], PE_QUERY_YAML[];

enum { RUST, PYTHON, MD, MD_INLINE, TOML, YAML, NLANG };

/* one text predicate of a pattern */
enum { P_EQ, P_MATCH, P_ANY_OF };
typedef struct {
    int kind;
    int negate;
    uint32_t capture;
    /* P_EQ: the other capture (when `other` >= 0) or the string */
    int64_t other;
    char *text;
    regex_t re;
    /* P_ANY_OF: the strings */
    char **words;
    uint32_t nwords;
} Pred;

typedef struct {
    Pred *preds;
    uint32_t n;
} PatternPreds;

typedef struct {
    const TSLanguage *language;
    TSQuery *query;
    unsigned char *classes;
    /* whether a later pattern capturing a node overrides an earlier one
     * (the nvim-treesitter convention of the Markdown, TOML and YAML
     * queries); else the first pattern wins (tree-sitter-highlight's) */
    int last_wins;
    PatternPreds *patterns;
} Lang;

static Lang LANGS[NLANG];
static pthread_once_t LANGS_ONCE = PTHREAD_ONCE_INIT;
static pthread_mutex_t LOCK = PTHREAD_MUTEX_INITIALIZER;

/* a capture name's highlight class */
static unsigned char class_of(const char *name, uint32_t len) {
    char buf[64];
    if (len >= sizeof buf) len = sizeof buf - 1;
    memcpy(buf, name, len);
    buf[len] = 0;
    static const struct { const char *n; unsigned char c; } exact[] = {
        {"text.title", 15}, {"text.emphasis", 16}, {"text.strong", 17}, {"text.uri", 18},
        {"text.reference", 19}, {"text.literal", 20}, {"punctuation.special", 7}, {"string.special", 2},
    };
    for (size_t i = 0; i < sizeof exact / sizeof exact[0]; i++)
        if (strcmp(buf, exact[i].n) == 0) return exact[i].c;
    char head[64];
    size_t k = 0;
    while (buf[k] && buf[k] != '.') { head[k] = buf[k]; k++; }
    head[k] = 0;
    static const struct { const char *h; unsigned char c; } heads[] = {
        {"keyword", 1}, {"conditional", 1}, {"repeat", 1}, {"include", 1}, {"exception", 1},
        {"string", 2}, {"escape", 2}, {"char", 2}, {"comment", 3},
        {"number", 4}, {"float", 4}, {"boolean", 4}, {"constant", 4},
        {"function", 5}, {"method", 5}, {"constructor", 5}, {"type", 6}, {"operator", 7},
        {"attribute", 9}, {"label", 9}, {"property", 10}, {"punctuation", 11},
    };
    if (strcmp(head, "variable") == 0) return strncmp(buf, "variable.builtin", 16) == 0 ? 8 : 0;
    for (size_t i = 0; i < sizeof heads / sizeof heads[0]; i++)
        if (strcmp(head, heads[i].h) == 0) return heads[i].c;
    return 0;
}

/* a Rust regular expression as POSIX ERE (\d, \w, \s spelled out) */
static char *posix_re(const char *s) {
    size_t n = strlen(s);
    char *out = malloc(n * 16 + 1), *o = out;
    for (size_t i = 0; i < n; i++) {
        if (s[i] == '\\' && i + 1 < n) {
            const char *rep = NULL;
            switch (s[i + 1]) {
            case 'd': rep = "[0-9]"; break;
            case 'w': rep = "[A-Za-z0-9_]"; break;
            case 's': rep = "[[:space:]]"; break;
            }
            if (rep) {
                o += sprintf(o, "%s", rep);
                i++;
                continue;
            }
        }
        *o++ = s[i];
    }
    *o = 0;
    return out;
}

/* a pattern's text predicates (the others are left out: satisfied) */
static void read_predicates(Lang *l) {
    uint32_t np = ts_query_pattern_count(l->query);
    l->patterns = calloc(np ? np : 1, sizeof(PatternPreds));
    for (uint32_t p = 0; p < np; p++) {
        uint32_t nsteps;
        const TSQueryPredicateStep *st = ts_query_predicates_for_pattern(l->query, p, &nsteps);
        uint32_t i = 0;
        while (i < nsteps) {
            uint32_t j = i;
            while (j < nsteps && st[j].type != TSQueryPredicateStepTypeDone) j++;
            /* steps i..j: the name, then the arguments */
            if (j > i && st[i].type == TSQueryPredicateStepTypeString) {
                uint32_t len;
                const char *name = ts_query_string_value_for_id(l->query, st[i].value_id, &len);
                Pred pr;
                memset(&pr, 0, sizeof pr);
                pr.other = -1;
                int ok = 0;
                if (j - i >= 3 && st[i + 1].type == TSQueryPredicateStepTypeCapture) {
                    pr.capture = st[i + 1].value_id;
                    if (strcmp(name, "eq?") == 0 || strcmp(name, "not-eq?") == 0) {
                        pr.kind = P_EQ;
                        pr.negate = name[0] == 'n';
                        if (st[i + 2].type == TSQueryPredicateStepTypeCapture) {
                            pr.other = st[i + 2].value_id;
                        } else {
                            pr.text = strdup(ts_query_string_value_for_id(l->query, st[i + 2].value_id, &len));
                        }
                        ok = 1;
                    } else if (strcmp(name, "match?") == 0 || strcmp(name, "not-match?") == 0) {
                        pr.kind = P_MATCH;
                        pr.negate = name[0] == 'n';
                        char *re = posix_re(ts_query_string_value_for_id(l->query, st[i + 2].value_id, &len));
                        ok = regcomp(&pr.re, re, REG_EXTENDED | REG_NOSUB) == 0;
                        free(re);
                    } else if (strcmp(name, "any-of?") == 0 || strcmp(name, "not-any-of?") == 0) {
                        pr.kind = P_ANY_OF;
                        pr.negate = name[0] == 'n';
                        pr.nwords = j - i - 2;
                        pr.words = calloc(pr.nwords, sizeof(char *));
                        for (uint32_t k = 0; k < pr.nwords; k++)
                            pr.words[k] = strdup(ts_query_string_value_for_id(l->query, st[i + 2 + k].value_id, &len));
                        ok = 1;
                    }
                }
                if (ok) {
                    PatternPreds *pp = &l->patterns[p];
                    pp->preds = realloc(pp->preds, (pp->n + 1) * sizeof(Pred));
                    pp->preds[pp->n++] = pr;
                }
            }
            i = j + 1;
        }
    }
}

static void init_langs(void) {
    const struct { const TSLanguage *(*f)(void); const char *q; int last_wins; } spec[NLANG] = {
        {tree_sitter_rust, PE_QUERY_RUST, 0},
        {tree_sitter_python, PE_QUERY_PYTHON, 0},
        {tree_sitter_markdown, PE_QUERY_MD, 1},
        {tree_sitter_markdown_inline, PE_QUERY_MD_INLINE, 1},
        {tree_sitter_toml, PE_QUERY_TOML, 1},
        {tree_sitter_yaml, PE_QUERY_YAML, 1},
    };
    for (int i = 0; i < NLANG; i++) {
        Lang *l = &LANGS[i];
        l->language = spec[i].f();
        uint32_t off;
        TSQueryError err;
        l->query = ts_query_new(l->language, spec[i].q, (uint32_t)strlen(spec[i].q), &off, &err);
        if (!l->query) {
            fprintf(stderr, "patedit: highlight query %d: error %d at %u\n", i, (int)err, off);
            abort();
        }
        uint32_t n = ts_query_capture_count(l->query);
        l->classes = calloc(n ? n : 1, 1);
        for (uint32_t c = 0; c < n; c++) {
            uint32_t len;
            const char *name = ts_query_capture_name_for_id(l->query, c, &len);
            l->classes[c] = class_of(name, len);
        }
        l->last_wins = spec[i].last_wins;
        read_predicates(l);
    }
}

/* ----- the parses ----- */

typedef struct {
    int lang;
    TSTree *tree;
} LangTree;

typedef struct {
    int64_t doc;
    LangTree *trees;
    uint32_t ntrees;
    size_t trees_cap;
    char *text;
    uint32_t len;
    uint32_t *starts;
    uint32_t nstarts;
} Parsed;

static Parsed *PARSES;
static size_t NPARSES;

static void parsed_free(Parsed *p) {
    for (uint32_t i = 0; i < p->ntrees; i++) ts_tree_delete(p->trees[i].tree);
    free(p->trees);
    free(p->text);
    free(p->starts);
}

/* append a tree to a parse, growing the array */
static void push_tree(Parsed *p, LangTree lt) {
    if (p->ntrees == p->trees_cap) {
        p->trees_cap *= 2;
        p->trees = realloc(p->trees, p->trees_cap * sizeof(LangTree));
    }
    p->trees[p->ntrees++] = lt;
}

static void drop_doc(int64_t doc) {
    for (size_t i = 0; i < NPARSES; i++) {
        if (PARSES[i].doc == doc) {
            parsed_free(&PARSES[i]);
            PARSES[i] = PARSES[--NPARSES];
            return;
        }
    }
}

/* parse a text with a grammar, over some ranges of it (all of it when
 * none are given) */
static TSTree *parse_with(int li, const char *bytes, uint32_t len, const TSRange *ranges, uint32_t nranges) {
    TSParser *p = ts_parser_new();
    TSTree *t = NULL;
    if (ts_parser_set_language(p, LANGS[li].language) && (nranges == 0 || ts_parser_set_included_ranges(p, ranges, nranges)))
        t = ts_parser_parse_string(p, NULL, bytes, len);
    ts_parser_delete(p);
    return t;
}

static TSRange range_of(TSNode n) {
    TSRange r = {ts_node_start_point(n), ts_node_end_point(n), ts_node_start_byte(n), ts_node_end_byte(n)};
    return r;
}

/* a fenced code block's language (its info string) as a grammar here */
static int fence_lang(const char *s, uint32_t n) {
    while (n && isspace((unsigned char)*s)) { s++; n--; }
    while (n && isspace((unsigned char)s[n - 1])) n--;
    char b[16];
    if (n >= sizeof b) return -1;
    for (uint32_t i = 0; i < n; i++) b[i] = (char)tolower((unsigned char)s[i]);
    b[n] = 0;
    if (!strcmp(b, "rust") || !strcmp(b, "rs")) return RUST;
    if (!strcmp(b, "python") || !strcmp(b, "py") || !strcmp(b, "python3")) return PYTHON;
    if (!strcmp(b, "toml")) return TOML;
    if (!strcmp(b, "yaml") || !strcmp(b, "yml")) return YAML;
    return -1;
}

typedef struct {
    TSRange *r;
    uint32_t n, cap;
} Ranges;

static void ranges_push(Ranges *rs, TSRange r) {
    if (rs->n == rs->cap) {
        rs->cap = rs->cap ? rs->cap * 2 : 16;
        rs->r = realloc(rs->r, rs->cap * sizeof(TSRange));
    }
    rs->r[rs->n++] = r;
}

/* Markdown's second passes: the inline grammar over the block tree's
 * `inline` nodes, and each fenced block's language over its content */
static void markdown_trees(Parsed *p, TSTree *block) {
    Ranges inl = {0}, fences[NLANG];
    memset(fences, 0, sizeof fences);
    TSTreeCursor c = ts_tree_cursor_new(ts_tree_root_node(block));
    for (;;) {
        TSNode n = ts_tree_cursor_current_node(&c);
        const char *k = ts_node_type(n);
        int descend = 1;
        if (!strcmp(k, "inline") || !strcmp(k, "pipe_table_cell")) {
            ranges_push(&inl, range_of(n));
            descend = 0;
        } else if (!strcmp(k, "fenced_code_block")) {
            int lang = -1, has_content = 0;
            TSRange content;
            uint32_t nc = ts_node_child_count(n);
            for (uint32_t i = 0; i < nc; i++) {
                TSNode ch = ts_node_child(n, i);
                const char *ck = ts_node_type(ch);
                if (!strcmp(ck, "info_string")) {
                    uint32_t ng = ts_node_child_count(ch);
                    for (uint32_t g = 0; g < ng; g++) {
                        TSNode gn = ts_node_child(ch, g);
                        if (!strcmp(ts_node_type(gn), "language"))
                            lang = fence_lang(p->text + ts_node_start_byte(gn), ts_node_end_byte(gn) - ts_node_start_byte(gn));
                    }
                } else if (!strcmp(ck, "code_fence_content")) {
                    content = range_of(ch);
                    has_content = 1;
                }
            }
            if (lang >= 0 && has_content) ranges_push(&fences[lang], content);
            descend = 0;
        }
        if (descend && ts_tree_cursor_goto_first_child(&c)) continue;
        int done = 0;
        for (;;) {
            if (ts_tree_cursor_goto_next_sibling(&c)) break;
            if (!ts_tree_cursor_goto_parent(&c)) { done = 1; break; }
        }
        if (done) break;
    }
    ts_tree_cursor_delete(&c);
    /* one parse per range: in one parse over several ranges the grammar
     * matches delimiters across the gaps (an emphasis opened at one
     * line's end closes at the next line's start) */
    for (uint32_t i = 0; i < inl.n; i++) {
        TSTree *t = parse_with(MD_INLINE, p->text, p->len, &inl.r[i], 1);
        if (t) push_tree(p, (LangTree){MD_INLINE, t});
    }
    for (int l = 0; l < NLANG; l++) {
        for (uint32_t i = 0; i < fences[l].n; i++) {
            TSTree *t = parse_with(l, p->text, p->len, &fences[l].r[i], 1);
            if (t) push_tree(p, (LangTree){l, t});
        }
        free(fences[l].r);
    }
    free(inl.r);
}

/* Parse a document's text for highlighting: `lang` "rust", "python",
 * "markdown", "toml" or "yaml". Returns 1, 0 for another language (the
 * document's parse is dropped). */
int64_t pe_hl_parse(int64_t doc, const char *lang, const char *src) {
    pthread_once(&LANGS_ONCE, init_langs);
    int li = -1;
    if (!strcmp(lang, "rust")) li = RUST;
    else if (!strcmp(lang, "python")) li = PYTHON;
    else if (!strcmp(lang, "markdown")) li = MD;
    else if (!strcmp(lang, "toml")) li = TOML;
    else if (!strcmp(lang, "yaml")) li = YAML;
    pthread_mutex_lock(&LOCK);
    if (li < 0) {
        drop_doc(doc);
        pthread_mutex_unlock(&LOCK);
        return 0;
    }
    Parsed p;
    memset(&p, 0, sizeof p);
    p.doc = doc;
    p.len = src ? (uint32_t)strlen(src) : 0;
    p.text = malloc(p.len + 1);
    memcpy(p.text, src ? src : "", p.len + 1);
    TSTree *tree = parse_with(li, p.text, p.len, NULL, 0);
    if (!tree) {
        free(p.text);
        pthread_mutex_unlock(&LOCK);
        return 0;
    }
    p.trees_cap = 2 + NLANG;
    p.trees = calloc(p.trees_cap, sizeof(LangTree));
    p.trees[p.ntrees++] = (LangTree){li, tree};
    if (li == MD) markdown_trees(&p, tree);
    uint32_t lines = 1;
    for (uint32_t i = 0; i < p.len; i++) lines += p.text[i] == '\n';
    p.starts = malloc(lines * sizeof(uint32_t));
    p.starts[p.nstarts++] = 0;
    for (uint32_t i = 0; i < p.len; i++)
        if (p.text[i] == '\n') p.starts[p.nstarts++] = i + 1;
    drop_doc(doc);
    PARSES = realloc(PARSES, (NPARSES + 1) * sizeof(Parsed));
    PARSES[NPARSES++] = p;
    pthread_mutex_unlock(&LOCK);
    return 1;
}

/* Drop a document's parse. */
void pe_hl_drop(int64_t doc) {
    pthread_mutex_lock(&LOCK);
    drop_doc(doc);
    pthread_mutex_unlock(&LOCK);
}

/* ----- the predicates ----- */

static char *node_text(const Parsed *p, TSNode n) {
    uint32_t s = ts_node_start_byte(n), e = ts_node_end_byte(n);
    if (e > p->len) e = p->len;
    if (s > e) s = e;
    char *t = malloc(e - s + 1);
    memcpy(t, p->text + s, e - s);
    t[e - s] = 0;
    return t;
}

/* whether a match satisfies its pattern's text predicates (each one over
 * every node its capture holds) */
static int satisfies(const Lang *l, const Parsed *p, const TSQueryMatch *m) {
    const PatternPreds *pp = &l->patterns[m->pattern_index];
    for (uint32_t i = 0; i < pp->n; i++) {
        const Pred *pr = &pp->preds[i];
        for (uint16_t c = 0; c < m->capture_count; c++) {
            if (m->captures[c].index != pr->capture) continue;
            char *t = node_text(p, m->captures[c].node);
            int hit = 0;
            if (pr->kind == P_MATCH) {
                hit = regexec(&pr->re, t, 0, NULL, 0) == 0;
            } else if (pr->kind == P_ANY_OF) {
                for (uint32_t w = 0; w < pr->nwords && !hit; w++) hit = strcmp(t, pr->words[w]) == 0;
            } else if (pr->other >= 0) {
                hit = 1;
                for (uint16_t d = 0; d < m->capture_count; d++) {
                    if (m->captures[d].index != (uint32_t)pr->other) continue;
                    char *u = node_text(p, m->captures[d].node);
                    hit = strcmp(t, u) == 0;
                    free(u);
                    break;
                }
            } else {
                hit = strcmp(t, pr->text) == 0;
            }
            free(t);
            if (hit == pr->negate) return 0;
        }
    }
    return 1;
}

/* a set of node ids (open addressing) */
typedef struct {
    const void **k;
    size_t cap, n;
} Seen;

/* insert an id: whether it was there */
static int seen_insert(Seen *s, const void *id) {
    if ((s->n + 1) * 2 > s->cap) {
        Seen b = {calloc(s->cap ? s->cap * 2 : 64, sizeof(void *)), s->cap ? s->cap * 2 : 64, 0};
        for (size_t i = 0; i < s->cap; i++)
            if (s->k[i]) seen_insert(&b, s->k[i]);
        free(s->k);
        *s = b;
    }
    size_t h = ((uintptr_t)id >> 4) * 0x9E3779B97F4A7C15ull % s->cap;
    while (s->k[h]) {
        if (s->k[h] == id) return 1;
        h = (h + 1) % s->cap;
    }
    s->k[h] = id;
    s->n++;
    return 0;
}

/* ----- the spans ----- */

static char *OUT;
static size_t OUT_LEN, OUT_CAP;

static void out_put(const char *s, size_t n) {
    if (OUT_LEN + n + 1 > OUT_CAP) {
        OUT_CAP = (OUT_LEN + n + 1) * 2;
        OUT = realloc(OUT, OUT_CAP);
    }
    memcpy(OUT + OUT_LEN, s, n);
    OUT_LEN += n;
    OUT[OUT_LEN] = 0;
}

/* The highlight spans of lines `first` to `last` (excluded): a line of
 * text per line, each span `start,end,class` in bytes of the line, spans
 * separated by spaces. The text stays valid until the next call. */
const char *pe_hl_lines(int64_t doc, int64_t first, int64_t last) {
    pthread_once(&LANGS_ONCE, init_langs);
    pthread_mutex_lock(&LOCK);
    OUT_LEN = 0;
    out_put("", 0);
    Parsed *p = NULL;
    for (size_t i = 0; i < NPARSES; i++)
        if (PARSES[i].doc == doc) p = &PARSES[i];
    int64_t n = p ? p->nstarts : 0;
    if (first < 0) first = 0;
    if (first > n) first = n;
    if (last < 0) last = 0;
    if (last > n) last = n;
    if (!p || first >= last) {
        pthread_mutex_unlock(&LOCK);
        return OUT;
    }
    uint32_t lo = p->starts[first];
    uint32_t hi = last < (int64_t)p->nstarts ? p->starts[last] : p->len;
    /* a class per byte of the range: inner nodes over outer ones, the
     * trees in order (Markdown's inline tree and fenced code over the
     * block tree) */
    unsigned char *cls = calloc(hi - lo + 1, 1);
    for (uint32_t t = 0; t < p->ntrees; t++) {
        const Lang *l = &LANGS[p->trees[t].lang];
        TSQueryCursor *cur = ts_query_cursor_new();
        ts_query_cursor_set_byte_range(cur, lo, hi);
        ts_query_cursor_exec(cur, l->query, ts_tree_root_node(p->trees[t].tree));
        Seen seen = {0};
        TSQueryMatch m;
        uint32_t ci;
        while (ts_query_cursor_next_capture(cur, &m, &ci)) {
            if (!satisfies(l, p, &m)) {
                ts_query_cursor_remove_match(cur, m.id);
                continue;
            }
            TSQueryCapture cap = m.captures[ci];
            unsigned char c = l->classes[cap.index];
            if (!c) continue;
            if (seen_insert(&seen, cap.node.id) && !l->last_wins) continue;
            uint32_t s = ts_node_start_byte(cap.node), e = ts_node_end_byte(cap.node);
            if (s < lo) s = lo;
            if (e > hi) e = hi;
            for (uint32_t b = s; b < e; b++) cls[b - lo] = c;
        }
        free(seen.k);
        ts_query_cursor_delete(cur);
    }
    char num[64];
    for (int64_t ln = first; ln < last; ln++) {
        if (ln > first) out_put("\n", 1);
        uint32_t ls = p->starts[ln];
        uint32_t le = ln + 1 < (int64_t)p->nstarts ? p->starts[ln + 1] : p->len;
        uint32_t b = ls;
        int any = 0;
        while (b < le) {
            unsigned char c = cls[b - lo];
            uint32_t e = b + 1;
            while (e < le && cls[e - lo] == c) e++;
            if (c && p->text[b] != '\n') {
                uint32_t end = (e == le && p->text[e - 1] == '\n') ? e - 1 : e;
                int k = snprintf(num, sizeof num, "%s%u,%u,%u", any ? " " : "", b - ls, end - ls, c);
                out_put(num, (size_t)k);
                any = 1;
            }
            b = e;
        }
    }
    free(cls);
    pthread_mutex_unlock(&LOCK);
    return OUT;
}
