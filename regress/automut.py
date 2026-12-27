"""Generate RTL mutants and compile them all into one file behind +mut=<n>.

Every assignment, condition and return value is a site. For each site a set of
small, realistic mistakes is generated. The chosen one is selected at run time,
so the simulator is built once.
"""
import re

SWAPS = [("&&", "||"), ("||", "&&"), ("==", "!="), ("!=", "=="), (">=", ">"), ("<<", ">>")]
STMT = re.compile(r"^(?P<pre>(?:.*?(?:\bbegin\b|\belse\b|\)|[\w']+\s*:)\s+)?\s*)(?P<lhs>\{[^{}]*\}|[A-Za-z_]\w*(?:\[(?:[^\[\]]|\[[^\[\]]*\])*\])*)\s*(?P<op><=|=)\s*(?P<rhs>.+);(?P<post>[^;]*)$")
ASSIGN = re.compile(r"^(?P<pre>\s*(?:assign\s+[^=]+?|(?:wire|logic)\s*(?:\[[^\]]*\])?\s*\w+\s*)=\s*)(?P<rhs>.+);(?P<post>[^;]*)$")
RETURN = re.compile(r"^(?P<pre>\s*return\s+)(?P<rhs>.+);(?P<post>[^;]*)$")


def close(text, i):
    depth = 0
    for j in range(i, len(text)):
        depth += (text[j] == "(") - (text[j] == ")")
        if depth == 0:
            return j
    return -1


def variants(expr, lhs=None, cond=False):
    out = []
    add = lambda new, what: out.append((new, what)) if new.strip() != expr.strip() and new not in [o[0] for o in out] else None
    if cond:
        add("1'b1", "condition always true")
        add("1'b0", "condition always false")
    else:
        if lhs:
            add(lhs, "assignment missing")
        if not re.fullmatch(r"\s*(?:\d*'b?0+|0|'0|1'b0)\s*", expr):
            add("0", "stuck at 0")
        else:
            add("1", "wrong constant")
        if re.fullmatch(r"\s*1(?:'b1)?\s*", expr):
            pass
        elif "?" not in expr and not re.fullmatch(r"[\s\d'bh]+", expr):
            add(f"~({expr})", "inverted")
    for a, b in SWAPS:
        for m in re.finditer(re.escape(a), expr):
            if a in ("==", "!=") and expr[m.end():m.end() + 1] == "=":
                continue
            add(expr[:m.start()] + b + expr[m.end():], f"{a} became {b}")
    for m in re.finditer(r"(?<=\s)([+\-&|^<>])(?=\s)", expr):
        b = {"+": "-", "-": "+", "&": "|", "|": "&", "^": "&", "<": "<=", ">": ">="}[m[1]]
        add(expr[:m.start()] + b + expr[m.end():], f"{m[1]} became {b}")
    for m in re.finditer(r"(?<![\w~!&|^])[!~](?=[\w(])", expr):
        add(expr[:m.start()] + expr[m.end():], "negation missing")
    for m in re.finditer(r"\b(\d*)'b([01]+)\b", expr):
        flip = m[2][:-1] + ("0" if m[2][-1] == "1" else "1")
        add(expr[:m.start(2)] + flip + expr[m.end(2):], "constant bit flipped")
    for m in re.finditer(r"(?<![\w'.\[:])(\d+)(?![\w':])", expr):
        add(expr[:m.start()] + str(int(m[1]) + 1) + expr[m.end():], f"{m[1]} became {int(m[1]) + 1}")
    for m in re.finditer(r"\[(\d+)\]", expr):
        n = int(m[1]); k = n - 1 if n else 1
        add(expr[:m.start(1)] + str(k) + expr[m.end(1):], f"index {n} became {k}")
    # one operand of && or || forgotten (top level only)
    depth, cuts = 0, []
    for i, c in enumerate(expr):
        depth += (c in "([{") - (c in ")]}")
        if depth == 0 and expr[i:i + 2] in ("&&", "||"):
            cuts.append(i)
    if cuts and "?" not in expr:
        parts, last = [], 0
        for i in cuts:
            parts.append(expr[last:i]); last = i + 2
        parts.append(expr[last:])
        for k in range(len(parts)):
            rest, first = "", True
            for q, part in enumerate(parts):
                if q == k:
                    continue
                rest += part if first else expr[cuts[q - 1]:cuts[q - 1] + 2] + part
                first = False
            add(rest, f"operand {k + 1} ({parts[k].strip()}) forgotten")
    m = re.match(r"^\s*([\w!()&|.\[\]']+(?: [&|=]+ [\w!()&|.\[\]']+)*)\s*\?", expr)
    if m and m[1].count("(") == m[1].count(")"):
        add(expr[:m.start(1)] + f"!({m[1]})" + expr[m.end(1):], "selection inverted")
    return out


def sites(text, skip=()):
    """Yield (line index, start, end, expression, [variants])."""
    in_gen = in_formal = False
    comb = param = False
    for n, raw in enumerate(text.split("\n")):
        line = raw.split("//")[0].rstrip()
        s = line.strip()
        if s.startswith("`ifdef FORMAL"):
            in_formal = True
        if s.startswith("`endif"):
            in_formal = False
        if re.match(r"generate\b", s):
            in_gen = True
        if re.match(r"endgenerate\b", s):
            in_gen = False
        if "always_comb" in s or "always @*" in s:
            comb = True
        if re.search(r"always_ff|always @\(posedge", s):
            comb = False
        if param or re.match(r"localparam|parameter\b", s):
            param = ";" not in s and not (s.startswith("parameter") and s.endswith(","))
            if s.startswith("parameter"):
                param = False
            continue
        if in_gen or in_formal or not s or s.startswith("`") or any(k in line for k in skip):
            continue
        if re.match(r"(localparam|parameter|input|output|function|for\b|import|typedef|module|end|integer|genvar)", s):
            continue
        for m in re.finditer(r"\bif \(", line):
            j = close(line, m.end() - 1)
            if j > 0:
                e = line[m.end():j]
                if not re.fullmatch(r"!?rst_n\w*|VOQ|CPHA|RX_INDEXED != 0", e.strip()):
                    yield n, m.end(), j, e, variants(e, cond=True)
        m = ASSIGN.match(line) or RETURN.match(line)
        if m:
            yield n, m.start("rhs"), m.end("rhs"), m["rhs"], variants(m["rhs"])
            continue
        m = STMT.match(line)
        if m and not s.startswith("assign") and m["rhs"].count("(") == m["rhs"].count(")"):
            hold = m["lhs"] if m["op"] == "<=" else None
            yield n, m.start("rhs"), m.end("rhs"), m["rhs"], variants(m["rhs"], hold)


def single(text, mutant):
    """The source with one mutant applied directly."""
    n, a, b, new = mutant["line"], mutant["a"], mutant["b"], mutant["new"]
    lines = text.split("\n")
    lines[n] = lines[n][:a] + new + lines[n][b:]
    return "\n".join(lines)


def collect(text, skip=()):
    out = []
    for n, a, b, e, vs in sites(text, skip):
        for new, what in vs:
            out.append(dict(line=n, a=a, b=b, old=e.strip(), new=new.strip(), what=what))
    return out


def merge(text, mutants):
    """All mutants in one source. Each needs its 'id'."""
    lines = text.split("\n")
    by_site = {}
    for m in mutants:
        by_site.setdefault((m["line"], m["a"], m["b"]), []).append(m)
    for (n, a, b), ms in sorted(by_site.items(), reverse=True):
        expr = lines[n][a:b]
        sel = "".join(f"mut_sel == {m['id']} ? ({m['new']}) : " for m in ms)
        lines[n] = lines[n][:a] + f"({sel}({expr}))" + lines[n][b:]
    text = "\n".join(lines)
    decl = "\n  integer mut_sel = 0;\n  initial void'($value$plusargs(\"mut=%d\", mut_sel));\n"
    m = re.search(r"\bmodule\s+\w+.*?\);\s*\n", text, re.S)
    return text[:m.end()] + decl + text[m.end():]
